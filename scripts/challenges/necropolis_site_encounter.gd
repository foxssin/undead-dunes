extends RunEncounter

# ---------------------------------------------------------------------------
# NecropolisSiteEncounter: the shared life of an OPTIONAL on-map Necropolis
# site (scenes/encounters/: the Cursed Sarcophagus and the Soul Altar). The
# Necropolis MapDefinition adds the encounter scenes to the arena, so they
# exist only in Necropolis runs and, like every authored encounter, are bound
# only in Endless (modes with optional events). area_id is the Necropolis
# area. Subclasses add what the site DOES (_interact, _advance_busy, ...).
#
# PHASES
#   DORMANT   no site. One EncounterTimer (`timing`, ODDS on the CALLER clock
#             = the run's active seconds; its OWN stream seeded from the run's
#             area seed and site_id) ticks on PLAYING frames in the area.
#             BLOCKED (no roll, no credited time) while appearance_block_reason
#             holds: a boss event or live boss, boss_relief_seconds after it,
#             a boss due within boss_lookahead_seconds, another encounter's
#             scripted activity (the procession horde, a guardian fight) or
#             the run's EncounterSpacing (another site holds it, or its gap
#             after the last site has not passed).
#   REVEALED  an accepted chance places the site on one of LOOP_POINTS (the
#             roads of the two loops around the burial islands): inside the
#             walls and footprint_margin off every solid footprint, at least
#             min_player_distance from the player, RESERVED_CLEARANCE from
#             every reserved event space; candidates within
#             preferred_max_distance first, chosen by the stream. No valid
#             point: the chance stays pending and is retried next frame. The
#             genuine placement consumes the chance and claims the spacing.
#             Guidance: a toast, a tall beam over the site, a HUD status line
#             with its loop and distance, the name label near it and the live
#             `interact` prompt in reach. The site stays site_lifetime_seconds
#             of active time (the clock waits while its use is blocked), then
#             fades: the spacing is released and the timer is re-armed, so an
#             unused site may return later.
#   BUSY      the subclass's running use (the guardian fight).
#   SPENT     used once successfully (or its awakened guardian was lost):
#             gone for the rest of the run; the spacing is released.
#
# INTERACTION: the deliberate `interact` press (reward chests get it first),
# within interact_radius, from PLAYING only; use_block_reason() (the run's
# interaction blockers: boss, mode; another encounter's activity; the
# subclass's own reason) refuses with a toast and changes nothing.
#
# FREEZE: advance() runs only on PLAYING frames (pause, every modal,
# level-ups, the result: nothing ticks). on_run_result() closes everything.
# ---------------------------------------------------------------------------

enum Phase { DORMANT, REVEALED, BUSY, SPENT }

# The roads of the two loops (necropolis_area.gd LAYOUT: outer roads x +-29,
# cross roads z +-20 beside each island); never the central lane or plaza.
const LOOP_POINTS: Array[Vector3] = [
	Vector3(-29.0, 0.0, -10.0), Vector3(-29.0, 0.0, 0.0), Vector3(-29.0, 0.0, 10.0),
	Vector3(-15.0, 0.0, -20.0), Vector3(-15.0, 0.0, 20.0),
	Vector3(29.0, 0.0, -10.0), Vector3(29.0, 0.0, 0.0), Vector3(29.0, 0.0, 10.0),
	Vector3(15.0, 0.0, -20.0), Vector3(15.0, 0.0, 20.0),
]
const RESERVED_CLEARANCE := 6.0
const HINT_RANGE := 10.0
const PROMPT_HEIGHT := 2.6
const LABEL_PIXEL_SIZE := 0.008
const LABEL_GAP := 0.08
const BEAM_HEIGHT := 14.0
const REVEAL_SOUND := &"insight_reveal"

@export var site_id: StringName = &""
@export var display_name: String = ""
@export var site_scene: PackedScene
# Null = the subclass's default_timing().
@export var timing: EncounterTimingPolicy
@export var prompt_verb: String = "combat.examine"
@export var site_lifetime_seconds: float = 120.0
@export var interact_radius: float = 2.8
@export var footprint_margin: float = 2.4
@export var min_player_distance: float = 10.0
@export var preferred_max_distance: float = 38.0
@export var boss_lookahead_seconds: float = 45.0
@export var boss_relief_seconds: float = 20.0
@export var beam_color: Color = Color(0.6, 1.0, 0.85, 0.45)

