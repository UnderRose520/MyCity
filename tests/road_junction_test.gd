extends "res://tests/road_check.gd"
## 路口几何：分类、裁切、多边形有效性，含随机扫描。见 docs/road/03 §2。

const Network = preload("res://road/core/network.gd")
const Junction = preload("res://road/core/junction.gd")
const Catalog = preload("res://road/core/catalog.gd")


## 以原点为中心，按给定角度（度）和资源放射出若干路段。
func star(angles: Array, profiles: Array, length := 120.0, height := 0.0) -> Network:
	var net := Network.new()
	net.begin("star")
	var c := net.add_node(Vector3(0, height, 0))
	for i in angles.size():
		var d := Vector3(cos(deg_to_rad(angles[i])), 0, sin(deg_to_rad(angles[i])))
		var o := net.add_node(d * length + Vector3(0, height, 0))
		# 交替起止方向，覆盖“路段终点在路口”的情况
		if i % 2 == 0:
			net.add_straight(c, o, profiles[i % profiles.size()])
		else:
			net.add_straight(o, c, profiles[i % profiles.size()])
	net.commit()
	return net


func polygon_ok(poly: PackedVector3Array) -> bool:
	if poly.size() < 3:
		return false
	for p in poly:
		if not p.is_finite():
			return false
	var idx := Junction.triangulate(poly)
	if idx.is_empty():
		return false
	for t in range(0, idx.size(), 3):
		var a := poly[idx[t]]
		var b := poly[idx[t + 1]]
		var c := poly[idx[t + 2]]
		if (b - a).cross(c - a).y > 1e-6:   # Godot 正面为顺时针，法向 (c-a)×(b-a) 朝上
			return false
	return true


func _cases() -> void:
	# 十字：四端裁切都等于半宽 + 转角余量
	var net := star([0, 90, 180, 270], [&"road_small"])
	var sh := net.shape(1)
	check(sh.kind == Junction.Kind.JUNCTION, "cross kind")
	for e in sh.ends:
		check(near(e.trim, 8.0 + 6.0, 0.15), "cross trim %.2f" % e.trim)
	check(polygon_ok(sh.outer) and polygon_ok(sh.inner), "cross polygons")
	check(sh.strips.size() == 4, "cross strips")

	# T 字
	net = star([0, 90, 180], [&"road_small"])
	sh = net.shape(1)
	check(sh.kind == Junction.Kind.JUNCTION, "T kind")
	for e in sh.ends:
		check(near(e.trim, 14.0, 0.15), "T trim %.2f" % e.trim)
	check(polygon_ok(sh.outer) and polygon_ok(sh.inner), "T polygons")

	# 不同宽度的 T：窄路接宽路，窄路裁到宽路半宽
	net = star([0, 90, 180], [&"road_large", &"road_small", &"road_large"])
	sh = net.shape(1)
	for e in sh.ends:
		var want := 20.0 + 6.0 if net.segments[e.seg].profile == &"road_small" else 8.0 + 10.0
		check(near(e.trim, want, 0.2), "wide T trim %.2f want %.2f" % [e.trim, want])

	# 中间节点
	net = star([0, 180], [&"road_small"])
	sh = net.shape(1)
	check(sh.kind == Junction.Kind.MIDDLE, "middle kind")
	check(not sh.has_mesh(), "middle has no mesh")
	for e in sh.ends:
		check(e.trim == 0.0, "middle trim zero")

	# 变宽
	net = star([0, 180], [&"road_small", &"road_medium"])
	sh = net.shape(1)
	check(sh.kind == Junction.Kind.TRANSITION, "transition kind")
	check(polygon_ok(sh.outer), "transition polygon")

	# 折点
	net = star([0, 90], [&"road_small"])
	sh = net.shape(1)
	check(sh.kind == Junction.Kind.BEND, "bend kind")
	check(polygon_ok(sh.outer) and polygon_ok(sh.inner), "bend polygons")

	# 端头
	net = star([0], [&"road_small"])
	sh = net.shape(1)
	check(sh.kind == Junction.Kind.END, "end kind")
	check(polygon_ok(sh.outer) and polygon_ok(sh.inner), "end cap polygons")
	check(sh.strips.size() == 1 and sh.strips[0].outer.size() == 13, "end cap strip")

	# 斜交、Y、五岔，含高架高度
	for angles in [[0, 60, 180, 240], [0, 135, 225], [0, 72, 144, 216, 288], [10, 40, 190, 300]]:
		net = star(angles, [&"road_medium", &"road_small", &"highway"], 120.0, 12.0)
		sh = net.shape(1)
		check(polygon_ok(sh.outer), "polygon outer %s" % str(angles))
		check(polygon_ok(sh.inner), "polygon inner %s" % str(angles))

	# 随机扫描
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261220
	var profiles := Catalog.ORDER
	var bad := 0
	var infeasible := 0
	var total := 0
	for k in 300:
		var n := rng.randi_range(1, 6)
		var angles := []
		var base := rng.randf_range(0, 360)
		var gap := 360.0 / n
		for i in n:
			angles.append(base + gap * i + rng.randf_range(-0.3, 0.3) * gap)
		var profs := []
		for i in n:
			profs.append(profiles[rng.randi_range(0, profiles.size() - 1)])
		net = star(angles, profs, rng.randf_range(40, 200), rng.randf_range(0, 20))
		sh = net.shape(1)
		total += 1
		var ok := true
		var saturated := false
		for e in sh.ends:
			ok = ok and e.trim >= 0.0 and e.trim <= e.max_trim + 1e-4
			saturated = saturated or e.trim >= e.max_trim - 1e-4
		if sh.has_mesh():
			if sh.ok:
				ok = ok and polygon_ok(sh.outer) and polygon_ok(sh.inner)
			elif saturated:
				infeasible += 1   # 路段太短，校验层拒绝建造
			else:
				ok = false
		if not ok:
			bad += 1
			if bad <= 3:
				push_warning("random junction failed: %s %s" % [str(angles), str(profs)])
	check(bad == 0, "random junctions %d/%d valid" % [total - bad, total])
	check(infeasible <= total / 20, "infeasible junctions %d/%d" % [infeasible, total])
	print("random junctions: %d valid, %d infeasible (too short)" % [total - bad - infeasible, infeasible])
