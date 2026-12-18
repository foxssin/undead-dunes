extends RefCounted

# ---------------------------------------------------------------------------
# DebugHooks is a per-fixture command adapter, never a gameplay singleton.
# Arena creates it only after BOTH gates: debug engine + explicit fixture.
# Its WeakRef avoids the cycle Arena -> hooks -> Arena and makes stale UI
# commands harmless after Reset. Commands reuse production controllers and
# models through their PUBLIC entry points (arena.cures, arena.travel,
# arena.discovery ...); they never edit the shared resources loaded from
# .tres files and never call private Arena methods.
#
# All mutable commands require PLAYING. The two Godmode switches may also be
# changed in a paused modal, but cannot resurrect a finished run. Return text
# is displayed in the overlay instead of printing errors for rejected inputs.
# This file, its scene and the fixture are excluded from exports.
#
# World content commands check DebugFixtureOptions first, so a boss, site or
# event the current map/mode does not host is refused with the fix ("choose
# that map and Reset"). Necropolis sites, the royal tombs, the procession
# horde and the Desert Runner ring use the encounters' own debug_* entry
# points: they skip only TIME gates (rolls, the shared 45 s spacing gap, boss
# relief/look-ahead, cooldowns) and keep the single-site spacing owner, boss
# and activity blockers, placement, capacity and the real use/fight paths.
# Ultimate commands drive the run's UltimateController (charge, real
# activation gate, cancel). fixture_ultimate() lets a fixture equip a locked
# Ultimate of the spawned character only (the run is tainted anyway).
# ---------------------------------------------------------------------------

const Options := preload("res://scripts/debug/debug_fixture_options.gd")
const UltimateCatalog := preload("res://scripts/ultimates/ultimate_catalog.gd")
const EXPIRY_FLOOR := 0.05
# Godmode "no fatal expiry": the HP a guarded lethal hit leaves (player health).
const HP_FLOOR := 1.0
const ENEMY_PATH := "res://data/enemies/"
const INSIGHT_PROBES := "res://scripts/debug/insight_probes.gd"
# RunFlow.State values used here (numeric debug contract).
const FLOW_PLAYING := 0
const FLOW_PAUSED := 1
const FLOW_RESULT := 3
const FLOW_TRANSITION := 4
const FLOW_AREA_TRAVEL := 6
var _owner: WeakRef
var no_new_damage := false
var no_fatal_expiry := false
var suppressed_contacts := 0
var guarded_expiries := 0
var commands := 0
var rejections := 0
# Outcome bookkeeping (independent of the translated reply text).
var _last_reason := ""
var _world_ok := false


func _init(owner_arena: Node3D) -> void:
	_owner = weakref(owner_arena)


func arena() -> Node3D:
	var node: Node3D = _owner.get_ref()
	if not OS.is_debug_build() or not is_instance_valid(node) or not node.is_inside_tree() or not bool(node.get("debug_fixture")):
		return null
	return node


func suppress_contact() -> bool:
	if arena() == null or not no_new_damage:
		return false
	suppressed_contacts += 1
	return true


func guard_clock(delta: float) -> void:
	# Prevent expiry BEFORE RunState.advance() can mark the run terminal.
	# The infection remains active at 50 ms; warnings/rescue/cures still work.
	var a := arena()
	if a == null or not no_fatal_expiry or not is_finite(delta) or delta <= 0.0:
		return
	var state: RunState = a.run_state
	if state.is_infected() and state.infection_remaining <= delta + EXPIRY_FLOOR:
		state.infection_remaining = delta + EXPIRY_FLOOR
		guarded_expiries += 1


func guard_hit(hp_damage: float = 0.0) -> void:
	# The same protection applies when a further bite subtracts five seconds.
	# An immune contact must not extend the clock. The model still records
	# the real accepted hit and grants its ordinary immunity afterward.
	# Player health: a hit whose HP damage would be lethal leaves the fixture at
	# HP_FLOOR instead (the hit, its immunity and its infection still apply).
	var a := arena()
	if a == null or not no_fatal_expiry:
		return
	var state: RunState = a.run_state
	if state.immunity_remaining > 0.0 or state.expired:
		return
	if state.is_infected() and state.infection_remaining <= state.rules.extra_hit_penalty_seconds + EXPIRY_FLOOR:
		state.infection_remaining = state.rules.extra_hit_penalty_seconds + EXPIRY_FLOOR
		guarded_expiries += 1
	var damage := RunState.sanitized_hp_damage(hp_damage)
	if damage > 0.0 and state.hp - damage <= HP_FLOOR:
		state.hp = minf(state.max_hp, damage + HP_FLOOR)
		guarded_expiries += 1


func reject(reason: String) -> String:
	# Command outcome is tracked by counters/flags, never by reply wording:
	# replies are translated debug.reply.* texts shown in the overlay.
	rejections += 1
	_last_reason = reason
	return Options.text("debug.reply.refused", [reason])


func refuse(key: String, args: Array = []) -> String:
	return reject(Options.text(key, args))


func _ok(key: String, args: Array = []) -> String:
	# A successful _world_command reply (see execute()).
	_world_ok = true
	return Options.text(key, args)


