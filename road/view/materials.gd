extends RefCounted
## 材质与配色。gl_compatibility 渲染器下可用。

const ASPHALT := Color("4a5058")
const ASPHALT_HIGHWAY := Color("434950")
const SIDEWALK := Color("b9b4aa")
const CURB := Color("cfcac0")
const MEDIAN := Color("6f8f55")
const BARRIER := Color("c9ccd0")
const CONCRETE := Color("a9adb2")
const DECK_SIDE := Color("b8bcc1")
const BRIDGE_STEEL := Color("6f7a85")
const BRIDGE_ARCH := Color("d6dde3")
const TUNNEL_WALL := Color("59606a")
const TUNNEL_DARK := Color("1f242b")
const EMBANKMENT := Color("8d8a7c")
const WHITE := Color("eef0f2")
const YELLOW := Color("f2c230")
const GHOST_OK := Color(0.35, 0.75, 1.0, 0.55)
const GHOST_BAD := Color(1.0, 0.3, 0.25, 0.6)
const HIGHLIGHT_DEL := Color(1.0, 0.25, 0.2, 0.5)
const HIGHLIGHT_UP := Color(0.3, 1.0, 0.5, 0.45)

static var _lit: StandardMaterial3D
static var _mark: StandardMaterial3D
static var _ghosts: Dictionary = {}


static func part_color(kind: String, highway := false) -> Color:
	match kind:
		"asphalt":
			return ASPHALT_HIGHWAY if highway else ASPHALT
		"sidewalk":
			return SIDEWALK
		"median":
			return MEDIAN
		"barrier":
			return BARRIER
	return CONCRETE


static func lit() -> StandardMaterial3D:
	if _lit == null:
		_lit = StandardMaterial3D.new()
		_lit.vertex_color_use_as_albedo = true
		_lit.roughness = 0.92
		_lit.metallic_specular = 0.2
	return _lit


static func mark() -> StandardMaterial3D:
	if _mark == null:
		_mark = StandardMaterial3D.new()
		_mark.vertex_color_use_as_albedo = true
		_mark.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_mark.render_priority = 1
	return _mark


## 半透明覆盖材质（幽灵、悬停高亮）。颜色直接取 tint，忽略顶点色。
static func ghost(tint: Color) -> StandardMaterial3D:
	var key := tint.to_html()
	if not _ghosts.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = tint
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.no_depth_test = false
		m.render_priority = 2
		_ghosts[key] = m
	return _ghosts[key]
