extends RefCounted

# ---------------------------------------------------------------------------
# PassiveTraitRuntime: the RUN-SCOPED live state of the equipped cardless
# traits (docs/ARCHITECTURE.md "Passives", Traits). The Player creates ONE in
# apply_meta_build() from the run's frozen, immutable PassiveTraitSet
# (SkillTreeBuild.traits()); Restart / a new run builds a new Player and so a
# fresh runtime. Pure and preloaded (never a global class); names no
# autoload; reads no profile.
#
# WHAT IT ADDS TO THE SET: the momentum clock (the only mutable state) and
# the live factors the Player consumes:
#   walk_factor(hp, max)       walk_speed channel incl. momentum, applied ONCE
#                              in Player.walk_multiplier_for (every walking
#                              step and the walking previews)
#   weapon_damage_factor(...)  weapon_damage channel incl. low health, frozen
#                              into each DIRECT attack's payload at the
#                              trigger (AttackPayload.trait_damage_mult)
#   elite_weapon_damage_factor(...)  the same weapon_damage sum PLUS the
#                              elite_weapon_damage channel (Predator), clamped
#                              once; frozen at the trigger next to it
#                              (AttackPayload.trait_elite_damage_mult) and
#                              chosen at CONTACT only when the actual target
#                              is an elite or a boss, so the bonus is added
#                              into the channel, never multiplied on top
#   attack_rate_factor(...)    attack_rate channel incl. missing health
#                              (Berserker), read when an attack starts its
#                              cooldown (Player.get_attack_interval)
#   weapon_damage_sum(...)     the live PLAYER-SIDE weapon_damage sum (Glass
#                              Cannon, an active Last Stand, an active Lone
#                              Survivor) frozen at the trigger
#                              (AttackPayload.trait_damage_sum) so a target-side
#                              Executioner bonus is ADDED into it at contact
#   wounded_rules()            Executioner's [percent, value] pairs, frozen at
#                              the trigger (AttackPayload.trait_wounded_rules)
# Unconditional and conditional values of one channel are ADDED first, then
# clamped once (PassiveTraitSet.live_factor): Glass Cannon +30 % and an
# active Last Stand +40 % give x1.70; with Predator against a boss x1.95.
# Health-based values are recomputed from the caller's live hp / max_hp on
# every query (nothing cached), so healing reverses them at once.
#
# LONE SURVIVOR (isolation): the weapon-damage queries take the horizontal
# distance of the nearest living enemy on the player's level
# (`isolation_distance`; INF = none, the default 0.0 = unknown and never
# isolated). The Player computes it ONCE per trigger with
# nearest_enemy_distance() from the CURRENT tree (actual positions; dead,
# dying, freed, queued or detached enemies never count) and freezes the
# result into that trigger's payload; nothing is cached between triggers.
# The scan visits each node of the live enemy group at most once (the shipped
# director caps it at 240) and stops at the first enemy inside the smallest
# radius. Without an isolation condition nothing is scanned at all.
#
# MOMENTUM CLOCK (seconds in a PackedFloat64Array slot): observe_motion() is
# called once per PLAYING walking physics step with the step's delta and
# whether it was REAL voluntary walking (is_voluntary_step: walking input,
# the walking branch, and the body actually advanced along that input inside
# this step's move_and_slide). A real step adds delta (capped at the longest
# ramp), any other observed step resets the clock to 0 at once. Dash, Ultimate
# dash, knockback, travel and debug placement never call it as voluntary;
# the Player freezes it (no call at all) while combat is disabled (pause,
# choices, travel fade, SECURED, RESULT) and reset_motion() on area travel.
# Without a momentum trait the clock never moves and nothing is counted.
#
# KILL COUNTERS (PassiveTraitSet kill_heal effects, Vampirism): one counter
# per kill_heal rule in a PackedInt32Array. note_credited_kill() is called by
# the Arena's ONE kill pipeline exactly once per ACCEPTED kill whose frozen
# killing damage is the player's own (DamageSource.is_player_attributed:
# weapon, secondary, bleed, Ultimate, equipped passive), never for assists,
# causal enemy-field chains, environment / hazard / debug deaths or raised
# minions. Every counter adds one; a counter that reaches its rule's "kills"
# returns to 0 and its heal is due. The heals due for ONE kill are summed and
# returned; the caller applies them through RunState.heal_hp (capped at the
# maximum, 0 at full health: a heal due at full health is spent, never
# banked). No RNG, no profile read. The counters live as long as this
# runtime: pause, choices and travel keep them, Restart builds a new one.
# Without a kill_heal rule nothing is counted and 0.0 is returned.
#
# The lethal rescue (Second Wind) and the run XP bonus (Soul Collector) are
# NOT counted here: RunState owns them (bind_recovery_traits), because the
# one atomic hit decision and the only XP API live there.
# ---------------------------------------------------------------------------

