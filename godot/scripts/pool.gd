extends Node3D
## Pool geometry, rebuilt from the numbers in assets/world.usda (Godot can't import USD):
##   50 m along world x  -> Godot Z extent
##   25 m along world y  -> Godot X extent
##   floor  z = -2.134   -> Godot y = -2.134
##   water  z =  0       -> Godot y =  0
##   deck   z = +0.305   -> Godot y = +0.305
## Centered on the world origin. Interior surfaces are single-sided quads facing
## inward (visible from inside the pool), plus a simple deck ring around the top.
##
## Pool_Texture.png is not a tiling texture: it is a UV atlas (two wall strips with
## lane-end targets on top, the floor lane grid at the bottom). Each surface samples
## its region of the atlas via uv1_scale/uv1_offset, matching how the USD pool model
## uses it.

const TEXTURE_PATH := "res://assets/Pool_Texture.png"

# Atlas regions in normalized UV (x, y, w, h), measured from the 1024x1024 PNG.
const UV_LONG_WALL := Rect2(0.0, 0.0, 1.0, 0.222)     # strip with 17 lane targets
const UV_SHORT_WALL := Rect2(0.0, 0.235, 1.0, 0.235)  # strip with 8 lane targets
const UV_FLOOR := Rect2(0.02, 0.495, 0.96, 0.425)     # floor lane grid

@export var length_x_world: float = 50.0   ## along world x (Godot Z)
@export var width_y_world: float = 25.0    ## along world y (Godot X)
@export var depth: float = 2.134
@export var deck_height: float = 0.305
@export var deck_width: float = 4.0
## Tint multiplied onto the (white/black) tile texture. Also the fallback color.
@export var tile_tint: Color = Color(0.7, 0.85, 0.95)
@export var water_color: Color = Color(0.35, 0.65, 0.8, 0.3)

var tile_texture: Texture2D

## Material hooks for the underwater look (scripts/underwater_env.gd sets them before
## the pool is built). tile_material_hook(region, texture, tint) -> Material and
## water_material_hook() -> Material replace the plain materials below.
static var tile_material_hook: Callable
static var water_material_hook: Callable


func _ready() -> void:
	tile_texture = _load_tile_texture()
	_build()


func _build() -> void:
	var hx := width_y_world * 0.5    # Godot X half extent
	var hz := length_x_world * 0.5   # Godot Z half extent
	var wall_h := depth + deck_height
	var wall_cy := (deck_height - depth) * 0.5

	# Floor: PlaneMesh faces +Y. Rotate 90 deg so the atlas' long axis runs along Godot Z.
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(length_x_world, width_y_world)
	_add_mesh("Floor", floor_mesh, _tile_material(UV_FLOOR),
		Vector3(0, -depth, 0), Vector3(0, 90, 0))

	# Walls: QuadMesh faces +Z; rotate so each faces the pool interior.
	var long_wall := QuadMesh.new()
	long_wall.size = Vector2(length_x_world, wall_h)
	var short_wall := QuadMesh.new()
	short_wall.size = Vector2(width_y_world, wall_h)
	var long_mat := _tile_material(UV_LONG_WALL)
	var short_mat := _tile_material(UV_SHORT_WALL)
	_add_mesh("WallWest", long_wall, long_mat, Vector3(-hx, wall_cy, 0), Vector3(0, 90, 0))   # world +y side
	_add_mesh("WallEast", long_wall, long_mat, Vector3(hx, wall_cy, 0), Vector3(0, -90, 0))   # world -y side
	_add_mesh("WallNorth", short_wall, short_mat, Vector3(0, wall_cy, -hz), Vector3.ZERO)     # world +x end
	_add_mesh("WallSouth", short_wall, short_mat, Vector3(0, wall_cy, hz), Vector3(0, 180, 0)) # world -x end

	# Deck ring (top at deck_height).
	var deck_mat := StandardMaterial3D.new()
	deck_mat.albedo_color = Color(0.82, 0.82, 0.8)
	deck_mat.roughness = 0.9
	var t := 0.3
	var dy := deck_height - t * 0.5
	var long_deck := BoxMesh.new()
	long_deck.size = Vector3(deck_width, t, length_x_world + 2.0 * deck_width)
	var short_deck := BoxMesh.new()
	short_deck.size = Vector3(width_y_world, t, deck_width)
	_add_mesh("DeckWest", long_deck, deck_mat, Vector3(-hx - deck_width * 0.5, dy, 0), Vector3.ZERO)
	_add_mesh("DeckEast", long_deck, deck_mat, Vector3(hx + deck_width * 0.5, dy, 0), Vector3.ZERO)
	_add_mesh("DeckNorth", short_deck, deck_mat, Vector3(0, dy, -hz - deck_width * 0.5), Vector3.ZERO)
	_add_mesh("DeckSouth", short_deck, deck_mat, Vector3(0, dy, hz + deck_width * 0.5), Vector3.ZERO)

	# Water surface at y=0, semi-transparent, visible from both sides.
	var water_mesh := PlaneMesh.new()
	water_mesh.size = Vector2(width_y_world, length_x_world)
	var water_mat: Material
	if water_material_hook.is_valid():
		water_mat = water_material_hook.call()
	else:
		var plain := StandardMaterial3D.new()
		plain.albedo_color = water_color
		plain.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		plain.cull_mode = BaseMaterial3D.CULL_DISABLED
		plain.roughness = 0.15
		plain.metallic_specular = 0.6
		water_mat = plain
	var water := _add_mesh("WaterSurface", water_mesh, water_mat, Vector3.ZERO, Vector3.ZERO)
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _add_mesh(node_name: String, mesh: Mesh, mat: Material, pos: Vector3, rot_deg: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	mi.rotation_degrees = rot_deg
	add_child(mi)
	return mi


func _tile_material(region: Rect2) -> Material:
	if tile_material_hook.is_valid():
		return tile_material_hook.call(region, tile_texture, tile_tint)
	var m := StandardMaterial3D.new()
	m.albedo_color = tile_tint
	m.roughness = 0.6
	if tile_texture != null:
		m.albedo_texture = tile_texture
		m.uv1_scale = Vector3(region.size.x, region.size.y, 1.0)
		m.uv1_offset = Vector3(region.position.x, region.position.y, 0.0)
		m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
		m.texture_repeat = false
	return m


## Loads the PNG straight from disk when running from the project folder, so a
## fresh clone works even before the editor has imported anything into .godot/.
## Falls back to the imported resource (exported builds), then to a plain color.
func _load_tile_texture() -> Texture2D:
	if FileAccess.file_exists(TEXTURE_PATH):
		var bytes := FileAccess.get_file_as_bytes(TEXTURE_PATH)
		var img := Image.new()
		if bytes.size() > 8 and img.load_png_from_buffer(bytes) == OK:
			img.generate_mipmaps()
			return ImageTexture.create_from_image(img)
	if ResourceLoader.exists(TEXTURE_PATH):
		var tex := load(TEXTURE_PATH) as Texture2D
		if tex != null:
			return tex
	push_warning("[pool] %s missing or not a PNG (git-lfs pointer?); using plain tile color" % TEXTURE_PATH)
	return null
