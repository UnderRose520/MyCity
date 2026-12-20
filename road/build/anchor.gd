extends RefCounted
## 锚点：工具吸附结果，也是施工方案的起止点。见 docs/road/04 §3.2。

enum Kind { FREE, NODE, SEGMENT }

var kind := Kind.FREE
var pos := Vector3.ZERO
var node := 0
var seg := 0
var t := 0.0
## 吸附到路段或节点时的参考方向（水平单位向量，可能为零）。
var dir := Vector3.ZERO
## 吸附说明，用于界面显示：""、"node"、"segment"、"angle"、"length"、"guide"、"guide2"。
var hint := ""
## 导向线（用于绘制）：每项 [起点, 终点]。
var guides: Array = []


static func free_at(p: Vector3) -> RefCounted:
	var a = load("res://road/build/anchor.gd").new()
	a.pos = p
	return a


func copy() -> RefCounted:
	var a = get_script().new()
	a.kind = kind
	a.pos = pos
	a.node = node
	a.seg = seg
	a.t = t
	a.dir = dir
	a.hint = hint
	a.guides = guides.duplicate()
	return a


func same_place(other) -> bool:
	if other == null:
		return false
	if kind == Kind.NODE and other.kind == Kind.NODE:
		return node == other.node
	return Vector2(pos.x - other.pos.x, pos.z - other.pos.z).length() < 0.5 and absf(pos.y - other.pos.y) < 0.5