static func _reason(value: Variant) -> String:
	# A refusal returned by a production debug_* entry point ("" = accepted).
	# Keys/descriptors are shown as text; technical ids stay verbatim.
	if value == null:
		return ""
	return String(Options.display(value))


func fixture_ultimate(character_id: StringName, requested: Variant) -> StringName:
	# Arena run start, fixture only: the session's request when it is an
	# Ultimate of THIS character (locked or not); everything else is NONE.
	if arena() == null or not (requested is StringName or requested is String):
		return UltimateCatalog.NONE
	var wanted := StringName(requested)
	if UltimateCatalog.has(wanted) and UltimateCatalog.character_of(wanted) == character_id:
		return wanted
	return UltimateCatalog.NONE


func execute(command: StringName, value: Variant = null) -> String:
	var a := arena()
	if a == null:
		return refuse("debug.reply.fixture_gone")
	commands += 1
	var flow: int = a.flow_state
	if command == &"no_damage" or command == &"no_expiry":
		if flow in [FLOW_RESULT, FLOW_TRANSITION, FLOW_AREA_TRAVEL]:
			return refuse("debug.reply.reset_finished_first")
		if command == &"no_damage":
			no_new_damage = bool(value)
		else:
			no_fatal_expiry = bool(value)
		return Options.text("debug.reply.godmode_updated")
	if command == &"pause":
		if flow not in [FLOW_PLAYING, FLOW_PAUSED]:
			return refuse("debug.reply.close_modal_first")
		a.toggle_pause()
		return Options.text("debug.reply.pause_toggled")
	if flow != FLOW_PLAYING:
		return refuse("debug.reply.requires_play")
	var state: RunState = a.run_state
	var player: Node3D = a.player
	if command in [&"xp", &"boss", &"cures", &"episode", &"remaining", &"blessing", &"insight", &"boss_health",
			&"spawn_rate", &"enemy_cap", &"level_to", &"horde", &"king_reveal"]:
		if not (value is int or value is float) or not is_finite(float(value)):
			return refuse("debug.reply.numeric_required")
	match command:
		&"spawn":
			if not value is Dictionary:
				return refuse("debug.reply.spawn_options_required")
			return _spawn(a, value)
		&"boss":
			var bosses: Node = a.bosses
			var schedule: BossSchedule = bosses.schedule
			# Optional events deliberately leave BossSchedule untouched. Consult
			# the shared event owner BEFORE changing the requested regular stage.
			if bool(bosses.is_event_active()) or schedule.event_active or schedule.finished:
				return refuse("debug.reply.boss_event_busy")
			var stage := clampi(int(value), 1, 100)
			if stage <= schedule.stage:
				return refuse("debug.reply.stage_above_last")
			schedule.stage = stage - 1
			bosses.debug_force_event(a.elapsed_time)
			bosses.advance(0.0, a.elapsed_time)
		&"defeat_boss":
			var boss: Node3D = a.bosses.current_boss
			if not is_instance_valid(boss) or not boss.can_take_damage():
				return refuse("debug.reply.no_vulnerable_boss_wait")
			boss.take_hit(float(boss.health) + 1.0)
		&"relocate_boss":
			var boss: Node3D = a.bosses.current_boss
			if not is_instance_valid(boss) or not boss.can_take_damage():
				return refuse("debug.reply.no_active_vulnerable_boss")
			boss.call("_set_state", 5) # Real BURROW -> HIDDEN -> relocation warning.
		&"xp", &"level":
			if command == &"level":
				state.grant_bonus_level()
			else:
				state.add_xp(clampi(int(value), 1, 100000))
			a.check_level_up()
		&"upgrade":
			if not player.apply_upgrade(StringName(value)):
				return refuse("debug.reply.upgrade_refused")
			a.discovery.on_upgrade_applied(StringName(value))
		&"insight":
			# Fixture-only rank editing, including lowering/resetting. Since the
			# Insight rank: the rank is the run's SEPARATE InsightState rank
			# (never an UpgradeState rank): set it there directly. A legacy
			# dune_sight weapon rank left by an older fixture is removed, so it
			# can never count as a skill. Never edit .tres data.
			var rank := clampi(int(clampf(float(value), 0.0, float(InsightState.MAX_RANK))), 0, InsightState.MAX_RANK)
			var upgrades: UpgradeState = player.upgrades
			if upgrades.ranks.has(&"dune_sight"):
				upgrades.ranks.erase(&"dune_sight")
				upgrades.refresh_stats()
			state.insight.set_rank(rank)
		&"insight_quest":
			# Fixture-only: advance the REAL quest to a station through the
			# production claims (debug_visit -> offer -> claim -> Shard
			# deposit). Only the physical walk of each frozen segment is skipped
			# (InsightQuestState.debug_arrive); a timed station's wait passes
			# through the controller's real Insight tick (guaranteed/due time,
			# blockers still hold it). Value: the target station id,
			# e.g. &"thirsting_saint" (mirror revealed) or &"memory_cache".
			var target := StringName(value)
			if not InsightQuestState.is_station(target):
				return refuse("debug.reply.unknown_quest_station")
			var reached := _advance_quest(a, target)
			if not reached.is_empty():
				return reject(reached)
		&"insight_probes":
			var probes := a.get_node_or_null("InsightProbes")
			if probes == null:
				probes = load(INSIGHT_PROBES).new()
				probes.name = "InsightProbes"
				a.add_child(probes)
				probes.call("configure", state.insight, state.mutations)
			# Bring the same samples near the current player after a trip.
			(probes as Node3D).global_position = player.global_position + Vector3(0, 0, -6)
		&"insight_visit":
			if not a.discovery.debug_visit(StringName(value)):
				return refuse("debug.reply.insight_visit_refused")
		# The optional Thirsting Saint. Every command below goes through
		# production paths: the real site/offer/claim, the real BossDirector
		# event, the real kill/lost-actor pipelines. None of them fakes a
		# ledger entry, a reward or a status.
		&"saint_summon":
			# Visit the mirror (real offer, DISCOVERY flow), then submit Summon
			# through the discovery owner's claim handler with the CURRENT token.
			# Insight quest: the mirror exists only after the quest's Echo
			# Shrine; the fixture first advances the REAL quest there (see
			# &"insight_quest"; only the segment walks are skipped).
			if not state.insight.quest.has_placement(InsightQuestState.STATION_MIRROR) \
					and state.insight.get_rank() >= InsightState.MAX_RANK:
				var refused := _advance_quest(a, InsightQuestState.STATION_MIRROR)
				if not refused.is_empty():
					return reject(refused)
				a.discovery.field.ensure_sites()
			if not a.discovery.debug_visit(&"thirsting_saint"):
				return refuse("debug.reply.saint_visit_refused")
			var model: InsightDiscoveryModel = a.discovery.model
			a.discovery.choose(model.token, InsightDiscoveryModel.ACCEPT)
			if not bool(a.bosses.is_optional_event_active()):
				# The real modal stays open (Leave works) and shows the reason.
				return refuse("debug.reply.summon_refused", [_reason(a.optional_boss.summon_block_reason())])
		&"saint_attack":
			# Prefer one pattern at the NEXT legal attack (all gates still apply).
			var saint: Node3D = a.bosses.get_boss()
			if not bool(a.bosses.is_optional_event_active()) or not is_instance_valid(saint) \
					or not ("debug_next_pattern" in saint):
				return refuse("debug.reply.no_active_saint")
			var pattern_id := StringName(value)
			if pattern_id not in [&"saint_lunge", &"saint_pools"]:
				return refuse("debug.reply.unknown_saint_pattern")
			saint.set("debug_next_pattern", pattern_id)
		&"saint_despawn":
			# Lost-actor test: remove the live Saint WITHOUT a death. The
			# director notices on the next PLAYING frame (LOST, no reward).
			var lost: Node3D = a.bosses.get_boss()
			if not bool(a.bosses.is_optional_event_active()) or not is_instance_valid(lost):
				return refuse("debug.reply.no_live_saint")
			lost.get_parent().remove_child(lost)
			lost.queue_free()
		&"cures":
			state.cures = clampi(int(value), 0, state.get_capacity())
		&"drop":
			var source := StringName(value)
			if source not in [&"normal", &"boss", &"rescue"]:
				return refuse("debug.reply.unknown_cure_source")
			var cures: CureController = a.cures
			if source == &"rescue" and (not state.is_infected() or cures.has_rescue_pickup() or cures.has_marked_carrier()):
				return refuse("debug.reply.rescue_refused")
			# A rescue pickup created here becomes the run's rescue pickup.
			var pickup := cures.spawn_cure(player.global_position + Vector3(3, 0, 0), source == &"rescue", source == &"boss", source)
			if pickup == null:
				return refuse("debug.reply.pickup_cap")
		&"infect":
			# Explicit simulation bypasses No new damage, not the live infection
			# rules. Immunity/cures still behave exactly as for a real bite.
			guard_hit()
			var result := state.register_hit()
			if result == RunState.HIT_FATAL:
				a.finish_run(false, &"hit")
			a.cures.update_rescue()
		&"heal":
			if not state.is_infected():
				return refuse("debug.reply.player_healthy")
			state.collect_cure()
			a.notify_infection_cleared()
		&"episode":
			if state.is_infected():
				return refuse("debug.reply.episode_while_infected")
			state.infection_episode = clampi(int(value), 0, 10000)
			# Lowering the fixture counter must not make the next real episode
			# look already rescued. Existing ground rescue pickups still count
			# through the production update_rescue() reuse check.
			state.rescue_episode = mini(state.rescue_episode, state.infection_episode)
		&"remaining":
			if not state.is_infected() or not is_finite(float(value)):
				return refuse("debug.reply.remaining_refused")
			state.infection_remaining = clampf(float(value), EXPIRY_FLOOR, state.infection_duration)
		&"immunity":
			state.immunity_remaining = 0.0
		&"oasis":
			if not a.oases.debug_spawn_now():
				return refuse("debug.reply.oasis_refused")
		&"oasis_reward":
			var site: Node3D = a.oases.site
			if not is_instance_valid(site):
				return refuse("debug.reply.oasis_first")
			player.global_position = site.global_position + Vector3.UP * 0.05
			a.oasis.advance_channel(2.0)
		&"blessing":
			# The run's own (sanitized) oasis blessing pool, in data order:
			# 0 Flowing Sands, 1 Sun's Fury, 2 Desert Hunter, 3 Steady Pulse,
			# 4 Oasis Ward, 5 Buried Talisman. The real slot rules apply.
			var definitions: Array[BlessingDefinition] = a.oasis.rewards.rules.blessings
			a.oasis.apply_blessing(definitions[clampi(int(value), 0, definitions.size() - 1)])
		&"discover":
			a.travel.debug_discover_now()
			a.areas.advance(0.0001)
		&"open":
			a.travel.debug_open_now()
		&"travel":
			if not a.travel.debug_travel_now(true):
				return refuse("debug.reply.portal_blocked")
		&"fail_load":
			a.areas.debug_fail_next_load = true
		&"spawns":
			for encounter in a.encounters:
				if encounter.owns_spawning():
					return refuse("debug.reply.spawning_owned", [String(encounter.name)])
			a.director.spawning_enabled = bool(value)
		&"challenge_wave":
			var defeated_wave := false
			for encounter in a.encounters:
				if encounter.debug_defeat_wave():
					defeated_wave = true
					break
			if not defeated_wave:
				return refuse("debug.reply.no_challenge_wave")
		# Combat and Identity specialists: skip only cooldowns/circling. The
		# on-screen, range and attack-budget gates of every enemy still apply.
		&"specialist_attack":
			var readied := 0
			for enemy in a.enemies.get_children():
				if enemy.has_method("debug_ready_attack") and not bool(enemy.get("is_dead")):
					enemy.call("debug_ready_attack")
					readied += 1
			if readied == 0:
				return refuse("debug.reply.no_specialist")
		# The Forgotten Shelter: real placement, blockers, card and claim.
		&"shelter_reveal":
			var shelter := _identity_encounter(a)
			if shelter == null or not shelter.debug_reveal():
				return refuse("debug.reply.shelter_reveal_refused")
		&"shelter_visit":
			var visited := _identity_encounter(a)
			if visited == null or not visited.debug_visit():
				return refuse("debug.reply.shelter_visit_refused")
		_:
			# Newer commands answer an "OK: ..." reply (built by _ok(), which
			# sets _world_ok) or the refusal reason. The flag, not the
			# translated wording, decides; nested execute() calls reset it.
			_world_ok = false
			var result := _world_command(a, command, value)
			var succeeded := _world_ok
			_world_ok = false
			if not succeeded:
				return reject(result)
			if int(a.flow_state) == FLOW_PLAYING:
				a.refresh_hud()
			return result
	if int(a.flow_state) == FLOW_PLAYING:
		a.refresh_hud()
	return Options.text("debug.reply.ok_command", [String(command)])


