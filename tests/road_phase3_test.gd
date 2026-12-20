extends "res://tests/road_check.gd"
## 阶段 3 专项测试：Move It（MI-01–05）、Node Controller（NC-01）、立交模板（T-01）与隧道地表挖洞。

const Studio = preload("res://road/app/road_studio.tscn")
const Network = preload("res://road/core/network.gd")
const Junction = preload("res://road/core/junction.gd")
const Lanes = preload("res://road/core/lanes.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
const MoveOps = preload("res://road/build/move_ops.gd")
const Template = preload("res://road/build/template.gd")
const Mesher = preload("res://road/view/mesher.gd")


func _cases() -> void:
	_test_move_ops()
	_test_node_controller()
	_test_templates()
	_test_cutouts()
	await _test_studio_phase3()


func _test_move_ops() -> void:
	var net := Network.new()
	net.begin("setup")
	var n0 := net.add_node(Vector3(0, 0, 0))
	var n1 := net.add_node(Vector3(60, 2, 0))
	var n2 := net.add_node(Vector3(120, 11, 0))
	var n3 := net.add_node(Vector3(180, 12, 0))
	var s0 := net.add_straight(n0, n1, &"highway")
	var s1 := net.add_straight(n1, n2, &"highway")
	var s2 := net.add_straight(n2, n3, &"highway")
	net.commit()

	# MI-02 平移与撤销
	var snap0 := net.to_json()
	check(MoveOps.translate(net, PackedInt32Array([n1, n2]), Vector3(0, 0, 10)), "MI-02 translate selection")
	check(vnear(net.nodes[n1].pos, Vector3(60, 2, 10), 0.01) and vnear(net.nodes[n2].pos, Vector3(120, 11, 10), 0.01), "MI-02 moved both nodes")
	check(net.is_straight(s0) and net.is_straight(s2), "MI-02 boundary straight roads stay straight")
	check(net.undo() and net.to_json() == snap0, "MI-02 translate single undo")

	# MI-02 旋转 90°（含内部控制柄）
	net.begin("curved_pair")
	var c0 := net.add_node(Vector3(0, 0, 100))
	var c1 := net.add_node(Vector3(80, 0, 100))
	var cs := net.add_segment(c0, c1, Vector3(25, 0, -25), Vector3(-25, 0, -25), &"road_small")
	net.commit()
	var mid_before := net.lut(cs).at_t(0.5)
	var piv := MoveOps.centroid(net, PackedInt32Array([c0, c1]))
	check(MoveOps.rotate(net, PackedInt32Array([c0, c1]), PI * 0.5), "MI-02 rotate 90 deg")
	check(near(net.nodes[c0].pos.x, piv.x, 0.01) and near(net.nodes[c1].pos.x, piv.x, 0.01), "MI-02 nodes rotated 90 deg")
	var mid_after := net.lut(cs).at_t(0.5)
	var exp_rel := Vector3(-(mid_before.z - piv.z), 0.0, mid_before.x - piv.x)
	check(vnear(mid_after, Vector3(piv.x + exp_rel.x, mid_before.y, piv.z + exp_rel.z), 0.1), "MI-02 curve handles rotated consistently")
	check(net.undo(), "MI-02 undo rotate")

	# MI-03 曲线中点手柄弯折：曲线中点精准落到目标点
	var snap_bend := net.to_json()
	var target_mid := Vector3(30, 1, 20)
	check(MoveOps.bend_segment(net, s0, target_mid), "MI-03 bend segment")
	var got_mid := net.lut(s0).at_t(0.5)
	check(near(got_mid.x, target_mid.x, 0.05) and near(got_mid.z, target_mid.z, 0.05), "MI-03 bent midpoint hits target: " + str(got_mid))
	check(not net.is_straight(s0), "MI-03 straight segment becomes curved")
	check(net.undo() and net.to_json() == snap_bend, "MI-03 undo bend")

	# MI-05 坡度对齐（4 节点高低不平链 -> 均匀恒定纵坡 0 -> 4 -> 8 -> 12 m）
	var snap_slope := net.to_json()
	check(MoveOps.align_slope(net, PackedInt32Array([n0, n1, n2, n3])), "MI-05 align slope")
	check(near(net.nodes[n1].pos.y, 4.0, 0.05) and near(net.nodes[n2].pos.y, 8.0, 0.05),
		"MI-05 intermediate heights interpolated linearly: %.2f, %.2f" % [net.nodes[n1].pos.y, net.nodes[n2].pos.y])
	check(near(net.lut(s0).max_grade(), net.lut(s1).max_grade(), 0.002), "MI-05 uniform grade across chain")
	check(net.undo() and net.to_json() == snap_slope, "MI-05 undo align slope")

	# MI-05 等高对齐
	check(MoveOps.align_height(net, PackedInt32Array([n0, n1, n2, n3]), 6.0), "MI-05 align height")
	check(near(net.nodes[n0].pos.y, 6.0, 0.01) and near(net.nodes[n3].pos.y, 6.0, 0.01), "MI-05 all nodes leveled to 6m")
	check(net.undo(), "MI-05 undo align height")

	# MI-02 防止拖动压成零长退化段 + 弯折极远地平线安全限幅
	check(not MoveOps.translate(net, PackedInt32Array([n1]), Vector3(-60, 0, 0)), "MI-02 rejects collapse to zero-length segment")
	var snap_far := net.to_json()
	check(MoveOps.bend_segment(net, s0, Vector3(30, 0, 500000.0)), "MI-03 far-horizon bend clamped safely")
	check(net.check().is_empty() and net.lut(s0).length < 1000.0, "MI-03 clamped bend keeps invariants and bounded length")
	net.undo()
	check(net.to_json() == snap_far, "MI-03 undo clamped bend")

	# MI-04 提取片段 + 旋转镜像粘贴 + 双向对齐翻转 + flags 保留 + 越界拒绝 + 单步撤销
	net.begin("set_align_and_flags")
	var t0 := net.add_node(Vector3(0, 0, 220))
	var t1 := net.add_node(Vector3(60, 0, 220))
	var t2 := net.add_node(Vector3(120, 0, 220))
	net.add_straight(t0, t1, &"road_small")
	net.add_straight(t1, t2, &"road_medium")
	net.set_node_override(t1, "align", "left")
	net.set_node_flags(t1, 7)
	net.commit()
	var snip := MoveOps.extract_snippet(net, PackedInt32Array([t0, t1, t2]), PackedInt32Array(), "test_snip")
	check(not snip.is_empty() and snip.nodes.size() == 3 and snip.segments.size() == 2, "MI-04 extract snippet")
	var before_paste := net.to_json()
	var pp := MoveOps.build_paste(net, snip, Vector3(60, 0, -160), deg_to_rad(30.0), true, 12.0, false)
	check(pp.ok and pp.new_segments.size() == 2, "MI-04 rotated+mirrored+elevated paste succeeds: " + str(pp.errors))
	var found_right := false
	var found_flags := false
	for nid in pp.new_nodes:
		if str(net.nodes[nid].overrides.get("align", "")) == "right":
			found_right = true
		if net.nodes[nid].flags == 7:
			found_flags = true
	check(found_right, "MI-04 mirror flips two-way node align left->right")
	check(found_flags, "MI-04 paste restores node flags")
	check(net.undo() and net.to_json() == before_paste, "MI-04 paste single undo")
	# 越界标高 (> ELEVATION_MAX) 拒绝粘贴
	var pp_oob := MoveOps.build_paste(net, snip, Vector3(60, 0, -160), 0.0, false, 65.0, false)
	check(not pp_oob.ok and pp_oob.errors.has("out_of_bounds"), "MI-04 paste rejects elevation above ELEVATION_MAX: " + str(pp_oob.errors))
	check(net.check().is_empty(), "MI invariants")


func _test_node_controller() -> void:
	var net := Network.new()
	var pa := Plan.new()
	pa.start = Anchor.free_at(Vector3(-120, 0, 0))
	pa.end = Anchor.free_at(Vector3(120, 0, 0))
	Planner.build(net, pa)
	var pb := Plan.new()
	pb.start = Anchor.free_at(Vector3(0, 0, -120))
	pb.end = Anchor.free_at(Vector3(0, 0, 120))
	Planner.build(net, pb)
	var cross: int = net.nodes_near(Vector3.ZERO, 1.0)[0]
	var base_trim: float = net.trim(net.nodes[cross].segments[0], cross)

	# NC-01 偏移推大路口裁切 + 转角 + 压平 + 存档往返逐字节一致
	net.begin("nc_edit")
	net.set_node_override(cross, "offset", 8.0)
	net.set_node_override(cross, "corner", 14.0)
	net.set_node_override(cross, "flat", true)
	net.commit()
	var new_trim: float = net.trim(net.nodes[cross].segments[0], cross)
	check(new_trim >= base_trim + 7.5, "NC-01 offset pushes trim outward (%.1f -> %.1f)" % [base_trim, new_trim])
	var j1 := net.to_json()
	var loaded := Network.new()
	check(loaded.load_json(j1) == "", "NC-01 load overrides json")
	check(loaded.to_json() == j1, "NC-01 overrides roundtrip byte identical")
	check(near(loaded.trim(loaded.nodes[cross].segments[0], cross), new_trim, 0.01), "NC-01 loaded geometry matches")

	# NC-01 度=2 节点类型覆盖（中间节点强制转为路口）
	var mnet := Network.new()
	mnet.begin("deg2")
	var a := mnet.add_node(Vector3(0, 0, 0))
	var b := mnet.add_node(Vector3(60, 0, 0))
	var c := mnet.add_node(Vector3(120, 0, 0))
	mnet.add_straight(a, b, &"road_small")
	mnet.add_straight(b, c, &"road_small")
	mnet.commit()
	check(mnet.shape(b).kind == Junction.Kind.MIDDLE, "NC-01 default deg2 is MIDDLE")
	mnet.begin("force_junc")
	mnet.set_node_override(b, "type", "junction")
	mnet.commit()
	check(mnet.shape(b).kind == Junction.Kind.JUNCTION, "NC-01 type override forces JUNCTION")
	mnet.undo()
	check(mnet.shape(b).kind == Junction.Kind.MIDDLE, "NC-01 undo restores MIDDLE")


func _test_templates() -> void:
	var list := Template.list_all()
	check(list.size() >= 3, "T-01 built-in templates listed: %d" % list.size())
	for id in ["builtin_trumpet", "builtin_cloverleaf", "builtin_roundabout_ic"]:
		var snip := Template.get_snippet(id)
		check(Template.validate_snippet(snip), "T-01 builtin valid: " + id)
		var net := Network.new()
		var p := MoveOps.build_paste(net, snip, Vector3(0, 0, 0), deg_to_rad(45.0), false, 0.0, false)
		check(p.ok and net.segments.size() >= 8, "T-01 stamp rotated %s ok (%d segs, errs=%s)" % [id, net.segments.size(), str(p.errors)])
		check(net.check().is_empty(), "T-01 invariants after " + id)
		check(net.undo() and net.segments.is_empty(), "T-01 single undo removes stamped " + id)

	# 镜像单行环岛立交：自动反转单行方向保持右行逆时针环流
	var rb_snip := Template.get_snippet("builtin_roundabout_ic")
	var mnet_ic := Network.new()
	var mp := MoveOps.build_paste(mnet_ic, rb_snip, Vector3.ZERO, 0.0, true, 0.0, false)
	check(mp.ok, "T-01 mirrored roundabout_ic builds cleanly: " + str(mp.errors))
	var ring_segs := PackedInt32Array()
	for sid in mnet_ic.segments:
		if mnet_ic.segments[sid].profile == &"oneway_small":
			ring_segs.append(sid)
	if ring_segs.size() >= 2:
		var s0 = mnet_ic.segments[ring_segs[0]]
		var pa: Vector3 = mnet_ic.nodes[s0.a].pos
		var pb: Vector3 = mnet_ic.nodes[s0.b].pos
		# 右行逆时针（XZ 平面绕原点 +Y 轴）：a.x * b.z - a.z * b.x < 0
		check(pa.x * pb.z - pa.z * pb.x < 0.0, "T-01 mirrored roundabout preserves CCW right-hand circulation")
		check(not Lanes.find_route(mnet_ic, ring_segs[0], ring_segs[1], 1).is_empty(), "T-01 mirrored roundabout lane route valid")

	# 路径穿越防护
	check(Template.get_snippet("user_../road_plans/quick").is_empty(), "T-01 blocks path traversal on get_snippet")
	check(not Template.delete_template("user_../road_plans/quick"), "T-01 blocks path traversal on delete_template")

	# 保存自定义模板 -> 重读列表 -> 摆放 -> 删除清理
	var base := Template.get_snippet("builtin_roundabout_ic")
	var saved_id := Template.save_snippet("MyCustomIC", base)
	check(saved_id == "user_mycustomic", "T-01 save custom template id=" + saved_id)
	var reloaded := Template.get_snippet(saved_id)
	check(Template.validate_snippet(reloaded), "T-01 reload custom template valid")
	var has_in_list := false
	for item in Template.list_all():
		if str(item.id) == saved_id:
			has_in_list = true
	check(has_in_list, "T-01 custom template appears in list_all")
	check(Template.delete_template(saved_id), "T-01 delete custom template")


func _test_cutouts() -> void:
	var net := Network.new()
	net.begin("flat_only")
	var a := net.add_node(Vector3(0, 0, 0))
	var b := net.add_node(Vector3(80, 0, 0))
	net.add_straight(a, b, &"highway")
	net.commit()
	var c0 := Mesher.collect_cutouts(net)
	check((c0[0] as Array).is_empty(), "surface road generates 0 cutouts")

	net.begin("sunken_slope")
	var c := net.add_node(Vector3(0, 0, 60))
	var d := net.add_node(Vector3(90, -12, 60))
	net.add_straight(c, d, &"highway", &"auto")
	net.commit()
	var c1 := Mesher.collect_cutouts(net)
	var pos_arr: Array = c1[0]
	var size_arr: Array = c1[1]
	check(pos_arr.size() == 1, "straight sunken slope merges into 1 cutout box, got %d" % pos_arr.size())
	if pos_arr.size() == 1:
		var pv: Vector4 = pos_arr[0]
		var sv: Vector4 = size_arr[0]
		# 0 -> -12 over 90m: reaches -5.2m at x = 39m, so center ~19.5m, half_len ~19.5m
		check(near(pv.x, 19.5, 1.5) and near(pv.y, 60.0, 0.2), "cutout centered on open trench: " + str(pv))
		check(near(sv.x, 19.6, 1.5) and sv.y > 7.5, "cutout size covers open trench & road width: " + str(sv))


func _test_studio_phase3() -> void:
	var app = Studio.instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	var net = app.net
	app.rig.focus = Vector3(60, 0, 0)
	app.rig.distance = 360.0
	app.rig.yaw = 0.0
	app.rig.pitch = deg_to_rad(70.0)
	app.rig.apply()

	# 建一条 2 段折线用于测试 Move It 框选/升降/复制粘贴、Node Controller、Template 工具
	net.begin("studio_p3")
	var n0: int = net.add_node(Vector3(0, 0, 0))
	var n1: int = net.add_node(Vector3(60, 0, 0))
	var n2: int = net.add_node(Vector3(120, 0, 0))
	net.add_straight(n0, n1, &"road_small")
	net.add_straight(n1, n2, &"road_small")
	net.commit()

	# Move It 工具：框选 + 升降 + 复制粘贴
	app.set_tool("move")
	check(app.toolbar.buttons["move_slope"].visible, "Move It context toolbar visible")
	var p_tl: Vector2 = app.rig.cam.unproject_position(Vector3(-20, 0, -40))
	var p_br: Vector2 = app.rig.cam.unproject_position(Vector3(140, 0, 40))
	app.press_at(p_tl)
	app.pointer_at(p_br, true)
	app.release_at(p_br)
	check(app.tools.move.sel_nodes.size() == 3 and app.tools.move.sel_segs.size() == 2,
		"MI-01 studio marquee selects 3 nodes & 2 segs, got %d/%d" % [app.tools.move.sel_nodes.size(), app.tools.move.sel_segs.size()])
	app._on_elevation_step(1)
	check(near(net.nodes[n1].pos.y, 12.0, 0.01), "MI-02 PgUp lifts selected nodes to 12 m")
	check(app.toolbar.elevation_label.text.contains("12 m"), "MI-02 toolbar elevation label reflects lifted selection")
	# ESC 在 Move It 中先清空选区再退出工具
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	app._key(esc)
	check(app.current_name == "move" and not app.tools.move.has_selection(), "ESC clears Move It selection before exiting tool")
	net.undo()
	check(near(net.nodes[n1].pos.y, 0.0, 0.01), "MI-02 undo lifts back to 0 m")

	# 画路切隧道模式后切到 Move It 不应锁死在地下视图
	app.set_tool("road")
	app.set_elev_mode(&"tunnel")
	check(app.snapper.underground, "road tunnel mode activates underground")
	app.set_tool("move")
	check(not app.snapper.underground, "switching to move tool exits road tunnel underground lock")
	app.set_elev_mode(&"auto")

	# Node Controller 工具：点选中间节点，加偏移 + 切类型 + C- 退回自动
	app.set_tool("node")
	check(app.toolbar.buttons["node_align"].visible, "Node Controller context toolbar visible")
	app.click_at(app.rig.cam.unproject_position(Vector3(60, 0, 0)))
	check(app.tools.node.selected == n1, "NC-01 studio clicks selects node n1")
	app._on_node_action("type")
	check(net.shape(n1).kind == Junction.Kind.JUNCTION, "NC-01 studio toolbar switches node to JUNCTION")
	app._on_node_action("off_up")
	check(near(app.tools.node.current_offset(), 2.0, 0.01), "NC-01 studio toolbar increases offset to +2m")
	app._on_node_action("cor_down")
	for _k in 4:
		app._on_node_action("cor_down")
	check(app.tools.node.current_corner() < 0.0, "NC-01 C- past 0 returns corner to auto")
	app._on_node_action("reset")
	check(net.nodes[n1].overrides.is_empty(), "NC-01 reset clears overrides")

	# Template 工具：切换模板并点击落盘
	app.set_tool("template")
	check(app.toolbar.buttons["tpl_select"].visible, "Template context toolbar visible")
	app._on_template_selected("builtin_roundabout_ic")
	var segs_before: int = net.segments.size()
	app.click_at(app.rig.cam.unproject_position(Vector3(60, 0, -450)))
	check(net.segments.size() >= segs_before + 10, "T-01 studio template click stamps roundabout interchange")
	check(net.check().is_empty(), "phase3 studio final invariants")
	app.queue_free()
