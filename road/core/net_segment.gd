extends RefCounted
## 路网路段：两节点之间的三次贝塞尔。见 docs/road/02“路段”。

const MODES := [&"auto", &"ground", &"elevated", &"bridge", &"slope", &"tunnel"]

var id := 0
var a := 0
var b := 0
## P1 = a.pos + ha
var ha := Vector3.ZERO
## P2 = b.pos + hb
var hb := Vector3.ZERO
var profile: StringName = &"road_small"
## 形态覆盖：&"auto" | &"ground" | &"elevated" | &"bridge" | &"slope" | &"tunnel"。见 02、03 §3.1。
var mode: StringName = &"auto"


func clone() -> RefCounted:
	var c = get_script().new()
	c.id = id
	c.a = a
	c.b = b
	c.ha = ha
	c.hb = hb
	c.profile = profile
	c.mode = mode
	return c


func other(node_id: int) -> int:
	return b if node_id == a else a


func to_data() -> Dictionary:
	var d := {"id": id, "a": a, "b": b, "ha": [ha.x, ha.y, ha.z], "hb": [hb.x, hb.y, hb.z], "profile": String(profile)}
	if mode != &"auto":
		d.mode = String(mode)
	return d
