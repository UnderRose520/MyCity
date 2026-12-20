extends "res://tests/road_check.gd"
## 路网容器：事务、撤销重做、试算回滚、拆分、合并、存档往返、空间查询。见 docs/road/02。

const Network = preload("res://road/core/network.gd")

var _events := []


func _on_changed(dn: PackedInt32Array, ds: PackedInt32Array) -> void:
	_events.append([dn, ds])


func _cases() -> void:
	var net := Network.new()
	net.changed.connect(_on_changed)

	# 直线
	net.begin("straight")
	var a := net.add_node(Vector3(0, 0, 0))
	var b := net.add_node(Vector3(100, 0, 0))
	var s := net.add_straight(a, b, &"road_small")
	check(net.commit(), "commit straight")
	check(net.check().is_empty(), "invariants after straight " + str(net.check()))
	check(near(net.lut(s).length, 100.0, 0.01), "straight length")
	check(net.is_straight(s), "is_straight")
	check(_events.size() == 1, "one changed event")
	var snapshot_1 := net.to_json()

	# 非法路段
	net.begin("bad")
	check(net.add_segment(a, a, Vector3.ZERO, Vector3.ZERO, &"road_small") == 0, "reject loop segment")
	check(net.add_segment(a, b, Vector3.ZERO, Vector3.ZERO, &"no_such") == 0, "reject unknown profile")
	check(not net.commit(), "empty commit returns false")
	check(_events.size() == 1, "no event for empty commit")

	# 拆分形状不变
	var before := []
	for i in 11:
		before.append(net.lut(s).at_t(i / 10.0))
	net.begin("split")
	var m := net.split_segment(s, 0.3)
	net.commit()
	check(net.check().is_empty(), "invariants after split")
	check(net.nodes[m].segments.size() == 2, "split node degree 2")
	check(vnear(net.nodes[m].pos, Vector3(30, 0, 0), 0.01), "split position")
	check(not net.segments.has(s), "old segment removed")
	var ok := true
	for p in before:
		var best := INF
		for sid in net.segments:
			best = minf(best, net.lut(sid).closest(p).y)
		ok = ok and best < 0.01
	check(ok, "split preserves shape")
	check(_events[-1][1].size() >= 3, "split dirty includes old and both new segments")

	# 撤销重做
	var snapshot_2 := net.to_json()
	check(net.undo(), "undo split")
	check(net.to_json() == snapshot_1, "undo restores exact json")
	check(net.check().is_empty(), "invariants after undo")
	check(net.redo(), "redo split")
	check(net.to_json() == snapshot_2, "redo restores exact json")

	# 曲线拆分形状不变
	net.begin("curve")
	var c0 := net.add_node(Vector3(0, 0, 50))
	var c1 := net.add_node(Vector3(80, 10, 120))
	var cs := net.add_segment(c0, c1, Vector3(40, 3, 0), Vector3(0, -3, -40), &"road_medium")
	net.commit()
	var mid_before := net.lut(cs).at_t(0.62)
	net.begin("split curve")
	var cm := net.split_segment(cs, 0.62)
	net.commit()
	check(vnear(net.nodes[cm].pos, mid_before, 1e-4), "curve split exact point")
	var tangent_ok := true
	var segs: PackedInt32Array = net.nodes[cm].segments
	var d0 := net.end_dir(segs[0], cm)
	var d1 := net.end_dir(segs[1], cm)
	check(d0.dot(d1) < -0.9999, "curve split G1 continuity")

	# 试算回滚
	var json_before_trial := net.to_json()
	var events_before := _events.size()
	var hist := net.can_undo()
	net.begin("trial", true)
	var t0 := net.add_node(Vector3(-50, 0, -50))
	net.add_straight(t0, a, &"highway")
	net.move_node(b, Vector3(120, 0, 5))
	net.split_segment(net.nodes[m].segments[0], 0.5)
	var dirty := net.trial_dirty()
	check(dirty[0].size() > 0 and dirty[1].size() > 0, "trial dirty reported")
	net.rollback()
	check(net.to_json() == json_before_trial, "trial rollback restores exact json")
	check(_events.size() == events_before, "trial emits nothing")
	check(net.can_undo() == hist, "trial does not touch history")
	check(net.check().is_empty(), "invariants after rollback")
	check(net.nodes_near(Vector3(-50, 0, -50), 2.0).is_empty(), "spatial index rolled back")

	# 合并节点与孤立节点清理
	net.begin("merge")
	var x0 := net.add_node(Vector3(0, 0, 200))
	var x1 := net.add_node(Vector3(50, 0, 200))
	var x2 := net.add_node(Vector3(50.5, 0, 200.5))
	var x3 := net.add_node(Vector3(100, 0, 200))
	net.add_straight(x0, x1, &"road_small")
	net.add_straight(x2, x3, &"road_small")
	net.merge_nodes(x1, x2)
	net.commit()
	check(not net.nodes.has(x2), "merged node removed")
	check(net.nodes[x1].segments.size() == 2, "merged degree")
	check(net.check().is_empty(), "invariants after merge")

	net.begin("remove")
	net.remove_segment(net.nodes[x0].segments[0])
	net.commit()
	check(not net.nodes.has(x0), "orphan node cleaned")
	check(net.nodes.has(x1), "shared node kept")

	# 反向
	var any_seg: int = net.segments.keys()[0]
	var p_mid := net.lut(any_seg).at_t(0.5)
	net.begin("reverse")
	net.reverse_segment(any_seg)
	net.commit()
	check(vnear(net.lut(any_seg).at_t(0.5), p_mid, 1e-4), "reverse keeps geometry")

	# 空间查询
	var near_nodes := net.nodes_near(Vector3(30.5, 0, 0.5), 3.0)
	check(near_nodes.size() == 1 and near_nodes[0] == m, "nodes_near finds split node")
	check(net.segments_near(Vector3(60, 0, 3), 1.0).size() >= 1, "segments_near finds road")
	check(net.segments_near(Vector3(5000, 0, 5000), 10.0).is_empty(), "segments_near empty far away")

	# 存档往返
	var text := net.to_json()
	var other := Network.new()
	check(other.load_json(text) == "", "load saved json")
	check(other.to_json() == text, "save-load-save byte identical")
	check(other.check().is_empty(), "loaded invariants")
	check(other.load_json("{") == "parse", "reject bad json")
	check(other.load_json(text.replace("road_small", "no_such_road")) == "profile", "reject unknown profile")
	var broken: Dictionary = JSON.parse_string(text)
	broken.segments[0].a = 99999
	check(other.load_json(JSON.stringify(broken)) == "segment", "reject dangling reference")
	check(other.to_json() == text, "failed load keeps network")

	# 形态覆盖与节点覆盖项的存档往返
	net.begin("modes_and_overrides")
	net.set_mode(any_seg, &"bridge")
	var any_node: int = net.nodes.keys()[0]
	net.set_node_override(any_node, "align", "left")
	net.commit()
	var mode_text := net.to_json()
	var mode_net := Network.new()
	check(mode_net.load_json(mode_text) == "", "load mode + override json")
	check(mode_net.segments[any_seg].mode == &"bridge", "segment mode preserved")
	check(mode_net.nodes[any_node].overrides.get("align") == "left", "node override preserved")
	check(mode_net.to_json() == mode_text, "mode + override roundtrip identical")
	check(mode_net.load_json(mode_text.replace("bridge", "no_such_mode")) == "mode", "reject unknown mode")

	# 历史上限与清空重做
	net.undo()
	check(net.can_redo(), "redo available")
	net.begin("new op")
	net.add_straight(net.add_node(Vector3(0, 0, -300)), net.add_node(Vector3(40, 0, -300)), &"ramp")
	net.commit()
	check(not net.can_redo(), "new op clears redo")

	# 历史分组在 HISTORY_LIMIT 边界、空操作抵消及 clear 后保持一致
	var gnet := Network.new()
	gnet.begin("base")
	var gn0 := gnet.add_node(Vector3(0, 0, 0))
	var gn1 := gnet.add_node(Vector3(60, 0, 0))
	var gs0 := gnet.add_straight(gn0, gn1, &"road_small")
	gnet.commit()
	for i in 260:
		gnet.begin("step")
		gnet.move_node(gn1, Vector3(60.0 + float(i % 2), 0, 0))
		gnet.commit()
	var before_grp := gnet.to_json()
	gnet.begin_group()
	for i in 3:
		gnet.begin("drag")
		gnet.move_node(gn1, Vector3(70.0 + float(i) * 5.0, 0, 0))
		gnet.commit()
	gnet.end_group("drag_merged")
	check(gnet.undo(), "undo group at HISTORY_LIMIT")
	check(gnet.to_json() == before_grp, "group at HISTORY_LIMIT restores exact pre-group json")
	# 同组内新建又删除不留空记录
	var before_noop := gnet.to_json()
	gnet.begin_group()
	gnet.begin("tmp_add")
	var ta := gnet.add_node(Vector3(0, 0, 80))
	var tb := gnet.add_node(Vector3(40, 0, 80))
	var ts := gnet.add_straight(ta, tb, &"road_small")
	gnet.commit()
	gnet.begin("tmp_del")
	gnet.remove_segment(ts)
	gnet.commit()
	gnet.end_group("noop")
	check(gnet.to_json() == before_noop, "create+delete in group leaves state unchanged")
	check(gnet.undo_label() != "noop", "create+delete in group produces no empty undo entry")
	# clear 重置分组状态
	gnet.begin_group()
	gnet.clear()
	gnet.end_group("after_clear")
	check(gnet.nodes.is_empty() and not gnet.can_undo(), "clear resets history group cleanly")
