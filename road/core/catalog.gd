extends RefCounted
## 内置道路资源目录。见 docs/road/05 §2。新增资源只改这里。

const Profile = preload("res://road/core/profile.gd")

const ORDER := [&"road_small", &"road_medium", &"road_large", &"oneway_small", &"highway_4", &"highway", &"highway_2", &"ramp"]

static var _cache: Dictionary = {}


static func _part(kind: String, x0: float, x1: float, h := 0.0) -> Dictionary:
	return {"kind": kind, "x0": x0, "x1": x1, "h": h}


static func _lane(x: float, w: float, dir: int) -> Dictionary:
	return {"x": x, "w": w, "dir": dir, "type": "car"}


static func _data() -> Array:
	const C := 0.2   # 路缘/人行道抬高
	const B := 0.9   # 护栏高度
	return [
		{"id": "road_small", "name": "双车道道路", "category": "road", "oneway": false,
			"parts": [_part("sidewalk", -8, -5, C), _part("asphalt", -5, 5), _part("sidewalk", 5, 8, C)],
			"lanes": [_lane(-1.75, 3.5, -1), _lane(1.75, 3.5, 1)],
			"max_slope": 0.25, "min_length": 8.0, "min_angle": 30.0, "corner_radius": 6.0, "speed": 40.0},
		{"id": "road_medium", "name": "四车道道路", "category": "road", "oneway": false,
			"parts": [_part("sidewalk", -12, -9, C), _part("asphalt", -9, 9), _part("sidewalk", 9, 12, C)],
			"lanes": [_lane(-5.25, 3.5, -1), _lane(-1.75, 3.5, -1), _lane(1.75, 3.5, 1), _lane(5.25, 3.5, 1)],
			"max_slope": 0.25, "min_length": 10.0, "min_angle": 30.0, "corner_radius": 8.0, "speed": 50.0},
		{"id": "road_large", "name": "六车道大道", "category": "road", "oneway": false,
			"parts": [_part("sidewalk", -20, -16, C), _part("asphalt", -16, -3), _part("median", -3, 3, C),
				_part("asphalt", 3, 16), _part("sidewalk", 16, 20, C)],
			"lanes": [_lane(-12.25, 3.5, -1), _lane(-8.75, 3.5, -1), _lane(-5.25, 3.5, -1),
				_lane(5.25, 3.5, 1), _lane(8.75, 3.5, 1), _lane(12.25, 3.5, 1)],
			"max_slope": 0.25, "min_length": 12.0, "min_angle": 30.0, "corner_radius": 10.0, "speed": 60.0},
		{"id": "oneway_small", "name": "双车道单行道", "category": "road", "oneway": true,
			"parts": [_part("sidewalk", -8, -5, C), _part("asphalt", -5, 5), _part("sidewalk", 5, 8, C)],
			"lanes": [_lane(-1.75, 3.5, 1), _lane(1.75, 3.5, 1)],
			"max_slope": 0.25, "min_length": 8.0, "min_angle": 30.0, "corner_radius": 6.0, "speed": 40.0},
		{"id": "highway_4", "name": "四车道高速", "category": "highway", "oneway": true,
			"parts": [_part("barrier", -10, -9.5, B), _part("asphalt", -9.5, 9.5), _part("barrier", 9.5, 10, B)],
			"lanes": [_lane(-6.5, 3.75, 1), _lane(-2.75, 3.75, 1), _lane(1.0, 3.75, 1), _lane(4.75, 3.75, 1)],
			"max_slope": 0.20, "min_length": 12.0, "min_angle": 10.0, "corner_radius": 3.0, "transition_length": 16.0, "speed": 100.0,
			"color": Color("5d6570")},
		{"id": "highway", "name": "三车道高速", "category": "highway", "oneway": true,
			"parts": [_part("barrier", -8, -7.5, B), _part("asphalt", -7.5, 7.5), _part("barrier", 7.5, 8, B)],
			"lanes": [_lane(-4.625, 3.75, 1), _lane(-0.875, 3.75, 1), _lane(2.875, 3.75, 1)],
			"max_slope": 0.20, "min_length": 12.0, "min_angle": 10.0, "corner_radius": 3.0, "transition_length": 16.0, "speed": 100.0,
			"color": Color("5d6570")},
		{"id": "highway_2", "name": "两车道高速", "category": "highway", "oneway": true,
			"parts": [_part("barrier", -6, -5.5, B), _part("asphalt", -5.5, 5.5), _part("barrier", 5.5, 6, B)],
			"lanes": [_lane(-2.625, 3.75, 1), _lane(1.125, 3.75, 1)],
			"max_slope": 0.20, "min_length": 12.0, "min_angle": 10.0, "corner_radius": 3.0, "transition_length": 16.0, "speed": 100.0,
			"color": Color("5d6570")},
		{"id": "ramp", "name": "单车道匝道", "category": "highway", "oneway": true,
			"parts": [_part("barrier", -4, -3.5, B), _part("asphalt", -3.5, 3.5), _part("barrier", 3.5, 4, B)],
			"lanes": [_lane(-0.625, 3.75, 1)],
			"max_slope": 0.20, "min_length": 8.0, "min_angle": 10.0, "corner_radius": 3.0, "transition_length": 12.0, "speed": 60.0,
			"color": Color("5d6570")},
	]


static func _ensure() -> void:
	if not _cache.is_empty():
		return
	for data in _data():
		var p := Profile.new()
		p.setup(data)
		_cache[p.id] = p


static func has(id: StringName) -> bool:
	_ensure()
	return _cache.has(id)


static func get_profile(id: StringName) -> Profile:
	_ensure()
	return _cache.get(id)


static func all() -> Array:
	_ensure()
	var out := []
	for id in ORDER:
		out.append(_cache[id])
	return out