var phase: int = Phase.DORMANT
var timer: EncounterTimer
var rng := RandomNumberGenerator.new()
var site_point := Vector3.INF
var site_left: float = 0.0
var site: Node3D
var site_visual: Node3D
var _hint: Label3D
var _prompt: WorldPrompt
var _beam: MeshInstance3D
var _closed := false
var _relief_until: float = -INF

# Diagnostics (tests and inspectors; gameplay never reads them).
var reveals: int = 0
var expiries: int = 0
var placement_failures: int = 0
var interactions: int = 0
var interactions_refused: int = 0
var last_block := &""


# ---------------------------------------------------------------- binding --

func _on_bound() -> void:
	var salt := String(site_id).hash()
	var timer_seed := 0
	if context.seed_value != 0:
		rng.seed = context.seed_value ^ salt
		timer_seed = (context.seed_value * 7349 + 101) ^ (salt * 31)
	else:
		rng.randomize()
		timer_seed = rng.randi()
	timer = EncounterTimer.new(timing if timing != null else default_timing(), timer_seed)
	_on_site_bound()


func default_timing() -> EncounterTimingPolicy:
	# Overridden by each site (see its header).
	return EncounterTimingPolicy.odds(180.0, 30.0, 0.3, 0.15, 360.0)


static func caller_odds(earliest: float, interval: float, base: float, step: float,
		guarantee: float) -> EncounterTimingPolicy:
	# An ODDS policy on the run's active clock, one credited second per tick.
	var policy := EncounterTimingPolicy.new()
	policy.kind = EncounterTimingPolicy.Kind.ODDS
	policy.clock = EncounterTimingPolicy.Clock.CALLER
	policy.earliest_seconds = earliest
	policy.roll_interval_seconds = interval
	policy.base_chance = base
	policy.chance_step = step
	policy.guarantee_seconds = guarantee
	policy.max_step_seconds = 1.0
	return policy.sanitized()


func _exit_tree() -> void:
	_on_teardown()


# ------------------------------------------------------------- lifecycle --

func advance(delta: float) -> void:
	# Arena: every PLAYING frame (see FREEZE).
	if _closed or context == null or not is_finite(delta) or delta <= 0.0 or not context.flow.is_playing():
		return
	var now := context.elapsed()
	if is_in_bound_area():
		var block := appearance_block_reason(now)
		match phase:
			Phase.DORMANT:
				timer.tick_clock(now, delta, true, block != &"")
				if timer.is_pending() and block == &"":
					_try_reveal(now)
			Phase.REVEALED:
				if use_block_reason().is_empty():
					site_left -= delta
				if site_left <= 0.0:
					_expire_site(now)
			Phase.BUSY:
				_advance_busy(delta, now)
	_advance_owned(delta, now)
	_update_site()
	_update_guidance()


func on_area_entered(_area: StringName) -> void:
	_update_site()
	_update_guidance()


func on_run_result() -> void:
	_closed = true
	_hide_site()
	if context != null and context.hud != null:
		context.hud.update_status_line(site_id, null)
	if context != null and context.spacing != null:
		context.spacing.release(site_id, context.elapsed())
	_on_result()


func reserved_points() -> Array[Vector3]:
	var points: Array[Vector3] = []
	if (phase == Phase.REVEALED or phase == Phase.BUSY) and is_in_bound_area() and site_point.is_finite():
		points.append(site_point)
	return points


func debug_force_ready() -> bool:
	# Test / fixture hook: accept the chance without a roll. Placement,
	# blockers and the spacing still apply.
	return timer != null and timer.force_accept()