func _world_command(a: Node3D, command: StringName, value: Variant) -> String:
	# Bosses, Necropolis/Desert events, spawn tuning, levels and the Ultimate.
	# PLAYING is already checked; returns "OK: ..." or the refusal reason.
	var state: RunState = a.run_state
	var bosses: Node = a.bosses
	var map_id: StringName = a.map.id if a.map != null else &""
	var mode := 1 if bool(a.is_survival) else Options.ENDLESS
	if a.timed_events != null and is_equal_approx(float(a.survival_duration), 900.0):
		mode = 2
	match command:
		&"boss_select":
			var boss_id := StringName(value)
			var problem := Options.boss_problem(boss_id, map_id, mode)
			if not problem.is_empty():
				return problem
			if bool(bosses.is_event_active()) or bool(bosses.is_boss_alive()):
				return Options.text("debug.reply.boss_fight_running")
			var role: StringName = Options.boss_entry(boss_id).role
			if role == &"hunter":
				var schedule: BossSchedule = bosses.schedule
				if not schedule.is_hunter_waiting():
					return Options.text("debug.reply.pursuer_not_owed")
				schedule.hunter_due_time = minf(schedule.hunter_due_time, a.elapsed_time)
				schedule.hunter_retry_at = minf(schedule.hunter_retry_at, a.elapsed_time)
				schedule.finale_relief_until = minf(schedule.finale_relief_until, a.elapsed_time)
				bosses.advance(0.0, a.elapsed_time)
				if bool(bosses.is_hunter_event_active()):
					return _ok("debug.reply.pursuer_warning_began")
				return Options.text("debug.reply.pursuer_waits")
			# A nested refusal is detected by the rejection counter (the
			# nested reply is translated); its bare reason is passed on.
			var rejected_before := rejections
			if role == &"regular":
				execute(&"boss", int((bosses.schedule as BossSchedule).stage) + 1)
			elif boss_id == &"thirsting_saint":
				if state.insight.get_rank() < InsightState.MAX_RANK:
					execute(&"insight", InsightState.MAX_RANK)
				rejected_before = rejections
				execute(&"saint_summon")
			else:
				execute(&"king_fight")
			_world_ok = false
			if rejections != rejected_before:
				return _last_reason
			return _ok("debug.reply.boss_started", [String(boss_id)])
		&"boss_health":
			# A real hit down to the fraction; phase 2 / enrage follow on the
			# boss's own next step (their thresholds are about one half).
			var boss: Node3D = bosses.get_boss()
			if not is_instance_valid(boss) or not boss.can_take_damage():
				return Options.text("debug.reply.no_vulnerable_boss_emerge")
			var target := float(boss.get("max_health")) * clampf(float(value), 0.05, 0.95)
			var health := float(boss.get("health"))
			if health <= target:
				return Options.text("debug.reply.boss_health_already")
			boss.take_hit(health - target)
			return _ok("debug.reply.boss_health_now", [roundi(100.0 * float(boss.call("get_health_fraction")))])
		&"boss_remove":
			# Lost-actor path for any boss: removed WITHOUT a kill or reward.
			var lost: Node3D = bosses.get_boss()
			if not is_instance_valid(lost):
				return Options.text("debug.reply.no_live_boss")
			lost.get_parent().remove_child(lost)
			lost.queue_free()
			return _ok("debug.reply.boss_removed")
		&"clear_enemies":
			if bool(bosses.is_event_active()) or bool(bosses.is_boss_alive()):
				return Options.text("debug.reply.clear_boss_running")
			if a.ultimates.is_busy():
				return Options.text("debug.reply.clear_ultimate_running")
			if a.director.reserved_slot_total() > 0 or a.director.is_arrival_held():
				return Options.text("debug.reply.clear_scripted_wave")
			for encounter in a.encounters:
				if not encounter.activity_block_reason().is_empty():
					return Options.text("debug.reply.encounter_running", [String(encounter.name)])
			var removed: Vector2i = a.combat.clear_transient_actors(a.director.get_marked_carrier())
			return _ok("debug.reply.cleared", [removed.x, removed.y])
		&"spawn_rate":
			a.director.debug_rate_scale = float(value)
			return _ok("debug.reply.spawn_rate", [a.director.debug_rate_scale,
				SpawnDirector.DEBUG_RATE_MIN, SpawnDirector.DEBUG_RATE_MAX])
		&"enemy_cap":
			a.director.max_enemies = clampi(int(value), 1, DirectorRules.SHIPPED_MAX_LIVE_ENEMIES)
			return _ok("debug.reply.enemy_cap",
				[a.director.max_enemies, DirectorRules.SHIPPED_MAX_LIVE_ENEMIES])
		&"level_to":
			var target_level := clampi(int(value), 1, Options.MAX_START_LEVEL)
			var granted := 0
			while state.level < target_level and granted < Options.MAX_START_LEVEL:
				if state.grant_bonus_level() <= 0:
					break
				granted += 1
			if granted == 0:
				return Options.text("debug.reply.level_already", [target_level])
			a.check_level_up()
			return _ok("debug.reply.levels_queued", [granted])
		&"horde":
			var horde: Node = a.horde
			if horde == null:
				return _where(a, "debug.what.procession_horde", Options.NECROPOLIS, true)
			horde.set("debug_enabled", true)
			var horde_refusal := _reason(horde.call("debug_summon", -1 if int(value) < 0 else 1))
			if not horde_refusal.is_empty():
				return horde_refusal
			return _ok("debug.reply.horde_from_above" if int(value) < 0 else "debug.reply.horde_from_below")
		&"site_reveal", &"site_use", &"catacombs_finish":
			var options: Dictionary = value if value is Dictionary else {"site": value if value != null else &"catacombs"}
			var site_id := StringName(options.get("site", &""))
			if Options.site_label(site_id).is_empty():
				return Options.text("debug.reply.unknown_site")
			var site := _site(a, site_id)
			if site == null:
				return _where(a, Options.site_label(site_id), Options.NECROPOLIS, true)
			if command == &"catacombs_finish":
				if bool(site.call("debug_finish_trial")):
					return _ok("debug.reply.trial_skipped")
				return Options.text("debug.reply.trial_not_active")
			var site_refusal := _reason(site.call("debug_reveal", int(options.get("side", 0)))) \
				if command == &"site_reveal" else _reason(site.call("debug_use"))
			if not site_refusal.is_empty():
				return site_refusal
			return _ok("debug.reply.site_revealed" if command == &"site_reveal" else "debug.reply.site_used",
				[Options.site_label(site_id)])
		&"king_reveal", &"king_use", &"king_fight":
			var king := _with_method(a, &"debug_quick_fight")
			if king == null:
				return _where(a, "debug.what.king_quest", Options.NECROPOLIS, true)
			if state.insight.get_rank() < 1:
				state.insight.set_rank(1)
			var king_refusal := ""
			if command == &"king_reveal":
				king_refusal = _reason(king.call("debug_reveal", clampi(int(value), -1, 2)))
			elif command == &"king_use":
				king_refusal = _reason(king.call("debug_use"))
			else:
				king_refusal = _reason(king.call("debug_quick_fight"))
			if not king_refusal.is_empty():
				return king_refusal
			return _ok("debug.reply.ok_command", [String(command)])
		&"ring_start":
			# The Desert's authored encounter nodes stay in a.encounters on other
			# worlds and modes, so the world/mode is checked BEFORE the lookup.
			# Area permission (e.g. the Cistern) stays the ring's own refusal.
			if map_id != Options.DESERT or mode != Options.ENDLESS:
				return _where(a, "debug.what.runner_ring", Options.DESERT, true)
			var ring := _with_method(a, &"debug_start_now")
			if ring == null:
				return _where(a, "debug.what.runner_ring", Options.DESERT, true)
			var ring_refusal := _reason(ring.call("debug_start_now"))
			if not ring_refusal.is_empty():
				return ring_refusal
			return _ok("debug.reply.ring_planning")
		&"ultimate_charge", &"ultimate_trigger", &"ultimate_reset":
			return _ultimate_command(a.ultimates, command)
		&"skills_refresh":
			# Cooldowns of the regular abilities (dash, attack) end now.
			var player: Node3D = a.player
			player.set("dash_cooldown_remaining", 0.0)
			player.set("shot_cooldown", 0.0)
			return _ok("debug.reply.skills_refreshed")
	return Options.text("debug.reply.unknown_command")


