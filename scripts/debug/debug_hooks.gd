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
	rejections += 1
	return "Refused: " + reason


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
		return reject("fixture no longer exists")
	commands += 1
	var flow: int = a.flow_state
	if command == &"no_damage" or command == &"no_expiry":
		if flow in [FLOW_RESULT, FLOW_TRANSITION, FLOW_AREA_TRAVEL]:
			return reject("reset the finished/travelling fixture first")
		if command == &"no_damage":
			no_new_damage = bool(value)
		else:
			no_fatal_expiry = bool(value)
		return "Godmode updated (debug fixture only)"
	if command == &"pause":
		if flow not in [FLOW_PLAYING, FLOW_PAUSED]:
			return reject("close the current modal first")
		a.toggle_pause()
		return "Pause toggled"
	if flow != FLOW_PLAYING:
		return reject("requires active play; close the modal or Reset")
	var state: RunState = a.run_state
	var player: Node3D = a.player
	if command in [&"xp", &"boss", &"cures", &"episode", &"remaining", &"blessing", &"insight", &"boss_health",
			&"spawn_rate", &"enemy_cap", &"level_to", &"horde", &"king_reveal"]:
		if not (value is int or value is float) or not is_finite(float(value)):
			return reject("finite numeric value required")
	match command:
		&"spawn":
			if not value is Dictionary:
				return reject("spawn options required")
			return _spawn(a, value)
		&"boss":
			var bosses: Node = a.bosses
			var schedule: BossSchedule = bosses.schedule
			# Optional events deliberately leave BossSchedule untouched. Consult
			# the shared event owner BEFORE changing the requested regular stage.
			if bool(bosses.is_event_active()) or schedule.event_active or schedule.finished:
				return reject("boss event active or Survival finale already completed")
			var stage := clampi(int(value), 1, 100)
			if stage <= schedule.stage:
				return reject("choose a stage above the last started stage")
			schedule.stage = stage - 1
			bosses.debug_force_event(a.elapsed_time)
			bosses.advance(0.0, a.elapsed_time)
		&"defeat_boss":
			var boss: Node3D = a.bosses.current_boss
			if not is_instance_valid(boss) or not boss.can_take_damage():
				return reject("no vulnerable boss; wait for emergence")
			boss.take_hit(float(boss.health) + 1.0)
		&"relocate_boss":
			var boss: Node3D = a.bosses.current_boss
			if not is_instance_valid(boss) or not boss.can_take_damage():
				return reject("no active vulnerable boss")
			boss.call("_set_state", 5) # Real BURROW -> HIDDEN -> relocation warning.
		&"xp", &"level":
			if command == &"level":
				state.grant_bonus_level()
			else:
				state.add_xp(clampi(int(value), 1, 100000))
			a.check_level_up()
		&"upgrade":
			if not player.apply_upgrade(StringName(value)):
				return reject("upgrade capped, prerequisite missing, or wrong character")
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
				return reject("unknown Insight quest station")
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
				return reject("unlock its Insight stage and finish the active boss/trial first")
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
				return reject("needs Insight 3 on the surface, an unclaimed mirror, and no boss/trial")
			var model: InsightDiscoveryModel = a.discovery.model
			a.discovery.choose(model.token, InsightDiscoveryModel.ACCEPT)
			if not bool(a.bosses.is_optional_event_active()):
				# The real modal stays open (Leave works) and shows the reason.
				return reject("summon refused: " + String(a.optional_boss.summon_block_reason()))
		&"saint_attack":
			# Prefer one pattern at the NEXT legal attack (all gates still apply).
			var saint: Node3D = a.bosses.get_boss()
			if not bool(a.bosses.is_optional_event_active()) or not is_instance_valid(saint) \
					or not ("debug_next_pattern" in saint):
				return reject("no active Thirsting Saint")
			var pattern_id := StringName(value)
			if pattern_id not in [&"saint_lunge", &"saint_pools"]:
				return reject("unknown Saint pattern")
			saint.set("debug_next_pattern", pattern_id)
		&"saint_despawn":
			# Lost-actor test: remove the live Saint WITHOUT a death. The
			# director notices on the next PLAYING frame (LOST, no reward).
			var lost: Node3D = a.bosses.get_boss()
			if not bool(a.bosses.is_optional_event_active()) or not is_instance_valid(lost):
				return reject("no live Thirsting Saint")
			lost.get_parent().remove_child(lost)
			lost.queue_free()
		&"cures":
			state.cures = clampi(int(value), 0, state.get_capacity())
		&"drop":
			var source := StringName(value)
			if source not in [&"normal", &"boss", &"rescue"]:
				return reject("unknown cure source")
			var cures: CureController = a.cures
			if source == &"rescue" and (not state.is_infected() or cures.has_rescue_pickup() or cures.has_marked_carrier()):
				return reject("rescue requires infection and no existing rescue assignment")
			# A rescue pickup created here becomes the run's rescue pickup.
			var pickup := cures.spawn_cure(player.global_position + Vector3(3, 0, 0), source == &"rescue", source == &"boss", source)
			if pickup == null:
				return reject("global pickup cap reached")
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
				return reject("player is healthy")
			state.collect_cure()
			a.notify_infection_cleared()
		&"episode":
			if state.is_infected():
				return reject("clear infection before changing its episode counter")
			state.infection_episode = clampi(int(value), 0, 10000)
			# Lowering the fixture counter must not make the next real episode
			# look already rescued. Existing ground rescue pickups still count
			# through the production update_rescue() reuse check.
			state.rescue_episode = mini(state.rescue_episode, state.infection_episode)
		&"remaining":
			if not state.is_infected() or not is_finite(float(value)):
				return reject("finite time and active infection required")
			state.infection_remaining = clampf(float(value), EXPIRY_FLOOR, state.infection_duration)
		&"immunity":
			state.immunity_remaining = 0.0
		&"oasis":
			if not a.oases.debug_spawn_now():
				return reject("oasis already present or unavailable in this area")
		&"oasis_reward":
			var site: Node3D = a.oases.site
			if not is_instance_valid(site):
				return reject("spawn an oasis first")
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
				return reject("portal blocked (boss, victory or unavailable destination)")
		&"fail_load":
			a.areas.debug_fail_next_load = true
		&"spawns":
			for encounter in a.encounters:
				if encounter.owns_spawning():
					return reject("ordinary spawning is owned by an active encounter (%s)" % encounter.name)
			a.director.spawning_enabled = bool(value)
		&"challenge_wave":
			var defeated_wave := false
			for encounter in a.encounters:
				if encounter.debug_defeat_wave():
					defeated_wave = true
					break
			if not defeated_wave:
				return reject("wait for an active challenge wave")
		# Combat and Identity specialists: skip only cooldowns/circling. The
		# on-screen, range and attack-budget gates of every enemy still apply.
		&"specialist_attack":
			var readied := 0
			for enemy in a.enemies.get_children():
				if enemy.has_method("debug_ready_attack") and not bool(enemy.get("is_dead")):
					enemy.call("debug_ready_attack")
					readied += 1
			if readied == 0:
				return reject("spawn a Carrion Vulture or Burrowing Scorpion first")
		# The Forgotten Shelter: real placement, blockers, card and claim.
		&"shelter_reveal":
			var shelter := _identity_encounter(a)
			if shelter == null or not shelter.debug_reveal():
				return reject("needs the surface, no boss event and an unclaimed shelter")
		&"shelter_visit":
			var visited := _identity_encounter(a)
			if visited == null or not visited.debug_visit():
				return reject("reveal the shelter first; it must be unclaimed and unblocked")
		_:
			# Newer commands answer "OK: ..." or the refusal reason.
			var result := _world_command(a, command, value)
			if not result.begins_with("OK"):
				return reject(result)
			if int(a.flow_state) == FLOW_PLAYING:
				a.refresh_hud()
			return result
	if int(a.flow_state) == FLOW_PLAYING:
		a.refresh_hud()
	return "OK: " + String(command)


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
				return "a boss fight is already running: defeat or remove it first"
			var role: StringName = Options.boss_entry(boss_id).role
			if role == &"hunter":
				var schedule: BossSchedule = bosses.schedule
				if not schedule.is_hunter_waiting():
					return "the Pursuer is not owed any more in this run; Reset to retest"
				schedule.hunter_due_time = minf(schedule.hunter_due_time, a.elapsed_time)
				schedule.hunter_retry_at = minf(schedule.hunter_retry_at, a.elapsed_time)
				schedule.finale_relief_until = minf(schedule.finale_relief_until, a.elapsed_time)
				bosses.advance(0.0, a.elapsed_time)
				return "OK: the Pursuer's warning began" if bool(bosses.is_hunter_event_active()) \
					else "the Pursuer waits for the surface and a free arena"
			var nested := ""
			if role == &"regular":
				nested = execute(&"boss", int((bosses.schedule as BossSchedule).stage) + 1)
			elif boss_id == &"thirsting_saint":
				if state.insight.get_rank() < InsightState.MAX_RANK:
					execute(&"insight", InsightState.MAX_RANK)
				nested = execute(&"saint_summon")
			else:
				nested = execute(&"king_fight")
			return nested.replace("Refused: ", "") if nested.begins_with("Refused") else "OK: %s started" % boss_id
		&"boss_health":
			# A real hit down to the fraction; phase 2 / enrage follow on the
			# boss's own next step (their thresholds are about one half).
			var boss: Node3D = bosses.get_boss()
			if not is_instance_valid(boss) or not boss.can_take_damage():
				return "no vulnerable boss; wait for it to emerge"
			var target := float(boss.get("max_health")) * clampf(float(value), 0.05, 0.95)
			var health := float(boss.get("health"))
			if health <= target:
				return "the boss is already at or below that health"
			boss.take_hit(health - target)
			return "OK: boss health now %d%% (real hit)" % roundi(100.0 * float(boss.call("get_health_fraction")))
		&"boss_remove":
			# Lost-actor path for any boss: removed WITHOUT a kill or reward.
			var lost: Node3D = bosses.get_boss()
			if not is_instance_valid(lost):
				return "no live boss"
			lost.get_parent().remove_child(lost)
			lost.queue_free()
			return "OK: boss removed without a kill (the director records it as lost)"
		&"clear_enemies":
			if bool(bosses.is_event_active()) or bool(bosses.is_boss_alive()):
				return "a boss fight runs: Defeat or Remove the boss first (a clear would orphan it)"
			if a.ultimates.is_busy():
				return "an Ultimate effect is running; wait or Reset Ultimate"
			if a.director.reserved_slot_total() > 0 or a.director.is_arrival_held():
				return "a scripted wave holds reservations (horde, march, ring, trial); let it finish"
			for encounter in a.encounters:
				if not encounter.activity_block_reason().is_empty():
					return "%s is running; finish it first" % encounter.name
			var removed: Vector2i = a.combat.clear_transient_actors(a.director.get_marked_carrier())
			return "OK: removed %d enemies and %d bullets without kills" % [removed.x, removed.y]
		&"spawn_rate":
			a.director.debug_rate_scale = float(value)
			return "OK: spawn rate x%.2f (bounds %.2f..%.2f)" % [a.director.debug_rate_scale,
				SpawnDirector.DEBUG_RATE_MIN, SpawnDirector.DEBUG_RATE_MAX]
		&"enemy_cap":
			a.director.max_enemies = clampi(int(value), 1, DirectorRules.SHIPPED_MAX_LIVE_ENEMIES)
			return "OK: live enemy limit %d (1..%d; an area change restores its own cap)" \
				% [a.director.max_enemies, DirectorRules.SHIPPED_MAX_LIVE_ENEMIES]
		&"level_to":
			var target_level := clampi(int(value), 1, Options.MAX_START_LEVEL)
			var granted := 0
			while state.level < target_level and granted < Options.MAX_START_LEVEL:
				if state.grant_bonus_level() <= 0:
					break
				granted += 1
			if granted == 0:
				return "already at level %d or above" % target_level
			a.check_level_up()
			return "OK: %d real level-up choices queued (pick them in the open menu)" % granted
		&"horde":
			var horde: Node = a.horde
			if horde == null:
				return _where(a, "The procession horde", Options.NECROPOLIS, true)
			horde.set("debug_enabled", true)
			var horde_refusal := String(horde.call("debug_summon", -1 if int(value) < 0 else 1))
			return horde_refusal if not horde_refusal.is_empty() else "OK: horde warning from %s" \
				% ("above" if int(value) < 0 else "below")
		&"site_reveal", &"site_use", &"catacombs_finish":
			var options: Dictionary = value if value is Dictionary else {"site": value if value != null else &"catacombs"}
			var site_id := StringName(options.get("site", &""))
			if Options.site_label(site_id).is_empty():
				return "unknown Necropolis site"
			var site := _site(a, site_id)
			if site == null:
				return _where(a, Options.site_label(site_id), Options.NECROPOLIS, true)
			if command == &"catacombs_finish":
				return "OK: trial clock skipped; the real clear and return follow" if bool(site.call("debug_finish_trial")) \
					else "only during the ACTIVE trial below (reveal and enter the stairs, wait for the intro)"
			var site_refusal := String(site.call("debug_reveal", int(options.get("side", 0)))) \
				if command == &"site_reveal" else String(site.call("debug_use"))
			return site_refusal if not site_refusal.is_empty() else "OK: %s %s" \
				% [Options.site_label(site_id), "revealed" if command == &"site_reveal" else "used"]
		&"king_reveal", &"king_use", &"king_fight":
			var king := _with_method(a, &"debug_quick_fight")
			if king == null:
				return _where(a, "The Forgotten King quest", Options.NECROPOLIS, true)
			if state.insight.get_rank() < 1:
				state.insight.set_rank(1)
			var king_refusal := ""
			if command == &"king_reveal":
				king_refusal = String(king.call("debug_reveal", clampi(int(value), -1, 2)))
			elif command == &"king_use":
				king_refusal = String(king.call("debug_use"))
			else:
				king_refusal = String(king.call("debug_quick_fight"))
			return king_refusal if not king_refusal.is_empty() else "OK: " + String(command)
		&"ring_start":
			# The Desert's authored encounter nodes stay in a.encounters on other
			# worlds and modes, so the world/mode is checked BEFORE the lookup.
			# Area permission (e.g. the Cistern) stays the ring's own refusal.
			if map_id != Options.DESERT or mode != Options.ENDLESS:
				return _where(a, "The Runner ring", Options.DESERT, true)
			var ring := _with_method(a, &"debug_start_now")
			if ring == null:
				return _where(a, "The Runner ring", Options.DESERT, true)
			var ring_refusal := String(ring.call("debug_start_now"))
			return ring_refusal if not ring_refusal.is_empty() else "OK: Runner ring planning"
		&"ultimate_charge", &"ultimate_trigger", &"ultimate_reset":
			return _ultimate_command(a.ultimates, command)
		&"skills_refresh":
			# Cooldowns of the regular abilities (dash, attack) end now.
			var player: Node3D = a.player
			player.set("dash_cooldown_remaining", 0.0)
			player.set("shot_cooldown", 0.0)
			return "OK: dash and attack cooldowns reset"
	return "unknown command"


