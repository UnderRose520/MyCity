extends RefCounted
## 施工输入与结果。见 docs/road/01“数据流”、04 §3。

const Anchor = preload("res://road/build/anchor.gd")

enum Mode { STRAIGHT, CURVE, FREEFORM, COMPLEX, ARC }

## ---- 输入
var profile: StringName = &"road_small"
var elev_mode: StringName = &"auto"
var mode := Mode.STRAIGHT
var start: Anchor
var end: Anchor
## 曲线模式的折点（世界坐标）
var elbow := Vector3.ZERO
var has_elbow := false
var exit_handle := Vector3.ZERO
var center := Vector3.ZERO
var radius := 0.0
var sweep := 0.0
## 自由曲线的起始方向（水平单位向量，零表示无）
var start_dir := Vector3.ZERO
var anarchy := false
## 平行路参数（E-05）。companion_start 为连续画时副路已有的起点锚点（可为 null）。
var parallel := false
var parallel_gap := 2.0
var parallel_reverse := true
var parallel_dy := 0.0
var companion_start: Anchor
var companion_end_node := 0
var companion_end_dir := Vector3.ZERO
var companion_segments := PackedInt32Array()

## ---- 结果
var p0 := Vector3.ZERO
var p1 := Vector3.ZERO
var p2 := Vector3.ZERO
var p3 := Vector3.ZERO
var ok := false
## 错误码（阻止建造）与警告码（无政府模式下的提示）
var errors: Array = []
var warnings: Array = []
var length := 0.0
var max_grade := 0.0
var grade := 0.0
## 新路与起点处已有道路的最小夹角（度），没有已有道路时为 -1
var start_angle := -1.0
var new_segments := PackedInt32Array()
var new_nodes := PackedInt32Array()
var end_node := 0
var end_dir := Vector3.ZERO
var dirty_nodes := PackedInt32Array()
var dirty_segments := PackedInt32Array()


func add_error(code: String) -> void:
	if anarchy and code in ["slope", "angle", "overlap", "clearance"]:
		if not warnings.has(code):
			warnings.append(code)
	elif not errors.has(code):
		errors.append(code)