func _ultimate_command(ultimate: UltimateController, command: StringName) -> String:
	if not ultimate.is_equipped():
		return Options.text("debug.reply.no_ultimate")
	if command == &"ultimate_reset":
		# Ends a running effect (no hits, nothing granted) and empties the charge.
		if ultimate.is_busy():
			ultimate.effect.cancel(ultimate.context)
		ultimate.charge.ready = false
		ultimate.charge.time_progress = 0.0
		ultimate.charge.kill_progress = 0.0
		ultimate.changed.emit()
		return _ok("debug.reply.ultimate_reset")
	if ultimate.closed:
		return Options.text("debug.reply.ultimate_closed")
	if command == &"ultimate_charge":
		if ultimate.is_busy():
			return Options.text("debug.reply.ultimate_effect_running")
		if ultimate.charge.is_ready():
			return Options.text("debug.reply.ultimate_already_charged")
		ultimate.charge.add_active_time(UltimateCatalog.CHARGE_SECONDS)
		ultimate.changed.emit()
		return _ok("debug.reply.ultimate_charged", [UltimateCatalog.display_name(ultimate.loadout)])
	var block := _reason(ultimate.activation_block_reason())
	if not ultimate.request_activation():
		return Options.text("debug.reply.activation_refused",
			[block if not block.is_empty() else Options.text("debug.reply.effect_refused_now")])
	return _ok("debug.reply.ultimate_activated", [UltimateCatalog.display_name(ultimate.loadout)])


