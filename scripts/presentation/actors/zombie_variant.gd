extends RefCounted

# ---------------------------------------------------------------------------
# Startup registers the Inspector profiles. Isolated scenes can omit them.
# SCOPE (scope_kind): ONLY the regular base-script Walker / Runner of the
# EXACT shipped definitions (walker.tres / runner.tres by id AND resource
# path), never elite, never a rescue carrier, never a boss; and ONLY while
# the definition still carries its ORIGINAL shipped appearance
# (original_appearance: the shipped resource, built-in body, AUTO death art,
# no authored death art). Anything custom keeps its own presentation.
#
# VARIANT INDEX (index_for), deterministic, NEVER an RNG draw:
#   Walker 0..17, Runner 18..35. Each kind has a female and a male block.
#   In a block, offset = exchange * 3 + body, head = (body + exchange) % 3.
#   The first three rows use the original pairings.
#   seed  = Enemy.behavior_seed (configure_spawn's seed_value); an unseeded
#           spawn (seed 0) uses its instance id like Enemy._melee_seed()
#
# DEATH ATLAS: ONE authored sheet (DEATH_ATLAS_PATH) shared by every variant,
# ATLAS_COLUMNS cells of CELL_WIDTH horizontally, one ROW_HEIGHT row per
# variant. death.tres names ROW ZERO's regions; WeaponDeathFx offsets them by
# row * ROW_HEIGHT for a record admitted with a valid `variant_row` on a sheet
# registered from exactly this atlas (sanitize_row, row_offset).
# ---------------------------------------------------------------------------

const Profiles := preload("res://scripts/presentation/weapon_death_profiles.gd")


const VISUAL_SCENE_PATH := "res://scenes/actors/visuals/zombie_variant.tscn"
const DEATH_ART_PATH := "res://assets/sprites/zombies/death.tres"
const DEATH_ATLAS_PATH := "res://assets/sprites/zombies/death.png"
const WALKER_APPEARANCE_PATH := "res://data/appearances/walker.tres"
const RUNNER_APPEARANCE_PATH := "res://data/appearances/runner.tres"

const NONE := -1
const KIND_WALKER := 0
const KIND_RUNNER := 1
const VARIANTS_PER_KIND := 18
const VARIANT_COUNT := 2 * VARIANTS_PER_KIND
const WALKER_FIRST := 0
const RUNNER_FIRST := VARIANTS_PER_KIND

const ATLAS_COLUMNS := 20
const CELL_WIDTH := 48
const ROW_HEIGHT := 44

# ActorAppearance.DeathArt.AUTO / AUTHORED (mirrored; Profiles.APPEARANCE_*).
const APPEARANCE_AUTO := Profiles.APPEARANCE_AUTO
const APPEARANCE_AUTHORED := Profiles.APPEARANCE_AUTHORED


# ---------------------------------------------------------------- opt-in --

static var _walker: Resource
static var _runner: Resource
static var _active := false

static func configure(walker: Resource, runner: Resource, activate := true) -> bool:
	for profile: Resource in [walker, runner]:
		if profile == null or not is_variant_art(profile.get(&"authored_death_art") as Resource):
			return false
		var scene := profile.get(&"visual_scene") as PackedScene
		if scene == null or not scene.can_instantiate() or int(profile.get(&"death_art")) != APPEARANCE_AUTHORED:
			return false
	_walker = walker
	_runner = runner
	_active = activate
	return true

static func enabled(trial: bool) -> bool:
	return trial or _active


# ----------------------------------------------------------------- scope --