func debug_reveal(side: int = 0) -> String:
	# ISOLATED DEBUG FIXTURE ONLY (EncounterContext.debug_enabled; ordinary runs
	# refuse). Reveals the site NOW on the west (-1) or east (+1) loop, or
	# either (0). Only TIME gates are skipped: the roll, the shared spacing gap,
	# the boss relief and the boss look-ahead. Another site's spacing claim,
	# a boss fight, another encounter's activity and placement still refuse.
	# Returns "" on success, otherwise a developer reason.
	if context == null or not context.debug_enabled or timer == null:
		return "debug fixture only"
	if _closed or not is_in_bound_area():
		return "not available here (its own area, a live run)"
	if phase != Phase.DORMANT:
		return "already %s; use it or let it expire" % String(Phase.keys()[phase]).to_lower()
	var holder := context.spacing.holder() if context.spacing != null else &""
	if holder != &"" and holder != site_id:
		return "the shared event spacing is held by %s; use it or let it expire first" % holder
	var now := context.elapsed()
	var block := appearance_block_reason(now)
	if block in [&"ended", &"boss", &"activity"]:
		return "blocked (%s): finish the boss or the running activity first" % block
	_relief_until = -INF
	if context.spacing != null:
		context.spacing.debug_skip_gap()
	if timer.is_consumed():
		timer.rearm()
	timer.force_accept()
	if not _try_reveal(now, side):
		return "no open loop point on that side now; step 10 m away or pick the other side"
	return ""


func debug_use() -> String:
	# ISOLATED DEBUG FIXTURE ONLY: walk the player beside the revealed site and
	# use it through the real handler (the same use blockers apply).
	if context == null or not context.debug_enabled:
		return "debug fixture only"
	if _closed or phase != Phase.REVEALED or not site_point.is_finite():
		return "reveal the site first"
	var reason := use_block_reason()
	if not reason.is_empty():
		return reason
	context.player.global_position = Vector3(site_point.x, context.player.global_position.y, site_point.z + 1.5)
	if not _interact():
		return "the site refused the use (see the toast)"
	interactions += 1
	return ""


# --------------------------------------------------------------- blockers --

func appearance_block_reason(now: float) -> StringName:
	# See PHASES (DORMANT). Internal ids, never shown.
	var reason := &""
	if context.run_state.expired:
		reason = &"ended"
	elif _boss_holds():
		_relief_until = now + boss_relief_seconds
		reason = &"boss"
	elif now < _relief_until:
		reason = &"boss_relief"
	elif boss_due_within(now, boss_lookahead_seconds):
		reason = &"boss_due"
	elif not context.activity_block_reason(self).is_empty():
		reason = &"activity"
	elif context.spacing != null and not context.spacing.is_free_for(site_id, now):
		reason = &"spacing"
	last_block = reason
	return reason


func use_block_reason() -> String:
	# The live permission of a use ("" = allowed); source messages.
	if context.run_state.expired:
		return LocText.mark("insight.run_is_over")
	var reason := context.interaction_block_reason()
	if not reason.is_empty():
		return reason
	var activity := context.activity_block_reason(self)
	if not activity.is_empty():
		return activity
	return _extra_block_reason()


func _boss_holds() -> bool:
	return bool(context.bosses.is_event_active()) or bool(context.bosses.is_boss_alive())


func boss_due_within(now: float, seconds: float) -> bool:
	if context.bosses == null or not context.bosses.has_method(&"next_boss_time"):
		return false
	var next_at := float(context.bosses.call(&"next_boss_time", now))
	return is_finite(next_at) and next_at - now < seconds


# -------------------------------------------------------------- placement --

func _try_reveal(now: float, side: int = 0) -> bool:
	var found: Variant = find_site_point(side)
	if not (found is Vector3):
		placement_failures += 1
		return false
	if context.spacing != null and not context.spacing.claim(site_id, now):
		return false
	timer.consume()
	site_point = found
	phase = Phase.REVEALED
	site_left = site_lifetime_seconds
	reveals += 1
	_build_site()
	site.global_position = site_point
	_on_revealed()
	GameAudio.play_sfx(REVEAL_SOUND)
	context.hud.show_toast(LocText.msg(_reveal_message()))
	return true