func _where(a: Node3D, what: String, map_id: StringName, endless_only: bool) -> String:
	# The actionable refusal for content this map/mode does not host. `what`
	# is a debug.what.* key or an already shown name.
	var here: StringName = a.map.id if a.map != null else &""
	if here != map_id:
		return Options.text("debug.reply.where_other_map", [what, Options.map_label_id(map_id)])
	if endless_only and bool(a.is_survival):
		var endless: Variant = Options.mode_label_id(Options.ENDLESS)
		return Options.text("debug.reply.where_endless_only", [what, endless, endless])
	return Options.text("debug.reply.where_unavailable", [what])


func _site(a: Node3D, site_id: StringName) -> Node:
	for encounter in a.encounters:
		if encounter.get("site_id") == site_id and encounter.has_method(&"debug_reveal"):
			return encounter
	return null


func _with_method(a: Node3D, method: StringName) -> Node:
	for encounter in a.encounters:
		if encounter.has_method(method):
			return encounter
	return null


func next_timed_event(death_march_only: bool = false) -> Dictionary:
	# The next PENDING timeline entry ahead of the clock: {"id", "time"} or
	# {"error"}. The Debug Arena steps the real clock to it.
	var a := arena()
	if a == null:
		return {"error": Options.text("debug.reply.fixture_gone")}
	if a.timed_events == null:
		return {"error": Options.text("debug.reply.timed_only_survive", [Options.mode_label_id(1), Options.mode_label_id(2)])}
	var model: TimedEventModel = a.timed_events.model
	for event: Dictionary in model.events:
		if int(event.phase) != TimedEventModel.Phase.PENDING or float(event.time) < a.elapsed_time:
			continue
		if death_march_only and int(event.kind) != TimedEventEntry.Kind.DEATH_MARCH:
			continue
		return {"id": event.id, "time": float(event.time)}
	if death_march_only:
		return {"error": Options.text("debug.reply.no_death_march")}
	return {"error": Options.text("debug.reply.no_timed_event")}


