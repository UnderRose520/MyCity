extends "res://tests/road_check.gd"
## 施工方案：画法、自动切分、平交拆分、吸附接入、校验报错、预览无副作用。
## 对应 docs/road/07 中 CS-010–012、CS-050–063。

const Network = preload("res://road/core/network.gd")
const Junction = preload("res://road/core/junction.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")


func loose(p: Vector3) -> Anchor:
	return Anchor.free_at(p)


func at_node(id: int, net) -> Anchor:
	var a := Anchor.new()
	a.kind = Anchor.Kind.NODE
	a.node = id
	a.pos = net.nodes[id].pos
	return a


func on_segment(net, sid: int, t: float) -> Anchor:
	var a := Anchor.new()
	a.kind = Anchor.Kind.SEGMENT
	a.seg = sid
	a.t = t
	a.pos = net.lut(sid).at_t(t)
	return a


func make(start: Anchor, end: Anchor, profile := &"road_small", mode := Plan.Mode.STRAIGHT) -> Plan:
	var p := Plan.new()
	p.start = start
	p.end = end
	p.profile = profile
	p.mode = mode
	return p


func road(net, a: Vector3, b: Vector3, profile := &"road_small") -> Plan:
	var p := make(loose(a), loose(b), profile)
	check(Planner.build(net, p), "build %s→%s %s" % [a, b, str(p.errors)])
	return p