const Catalog := preload("res://scripts/progression/passives/passive_catalog.gd")
const TraitSet := preload("res://scripts/progression/passives/passive_trait_set.gd")

# A step is real walking when the body advanced at least this fraction of the
# walked distance ALONG the walking input (sliding along a wall at a shallow
# angle still counts; pushing into a wall does not) ...
const MIN_PROGRESS_FRACTION := 0.25
# ... and not more than this multiple of it (a jump inside one step is a
# teleport or an external shove, never walking).
const MAX_STEP_FACTOR := 2.0
# Below this intended walking speed (m/s) there is no walking input.
const MIN_WALK_SPEED := 0.05
const SLOT_MOVING := 0
# hud_entries() kind of a trait with an unconditional elite-and-boss bonus.
const HUD_ELITE := &"elite"
# hud_entries() kinds of the recovery traits: a kill_heal effect (its
# counter), a lethal_rescue effect (ready / used) and a run_xp bonus.
const HUD_KILL_HEAL := &"kill_heal"
const HUD_RESCUE := &"lethal_rescue"
const HUD_RUN_XP := &"run_xp"
# hud_entries() kinds of the fortune traits: relative Luck points (Gambler),
# the infected countdown's slow-down (Purified Blood, "bonus" = 0.30 for a
# 0.70 rate) and the Ultimate charge gain (Overdrive). Their values live in
# SkillTreeBuild / RunState / UltimateCharge (bound once); never counted here.
const HUD_LUCK := &"luck"
const HUD_INFECTION_SLOW := &"infection_slow"
const HUD_ULTIMATE_CHARGE := &"ultimate_charge"
# hud_entries() kinds of the survival traits: Lone Survivor (the isolation
# condition's own kind, active while isolated now) and Executioner (always
# armed: "bonus" is its value, "threshold" its whole percent). Heavyweight is
# unconditional (kind &"").
const HUD_ISOLATION := &"isolation"
const HUD_WOUNDED_TARGET := &"wounded_target"
# The "same level" rule of the isolation scan (the passives' and effects'
# MAX_VERTICAL_GAP): an enemy farther above or below never counts.
const ISOLATION_VERTICAL_GAP := 1.5

var _set: TraitSet = null
var _timing := PackedFloat64Array([0.0])
var _ramp := 0.0
# KILL COUNTERS: the kill_heal rules (loadout order) and one counter each.
var _kill_rules: Array[Dictionary] = []
var _kill_counts := PackedInt32Array()
# Diagnostics (tests): observed steps, real walking steps, clock resets.
var observed_steps: int = 0
var moving_steps: int = 0
var resets: int = 0
# Diagnostics (tests): kills counted, kill heals that came due (incl. spent
# at full health) and their summed nominal heal.
var credited_kills: int = 0
var kill_heals_due: int = 0
var kill_heal_due_hp: float = 0.0
# LONE SURVIVOR: the isolation radii (0.0 without) and diagnostics (tests):
# scans run, enemy nodes visited in total and in the latest scan.
var _isolation_stop := 0.0
var _isolation_reach := 0.0
var isolation_scans: int = 0
var isolation_visited: int = 0
var last_isolation_visited: int = 0


func _init(source_set: TraitSet = null) -> void:
	_set = source_set if source_set != null else TraitSet.new()
	_ramp = _set.ramp_seconds()
	_isolation_stop = _set.isolation_radius()
	_isolation_reach = _set.isolation_scan_radius()
	_kill_rules = _set.kill_heal_rules()
	_kill_counts.resize(_kill_rules.size())
	_kill_counts.fill(0)


func trait_set() -> TraitSet:
	return _set


func is_empty() -> bool:
	return _set.is_empty()