func _ultimate_command(ultimate: UltimateController, command: StringName) -> String:
	if not ultimate.is_equipped():
		return "no Ultimate equipped: pick one for this character in Fixture and Reset"
	if command == &"ultimate_reset":
		# Ends a running effect (no hits, nothing granted) and empties the charge.
		if ultimate.is_busy():
			ultimate.effect.cancel(ultimate.context)
		ultimate.charge.ready = false
		ultimate.charge.time_progress = 0.0
		ultimate.charge.kill_progress = 0.0
		ultimate.changed.emit()
		return "OK: Ultimate reset (effect ended, charge empty)"
	if ultimate.closed:
		return "the run's Ultimate is closed (secured finale or result)"
	if command == &"ultimate_charge":
		if ultimate.is_busy():
			return "the effect is running; wait or Reset Ultimate"
		if ultimate.charge.is_ready():
			return "already charged"
		ultimate.charge.add_active_time(UltimateCatalog.CHARGE_SECONDS)
		ultimate.changed.emit()
		return "OK: %s charged" % UltimateCatalog.display_name(ultimate.loadout)
	var block := String(ultimate.activation_block_reason())
	if not ultimate.request_activation():
		return "activation refused (%s)" % (block if not block.is_empty() else "the effect refused it now")
	return "OK: %s activated" % UltimateCatalog.display_name(ultimate.loadout)