func _cases() -> void:
	for degrees in [-120, -90, -45, 45, 90, 120]:
		var turn := deg_to_rad(degrees)
		var tip := Vector3(80, 0, 0).rotated(Vector3.DOWN, turn)
		var curve := make(loose(Vector3(80, 0, 0)), loose(tip), &"road_small", Plan.Mode.CURVE)
		curve.has_elbow = true
		curve.elbow = Vector3(80, 0, 80 * tan(turn / 2))
		var trial := Network.new()
		check(Planner.build(trial, curve), "equal legs %d" % degrees)
		var deviation := 0.0
		for segment in trial.segments:
			for index in 1001:
				deviation = maxf(deviation, absf(trial.lut(segment).at_t(index / 1000.0).length() - 80))
		print("Three-point ", degrees, " max radial m ", deviation)
		check(deviation < (0.13 if absi(degrees) == 120 else 0.023), "near circle %d" % degrees)
		var original_handle := curve.p1
		for shift in [-0.01, 0.01]:
			Planner.shape_curve(curve, curve.start.pos, tip + (tip - curve.elbow).normalized() * shift)
			check(curve.p1.distance_to(original_handle) < 0.01, "continuous across equal legs")
	# CS-010 + CS-060：直线与自动切分
	var net := Network.new()
	var p := road(net, Vector3(-125, 0, 0), Vector3(125, 0, 0))
	check(p.new_segments.size() == 3, "250 m split into 3 segments (max 96)")
	check(net.nodes.size() == 4, "4 nodes")
	check(net.check().is_empty(), "invariants")
	var mid_ok := true
	for nid in p.new_nodes:
		mid_ok = mid_ok and net.shape(nid).kind == Junction.Kind.MIDDLE
	check(mid_ok, "split nodes are middle nodes (CS-063)")

	# CS-061：平交拆分成十字
	var cross := road(net, Vector3(0, 0, -100), Vector3(0, 0, 100))
	check(net.check().is_empty(), "invariants after cross")
	var center := net.nodes_near(Vector3.ZERO, 1.0)
	check(center.size() == 1, "crossing node created")
	if center.size() == 1:
		check(net.nodes[center[0]].segments.size() == 4, "crossing degree 4")
		check(net.shape(center[0]).kind == Junction.Kind.JUNCTION, "crossing is junction")

	# 预览无副作用
	var json := net.to_json()
	var ghost_counts := []
	var pv := make(loose(Vector3(-60, 0, 40)), loose(Vector3(60, 0, 40)))
	Planner.preview(net, pv, func(plan): ghost_counts.append(plan.dirty_segments.size()))
	check(net.to_json() == json, "preview leaves network unchanged")
	check(not ghost_counts.is_empty() and ghost_counts[0] > 0, "preview reports dirty segments")
	check(pv.ok, "preview of valid road ok " + str(pv.errors))

	# 交叉点靠近自动切分的中间节点：中间节点滑过去，不留短段，直路仍是直线
	var near_mid := make(loose(Vector3(-60, 0, 40)), loose(Vector3(60, 0, 40)))
	check(Planner.build(net, near_mid), "build near middle node")
	check(net.nodes_near(Vector3(0, 0, 50), 1.0).is_empty(), "middle node slid away from z=50")
	var slid := net.nodes_near(Vector3(0, 0, 40), 0.5)
	check(slid.size() == 1 and net.nodes[slid[0]].segments.size() == 4, "slid node became 4-way junction")
	var straight_ok := true
	var shortest := INF
	for s in net.segments:
		straight_ok = straight_ok and net.is_straight(s)
		shortest = minf(shortest, net.lut(s).length)
	check(straight_ok, "slide keeps straight roads straight")
	check(shortest >= 8.0, "no short leftover segment (%.1f m)" % shortest)
	check(net.check().is_empty(), "invariants after slide")

	# CS-062：起点吸到路段上 → T 字
	net = Network.new()
	var base := road(net, Vector3(-100, 0, 0), Vector3(100, 0, 0))
	var sid := base.new_segments[0]
	var t_plan := make(on_segment(net, sid, 0.5), loose(Vector3(net.lut(sid).at_t(0.5).x, 0, 80)))
	check(Planner.build(net, t_plan), "T build " + str(t_plan.errors))
	var tn := net.nodes_near(net.nodes[net.segments[t_plan.new_segments[0]].a].pos, 0.1)
	check(net.nodes[tn[0]].segments.size() == 3, "T junction degree 3")
	check(net.undo(), "undo T")
	check(net.segments.size() == base.new_segments.size(), "undo restores base road")

	# 从端点继续：同资源共线 → 中间节点
	var end_node := base.end_node
	var cont := make(at_node(end_node, net), loose(Vector3(160, 0, 0)))
	check(Planner.build(net, cont), "continue build")
	check(net.shape(end_node).kind == Junction.Kind.MIDDLE, "continuation is seamless")

	# CS-011：三点曲线
	net = Network.new()
	var cp := make(loose(Vector3(0, 0, 0)), loose(Vector3(80, 0, 80)), &"road_small", Plan.Mode.CURVE)
	cp.elbow = Vector3(80, 0, 0)
	cp.has_elbow = true
	check(Planner.build(net, cp), "curve build")
	var c_lut = net.lut(cp.new_segments[0])
	check(c_lut.tangent_t(0.0).dot(Vector3.RIGHT) > 0.999, "curve leaves toward elbow")
	var last_seg := cp.new_segments[-1]
	check(net.lut(last_seg).tangent_t(1.0).dot(Vector3.BACK) > 0.999, "curve arrives from elbow")

	# CS-012：自由曲线 = 圆弧
	net = Network.new()
	var fp := make(loose(Vector3(0, 0, 0)), loose(Vector3(100, 0, 100)), &"road_small", Plan.Mode.FREEFORM)
	fp.start_dir = Vector3.RIGHT
	check(Planner.build(net, fp), "freeform build")
	check(fp.end_dir.dot(Vector3.BACK) > 0.9999, "freeform end direction mirrored")
	var radius_err := 0.0
	for s in fp.new_segments:
		var l = net.lut(s)
		for k in 11:
			radius_err = maxf(radius_err, absf(l.at_t(k / 10.0).distance_to(Vector3(0, 0, 100)) - 100.0))
	check(radius_err < 0.1, "freeform is circular (err %.3f m)" % radius_err)

	# CS-050：太短
	net = Network.new()
	var short := make(loose(Vector3.ZERO), loose(Vector3(5, 0, 0)))
	Planner.preview(net, short)
	check(short.errors.has("too_short"), "too short rejected")

	# CS-051 与 CS-057：坡度、无政府
	var steep := make(loose(Vector3.ZERO), loose(Vector3(50, 20, 0)))
	Planner.preview(net, steep)
	check(steep.errors.has("slope"), "slope rejected")
	steep.anarchy = true
	Planner.preview(net, steep)
	check(steep.ok and steep.warnings.has("slope"), "anarchy turns slope into warning")

	# CS-055、CS-056
	var same := make(loose(Vector3(1, 0, 1)), loose(Vector3(1.1, 0, 1)))
	Planner.preview(net, same)
	check(same.errors.has("same_point"), "same point rejected")
	var under := make(loose(Vector3(0, -40, 0)), loose(Vector3(60, -40, 0)))
	Planner.preview(net, under)
	check(under.errors.has("below_ground"), "below ELEVATION_MIN rejected")
	var forced_ground := make(loose(Vector3(0, -6, 0)), loose(Vector3(60, -6, 0)))
	forced_ground.elev_mode = &"ground"
	Planner.preview(net, forced_ground)
	check(forced_ground.errors.has("below_ground"), "forced ground below surface rejected")
	var tunnel := make(loose(Vector3(0, -12, 0)), loose(Vector3(80, -12, 0)))
	Planner.preview(net, tunnel)
	check(tunnel.ok, "tunnel at -12 m builds ok")

	# CS-052：角度过小
	net = Network.new()
	var r1 := road(net, Vector3(0, 0, 0), Vector3(90, 0, 0))
	var sharp := make(at_node(r1.end_node, net), loose(Vector3(10, 0, 20)))   # 与原路夹角约 15°
	Planner.preview(net, sharp)
	check(sharp.errors.has("angle"), "sharp angle rejected " + str(sharp.errors))

	# CS-053：平行重叠
	var parallel := make(loose(Vector3(10, 0, 6)), loose(Vector3(80, 0, 6)))
	Planner.preview(net, parallel)
	check(parallel.errors.has("overlap"), "parallel overlap rejected " + str(parallel.errors))
	var apart := make(loose(Vector3(10, 0, 30)), loose(Vector3(80, 0, 30)))
	Planner.preview(net, apart)
	check(apart.ok, "separate parallel road ok " + str(apart.errors))

	# CS-054：净空不足；立交不拆分
	var low := make(loose(Vector3(45, 3, -60)), loose(Vector3(45, 3, 60)))
	Planner.preview(net, low)
	check(low.errors.has("clearance"), "3 m crossing lacks clearance " + str(low.errors))
	var before_segments := net.segments.size()
	var high := make(loose(Vector3(45, 12, -60)), loose(Vector3(45, 12, 60)))
	check(Planner.build(net, high), "12 m overpass builds " + str(high.errors))
	check(net.segments.size() == before_segments + high.new_segments.size(), "overpass does not split lower road")

	# 无政府：平交不拆分
	net = Network.new()
	road(net, Vector3(-50, 0, 0), Vector3(70, 0, 0))
	var through := make(loose(Vector3(0, 0, -50)), loose(Vector3(0, 0, 70)))
	through.anarchy = true
	check(Planner.build(net, through), "anarchy crossing builds")
	check(net.segments.size() == 4 and net.nodes_near(Vector3.ZERO, 3.0).is_empty(), "anarchy crossing not split")
	check(net.check().is_empty(), "invariants final")