func has_momentum() -> bool:
	return _ramp > 0.0


func moving_seconds() -> float:
	return _timing[SLOT_MOVING]


static func is_voluntary_step(walking: bool, intended_velocity: Vector3, displacement: Vector3, delta: float) -> bool:
	# See MOMENTUM CLOCK. Horizontal only; `intended_velocity` is the walking
	# velocity this step asked for, `displacement` the body's actual movement
	# inside this step's move_and_slide (never an external jump before it).
	if not walking or not (delta > 0.0) or not is_finite(delta):
		return false
	var wanted := Vector3(intended_velocity.x, 0.0, intended_velocity.z)
	var speed := wanted.length()
	if not is_finite(speed) or speed < MIN_WALK_SPEED:
		return false
	var moved := Vector3(displacement.x, 0.0, displacement.z)
	if not moved.is_finite():
		return false
	var step := speed * delta
	if moved.length() > step * MAX_STEP_FACTOR + 0.0001:
		return false
	return moved.dot(wanted / speed) >= step * MIN_PROGRESS_FRACTION


func observe_motion(delta: float, voluntary: bool) -> void:
	# One observed PLAYING walking-capable step (see MOMENTUM CLOCK).
	if _ramp <= 0.0:
		return
	observed_steps += 1
	if voluntary and delta > 0.0 and is_finite(delta):
		moving_steps += 1
		_timing[SLOT_MOVING] = minf(_timing[SLOT_MOVING] + delta, _ramp)
		return
	reset_motion()


func reset_motion() -> void:
	# The clock back to 0 (stop, wall, dash, travel). Idempotent.
	if _timing[SLOT_MOVING] != 0.0:
		resets += 1
	_timing[SLOT_MOVING] = 0.0


func momentum_progress() -> float:
	return TraitSet.ramp_progress(_timing[SLOT_MOVING], _ramp) if _ramp > 0.0 else 0.0


func walk_factor(hp: float, max_hp: float) -> float:
	return _set.live_factor(TraitSet.CHANNEL_WALK_SPEED, hp, max_hp, _timing[SLOT_MOVING])


func weapon_damage_factor(hp: float, max_hp: float, isolation_distance: float = 0.0) -> float:
	return _set.live_factor(TraitSet.CHANNEL_WEAPON_DAMAGE, hp, max_hp, _timing[SLOT_MOVING], isolation_distance)


func weapon_damage_sum(hp: float, max_hp: float, isolation_distance: float = 0.0) -> float:
	# The live PLAYER-SIDE weapon_damage sum (before the one clamp).
	return _set.live_sum(TraitSet.CHANNEL_WEAPON_DAMAGE, hp, max_hp, _timing[SLOT_MOVING], isolation_distance)


func elite_bonus() -> float:
	# Predator's unconditional elite-and-boss part (0.0 without).
	return _set.sum(TraitSet.CHANNEL_ELITE_WEAPON_DAMAGE)


func has_isolation() -> bool:
	return _isolation_stop > 0.0


func isolation_radius() -> float:
	# The smallest isolation radius (Lone Survivor 3.0; 0.0 without).
	return _isolation_stop


func has_wounded_rules() -> bool:
	return _set.has_condition(TraitSet.CONDITION_WOUNDED_TARGET)


func wounded_rules() -> PackedFloat64Array:
	return _set.wounded_rules()


func nearest_enemy_distance(origin: Vector3, candidates: Array) -> float:
	# LONE SURVIVOR's scan (see the header): the horizontal distance of the
	# nearest LIVING enemy on the player's level (|dy| <= ISOLATION_VERTICAL_GAP)
	# among `candidates` (the live enemy group), INF when there is none within
	# the largest radius, 0.0 without an isolation condition (nothing scanned).
	# Stops at the first enemy at or inside the smallest radius (that alone
	# decides every isolation condition). Reads only current positions.
	if _isolation_stop <= 0.0:
		return 0.0
	isolation_scans += 1
	var visited := 0
	var best := INF
	var stop_squared := _isolation_stop * _isolation_stop
	var reach_squared := _isolation_reach * _isolation_reach
	for value: Variant in candidates:
		visited += 1
		if not is_living_enemy(value):
			continue
		var enemy := value as Node3D
		var at := enemy.global_position
		if absf(at.y - origin.y) > ISOLATION_VERTICAL_GAP:
			continue
		var dx := at.x - origin.x
		var dz := at.z - origin.z
		var squared := dx * dx + dz * dz
		if squared > reach_squared:
			continue
		if squared < best * best:
			best = sqrt(squared)
		if squared <= stop_squared:
			break
	isolation_visited += visited
	last_isolation_visited = visited
	return best