func live_line() -> String:
	# One compact diagnostics line for the panel (5 Hz).
	var a := arena()
	if a == null:
		return ""
	var director: SpawnDirector = a.director
	var bosses: Node = a.bosses
	var next_boss := float(bosses.next_boss_time(a.elapsed_time))
	var spacing: EncounterSpacing = a.encounter_context.spacing if a.encounter_context != null else null
	# Rendered in the current language on every refresh (live switches apply).
	var phase_keys := ["debug.live.phase_idle", "debug.live.phase_warning", "debug.live.phase_active"]
	return Options.text("debug.live.line", [
		RunSession.format_time(int(a.elapsed_time)), director.live_enemy_count(), director.get_ordinary_cap(),
		director.reserved_slot_total(), director.debug_rate_scale,
		phase_keys[clampi(int(bosses.phase), 0, 2)], int(bosses.current_stage),
		RunSession.format_time(int(next_boss)) if is_finite(next_boss) else "-",
		String(spacing.holder()) if spacing != null and spacing.holder() != &"" else "debug.live.spacing_free",
		_ultimate_line(a.ultimates)])


func _ultimate_line(ultimate: UltimateController) -> String:
	if ultimate == null or not ultimate.is_equipped():
		return Options.text("debug.live.ultimate_none")
	if ultimate.is_busy():
		return Options.text("debug.live.ultimate_active", [UltimateCatalog.display_name(ultimate.loadout)])
	return Options.text("debug.live.ultimate_ready" if ultimate.charge.is_ready() else "debug.live.ultimate_charge",
		[UltimateCatalog.display_name(ultimate.loadout), roundi(100.0 * ultimate.charge.ratio())])


