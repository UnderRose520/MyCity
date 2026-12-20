extends RefCounted
## 路网节点。见 docs/road/02“节点”。

var id := 0
var pos := Vector3.ZERO
## 邻接路段 id，由 network 维护，不存档。
var segments := PackedInt32Array()
var flags := 0
var overrides: Dictionary = {}


func clone() -> RefCounted:
	var c = get_script().new()
	c.id = id
	c.pos = pos
	c.segments = segments.duplicate()
	c.flags = flags
	c.overrides = overrides.duplicate(true)
	return c


func to_data() -> Dictionary:
	var d := {"id": id, "p": [pos.x, pos.y, pos.z]}
	if flags != 0:
		d.flags = flags
	if not overrides.is_empty():
		d.overrides = overrides.duplicate(true)
	return d