static func is_living_enemy(value: Variant) -> bool:
	# A live enemy of the CURRENT area: a valid Node3D inside the tree, not
	# queued for deletion, not dead (is_dead) and with health above 0 when it
	# reports one. Duck-typed, never throws.
	if not is_instance_valid(value) or not (value is Node3D):
		return false
	var enemy := value as Node3D
	if not enemy.is_inside_tree() or enemy.is_queued_for_deletion():
		return false
	if "is_dead" in enemy and bool(enemy.get("is_dead")):
		return false
	if "health" in enemy:
		var health: Variant = enemy.get("health")
		if (health is float or health is int) and float(health) <= 0.0:
			return false
	return true


func static_weapon_damage_factor() -> float:
	# The unconditional part only (Glass Cannon): the level-up card previews.
	return _set.factor(TraitSet.CHANNEL_WEAPON_DAMAGE)


func static_walk_factor() -> float:
	# The unconditional walking part only (Iron Skin -8 %): the permanent
	# walking previews (Player.get_base_walk_speed). Momentum stays out.
	return _set.factor(TraitSet.CHANNEL_WALK_SPEED)


func has_elite_bonus() -> bool:
	return _set.sum(TraitSet.CHANNEL_ELITE_WEAPON_DAMAGE) != 0.0


func elite_weapon_damage_factor(hp: float, max_hp: float, isolation_distance: float = 0.0) -> float:
	# The direct weapon-damage factor against an elite or a boss: the live
	# weapon_damage sum plus the elite bonus, clamped ONCE (see above).
	# Exactly weapon_damage_factor() without an elite bonus.
	var bonus := _set.sum(TraitSet.CHANNEL_ELITE_WEAPON_DAMAGE)
	if bonus == 0.0:
		return weapon_damage_factor(hp, max_hp, isolation_distance)
	var total := _set.live_sum(TraitSet.CHANNEL_WEAPON_DAMAGE, hp, max_hp, _timing[SLOT_MOVING], isolation_distance) + bonus
	if total == 0.0:
		return 1.0
	return clampf(1.0 + total, TraitSet.MIN_FACTOR, TraitSet.MAX_FACTOR)


func attack_rate_factor(hp: float, max_hp: float) -> float:
	# The live basic attack-rate factor (1.0 without; Berserker 1 + 0.03 x n).
	return _set.live_factor(TraitSet.CHANNEL_ATTACK_RATE, hp, max_hp, _timing[SLOT_MOVING])


func armour_points() -> float:
	# The unconditional armour points (Iron Skin +0.15); the run binds them once.
	return _set.sum(TraitSet.CHANNEL_ARMOUR)


func has_kill_heal() -> bool:
	return not _kill_rules.is_empty()


func note_credited_kill() -> float:
	# ONE accepted player-credited kill (see KILL COUNTERS). Returns the heal
	# due for THIS kill (the sum of every rule whose counter completed now;
	# 0.0 when none did or without a kill_heal rule).
	if _kill_rules.is_empty():
		return 0.0
	credited_kills += 1
	var due := 0.0
	for index in range(_kill_rules.size()):
		var needed := int(_kill_rules[index]["kills"])
		_kill_counts[index] += 1
		if _kill_counts[index] >= needed:
			_kill_counts[index] = 0
			kill_heals_due += 1
			due += float(_kill_rules[index]["heal"])
	kill_heal_due_hp += due
	return due


func kill_count(passive_id: StringName) -> int:
	# The current counter of one trait's kill_heal rule (-1 without one).
	for index in range(_kill_rules.size()):
		if StringName(_kill_rules[index]["id"]) == passive_id:
			return _kill_counts[index]
	return -1