func _live_snapshot(a: Node3D) -> Dictionary:
	# Current enemies/cap, reservations, world summons, spacing and timers.
	var director: SpawnDirector = a.director
	var player: Node3D = a.player
	return {
		"map": a.map.id if a.map != null else &"", "survival": a.is_survival,
		"enemies": director.live_enemy_count(), "ordinary_cap": director.get_ordinary_cap(),
		"max_enemies": director.max_enemies, "reserved": director.reserved_slot_total(),
		"arrival_held": director.is_arrival_held(), "rate_scale": director.debug_rate_scale,
		"spawning": director.spawning_enabled,
		"next_boss": bosses_next(a), "boss_stage": a.bosses.current_stage,
		"hunter": a.bosses.get_hunter_snapshot(),
		"spacing": a.encounter_context.spacing.snapshot() if a.encounter_context != null else {},
		"necromancers": a.necromancers.snapshot() if a.necromancers != null else {},
		"demi_reapers": a.demi_reapers.snapshot() if a.demi_reapers != null else {},
		"horde": a.horde.snapshot() if a.horde != null else {},
		"timed": a.timed_events.snapshot() if a.timed_events != null else {},
		"ultimate": a.ultimates.snapshot(), "ultimate_hud": a.ultimates.hud_state(),
		"skills": {"dash_cooldown": player.get("dash_cooldown_remaining"), "attack_cooldown": player.get("shot_cooldown"),
			"steady_ready": player.get("steady_ready"), "harvest_ready": player.get("harvest_ready"),
			"soul_buff": player.get("soul_buff_remaining"), "backpedal": player.get("backpedal_remaining"),
			"passives": a.passives.snapshot() if a.passives != null else {}},
		# Cardless traits (read-only): the equipped ids, live factors and Lone
		# Survivor's current isolation ({} without a build).
		"traits": player.call("trait_debug_snapshot") if player.has_method("trait_debug_snapshot") else {},
	}


func bosses_next(a: Node3D) -> float:
	var next_at := float(a.bosses.next_boss_time(a.elapsed_time))
	return next_at if is_finite(next_at) else -1.0


func _spawn(a: Node3D, options: Dictionary) -> String:
	# Only catalog filenames are accepted; arbitrary paths cannot be loaded.
	var file := String(options.get("file", ""))
	if not file.ends_with(".tres") or file.contains("/") or file.contains("\\"):
		return refuse("debug.reply.choose_enemy_resource")
	if not ResourceLoader.exists(ENEMY_PATH + file):
		return refuse("debug.reply.enemy_missing")
	var definition: Resource = load(ENEMY_PATH + file)
	if not definition is EnemyDefinition:
		return refuse("debug.reply.not_an_enemy")
	# Recheck at the command boundary: hiding a menu item is not validation.
	# Renamed/new bosses and the active legacy boss all require BossDirector.
	var boss: BossDefinition = a.bosses.boss_definition
	if (definition as EnemyDefinition).is_boss_definition(boss.enemy if boss != null else null):
		return refuse("debug.reply.boss_enemy_refused")
	var count := clampi(int(options.get("count", 1)), 1, 12)
	var made := 0
	var point: Variant = options.get("point", null)
	if point is Vector3:
		if not point.is_finite() or not AreaBounds.contains(a.areas.get_bounds(), point, 1.5):
			return refuse("debug.reply.cursor_outside")
	# A Necromancer / Demi-mutated Reaper of a world that runs its controller
	# arrives through that controller (raises, room binding, its own caps);
	# elsewhere only the body exists, which the reply says.
	var owner := _controller_for(a, definition as EnemyDefinition)
	for index in range(count):
		var spawned: Node3D = null
		if owner.is_empty():
			# Debug spawns carry the DEBUG reward provenance from spawn on.
			spawned = a.director.spawn_definition(definition, {"provenance": &"debug"}, point)
		else:
			spawned = (owner[0] as Node).call(owner[1], a.elapsed_time, point)
		if spawned != null:
			made += 1
	# One whole sentence per case (no glued fragments).
	var key := "debug.reply.spawned"
	if not owner.is_empty():
		key = "debug.reply.spawned_controller"
	elif Options.CONTROLLED_ENEMIES.has((definition as EnemyDefinition).id):
		key = "debug.reply.spawned_body_only"
	return Options.text(key, [made, count])


func _controller_for(a: Node3D, definition: EnemyDefinition) -> Array:
	# [controller, spawn method] of the run controller that owns `definition`.
	for entry: Array in [[a.necromancers, &"caster", &"spawn_caster"], [a.demi_reapers, &"reaper", &"spawn_reaper"]]:
		var controller: Node = entry[0]
		if controller != null and bool(controller.call(&"is_configured")) and controller.get("plan") != null \
				and (controller.get("plan") as Resource).get(entry[1]) == definition:
			return [controller, entry[2]]
	return []