func _where(a: Node3D, what: String, map_id: StringName, endless_only: bool) -> String:
	# The actionable refusal for content this map/mode does not host.
	var here: StringName = a.map.id if a.map != null else &""
	if here != map_id:
		return "%s exists only on %s: choose that map and Reset" % [what, Options.map_label(map_id)]
	if endless_only and bool(a.is_survival):
		return "%s is bound in Endless only: choose Endless and Reset" % what
	return "%s is not available in this run" % what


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
		return {"error": "fixture no longer exists"}
	if a.timed_events == null:
		return {"error": "timed events exist only in Survive 5 Min / Survive 15 Min: choose that mode and Reset"}
	var model: TimedEventModel = a.timed_events.model
	for event: Dictionary in model.events:
		if int(event.phase) != TimedEventModel.Phase.PENDING or float(event.time) < a.elapsed_time:
			continue
		if death_march_only and int(event.kind) != TimedEventEntry.Kind.DEATH_MARCH:
			continue
		return {"id": event.id, "time": float(event.time)}
	if death_march_only:
		return {"error": "no Death March ahead: it exists in the Necropolis Survive timelines only"}
	return {"error": "no timed event left ahead of the clock"}


func live_line() -> String:
	# One compact diagnostics line for the panel (5 Hz).
	var a := arena()
	if a == null:
		return ""
	var director: SpawnDirector = a.director
	var bosses: Node = a.bosses
	var next_boss := float(bosses.next_boss_time(a.elapsed_time))
	var spacing: EncounterSpacing = a.encounter_context.spacing if a.encounter_context != null else null
	return "t %s | enemies %d/%d | reserved %d | rate x%.2f\nboss %s stage %d next %s | spacing %s | Ult %s" % [
		RunSession.format_time(int(a.elapsed_time)), director.live_enemy_count(), director.get_ordinary_cap(),
		director.reserved_slot_total(), director.debug_rate_scale,
		["idle", "warning", "active"][clampi(int(bosses.phase), 0, 2)], int(bosses.current_stage),
		RunSession.format_time(int(next_boss)) if is_finite(next_boss) else "-",
		String(spacing.holder()) if spacing != null and spacing.holder() != &"" else "free",
		_ultimate_line(a.ultimates)]