func find_site_point(side: int = 0) -> Variant:
	# See PHASES (REVEALED). null = no valid loop point this frame. `side`
	# (debug reveals only): -1 keeps the west loop, +1 the east loop.
	if not is_instance_valid(context.player):
		return null
	var feet := context.player.global_position
	var bounds := context.areas.get_bounds()
	var blocked: Array = context.areas.get_blocked_zones()
	var reserved := context.get_reserved_points()
	var near: Array[Vector3] = []
	var far: Array[Vector3] = []
	for point in LOOP_POINTS:
		if side != 0 and signf(point.x) != signf(float(side)):
			continue
		if not AreaBounds.is_placeable(bounds, blocked, point, footprint_margin):
			continue
		var distance := _flat(point, feet)
		if distance < min_player_distance or not _clear_of(point, reserved, RESERVED_CLEARANCE):
			continue
		if distance <= preferred_max_distance:
			near.append(point)
		else:
			far.append(point)
	var pool: Array[Vector3] = near if not near.is_empty() else far
	if pool.is_empty():
		return null
	return pool[rng.randi_range(0, pool.size() - 1)]


static func _clear_of(point: Vector3, reserved: Array, radius: float) -> bool:
	for other: Variant in reserved:
		if other is Vector3 and _flat(point, other as Vector3) < radius:
			return false
	return true


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


func loop_name() -> String:
	# Source message naming the loop the site stands on.
	return LocText.mark("gravekeeper.west_loop") if site_point.x < 0.0 else LocText.mark("gravekeeper.east_loop")


func _expire_site(now: float) -> void:
	# Unused: the site fades, the chance may come back later.
	phase = Phase.DORMANT
	site_point = Vector3.INF
	expiries += 1
	timer.rearm()
	if context.spacing != null:
		context.spacing.release(site_id, now)
	_hide_site()
	_on_expired()
	context.hud.show_toast(LocText.msg(_expire_message()))


func _mark_spent(now: float) -> void:
	phase = Phase.SPENT
	if context.spacing != null:
		context.spacing.release(site_id, now)
	_hide_site()


# ------------------------------------------------------------ interaction --

func _unhandled_input(event: InputEvent) -> void:
	# The deliberate `interact` action (echoes and a button still held from a
	# closed modal never count; reward chests receive the press first).
	if event.is_echo() or not event.is_action_pressed(&"interact"):
		return
	if GameInput.is_suppressed(&"interact"):
		return
	if try_interaction():
		get_viewport().set_input_as_handled()


func is_player_in_reach() -> bool:
	if phase != Phase.REVEALED or not is_instance_valid(context.player) or not site_point.is_finite():
		return false
	return _flat(context.player.global_position, site_point) <= interact_radius


func try_interaction() -> bool:
	if _closed or context == null or not context.flow.is_playing() or not is_in_bound_area():
		return false
	if not is_player_in_reach():
		return false
	var actor := context.player
	if actor.get(&"debug_pointer_blocked") == true or actor.get(&"debug_typing") == true \
			or get_viewport().gui_get_focus_owner() != null:
		return false
	var reason := use_block_reason()
	if not reason.is_empty():
		interactions_refused += 1
		context.hud.show_toast(LocText.msg(reason))
		return false
	if not _interact():
		return false
	interactions += 1
	return true


# ----------------------------------------------------------- presentation --

