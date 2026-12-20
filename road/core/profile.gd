extends RefCounted
## 道路资源：横断面部件、车道、限制参数。见 docs/road/05。

var id: StringName
var name := ""
var category := "road"
var oneway := false
## 部件：Array[Dictionary]，每项 {kind:String, x0:float, x1:float, h:float}，从左到右。
var parts: Array = []
## 车道：Array[Dictionary]，每项 {x:float, w:float, dir:int, type:String}。
var lanes: Array = []
var max_slope := 0.25
var min_length := 8.0
var max_segment_length := 96.0
var min_angle := 30.0
var corner_radius := 6.0
var transition_length := 8.0
var speed := 50.0
var deck_thickness := 1.2
var color := Color("6f7782")

## 派生值
var left_edge := 0.0
var right_edge := 0.0
var inner_left := 0.0
var inner_right := 0.0


func setup(data: Dictionary) -> void:
	id = StringName(data.id)
	for key in data:
		if key != "id":
			set(key, data[key])
	_derive()


func _derive() -> void:
	left_edge = INF
	right_edge = -INF
	inner_left = INF
	inner_right = -INF
	for part in parts:
		left_edge = minf(left_edge, part.x0)
		right_edge = maxf(right_edge, part.x1)
		if part.kind == "asphalt":
			inner_left = minf(inner_left, part.x0)
			inner_right = maxf(inner_right, part.x1)
	if inner_left == INF:
		inner_left = left_edge
		inner_right = right_edge


func width() -> float:
	return right_edge - left_edge


func half_width() -> float:
	return maxf(-left_edge, right_edge)


func has_barrier() -> bool:
	for part in parts:
		if part.kind == "barrier":
			return true
	return false


## 部件检查：首尾相接、不重叠；车道落在沥青内。返回问题描述数组。
func problems() -> Array:
	var out := []
	if parts.is_empty():
		out.append("no parts")
		return out
	for i in range(1, parts.size()):
		if absf(parts[i].x0 - parts[i - 1].x1) > 1e-4:
			out.append("gap between parts %d and %d" % [i - 1, i])
	for part in parts:
		if part.x1 <= part.x0:
			out.append("empty part")
	for lane in lanes:
		var inside := false
		for part in parts:
			if part.kind == "asphalt" and lane.x - lane.w * 0.5 >= part.x0 - 1e-4 and lane.x + lane.w * 0.5 <= part.x1 + 1e-4:
				inside = true
		if not inside:
			out.append("lane at %.2f outside asphalt" % lane.x)
		if oneway and lane.dir != 1:
			out.append("oneway profile with reverse lane")
	return out