func _ultimate_line(ultimate: UltimateController) -> String:
	if ultimate == null or not ultimate.is_equipped():
		return "none"
	if ultimate.is_busy():
		return "%s ACTIVE" % UltimateCatalog.display_name(ultimate.loadout)
	return "%s %d%%%s" % [UltimateCatalog.display_name(ultimate.loadout), roundi(100.0 * ultimate.charge.ratio()),
		" READY" if ultimate.charge.is_ready() else ""]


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
		return reject("choose an ordinary enemy resource")
	if not ResourceLoader.exists(ENEMY_PATH + file):
		return reject("enemy resource does not exist")
	var definition: Resource = load(ENEMY_PATH + file)
	if not definition is EnemyDefinition:
		return reject("resource is not an enemy")
	# Recheck at the command boundary: hiding a menu item is not validation.
	# Renamed/new bosses and the active legacy boss all require BossDirector.
	var boss: BossDefinition = a.bosses.boss_definition
	if (definition as EnemyDefinition).is_boss_definition(boss.enemy if boss != null else null):
		return reject("boss enemies must use the boss-event controls")
	var count := clampi(int(options.get("count", 1)), 1, 12)
	var made := 0
	var point: Variant = options.get("point", null)
	if point is Vector3:
		if not point.is_finite() or not AreaBounds.contains(a.areas.get_bounds(), point, 1.5):
			return reject("cursor outside the active area's floor")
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
	var note := ""
	if not owner.is_empty():
		note = "; through the world controller (its caps apply)"
	elif Options.CONTROLLED_ENEMIES.has((definition as EnemyDefinition).id):
		note = "; body only: this map has no controller for it (use the Necropolis)"
	return "Spawned %d / %d (live cap and placement rules apply%s)" % [made, count, note]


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
			return "a modal opened while advancing the quest; resolve it first"
		var next := quest.next_station()
		if target == InsightQuestState.STATION_MIRROR and next == &"" \
				and quest.has_placement(InsightQuestState.STATION_MIRROR):
			return ""
		if target != InsightQuestState.STATION_MIRROR and (quest.is_completed(target) \
				or (next == target and quest.has_placement(target))):
			return ""
		var needed := InsightQuestState.required_rank(next if next != &"" else InsightQuestState.STATION_MIRROR)
		if state.insight.get_rank() < needed:
			return "Insight %d needed for the next station" % needed
		if quest.segment_state() == InsightQuestState.Segment.WALKING:
			quest.debug_arrive()
		var station := next if next != &"" else InsightQuestState.STATION_MIRROR
		if station != InsightQuestState.STATION_MIRROR and quest.is_available(station, state.insight.get_rank()):
			if not discovery.debug_visit(station):
				return "the next station could not be visited (blocked by a boss/trial?)"
			discovery.choose(discovery.model.token, InsightDiscoveryModel.ACCEPT)
			continue
		# Heading search / placement need a few bounded field frames. A timed
		# station still waiting jumps its remaining certain wait in ONE real
		# Insight tick (one roll at most, no burst; a blocker still holds it).
		var wait := quest.timing_wait(station)
		discovery.advance(maxf(0.25, wait))
		if quest.is_timing_held():
			return "the Insight quest is held: " + String(discovery.field.block_hint)
	return "quest placement did not finish (bounded fixture loop)"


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