func _build_site() -> void:
	# Built once per run (a returning site reuses it at its new point).
	if is_instance_valid(site):
		return
	site = Node3D.new()
	site.name = "Site"
	site.top_level = true
	site.visible = false
	add_child(site)
	var visual: Node = site_scene.instantiate() if site_scene != null else null
	if visual is Node3D:
		site_visual = visual as Node3D
	else:
		if visual != null:
			visual.free()
		site_visual = Node3D.new()
	site_visual.name = "Visual"
	site.add_child(site_visual)
	_beam = MeshInstance3D.new()
	_beam.name = "Beam"
	var column := CylinderMesh.new()
	column.top_radius = 0.08
	column.bottom_radius = 0.16
	column.height = BEAM_HEIGHT
	column.radial_segments = 6
	column.rings = 1
	_beam.mesh = column
	var beam_material := StandardMaterial3D.new()
	beam_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beam_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	beam_material.albedo_color = beam_color
	_beam.material_override = beam_material
	_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_beam.position.y = BEAM_HEIGHT * 0.5
	site.add_child(_beam)
	_hint = Label3D.new()
	_hint.name = "Hint"
	_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hint.position.y = PROMPT_HEIGHT
	_hint.pixel_size = LABEL_PIXEL_SIZE
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
	_hint.offset = Vector2(0.0, (WorldPrompt.half_height() + LABEL_GAP) / LABEL_PIXEL_SIZE)
	_hint.font_size = 28
	_hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hint.modulate = Color(0.85, 1.0, 0.92)
	_hint.visible = false
	site.add_child(_hint)
	_prompt = WorldPrompt.new()
	_prompt.name = "InteractionPrompt"
	_prompt.verb = prompt_verb
	_prompt.position.y = PROMPT_HEIGHT
	_prompt.visible = false
	site.add_child(_prompt)


func _hide_site() -> void:
	if is_instance_valid(site):
		site.visible = false
	if is_instance_valid(_hint):
		_hint.visible = false
	if is_instance_valid(_prompt):
		_prompt.visible = false


func _update_site() -> void:
	if not is_instance_valid(site):
		return
	var here := is_in_bound_area() and not _closed
	site.visible = here and (phase == Phase.REVEALED or phase == Phase.BUSY)
	_beam.visible = site.visible and phase == Phase.REVEALED
	if not site.visible or phase != Phase.REVEALED:
		_hint.visible = false
		_prompt.visible = false
		return
	var distance := _flat(context.player.global_position, site_point) if is_instance_valid(context.player) else 1000.0
	_hint.visible = distance <= HINT_RANGE and context.flow.is_playing()
	var text := LocText.translate(display_name) + "\n" + LocText.render(_hint_detail())
	var actionable := false
	if distance <= interact_radius:
		var reason := use_block_reason()
		if reason.is_empty():
			actionable = true
		else:
			text = LocText.translate(display_name) + "\n" + LocText.translate(reason)
	if _hint.text != text:
		_hint.text = text
	_prompt.visible = actionable and _hint.visible


func _update_guidance() -> void:
	# The HUD status line of a revealed site (see PHASES, REVEALED).
	if context.hud == null:
		return
	if _closed or phase != Phase.REVEALED or not is_in_bound_area() or not is_instance_valid(context.player):
		if phase != Phase.BUSY:
			context.hud.update_status_line(site_id, null)
		return
	context.hud.update_status_line(site_id, LocText.msg("gravekeeper.site_loop_distance_m",
		{"site": LocText.msg(display_name), "loop": LocText.msg(loop_name()),
			"distance": roundi(_flat(context.player.global_position, site_point))}),
		clampf(site_left / maxf(site_lifetime_seconds, 0.001), 0.0, 1.0))


func is_site_visible() -> bool:
	return is_instance_valid(site) and site.visible


func get_prompt() -> WorldPrompt:
	return _prompt


func get_hint_text() -> String:
	return _hint.text if is_instance_valid(_hint) and _hint.visible else ""


func snapshot() -> Dictionary:
	return {"phase": Phase.keys()[phase], "site": site_point, "site_left": site_left, "reveals": reveals,
		"expiries": expiries, "placement_failures": placement_failures, "interactions": interactions,
		"refused": interactions_refused, "last_block": last_block, "timer": timer.snapshot() if timer != null else {}}


# ------------------------------------------------------------ subclass hooks --

func _on_site_bound() -> void:
	pass


func _on_revealed() -> void:
	pass


func _on_expired() -> void:
	pass


func _on_result() -> void:
	pass


func _on_teardown() -> void:
	pass


func _interact() -> bool:
	return false


func _advance_busy(_delta: float, _now: float) -> void:
	pass


func _advance_owned(_delta: float, _now: float) -> void:
	# Every PLAYING frame, whatever the phase (a running pact, a chest retry).
	pass


func _extra_block_reason() -> String:
	return ""


func _hint_detail() -> Variant:
	return ""


func _reveal_message() -> String:
	return ""


func _expire_message() -> String:
	return ""