static func scope_kind(enemy: Node) -> int:
	# KIND_WALKER / KIND_RUNNER for an in-scope body (see SCOPE), else NONE.
	# Pure reads of the enemy's own frozen facts.
	if enemy == null:
		return NONE
	var own_script := enemy.get_script() as Script
	if own_script == null or own_script.resource_path != Profiles.BASE_ENEMY_SCRIPT_PATH:
		return NONE
	if bool(enemy.get(&"is_elite")) or bool(enemy.get(&"is_cure_carrier")) or enemy.is_in_group(&"bosses"):
		return NONE
	var definition := enemy.get(&"definition") as Resource
	if definition == null:
		return NONE
	var id: Variant = definition.get(&"id")
	if id == Profiles.WALKER_ID and definition.resource_path == Profiles.WALKER_DEFINITION_PATH:
		return KIND_WALKER
	if id == Profiles.RUNNER_ID and definition.resource_path == Profiles.RUNNER_DEFINITION_PATH:
		return KIND_RUNNER
	return NONE


static func original_appearance(kind: int, appearance: Resource) -> bool:
	# The definition still carries its SHIPPED look (see SCOPE).
	if appearance == null:
		return false
	var shipped := WALKER_APPEARANCE_PATH if kind == KIND_WALKER else (RUNNER_APPEARANCE_PATH if kind == KIND_RUNNER else "")
	if shipped == "" or appearance.resource_path != shipped:
		return false
	return appearance.get(&"visual_scene") == null and appearance.get(&"sprite_frames") == null \
		and int(appearance.get(&"death_art")) == APPEARANCE_AUTO and appearance.get(&"authored_death_art") == null


# ----------------------------------------------------------------- index --

static func mix(value: int) -> int:
	# Deterministic 31-bit integer hash (both halves of a 64-bit id folded in).
	var h := (value ^ (value >> 31)) & 0x7FFFFFFF
	h = ((h >> 15) ^ h) & 0x7FFFFFFF
	h = (h * 0x2C1B3C6D) & 0x7FFFFFFF
	h = ((h >> 12) ^ h) & 0x7FFFFFFF
	h = (h * 0x297A2D39) & 0x7FFFFFFF
	h = ((h >> 15) ^ h) & 0x7FFFFFFF
	return h


static func index_for(kind: int, seed_value: int) -> int:
	# See VARIANT INDEX. NONE for an unknown kind.
	if kind == KIND_WALKER:
		return WALKER_FIRST + mix(seed_value) % VARIANTS_PER_KIND
	if kind == KIND_RUNNER:
		return RUNNER_FIRST + mix(seed_value) % VARIANTS_PER_KIND
	return NONE


static func is_index(index: int) -> bool:
	return index >= 0 and index < VARIANT_COUNT


static func kind_of_index(index: int) -> int:
	if not is_index(index):
		return NONE
	return KIND_RUNNER if index >= RUNNER_FIRST else KIND_WALKER


# ------------------------------------------------------------ resources --

static func is_variant_texture(texture: Texture2D) -> bool:
	return texture != null and texture.resource_path == DEATH_ATLAS_PATH


static func is_variant_art(art: Resource) -> bool:
	# The shared authored death art on the zombie atlas, usable.
	if art == null or not art.has_method(&"is_usable") or not bool(art.call(&"is_usable")):
		return false
	return is_variant_texture(art.get(&"atlas") as Texture2D)


static func variant_appearance(original: Resource) -> Resource:
	if original == null:
		return null
	if original.resource_path == WALKER_APPEARANCE_PATH:
		return _walker
	return _runner if original.resource_path == RUNNER_APPEARANCE_PATH else null


# ------------------------------------------------------------------- rows --

static func sanitize_row(value: Variant) -> int:
	# A request's `variant_row`: 0..VARIANT_COUNT-1, else NONE.
	if not (value is int) or not is_index(int(value)):
		return NONE
	return int(value)


static func row_count(texture_height: float) -> int:
	# Whole ROW_HEIGHT rows of the sheet, bounded by VARIANT_COUNT.
	if not is_finite(texture_height) or texture_height < float(ROW_HEIGHT):
		return 0
	return mini(VARIANT_COUNT, int(floorf(texture_height / float(ROW_HEIGHT))))


static func row_offset(row: int) -> int:
	# Texel offset of a validated row (0 for anything invalid).
	return row * ROW_HEIGHT if is_index(row) else 0
