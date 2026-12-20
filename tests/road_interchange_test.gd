extends "res://tests/road_check.gd"
## E-07 验收：不调用任何专用立交求解器，纯用通用工具（Planner、平行路、环岛）
## 手工搭出四座完整立交：喇叭、苜蓿叶、四层定向、环岛立交，并验证全向车道可达性与不变量。

const Network = preload("res://road/core/network.gd")
const Lanes = preload("res://road/core/lanes.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
const Roundabout = preload("res://road/build/roundabout.gd")
const Mesher = preload("res://road/view/mesher.gd")


static func _anchor(net, p: Vector3) -> Anchor:
	for nid in net.nodes_near(p, 1.5):
		if absf(net.nodes[nid].pos.y - p.y) < 0.6:
			var a := Anchor.new()
			a.kind = Anchor.Kind.NODE
			a.node = nid
			a.pos = net.nodes[nid].pos
			return a
	for sid in net.segments_near(p, 1.5):
		var c: Vector3 = net.lut(sid).closest(p)
		if c.y < 1.0 and absf(net.lut(sid).at_t(c.x).y - p.y) < 0.6:
			var a := Anchor.new()
			a.kind = Anchor.Kind.SEGMENT
			a.seg = sid
			a.t = c.x
			a.pos = net.lut(sid).at_t(c.x)
			return a
	return Anchor.free_at(p)


func build_road(net, a: Vector3, b: Vector3, profile: StringName, elbow := Vector3(INF, 0, 0), parallel := false, gap := 4.0) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.start = _anchor(net, a)
	p.end = _anchor(net, b)
	p.parallel = parallel
	p.parallel_gap = gap
	if elbow.x < INF:
		p.mode = Plan.Mode.CURVE
		p.elbow = elbow
		p.has_elbow = true
	var ok := Planner.build(net, p)
	check(ok, "road %s->%s (%s) err=%s" % [a, b, profile, str(p.errors)])
	return p


static func _seg_at(net, p: Vector3) -> int:
	for nid in net.nodes_near(p, 2.0):
		if absf(net.nodes[nid].pos.y - p.y) < 1.0 and not net.nodes[nid].segments.is_empty():
			return net.nodes[nid].segments[0]
	return 0


func _check_matrix(net, label: String, ins: Dictionary, outs: Dictionary) -> void:
	var total := 0
	var reached := 0
	for fk in ins:
		for tk in outs:
			if fk == tk:
				continue
			total += 1
			var r := Lanes.find_route(net, ins[fk], outs[tk], 1)
			if not r.is_empty():
				reached += 1
			else:
				push_warning("%s missing route %s -> %s" % [label, fk, tk])
	check(reached == total, "%s lane reachability %d/%d" % [label, reached, total])


func _cases() -> void:
	_test_trumpet()
	_test_cloverleaf()
	_test_stack_4level()
	_test_roundabout_interchange()


func build_free(net, a: Vector3, b: Vector3, profile: StringName, start_dir: Vector3) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.mode = Plan.Mode.FREEFORM
	p.start = _anchor(net, a)
	p.end = _anchor(net, b)
	p.start_dir = start_dir
	var ok := Planner.build(net, p)
	check(ok, "free %s->%s (%s) err=%s" % [a, b, profile, str(p.errors)])
	return p


func _test_trumpet() -> void:
	var net := Network.new()
	# 东西向主线（平行双向 3 车道高速，y = 0，东行 z=+10，西行 z=-10）
	build_road(net, Vector3(-340, 0, 10), Vector3(340, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0)
	# 南向支线（平行双向 2 车道高速，y = 0，北行 x=+10，南行 x=-10）
	build_road(net, Vector3(10, 0, 340), Vector3(10, 0, 160), &"highway_2", Vector3(INF, 0, 0), true, 8.0)
	# 右转 W -> S（东行直接右出进南行）
	build_road(net, Vector3(-220, 0, 10), Vector3(-10, 0, 220), &"ramp", Vector3(-90, 0, 90))
	# 右转 S -> E（北行直接右出进东行）
	build_road(net, Vector3(10, 0, 220), Vector3(220, 0, 10), &"ramp", Vector3(90, 0, 90))
	# 喇叭型立交：S->W 位于东北象限内圈 270° 环道（12 m -> 0 m 汇入西行），E->S 绕环道外侧跨主线进南行
	# 左转 S -> W（北行沿 x=+10 爬升至 12 m 跨主线，东北象限 270° 环道降回 0 m 汇入西行 x=+60）
	build_road(net, Vector3(10, 0, 160), Vector3(10, 12, 50), &"ramp")
	build_road(net, Vector3(10, 12, 50), Vector3(10, 12, -55), &"ramp")
	var lp1 := build_road(net, Vector3(10, 12, -55), Vector3(80, 9, -125), &"ramp", Vector3(10, 10.5, -125))
	var lp2 := build_free(net, Vector3(80, 9, -125), Vector3(145, 5, -60), &"ramp", lp1.end_dir)
	build_road(net, Vector3(145, 5, -60), Vector3(60, 0, -10), &"ramp", Vector3(135, 2, -32))
	# 左转 E -> S（西行 x=+270 外侧分出，绕东北环道外缘升至 12 m，沿 x=-10 跨主线降入南行）
	build_road(net, Vector3(270, 0, -10), Vector3(165, 10, -175), &"ramp", Vector3(220, 5, -105))
	build_road(net, Vector3(165, 10, -175), Vector3(-10, 12, -65), &"ramp", Vector3(25, 12, -205))
	build_road(net, Vector3(-10, 12, -65), Vector3(-10, 12, 50), &"ramp")
	build_road(net, Vector3(-10, 12, 50), Vector3(-10, 0, 160), &"ramp")

	check(net.check().is_empty(), "Trumpet invariants " + str(net.check()))
	_check_matrix(net, "Trumpet",
		{"W": _seg_at(net, Vector3(-340, 0, 10)), "E": _seg_at(net, Vector3(340, 0, -10)), "S": _seg_at(net, Vector3(10, 0, 340))},
		{"E": _seg_at(net, Vector3(340, 0, 10)), "W": _seg_at(net, Vector3(-340, 0, -10)), "S": _seg_at(net, Vector3(-10, 0, 340))})


func _rot90(v: Vector3, k: int) -> Vector3:
	var p := v
	for _i in k:
		p = Vector3(-p.z, p.y, p.x)
	return p


func _test_cloverleaf() -> void:
	var net := Network.new()
	# 东西地面双幅高速（y=0），南北高架双幅高速（y=12）
	build_road(net, Vector3(-380, 0, 10), Vector3(380, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0)
	build_road(net, Vector3(-10, 12, -380), Vector3(-10, 12, 380), &"highway", Vector3(INF, 0, 0), true, 4.0)
	# 4 条外圈右转匝道
	for k in 4:
		var y0 := 0.0 if k % 2 == 0 else 12.0
		var y1 := 12.0 - y0
		build_road(net,
			_rot90(Vector3(-310, y0, 10), k),
			_rot90(Vector3(-10, y1, 310), k),
			&"ramp",
			_rot90(Vector3(-175, 6.0, 175), k))
	# 4 条内圈 270° 环道（用自由曲线圆弧连续画，平滑无折角）
	for k in 4:
		var y0 := 0.0 if k % 2 == 0 else 12.0
		var y1 := 12.0 - y0
		var p_a := _rot90(Vector3(65, y0, 10), k)
		var p_b := _rot90(Vector3(145, lerpf(y0, y1, 0.33), 85), k)
		var p_c := _rot90(Vector3(85, lerpf(y0, y1, 0.67), 145), k)
		var p_d := _rot90(Vector3(10, y1, 65), k)
		var s1 := build_road(net, p_a, p_b, &"ramp", _rot90(Vector3(145, lerpf(y0, y1, 0.16), 42), k))
		var s2 := build_free(net, p_b, p_c, &"ramp", s1.end_dir)
		build_road(net, p_c, p_d, &"ramp", _rot90(Vector3(42, lerpf(y0, y1, 0.84), 145), k))

	check(net.check().is_empty(), "Cloverleaf invariants " + str(net.check()))
	_check_matrix(net, "Cloverleaf",
		{"W": _seg_at(net, Vector3(-380, 0, 10)), "E": _seg_at(net, Vector3(380, 0, -10)),
		 "N": _seg_at(net, Vector3(-10, 12, -380)), "S": _seg_at(net, Vector3(10, 12, 380))},
		{"E": _seg_at(net, Vector3(380, 0, 10)), "W": _seg_at(net, Vector3(-380, 0, -10)),
		 "S": _seg_at(net, Vector3(-10, 12, 380)), "N": _seg_at(net, Vector3(10, 12, -380))})


func _test_stack_4level() -> void:
	var net := Network.new()
	# 四层定向：L1 东西 0 m，L2 南北 12 m，L3 两条左转 24 m，L4 两条左转 36 m
	build_road(net, Vector3(-440, 0, 10), Vector3(440, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0)
	build_road(net, Vector3(-10, 12, -440), Vector3(-10, 12, 440), &"highway", Vector3(INF, 0, 0), true, 4.0)
	# 4 条外圈右转
	for k in 4:
		var y0 := 0.0 if k % 2 == 0 else 12.0
		var y1 := 12.0 - y0
		build_road(net,
			_rot90(Vector3(-370, y0, 10), k),
			_rot90(Vector3(-10, y1, 370), k),
			&"ramp",
			_rot90(Vector3(-190, 6.0, 190), k))
	# 4 条定向飞跨（距外圈右转口 90 m 处分流，外侧起坡跨中心；L3 = 22 m，L4 = 32 m，每层净空 10 m）
	for k in 4:
		var y0 := 0.0 if k % 2 == 0 else 12.0
		var y1 := 12.0 - y0
		var top_y := 22.0 if k % 2 == 0 else 32.0
		var p_start := _rot90(Vector3(-280, y0, 10), k)
		var p_rise := _rot90(Vector3(-140, lerpf(y0, top_y, 0.62), 65), k)
		var p_peak := _rot90(Vector3(55, top_y, -55), k)
		var p_drop := _rot90(Vector3(65, lerpf(top_y, y1, 0.35), -140), k)
		var p_end := _rot90(Vector3(10, y1, -280), k)
		build_road(net, p_start, p_rise, &"ramp", _rot90(Vector3(-200, lerpf(y0, top_y, 0.28), 38), k))
		build_road(net, p_rise, p_peak, &"ramp", _rot90(Vector3(-45, top_y, 45), k))
		build_road(net, p_peak, p_drop, &"ramp", _rot90(Vector3(75, top_y, -75), k))
		build_road(net, p_drop, p_end, &"ramp", _rot90(Vector3(38, lerpf(top_y, y1, 0.72), -200), k))

	check(net.check().is_empty(), "Stack 4-level invariants " + str(net.check()))
	_check_matrix(net, "Stack4",
		{"W": _seg_at(net, Vector3(-440, 0, 10)), "E": _seg_at(net, Vector3(440, 0, -10)),
		 "N": _seg_at(net, Vector3(-10, 12, -440)), "S": _seg_at(net, Vector3(10, 12, 440))},
		{"E": _seg_at(net, Vector3(440, 0, 10)), "W": _seg_at(net, Vector3(-440, 0, -10)),
		 "S": _seg_at(net, Vector3(-10, 12, 440)), "N": _seg_at(net, Vector3(10, 12, -440))})


func _test_roundabout_interchange() -> void:
	var net := Network.new()
	# 地面双幅高速（y=0）+ 上方 12 m 高架环岛（R=56 m）+ 南北干道 + 四象限上下高速匝道
	build_road(net, Vector3(-340, 0, 10), Vector3(340, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0)
	var rs := Roundabout.Spec.new()
	rs.center = Vector3(0, 12, 0)
	rs.radius = 56.0
	rs.profile = &"highway_2"
	var rp := Roundabout.build(net, rs)
	check(rp.ok, "Roundabout interchange ring builds " + str(rp.errors))
	# 南北主干道接环岛北/南端（双向道路，方向指向环岛）
	build_road(net, Vector3(0, 0, -260), Vector3(0, 12, -56), &"road_medium")
	build_road(net, Vector3(0, 0, 260), Vector3(0, 12, 56), &"road_medium")
	# 四象限上下高速匝道（与地面高速外侧分合流，接环岛四象限）
	var q := 56.0 * 0.70710678
	build_road(net, Vector3(-240, 0, 10), Vector3(-q, 12, q), &"ramp", Vector3(-140, 6, 48))
	build_road(net, Vector3(q, 12, q), Vector3(240, 0, 10), &"ramp", Vector3(140, 6, 48))
	build_road(net, Vector3(240, 0, -10), Vector3(q, 12, -q), &"ramp", Vector3(140, 6, -48))
	build_road(net, Vector3(-q, 12, -q), Vector3(-240, 0, -10), &"ramp", Vector3(-140, 6, -48))

	check(net.check().is_empty(), "Roundabout interchange invariants " + str(net.check()))
	_check_matrix(net, "RoundaboutIC",
		{"W": _seg_at(net, Vector3(-340, 0, 10)), "E": _seg_at(net, Vector3(340, 0, -10)),
		 "N": _seg_at(net, Vector3(0, 0, -260)), "S": _seg_at(net, Vector3(0, 0, 260))},
		{"E": _seg_at(net, Vector3(340, 0, 10)), "W": _seg_at(net, Vector3(-340, 0, -10)),
		 "N": _seg_at(net, Vector3(0, 0, -260)), "S": _seg_at(net, Vector3(0, 0, 260))})