func _advance_quest(a: Node3D, target: StringName) -> String:
	# See the &"insight_quest" command. Bounded; returns "" on success or the
	# refusal reason. Every station is claimed through the real modal path.
	var state: RunState = a.run_state
	var quest: InsightQuestState = state.insight.quest
	var discovery: DiscoveryController = a.discovery
	discovery.debug_enabled = true
	for _step in range(96):
		if a.flow_state != FLOW_PLAYING:
			return Options.text("debug.reply.quest_modal_opened")
		var next := quest.next_station()
		if target == InsightQuestState.STATION_MIRROR and next == &"" \
				and quest.has_placement(InsightQuestState.STATION_MIRROR):
			return ""
		if target != InsightQuestState.STATION_MIRROR and (quest.is_completed(target) \
				or (next == target and quest.has_placement(target))):
			return ""
		var needed := InsightQuestState.required_rank(next if next != &"" else InsightQuestState.STATION_MIRROR)
		if state.insight.get_rank() < needed:
			return Options.text("debug.reply.quest_insight_needed", [needed])
		if quest.segment_state() == InsightQuestState.Segment.WALKING:
			quest.debug_arrive()
		var station := next if next != &"" else InsightQuestState.STATION_MIRROR
		if station != InsightQuestState.STATION_MIRROR and quest.is_available(station, state.insight.get_rank()):
			if not discovery.debug_visit(station):
				return Options.text("debug.reply.quest_station_blocked")
			discovery.choose(discovery.model.token, InsightDiscoveryModel.ACCEPT)
			continue
		# Heading search / placement need a few bounded field frames. A timed
		# station still waiting jumps its remaining certain wait in ONE real
		# Insight tick (one roll at most, no burst; a blocker still holds it).
		var wait := quest.timing_wait(station)
		discovery.advance(maxf(0.25, wait))
		if quest.is_timing_held():
			return Options.text("debug.reply.quest_held", [_reason(discovery.field.block_hint)])
	return Options.text("debug.reply.quest_unfinished")


func _identity_encounter(a: Node3D) -> IdentityEncounter:
	for encounter in a.encounters:
		if encounter is IdentityEncounter:
			return encounter
	return null


func specialist_probes(a: Node3D) -> Array:
	# Live specialist state probes (bounded; read-only).
	var probes: Array = []
	for enemy in a.enemies.get_children():
		if enemy.has_method("specialist_snapshot") and probes.size() < 12:
			probes.append(enemy.call("specialist_snapshot"))
	return probes


func snapshot() -> Dictionary:
	var a := arena()
	if a == null:
		return {}
	var state: RunState = a.run_state
	var encounters: Dictionary = a.get_encounter_snapshots()
	return {
		# Map/mode, live counts, reservations, summons, spacing, timeline,
		# Ultimate and ability state first (see _live_snapshot).
		"live": _live_snapshot(a),
		"area": a.get_area_id(), "flow": a.flow_state,
		"time": a.elapsed_time, "scale": Engine.time_scale,
		"level": state.level, "xp": state.xp,
		"infection": state.infection_remaining,
		"episode": state.infection_episode,
		"immunity": state.immunity_remaining,
		"cures": state.cures,
		"mutation": state.mutations.to_snapshot(),
		"insight": state.insight.to_snapshot(),
		"discoveries": a.discovery.field.snapshot(),
		"discovery_offer": a.discovery.model.pending.duplicate(),
		"ranks": a.player.upgrades.ranks.duplicate(),
		"level_ups": a.level_ups.snapshot(),
		"spawn": a.director.to_snapshot(),
		"boss": a.bosses.schedule.to_snapshot(),
		"boss_phase": a.bosses.phase,
		# The optional event's source (ledger id) and status.
		"optional_boss": a.bosses.get_optional_snapshot(),
		"optional_rewards": a.optional_boss.snapshot(),
		"reward_chests": a.reward_chests.snapshot(),
		# Mutation Shards ledger (read-only plain data).
		"shards": a.shards.snapshot(),
		# Resonance Gland ledger and buff (read-only plain data).
		"resonance": a.resonance.snapshot(),
		"economy": a.get_economy_telemetry(), "travel": a.get_travel_snapshot(),
		"combat": a.combat.snapshot(), "cures_detail": a.cures.snapshot(),
		"hazards": a.hazards.get_child_count(),
		"oasis": a.oases.model.state,
		"blessing": a.oasis.blessings.to_snapshot(),
		"oasis_rewards": a.oasis.rewards.snapshot(),
		"suppressed_contacts": suppressed_contacts, "guarded_expiries": guarded_expiries,
		"commands": commands, "rejections": rejections,
		# The first encounter keeps the historical "challenge" key.
		"challenge": encounters.values()[0] if not encounters.is_empty() else {},
		"encounters": encounters,
		"specialists": specialist_probes(a),
		"specialist_budget": a.director.attack_budget.snapshot(),
		# Run-wide terrain-steering probe budget and detour counters.
		"terrain_steering": a.director.terrain_budget.snapshot(),
		# Input device state and language (read-only).
		"input": GameInput.snapshot(), "locale": GameLocale.current_locale,
		"controller_pauses": a.controller_pauses,
	}
