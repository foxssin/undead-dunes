@tool
extends "res://scripts/areas/necropolis_area.gd"

# ---------------------------------------------------------------------------
# THE CATACOMBS: the stored, editor-authored room below the Necropolis,
# scenes/areas/catacombs_area.tscn (AreaDefinition data/areas/catacombs.tres).
# It is reached only by scripted travel from the Catacombs entrance
# (scripts/challenges/catacombs_encounter.gd) and hosts its 60 s trial.
# Every mesh, collider, light and material is a saved node or resource that
# can be opened, moved and saved in the Godot editor.
#
# LAYOUT (scene-local X/Z; the origin is the room centre, floor top y 0;
# world origin (0, 0, 2400))
#   room        80 x 60 m, inner wall faces at x +-40 / z +-30
#   crypt       the central crypt: a quarter-turned burial_island.tscn bed
#               (20 x 12 m solid) carrying a vault dais, a sealed sarcophagus
#               and two steles; four crypt_brazier.tscn torches stand at its
#               corners (solid) and light it
#   lanes       an inner loop around the crypt and its braziers (copper inlaid
#               guide strips at x +-19.5 / z +-15.5) and an outer loop around
#               four sealed sarcophagi at (+-26, +-11); the loops meet on
#               every side, so the player can always keep circling
#   stairs      the cosmetic crypt_stairs.tscn at (0, 24), flanked by two
#               votive beacons: the player arrives at (0, 19), facing the crypt
#   walls       ossuary_wall.tscn segments just outside the bounds, niches
#               turned inward; wall sconces add torchlight
#
# The physical contract is the Necropolis one (validate_area of
# necropolis_area.gd): one floor, four walls and Physics/Solids bodies that
# pair by name with an Art prop and cover exactly its footprint. This room
# adds the crypt brazier to the footprint table. A layout mismatch refuses
# the scene, so the travel rolls back before anything changes.
#
# TORCHLIGHT (runtime only, pausable): OmniLight3D nodes in TORCH_GROUP
# flicker around their authored energy; each light keeps its own phase. The
# clock advances in _process, which inherits the arena's PAUSABLE mode. In the
# editor the authored energies stay untouched.
# ---------------------------------------------------------------------------

const TORCH_GROUP := &"catacombs_torch"
const BRAZIER_SCENE := "res://scenes/areas/necropolis/crypt_brazier.tscn"
# The Catacombs' own solid props, added to the shared kit table.
const CATACOMBS_FOOTPRINTS := {
	BRAZIER_SCENE: Vector2(1.54, 1.54),
}

@export_group("Torchlight")
# energy = authored energy x (1 + amplitude x sin(time x speed + phase)).
@export_range(0.0, 0.5, 0.01) var flicker_amplitude: float = 0.12
@export_range(0.0, 20.0, 0.1) var flicker_speed: float = 7.0

var _torches: Array[OmniLight3D] = []
var _torch_energy: PackedFloat32Array = PackedFloat32Array()
var _torch_clock: float = 0.0
var _table: Dictionary = {}


func _init() -> void:
	area_definition_path = "res://data/areas/catacombs.tres"


func _ready() -> void:
	super._ready()
	if Engine.is_editor_hint():
		return
	_collect_torches(self)
	set_process(not _torches.is_empty())


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		super._process(delta)
		return
	_torch_clock += delta
	for index in range(_torches.size()):
		var wave := sin(_torch_clock * flicker_speed + float(index) * 1.7) * 0.6 \
			+ sin(_torch_clock * flicker_speed * 2.3 + float(index)) * 0.4
		_torches[index].light_energy = maxf(0.0, _torch_energy[index] * (1.0 + flicker_amplitude * wave))


func footprint_table() -> Dictionary:
	if _table.is_empty():
		_table = PROP_FOOTPRINTS.duplicate()
		_table.merge(CATACOMBS_FOOTPRINTS)
	return _table


func torch_count() -> int:
	return _torches.size()


func _collect_torches(node: Node) -> void:
	for child in node.get_children():
		if child is OmniLight3D and child.is_in_group(TORCH_GROUP):
			_torches.append(child as OmniLight3D)
			_torch_energy.append((child as OmniLight3D).light_energy)
		_collect_torches(child)