func hud_entries(hp: float, max_hp: float, rescues_left: int = -1, isolation_distance: float = 0.0) -> Array[Dictionary]:
	# Plain feedback data per equipped trait, loadout order:
	#   {"id", "name" (English source), "kind": &"" (unconditional) /
	#    low_health / momentum / missing_health / isolation / wounded_target /
	#    elite (an unconditional elite-and-boss bonus) / kill_heal /
	#    lethal_rescue / run_xp / luck / infection_slow / ultimate_charge,
	#    "active": bool, "bonus": current contribution (elite, run_xp, luck,
	#    ultimate_charge, wounded_target: its value; infection_slow: the
	#    slow-down share, 0.30 for a 0.70 rate)};
	#    kill_heal adds "count" and "kills"; lethal_rescue is active
	#    while `rescues_left` (the bound RunState's charges) is above 0;
	#    isolation is active while `isolation_distance` (see the header) is
	#    beyond its radius; wounded_target adds "threshold" (whole percent)
	#    and is always active (armed for every direct hit).
	var result: Array[Dictionary] = []
	for passive_id in _set.ids():
		var condition := _set.condition_of(passive_id)
		var effect := _set.effect_of(passive_id)
		var kind := StringName(condition.get("kind", &""))
		var bonus := 0.0
		var extra := {}
		if kind == TraitSet.CONDITION_WOUNDED_TARGET:
			bonus = float(condition["value"])
			extra = {"threshold": int(condition["below_percent"])}
		elif not condition.is_empty():
			bonus = TraitSet.condition_bonus(condition, hp, max_hp, _timing[SLOT_MOVING], isolation_distance)
		elif StringName(effect.get("kind", &"")) == TraitSet.EFFECT_KILL_HEAL:
			kind = HUD_KILL_HEAL
			bonus = float(effect["heal"])
			extra = {"count": maxi(0, kill_count(passive_id)), "kills": int(effect["kills"])}
		elif StringName(effect.get("kind", &"")) == TraitSet.EFFECT_LETHAL_RESCUE:
			kind = HUD_RESCUE
			bonus = float(effect["health"])
		else:
			var mods := _set.modifiers(passive_id)
			var elite := float(mods.get(TraitSet.CHANNEL_ELITE_WEAPON_DAMAGE, 0.0))
			var xp := float(mods.get(TraitSet.CHANNEL_RUN_XP, 0.0))
			var luck := float(mods.get(TraitSet.CHANNEL_LUCK, 0.0))
			var infection := float(mods.get(TraitSet.CHANNEL_INFECTION_RATE, 0.0))
			var ultimate := float(mods.get(TraitSet.CHANNEL_ULTIMATE_CHARGE, 0.0))
			if elite != 0.0:
				kind = HUD_ELITE
				bonus = elite
			elif xp != 0.0:
				kind = HUD_RUN_XP
				bonus = xp
			elif luck > 0.0:
				kind = HUD_LUCK
				bonus = luck
			elif infection < 0.0:
				kind = HUD_INFECTION_SLOW
				bonus = -infection
			elif ultimate > 0.0:
				kind = HUD_ULTIMATE_CHARGE
				bonus = ultimate
		var active := kind == &"" or bonus != 0.0
		if kind == HUD_RESCUE:
			active = rescues_left > 0
		elif kind == HUD_KILL_HEAL:
			active = true
		var entry := {"id": passive_id, "name": Catalog.display_name(passive_id), "kind": kind,
			"active": active, "bonus": bonus}
		entry.merge(extra)
		result.append(entry)
	return result


func snapshot(hp: float = 1.0, max_hp: float = 1.0) -> Dictionary:
	return {"traits": _set.ids(), "moving_seconds": _timing[SLOT_MOVING], "progress": momentum_progress(),
		"walk_factor": walk_factor(hp, max_hp), "weapon_damage_factor": weapon_damage_factor(hp, max_hp),
		"elite_weapon_damage_factor": elite_weapon_damage_factor(hp, max_hp),
		"attack_rate_factor": attack_rate_factor(hp, max_hp), "armour_points": armour_points(),
		"observed_steps": observed_steps, "moving_steps": moving_steps, "resets": resets,
		"kill_counts": _kill_counts.duplicate(), "credited_kills": credited_kills, "kill_heals_due": kill_heals_due,
		"isolation_radius": _isolation_stop, "isolation_scans": isolation_scans,
		"isolation_visited": isolation_visited, "wounded_rules": wounded_rules()}
