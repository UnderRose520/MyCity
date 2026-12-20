extends RefCounted
## 路网路段：两节点之间的三次贝塞尔。见 docs/road/02“路段”。

var id := 0
var a := 0
var b := 0
## P1 = a.pos + ha
var ha := Vector3.ZERO
## P2 = b.pos + hb
var hb := Vector3.ZERO
var profile: StringName = &"road_small"


func clone() -> RefCounted:
	var c = get_script().new()
	c.id = id
	c.a = a
	c.b = b
	c.ha = ha
	c.hb = hb
	c.profile = profile
	return c


func other(node_id: int) -> int:
	return b if node_id == a else a


func to_data() -> Dictionary:
	return {"id": id, "a": a, "b": b, "ha": [ha.x, ha.y, ha.z], "hb": [hb.x, hb.y, hb.z], "profile": String(profile)}
