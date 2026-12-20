extends "res://tests/road_check.gd"
## 车道图、分合流（E-03）、对齐过渡（E-04）与可达性测试。见 docs/road/03 §2.5–2.6。

const Network = preload("res://road/core/network.gd")
const Junction = preload("res://road/core/junction.gd")
const Lanes = preload("res://road/core/lanes.gd")
const Mesher = preload("res://road/view/mesher.gd")
const Batch = preload("res://road/view/batch.gd")


func _cases() -> void:
	# 1. 高速分流 3 -> 2 + 1（零交织精确分流）
	var net := Network.new()
	net.begin("fork321")
	var n0 := net.add_node(Vector3(-120, 0, 0))
	var n1 := net.add_node(Vector3(0, 0, 0))
	var n2 := net.add_node(Vector3(120, 0, 0))
	var n3 := net.add_node(Vector3(110, 0, 48))
	var s_in := net.add_straight(n0, n1, &"highway")
	var s_main := net.add_straight(n1, n2, &"highway_2")
	var s_ramp := net.add_straight(n1, n3, &"ramp")
	net.commit()
	var sh := net.shape(n1)
	check(sh.kind == Junction.Kind.FORK, "3->2+1 classified as FORK")
	check(sh.ok and not sh.cramped, "fork polygon valid")
	check(sh.fork_info.left.seg == s_main and sh.fork_info.right.seg == s_ramp, "left=main right=ramp")
	var conns := Lanes.connect_node(net, n1)
	check(conns.size() == 3, "3->2+1 has 3 exact connections, got %d" % conns.size())
	var pairs := []
	for c in conns:
		pairs.append([c.in_lane, c.out_seg, c.out_lane])
	check(pairs.has([0, s_main, 0]) and pairs.has([1, s_main, 1]) and pairs.has([2, s_ramp, 0]), "exact lane math 0->M0 1->M1 2->R0")
	var lit := Batch.new()
	var mark := Batch.new()
	Mesher.build_node(net, n1, lit, mark)
	check(not lit.is_empty() and not mark.is_empty(), "fork node generates gore & lane markings")

	# 2. 高速分流 3 -> 3 + 1（最右道分出匝道）
	net.begin("upgrade_main")
	net.set_profile(s_main, &"highway")
	net.commit()
	conns = Lanes.connect_node(net, n1)
	check(conns.size() == 4, "3->3+1 has 4 connections (rightmost splits)")
	var right_targets := []
	for c in conns:
		if c.in_lane == 2:
			right_targets.append(c.out_seg)
	check(right_targets.has(s_main) and right_targets.has(s_ramp), "rightmost lane serves both main and ramp")

	# 3. 高速合流 2 + 1 -> 3（精确合流）
	net = Network.new()
	net.begin("merge213")
	var ma := net.add_node(Vector3(-120, 0, 0))
	var mb := net.add_node(Vector3(-110, 0, 48))
	var mc := net.add_node(Vector3(0, 0, 0))
	var md := net.add_node(Vector3(120, 0, 0))
	var sm_l := net.add_straight(ma, mc, &"highway_2")
	var sm_r := net.add_straight(mb, mc, &"ramp")
	var sm_out := net.add_straight(mc, md, &"highway")
	net.commit()
	sh = net.shape(mc)
	check(sh.kind == Junction.Kind.MERGE, "2+1->3 classified as MERGE")
	check(sh.ok, "merge polygon valid")
	conns = Lanes.connect_node(net, mc)
	check(conns.size() == 3, "2+1->3 has 3 exact connections")
	var mp := []
	for c in conns:
		mp.append([c.in_seg, c.in_lane, c.out_lane])
	check(mp.has([sm_l, 0, 0]) and mp.has([sm_l, 1, 1]) and mp.has([sm_r, 0, 2]), "exact merge 0->0 1->1 R0->2")
	lit.clear()
	mark.clear()
	Mesher.build_node(net, mc, lit, mark)
	check(not mark.is_empty(), "merge node generates markings")

	# 4. 对齐过渡段（E-04：3 -> 4 左对齐、右对齐、居中）
	net = Network.new()
	net.begin("trans")
	var ta := net.add_node(Vector3(-80, 0, 0))
	var tb := net.add_node(Vector3(0, 0, 0))
	var tc := net.add_node(Vector3(80, 0, 0))
	var st0 := net.add_straight(ta, tb, &"highway")
	var st1 := net.add_straight(tb, tc, &"highway_4")
	net.set_node_override(tb, "align", "left")
	net.commit()
	check(net.shape(tb).kind == Junction.Kind.TRANSITION, "3->4 is TRANSITION")
	conns = Lanes.connect_node(net, tb)
	var tp := []
	for c in conns:
		tp.append([c.in_lane, c.out_lane])
	check(tp.has([0, 0]) and tp.has([1, 1]) and tp.has([2, 2]) and tp.has([2, 3]), "left-aligned 3->4 opens new lane on right")
	net.begin("align_right")
	net.set_node_override(tb, "align", "right")
	net.commit()
	conns = Lanes.connect_node(net, tb)
	tp = []
	for c in conns:
		tp.append([c.in_lane, c.out_lane])
	check(tp.has([0, 0]) and tp.has([0, 1]) and tp.has([1, 2]) and tp.has([2, 3]), "right-aligned 3->4 opens new lane on left")
	lit.clear()
	mark.clear()
	Mesher.build_node(net, tb, lit, mark)
	check(not mark.is_empty(), "transition generates markings")

	# 5. 城市四岔路口车道连接
	net = Network.new()
	net.begin("city_cross")
	var o := net.add_node(Vector3.ZERO)
	var sw := net.add_straight(net.add_node(Vector3(-80, 0, 0)), o, &"road_medium")
	var se := net.add_straight(o, net.add_node(Vector3(80, 0, 0)), &"road_medium")
	var sn := net.add_straight(o, net.add_node(Vector3(0, 0, -80)), &"road_medium")
	var ss := net.add_straight(o, net.add_node(Vector3(0, 0, 80)), &"road_medium")
	net.commit()
	check(net.shape(o).kind == Junction.Kind.JUNCTION, "city cross is JUNCTION")
	var has_l := false
	var has_r := false
	var has_s := false
	for c in Lanes.connect_node(net, o):
		if c.in_seg == sw:
			has_l = has_l or (c.out_seg == sn and c.kind == "left")
			has_r = has_r or (c.out_seg == ss and c.kind == "right")
			has_s = has_s or (c.out_seg == se and c.kind == "straight")
	check(has_l and has_r and has_s, "city cross connects left, straight, right from west")

	# 6. 可达性与单向约束
	net = Network.new()
	net.begin("route")
	var r0 := net.add_node(Vector3(0, 0, 0))
	var r1 := net.add_node(Vector3(80, 0, 0))
	var r2 := net.add_node(Vector3(160, 0, 0))
	var r3 := net.add_node(Vector3(160, 0, 50))
	var r4 := net.add_node(Vector3(240, 0, 0))
	var rs0 := net.add_straight(r0, r1, &"highway")
	net.add_straight(r1, r2, &"highway_2")
	var rs_ramp := net.add_straight(r1, r3, &"ramp")
	net.add_straight(r3, r4, &"ramp")
	var rs_end := net.add_straight(r2, r4, &"highway_2")
	net.commit()
	var path := Lanes.find_route(net, rs0, rs_ramp, 1)
	check(path.size() == 2 and path[0] == rs0 and path[1] == rs_ramp, "route reaches exit ramp")
	check(Lanes.find_route(net, rs_end, rs0, 1).is_empty(), "one-way highway blocks reverse route")
	check(Lanes.find_route(net, rs0, rs_end, 1).size() == 3, "route flows through fork into mainline")
