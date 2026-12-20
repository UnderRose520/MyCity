extends "res://tests/road_check.gd"
## 阶段 2 专项测试：E-01 门式墩、E-02 五形态与隧道洞门、E-05 平行路、E-06 一键环岛。

const Network = preload("res://road/core/network.gd")
const Junction = preload("res://road/core/junction.gd")
const Lanes = preload("res://road/core/lanes.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
const Roundabout = preload("res://road/build/roundabout.gd")
const Mesher = preload("res://road/view/mesher.gd")
const NetView = preload("res://road/view/net_view.gd")
const Batch = preload("res://road/view/batch.gd")


func _cases() -> void:
	_test_e01_portal_piers()
	_test_e02_elevation_modes()
	_test_e05_parallel()
	_test_e06_roundabout()


func _test_e01_portal_piers() -> void:
	# 地面双车道高速 + 正交跨过其上方 12 m 的高架高速
	var net := Network.new()
	net.begin("overpass")
	var g0 := net.add_node(Vector3(-120, 0, 0))
	var g1 := net.add_node(Vector3(120, 0, 0))
	var s_low := net.add_straight(g0, g1, &"highway")
	var h0 := net.add_node(Vector3(0, 12, -120))
	var h1 := net.add_node(Vector3(0, 12, 0))
	var h2 := net.add_node(Vector3(0, 12, 120))
	var s_hi1 := net.add_straight(h0, h1, &"highway")
	var s_hi2 := net.add_straight(h1, h2, &"highway")
	net.commit()

	# 正交上方节点 h1：沿纵轴跨过下层高速（双侧落柱）
	var p := Mesher.plan_pillar(net, Vector3(0, 12, 0), Vector3.BACK, 16.0, 1.2, {s_hi1: true, s_hi2: true})
	check(p.kind == "portal" and p.axis == "longitudinal", "E-01 orthogonal overpass becomes longitudinal portal, got " + str(p))
	check(p.offsets.size() == 2, "E-01 longitudinal portal has 2 straddle piers")
	if p.offsets.size() == 2:
		for dz in p.offsets:
			var col_pos := Vector3(0, 12, 0) + Vector3.BACK * float(dz)
			check(not Mesher.column_blocked(net, col_pos, 10.8, {s_hi1: true, s_hi2: true}, 0.95),
				"E-01 longitudinal pier at %.1f clears lower highway" % float(dz))

	# 斜交/平行跨线（上层与下层夹角 20°）：沿横轴扩跨生成横向门式墩
	var p_lat := Mesher.plan_pillar(net, Vector3(20, 12, 0), Vector3(cos(0.35), 0, sin(0.35)), 16.0, 1.2, {s_hi1: true, s_hi2: true})
	check(p_lat.kind == "portal" and p_lat.axis == "lateral", "E-01 skew/parallel overpass becomes lateral portal, got " + str(p_lat))
	if p_lat.offsets.size() == 2:
		var r_lat := Vector3(cos(0.35), 0, sin(0.35)).cross(Vector3.UP).normalized()
		for x in p_lat.offsets:
			check(not Mesher.column_blocked(net, Vector3(20, 12, 0) + r_lat * float(x), 10.8, {s_hi1: true, s_hi2: true}, 1.05),
				"E-01 lateral portal column at %.1f clears lower highway" % float(x))

	# 远离下层道路的高架节点保持标准墩
	var p_free := Mesher.plan_pillar(net, Vector3(0, 12, 80), Vector3.BACK, 16.0, 1.2, {s_hi2: true})
	check(p_free.kind == "standard", "E-01 unobstructed pillar stays standard")

	# 先建高架后建下层路：NetView 局部刷新自动更新上层桥墩网格
	var net2 := Network.new()
	var view := NetView.new()
	root.add_child(view)
	view.bind(net2)
	net2.begin("upper_first")
	var ua := net2.add_node(Vector3(0, 12, -90))
	var um := net2.add_node(Vector3(0, 12, 0))
	var ub := net2.add_node(Vector3(0, 12, 90))
	net2.add_straight(ua, um, &"highway")
	net2.add_straight(um, ub, &"highway")
	net2.commit()
	var verts_before: int = view._entities[Vector2i(0, um)][1].verts.size()
	net2.begin("lower_later")
	var s_low2 := net2.add_straight(net2.add_node(Vector3(-80, 0, 0)), net2.add_node(Vector3(80, 0, 0)), &"highway")
	net2.commit()
	var verts_after: int = view._entities[Vector2i(0, um)][1].verts.size()
	check(verts_after > verts_before, "E-01 adding lower road refreshes upper node into portal pier (%d -> %d)" % [verts_before, verts_after])
	net2.begin("del_lower")
	net2.remove_segment(s_low2)
	net2.commit()
	var verts_after_del: int = view._entities[Vector2i(0, um)][1].verts.size()
	check(verts_after_del == verts_before, "E-01 deleting lower road restores upper standard pier (%d == %d)" % [verts_after_del, verts_before])
	view.queue_free()


func _test_e02_elevation_modes() -> void:
	var net := Network.new()
	net.begin("modes")
	var a := net.add_node(Vector3(0, 0, 0))
	var b := net.add_node(Vector3(80, 0, 0))
	var s_g := net.add_straight(a, b, &"road_small", &"auto")
	var c := net.add_node(Vector3(0, 12, 60))
	var d := net.add_node(Vector3(90, 12, 60))
	var s_br := net.add_straight(c, d, &"highway", &"bridge")
	var e := net.add_node(Vector3(0, 0, 120))
	var f := net.add_node(Vector3(80, 12, 120))
	var s_sl := net.add_straight(e, f, &"highway", &"slope")
	var g := net.add_node(Vector3(0, 0, 180))
	var h := net.add_node(Vector3(80, -12, 180))
	var k := net.add_node(Vector3(160, -12, 180))
	var s_ramp_down := net.add_straight(g, h, &"highway", &"auto")
	var s_tun := net.add_straight(h, k, &"highway", &"auto")
	net.commit()

	check(Mesher.resolve_mode(net, s_g) == &"ground", "E-02 ground resolved")
	check(Mesher.resolve_mode(net, s_br) == &"bridge", "E-02 forced bridge resolved")
	check(Mesher.resolve_mode(net, s_sl) == &"slope", "E-02 forced slope resolved")
	check(Mesher.resolve_mode(net, s_ramp_down) == &"slope", "E-02 surface-to-underground auto resolves slope")
	check(Mesher.resolve_mode(net, s_tun) == &"tunnel", "E-02 underground auto resolves tunnel")

	var lit_br := Batch.new()
	var mark := Batch.new()
	Mesher.build_segment(net, s_br, lit_br, mark)
	var lit_el := Batch.new()
	net.begin("as_elev")
	net.set_mode(s_br, &"elevated")
	net.commit()
	Mesher.build_segment(net, s_br, lit_el, mark)
	check(lit_br.verts.size() > lit_el.verts.size(), "E-02 bridge generates arch ribs/hangers (%d > %d)" % [lit_br.verts.size(), lit_el.verts.size()])

	var lit_tun := Batch.new()
	Mesher.build_segment(net, s_tun, lit_tun, mark)
	check(lit_tun.verts.size() > 60, "E-02 tunnel generates tube walls & roof")
	var lit_portal := Batch.new()
	Mesher.build_segment(net, s_ramp_down, lit_portal, mark)
	check(lit_portal.verts.size() > 100, "E-02 sunken slope generates retaining wall & tunnel portal")
	# 贴地匝道起点 (y=0) 不应误判为高架节点；12 m 终点应为高架节点
	net.begin("ramp_elev_check")
	var r0 := net.add_node(Vector3(0, 0, 240))
	var r1 := net.add_node(Vector3(90, 12, 240))
	net.add_straight(r0, r1, &"ramp", &"auto")
	net.commit()
	check(not Mesher.node_elevated(net, r0), "ground-level ramp start (y=0) is not elevated node")
	check(Mesher.node_elevated(net, r1), "12m ramp top is elevated node")
	# 验证下沉坡道在洞门处顶板连续：在 -5.2 m 交点附近应存在顶板顶点覆盖
	var has_portal_roof := false
	for v in lit_portal.verts:
		if v.x > 33.0 and v.x < 40.0 and v.y > 0.5 and v.y < 1.8:
			has_portal_roof = true
			break
	check(has_portal_roof, "E-02 tunnel roof meets portal without gap")
	check(net.check().is_empty(), "E-02 invariants")


func _test_e05_parallel() -> void:
	var net := Network.new()
	# 直线平行双向高速（默认左侧反向）
	var p := Plan.new()
	p.profile = &"highway"
	p.parallel = true
	p.parallel_gap = 4.0
	p.start = Anchor.free_at(Vector3(0, 0, 10))
	p.end = Anchor.free_at(Vector3(90, 0, 10))
	check(Planner.build(net, p), "E-05 straight parallel builds " + str(p.errors))
	check(net.segments.size() == 2, "E-05 creates 2 parallel segments")
	check(p.companion_end_node != 0, "E-05 tracks companion end node")
	var c_pos: Vector3 = net.nodes[p.companion_end_node].pos
	check(vnear(c_pos, Vector3(90, 0, -10), 0.1), "E-05 opposing carriageway on driver's left (z=-10), got " + str(c_pos))
	# 验证对向方向：副路流向应为 -X
	var comp_seg: int = net.nodes[p.companion_end_node].segments[0]
	check(net.segments[comp_seg].a == p.companion_end_node, "E-05 companion reversed for one-way highway")

	# 连续画平行曲线：自动无缝衔接主副两条路末端
	var p2 := Plan.new()
	p2.profile = &"highway"
	p2.mode = Plan.Mode.CURVE
	p2.parallel = true
	p2.parallel_gap = 4.0
	var a1 := Anchor.new()
	a1.kind = Anchor.Kind.NODE
	a1.node = p.end_node
	a1.pos = net.nodes[p.end_node].pos
	var ca1 := Anchor.new()
	ca1.kind = Anchor.Kind.NODE
	ca1.node = p.companion_end_node
	ca1.pos = net.nodes[p.companion_end_node].pos
	p2.start = a1
	p2.companion_start = ca1
	p2.elbow = Vector3(170, 0, 10)
	p2.has_elbow = true
	p2.end = Anchor.free_at(Vector3(170, 0, 90))
	check(Planner.build(net, p2), "E-05 continuous curved parallel builds " + str(p2.errors))
	check(net.nodes[p.end_node].segments.size() == 2, "E-05 primary continues seamlessly")
	check(net.nodes[p.companion_end_node].segments.size() == 2, "E-05 companion continues seamlessly")
	check(net.shape(p.companion_end_node).kind == Junction.Kind.MIDDLE, "E-05 companion joint is tangent middle node")

	# 单步撤销同时撤掉主副两条路
	check(net.undo(), "E-05 undo curved parallel")
	check(net.segments.size() == 2, "E-05 single undo removes both primary and companion")

	# 双层错层平行高架 (dy = 12 m)
	var p3 := Plan.new()
	p3.profile = &"highway"
	p3.parallel = true
	p3.parallel_gap = 0.0
	p3.parallel_dy = 12.0
	p3.start = Anchor.free_at(Vector3(0, 0, 200))
	p3.end = Anchor.free_at(Vector3(90, 0, 200))
	check(Planner.build(net, p3), "E-05 double-deck stacked parallel builds " + str(p3.errors))
	check(near(net.nodes[p3.companion_end_node].pos.y, 12.0, 0.01), "E-05 upper deck at 12 m")
	# 平行路自碰撞/净空不足校验：双层净空不足 (dy=3.0 < CLEARANCE) 应被拒绝
	var p_bad := Plan.new()
	p_bad.profile = &"highway"
	p_bad.parallel = true
	p_bad.parallel_gap = 0.0
	p_bad.parallel_dy = 3.0
	p_bad.start = Anchor.free_at(Vector3(0, 0, 260))
	p_bad.end = Anchor.free_at(Vector3(90, 0, 260))
	check(not Planner.build(net, p_bad) and (p_bad.errors.has("clearance") or p_bad.errors.has("overlap")),
		"E-05 parallel validates self-clearance/overlap: " + str(p_bad.errors))
	# 紧邻左转急弯使左侧伴随曲线落入内侧急弯并侵入主路，应被拒绝
	var p_tight := Plan.new()
	p_tight.profile = &"highway"
	p_tight.mode = Plan.Mode.CURVE
	p_tight.parallel = true
	p_tight.parallel_gap = 0.0
	p_tight.start = Anchor.free_at(Vector3(0, 0, 320))
	p_tight.elbow = Vector3(22, 0, 320)
	p_tight.has_elbow = true
	p_tight.end = Anchor.free_at(Vector3(22, 0, 298))
	check(not Planner.build(net, p_tight), "E-05 tight inner curve parallel rejected: " + str(p_tight.errors))
	check(net.check().is_empty(), "E-05 invariants")


func _test_e06_roundabout() -> void:
	# 1. 空地一键环岛
	var net := Network.new()
	var s := Roundabout.Spec.new()
	s.center = Vector3(0, 0, 0)
	s.radius = 40.0
	s.profile = &"oneway_small"
	var p := Roundabout.build(net, s)
	check(p.ok, "E-06 empty ground roundabout builds " + str(p.errors))
	check(net.nodes.size() == 4 and net.segments.size() == 4, "E-06 40m ring has 4 nodes & 4 segments")
	# 验证圆度
	var rad_err := 0.0
	for sid in net.segments:
		var l = net.lut(sid)
		for k in 11:
			rad_err = maxf(rad_err, absf(l.at_t(k / 10.0).length() - 40.0))
	check(rad_err < 0.05, "E-06 ring is exact circle (err %.4f m)" % rad_err)
	# 验证右侧通行逆时针流向（从任一段能绕圈回到自身）
	var any_s: int = net.segments.keys()[0]
	var other_s: int = net.segments.keys()[2]
	check(not Lanes.find_route(net, any_s, other_s, 1).is_empty(), "E-06 roundabout circulates cleanly")

	# 2. 在已有四岔十字路口上一键改造为环岛
	net = Network.new()
	var pa := Plan.new()
	pa.start = Anchor.free_at(Vector3(-120, 0, 0))
	pa.end = Anchor.free_at(Vector3(120, 0, 0))
	Planner.build(net, pa)
	var pb := Plan.new()
	pb.start = Anchor.free_at(Vector3(0, 0, -120))
	pb.end = Anchor.free_at(Vector3(0, 0, 120))
	Planner.build(net, pb)
	var before_json := net.to_json()
	var cross_node: int = net.nodes_near(Vector3.ZERO, 1.0)[0]
	check(net.nodes[cross_node].segments.size() == 4, "setup 4-way cross")

	var rs := Roundabout.Spec.new()
	rs.target_node = cross_node
	rs.radius = 36.0
	rs.profile = &"oneway_small"
	var rp := Roundabout.build(net, rs)
	check(rp.ok, "E-06 convert 4-way cross to roundabout " + str(rp.errors))
	check(not net.nodes.has(cross_node), "E-06 center cross node removed")
	check(net.check().is_empty(), "E-06 invariants after conversion")
	# 从西边引道能经环岛到达北、东、南三条引道
	var sw: int = net.nodes[net.nodes_near(Vector3(-120, 0, 0), 1.0)[0]].segments[0]
	var sn: int = net.nodes[net.nodes_near(Vector3(0, 0, -120), 1.0)[0]].segments[0]
	var se: int = net.nodes[net.nodes_near(Vector3(120, 0, 0), 1.0)[0]].segments[0]
	var ss: int = net.nodes[net.nodes_near(Vector3(0, 0, 120), 1.0)[0]].segments[0]
	check(not Lanes.find_route(net, sw, sn, 1).is_empty(), "E-06 W->N reachable via roundabout")
	check(not Lanes.find_route(net, sw, se, 1).is_empty(), "E-06 W->E reachable via roundabout")
	check(not Lanes.find_route(net, sw, ss, 1).is_empty(), "E-06 W->S reachable via roundabout")

	# 一次撤销完整恢复原十字路口
	check(net.undo(), "E-06 undo roundabout conversion")
	check(net.to_json() == before_json, "E-06 single undo restores exact 4-way cross")

	# 两条引道重合交角应报错太短，不得生成重复 360° 环
	var dup_net := Network.new()
	dup_net.begin("coincident_arms")
	var dc := dup_net.add_node(Vector3(0, 0, 0))
	var da := dup_net.add_node(Vector3(100, 0, 0))
	var db := dup_net.add_node(Vector3(100, 0, 0.01))
	dup_net.add_straight(dc, da, &"road_small")
	dup_net.add_straight(dc, db, &"road_small")
	dup_net.commit()
	var dup_s := Roundabout.Spec.new()
	dup_s.target_node = dc
	dup_s.radius = 36.0
	dup_s.profile = &"oneway_small"
	var dup_p := Roundabout.build(dup_net, dup_s)
	check(not dup_p.ok and dup_p.errors.has("too_short"), "E-06 coincident arm angle rejected with too_short: " + str(dup_p.errors))
