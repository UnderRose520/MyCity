extends "res://tests/road_check.gd"
## 带渲染截图：城市路口、分合流导流区、门式墩、桥/坡/隧道与地下视图、一键环岛、
## 苜蓿叶与四层定向立交、幽灵预览（含平行路）、桌面与窄屏中英布局检查。

const Studio = preload("res://road/app/road_studio.tscn")
const Lanes = preload("res://road/core/lanes.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
const Roundabout = preload("res://road/build/roundabout.gd")
const Lang = preload("res://core/i18n.gd")

var app
var out_dir := "res://.local/qa/road"
var shots := []


func _arg(name: String, fallback: String) -> String:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--" + name + "="):
			return a.split("=", true, 1)[1]
	return fallback


func shot(name: String) -> void:
	for i in 5:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var path := out_dir.path_join(name + ".png")
	var err := img.save_png(path)
	check(err == OK, "save " + name)
	shots.append("%s %dx%d" % [name, img.get_width(), img.get_height()])
	print("shot ", name, " ", img.get_width(), "x", img.get_height())


func _anchor(p: Vector3) -> Anchor:
	var net = app.net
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


func road(a: Vector3, b: Vector3, profile: StringName, elbow := Vector3(INF, 0, 0),
		elev_mode := &"auto", parallel := false, gap := 4.0) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.elev_mode = elev_mode
	p.parallel = parallel
	p.parallel_gap = gap
	p.start = _anchor(a)
	p.end = _anchor(b)
	if elbow.x < INF:
		p.mode = Plan.Mode.CURVE
		p.elbow = elbow
		p.has_elbow = true
	var ok := Planner.build(app.net, p)
	check(ok, "demo road %s->%s %s %s" % [a, b, profile, str(p.errors)])
	return p


func free_road(a: Vector3, b: Vector3, profile: StringName, start_dir: Vector3) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.mode = Plan.Mode.FREEFORM
	p.start = _anchor(a)
	p.end = _anchor(b)
	p.start_dir = start_dir
	var ok := Planner.build(app.net, p)
	check(ok, "demo free %s->%s %s %s" % [a, b, profile, str(p.errors)])
	return p


func cam(focus: Vector3, distance: float, yaw_deg: float, pitch_deg: float) -> void:
	app.rig.focus = focus
	app.rig.distance = distance
	app.rig.yaw = deg_to_rad(yaw_deg)
	app.rig.pitch = deg_to_rad(pitch_deg)
	app.rig.apply()


func _rot90(v: Vector3, k: int) -> Vector3:
	var p := v
	for _i in k:
		p = Vector3(-p.z, p.y, p.x)
	return p


func build_city_and_roundabout() -> void:
	road(Vector3(-300, 0, 0), Vector3(300, 0, 0), &"road_large")
	road(Vector3(0, 0, -220), Vector3(0, 0, 220), &"road_medium")
	road(Vector3(-160, 0, -180), Vector3(-160, 0, 0), &"road_small")
	road(Vector3(150, 0, 0), Vector3(260, 0, -170), &"road_small")
	road(Vector3(0, 0, 130), Vector3(190, 0, 210), &"road_small", Vector3(120, 0, 130))
	# 在 (-160, 0, 160) 建十字后一键改造为环岛（E-06）
	var rc := Vector3(-160, 0, 160)
	road(rc + Vector3(-120, 0, 0), rc + Vector3(120, 0, 0), &"road_medium")
	road(rc + Vector3(0, 0, -120), rc + Vector3(0, 0, 120), &"road_medium")
	var cn: int = app.net.nodes_near(rc, 1.0)[0]
	var rs := Roundabout.Spec.new()
	rs.target_node = cn
	rs.radius = 36.0
	rs.profile = &"oneway_small"
	var rp := Roundabout.build(app.net, rs)
	check(rp.ok, "demo roundabout conversion " + str(rp.errors))


func build_features_showcase() -> void:
	# 展区 A：高速分合流导流区（3->2+1）+ 3->4 过渡段（E-03、E-04）
	var f := Vector3(850, 0, 0)
	road(f + Vector3(-160, 0, 0), f + Vector3(-80, 0, 0), &"highway_4")
	road(f + Vector3(-80, 0, 0), f + Vector3(0, 0, 0), &"highway")
	road(f + Vector3(0, 0, 0), f + Vector3(160, 0, 0), &"highway_2")
	road(f + Vector3(0, 0, 0), f + Vector3(140, 0, 56), &"ramp", f + Vector3(70, 0, 24))
	# 展区 B：门式墩 + 钢拱桥 + 混凝土坡道 + 下沉隧道洞门与地下段（E-01、E-02）
	var m := Vector3(850, 0, 220)
	road(m + Vector3(-160, 0, 0), m + Vector3(160, 0, 0), &"highway")
	# 斜跨门式墩（上层与下层夹角 ~22°）+ 钢拱桥跨段
	road(m + Vector3(-110, 12, -50), m + Vector3(0, 12, 0), &"highway", Vector3(INF, 0, 0), &"elevated")
	road(m + Vector3(0, 12, 0), m + Vector3(110, 12, 50), &"highway", Vector3(INF, 0, 0), &"bridge")
	# 强制坡道挡墙 + 下沉进入地下隧道
	road(m + Vector3(-160, 0, 90), m + Vector3(-70, 12, 90), &"highway", Vector3(INF, 0, 0), &"slope")
	road(m + Vector3(-70, 12, 90), m + Vector3(20, 0, 90), &"highway", Vector3(INF, 0, 0), &"slope")
	road(m + Vector3(20, 0, 90), m + Vector3(110, -12, 90), &"highway", Vector3(INF, 0, 0), &"auto")
	road(m + Vector3(110, -12, 90), m + Vector3(200, -12, 90), &"highway", Vector3(INF, 0, 0), &"auto")


func build_cloverleaf(o: Vector3) -> void:
	road(o + Vector3(-380, 0, 10), o + Vector3(380, 0, 10), &"highway", Vector3(INF, 0, 0), &"auto", true, 4.0)
	road(o + Vector3(-10, 12, -380), o + Vector3(-10, 12, 380), &"highway", Vector3(INF, 0, 0), &"auto", true, 4.0)
	for k in 4:
		var y0 := 0.0 if k % 2 == 0 else 12.0
		var y1 := 12.0 - y0
		road(o + _rot90(Vector3(-310, y0, 10), k), o + _rot90(Vector3(-10, y1, 310), k), &"ramp",
			o + _rot90(Vector3(-175, 6.0, 175), k))
		var p_a := o + _rot90(Vector3(65, y0, 10), k)
		var p_b := o + _rot90(Vector3(145, lerpf(y0, y1, 0.33), 85), k)
		var p_c := o + _rot90(Vector3(85, lerpf(y0, y1, 0.67), 145), k)
		var p_d := o + _rot90(Vector3(10, y1, 65), k)
		var s1 := road(p_a, p_b, &"ramp", o + _rot90(Vector3(145, lerpf(y0, y1, 0.16), 42), k))
		free_road(p_b, p_c, &"ramp", s1.end_dir)
		road(p_c, p_d, &"ramp", o + _rot90(Vector3(42, lerpf(y0, y1, 0.84), 145), k))


func build_stack(o: Vector3) -> void:
	road(o + Vector3(-440, 0, 10), o + Vector3(440, 0, 10), &"highway", Vector3(INF, 0, 0), &"auto", true, 4.0)
	road(o + Vector3(-10, 12, -440), o + Vector3(-10, 12, 440), &"highway", Vector3(INF, 0, 0), &"auto", true, 4.0)
	for k in 4:
		var y0 := 0.0 if k % 2 == 0 else 12.0
		var y1 := 12.0 - y0
		var top_y := 22.0 if k % 2 == 0 else 32.0
		road(o + _rot90(Vector3(-370, y0, 10), k), o + _rot90(Vector3(-10, y1, 370), k), &"ramp",
			o + _rot90(Vector3(-190, 6.0, 190), k))
		var p_start := o + _rot90(Vector3(-280, y0, 10), k)
		var p_rise := o + _rot90(Vector3(-140, lerpf(y0, top_y, 0.62), 65), k)
		var p_peak := o + _rot90(Vector3(55, top_y, -55), k)
		var p_drop := o + _rot90(Vector3(65, lerpf(top_y, y1, 0.35), -140), k)
		var p_end := o + _rot90(Vector3(10, y1, -280), k)
		road(p_start, p_rise, &"ramp", o + _rot90(Vector3(-200, lerpf(y0, top_y, 0.28), 38), k))
		road(p_rise, p_peak, &"ramp", o + _rot90(Vector3(-45, top_y, 45), k))
		road(p_peak, p_drop, &"ramp", o + _rot90(Vector3(75, top_y, -75), k))
		road(p_drop, p_end, &"ramp", o + _rot90(Vector3(38, lerpf(top_y, y1, 0.72), -200), k))


func _click(pos: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	motion.global_position = pos
	root.push_input(motion, true)
	await process_frame
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = pos
		event.global_position = pos
		event.button_index = MOUSE_BUTTON_LEFT
		event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		event.pressed = down
		root.push_input(event, true)
		await process_frame


func _check_trumpet() -> void:
	var net = app.net
	var incoming := {}
	var outgoing := {}
	var west := Vector3.INF
	for node in net.nodes.values():
		if node.segments.size() == 1 and net.segments[node.segments[0]].a == node.id and node.pos.x < west.x:
			west = node.pos
	check(west.is_finite(), "T-01 placed trumpet has ports")
	if not west.is_finite():
		return
	var origin := west + Vector3(340, 0, -10)
	var ports := {"W": Vector2(-340, 10), "E": Vector2(340, -10), "S": Vector2(10, 340)}
	for node in net.nodes.values():
		if node.segments.size() != 1:
			continue
		var sid: int = node.segments[0]
		var offset: Vector3 = node.pos - origin
		var entry: bool = net.segments[sid].a == node.id
		var endpoints := incoming if entry else outgoing
		var port := "W" if offset.x < -330 else ("E" if offset.x > 330 else "S")
		var expected: Vector2 = ports[port]
		if not entry:
			expected *= Vector2(-1, 1) if port == "S" else Vector2(1, -1)
		check(not endpoints.has(port) and Vector2(offset.x, offset.z).distance_to(expected) < 1.5, "T-01 unique port " + port)
		endpoints[port] = sid
	var branches := {
		"WS": [Vector2(-220, 10), Vector2(-10, 220)],
		"SE": [Vector2(10, 220), Vector2(220, 10)],
		"ES": [Vector2(270, -10), Vector2(-10, 160)],
		"SW": [Vector2(10, 160), Vector2(60, -10)],
	}
	for src in ports:
		for dst in ports:
			if src == dst:
				continue
			var route := Lanes.find_route(net, incoming.get(src, 0), outgoing.get(dst, 0), 1)
			var ramps := PackedInt32Array()
			for sid in route:
				if net.segments[sid].profile == &"ramp":
					ramps.append(sid)
			var pair: String = src + dst
			var correct := not route.is_empty() and ramps.is_empty() and not branches.has(pair)
			if branches.has(pair) and not ramps.is_empty():
				var start: Vector3 = net.nodes[net.segments[ramps[0]].a].pos - origin
				var finish: Vector3 = net.nodes[net.segments[ramps[-1]].b].pos - origin
				correct = Vector2(start.x, start.z).distance_to(branches[pair][0]) < 1.5 and Vector2(finish.x, finish.z).distance_to(branches[pair][1]) < 1.5
			check(correct, "T-01 port and ramp " + pair + " " + str(ramps))
			print("T-01 ", pair, " route=", route, " ramps=", ramps)


func _lane_shots(prefix: String, narrow: bool) -> void:
	var nid: int = app.net.nodes_near(Vector3.ZERO, 1.0)[0]
	cam(Vector3(0, 0, 13 if narrow else 5), 96 if narrow else 82, 0, 74)
	app.overlay.toast = ""
	app.set_tool("lane")
	app.click_at(app.rig.cam.unproject_position(Vector3.ZERO))
	var lane = app.tools.lane
	check(lane.selected == nid and not lane.lane_arcs.is_empty(), "TM-02 select city cross")
	lane.cycle_control()
	lane.cycle_control()
	lane.toggle_guides()
	lane.cycle_filler()
	app.pointer_at(Vector2(8, 8))
	await process_frame
	await process_frame
	var scroll: ScrollContainer = app.toolbar.row_main.get_parent()
	scroll.ensure_control_visible(app.toolbar.buttons.lane_reset)
	var bar: Rect2 = app.toolbar.blocking_rect()
	var clear_map := Rect2(Vector2.ZERO, Vector2(bar.size.x, bar.position.y)).grow(-10.0)
	var cuts_visible := true
	for dot: Array in lane.lane_dots:
		cuts_visible = cuts_visible and clear_map.has_point(app.rig.cam.unproject_position(dot[0]))
	check(cuts_visible, "TM-02 lane dots above toolbar")
	var smallest := Vector2(INF, INF)
	for button: Control in app.toolbar.buttons.values():
		if button.visible:
			smallest = smallest.min(button.size)
	check(smallest.x >= 48.0 and smallest.y >= 48.0 and bar.size.y <= root.get_visible_rect().size.y * 0.35, "lane toolbar size")
	print("lane layout ", bar.size, " smallest ", smallest)
	await shot(prefix + "_lane_tmpe_imt")
	scroll.scroll_horizontal = 0
	app.set_tool("")
	cam(Vector3(0, 0, 14), 124, -22, 58)
	app.set_traffic(true)
	var sim = app.traffic
	var phases := Lanes.signal_phases(app.net, nid)
	for frame: int in 160:
		if frame % 36 == 0:
			for phase: Array in phases:
				for sid: int in phase:
					var direction := 1 if app.net.segments[sid].b == nid else -1
					sim.spawn_direct(sid, phase[1] if sid == phase[0] else phase[0], direction)
		sim.tick(0.05)
	app.traffic_view.sync()
	check(sim.agent_count() >= 4 and app.traffic_view._lights.mesh != null, "SIM-02 live traffic and lights")
	await shot(prefix + "_traffic_sim")
	app.set_congestion_view(true)
	var heat: MeshInstance3D = app.traffic_view._heat
	check(heat.visible and heat.mesh != null and heat.mesh.get_surface_count() == 1, "SIM-02 heatmap mesh")
	var colors: PackedColorArray = heat.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var varied := false
	for color: Color in colors:
		if not color.is_equal_approx(colors[0]):
			varied = true
			break
	check(varied, "SIM-02 congestion colors vary between segments")
	await shot(prefix + "_traffic_heatmap")
	app.set_congestion_view(false)
	check(not heat.visible and app.traffic.enabled, "SIM-02 hiding heat keeps traffic running")
	app.set_traffic(false)
	sim.clear()
	for edit: int in 4:
		app.net.undo()


func _cases() -> void:
	out_dir = _arg("out", out_dir)
	var size_arg := _arg("size", "")
	Lang.set_language(_arg("lang", "zh"))
	app = Studio.instantiate()
	root.add_child(app)
	await process_frame
	if size_arg != "":
		var parts := size_arg.split("x")
		get_root().size = Vector2i(int(parts[0]), int(parts[1]))
		await process_frame

	build_city_and_roundabout()
	build_features_showcase()
	build_cloverleaf(Vector3(0, 0, -1000))
	build_stack(Vector3(1100, 0, -1000))
	check(app.net.check().is_empty(), "demo invariants " + str(app.net.check()))

	var prefix := _arg("prefix", "desk")
	# 布局：工具栏占比与热区（04 §7）
	var vp: Vector2 = root.get_visible_rect().size
	var bar: Rect2 = app.toolbar.blocking_rect()
	var ratio := bar.size.y / vp.y
	check(ratio <= 0.35, "toolbar height ratio %.2f <= 0.35 at %s" % [ratio, str(vp)])
	var smallest := Vector2(INF, INF)
	for key in app.toolbar.buttons:
		var b: Control = app.toolbar.buttons[key]
		if b.visible:
			smallest = smallest.min(b.size)
	check(smallest.x >= 48.0 and smallest.y >= 44.0, "smallest hot zone %s" % str(smallest))
	print("layout viewport ", vp, " toolbar ", bar.size, " ratio ", snappedf(ratio, 0.01), " smallest button ", smallest)

	# 1. 城市十字与环岛改造
	cam(Vector3(0, 0, 0), 150, -30, 48)
	await shot(prefix + "_city_cross")
	await _lane_shots(prefix, vp.x < 1000.0)
	cam(Vector3(-160, 0, 160), 185, -20, 56)
	app.set_tool("roundabout")
	await shot(prefix + "_roundabout_converted")
	app.set_tool("road")

	# 2. 高速分合流导流区 + 4->3 过渡段
	cam(Vector3(850, 0, 12), 140, -15, 58)
	await shot(prefix + "_fork_gore")

	# 3. 门式墩 + 钢拱桥 + 坡道挡墙 + 隧道洞门
	cam(Vector3(865, 6, 255), 210, -40, 26)
	await shot(prefix + "_portal_bridge_slope")

	# 4. 地下视图（隧道管廊清晰可见）
	app._underground_forced = true
	app._sync_ui()
	cam(Vector3(960, -4, 310), 170, -35, 35)
	await shot(prefix + "_tunnel_underground")
	app._underground_forced = false
	app._sync_ui()

	# 5. 完整苜蓿叶立交与四层定向立交
	cam(Vector3(0, 6, -1000), 620, -30, 48)
	await shot(prefix + "_cloverleaf")
	cam(Vector3(1100, 14, -1000), 660, -35, 36)
	await shot(prefix + "_stack_4level")

	# 6. 平行路幽灵预览
	app.set_tool("road")
	app.set_profile(&"highway")
	app._on_option("parallel", true)
	cam(Vector3(160, 0, 110), 260, -20, 58)
	var cam3: Camera3D = app.rig.cam
	app.snapper.snapping = false
	app.click_at(cam3.unproject_position(Vector3(110, 0, 75)))
	app.pointer_at(cam3.unproject_position(Vector3(260, 0, 75)))
	await shot(prefix + "_ghost_parallel")
	app.secondary_at(Vector2.ZERO)
	app._on_option("parallel", false)

	# 7. 高架曲线第二步：等长圆弧吸附 + 切线导向框 + 标高三维投影线
	app.set_tool("road")
	app.set_profile(&"highway")
	app.set_mode(1)
	app.tools.road.elevation = 12.0
	app._sync_ui()
	cam(Vector3(210, 6, -150), 260, -28, 42)
	app.snapper.snapping = true
	app.click_at(cam3.unproject_position(Vector3(120, 12, -190)))
	app.click_at(cam3.unproject_position(Vector3(200, 12, -190)))
	app.pointer_at(cam3.unproject_position(Vector3(201, 12, -112)))
	await shot(prefix + "_curve_elev_guide")
	app.secondary_at(Vector2.ZERO)
	app.secondary_at(Vector2.ZERO)
	app.tools.road.elevation = 0.0
	app.set_mode(0)

	# 8. Move It 选中路段显示弯曲中点手柄与上下文工具栏
	app.set_tool("move")
	cam(Vector3(80, 0, 140), 210, -25, 52)
	app.click_at(cam3.unproject_position(Vector3(95, 0, 155)))
	await shot(prefix + "_move_handles")

	# 9. Node Controller 选中十字路口并推大偏移 (+6 m)
	app.set_tool("node")
	cam(Vector3(0, 0, 0), 155, -30, 48)
	app.click_at(cam3.unproject_position(Vector3(0, 0, 0)))
	app._on_node_action("off_up")
	app._on_node_action("off_up")
	app._on_node_action("off_up")
	await shot(prefix + "_node_controller")
	app._on_node_action("reset")

	app.do_action("new")
	await process_frame
	await _click(app.toolbar.buttons.tool_template.get_global_rect().get_center())
	await process_frame
	await process_frame
	var picker: OptionButton = app.toolbar.buttons.tpl_select
	check(app.current_name == "template" and picker.visible and picker.selected == 0, "T-01 toolbar opens trumpet")
	picker.item_selected.emit(0)
	var scroll: ScrollContainer = app.toolbar.row_main.get_parent()
	var mirror: Button = app.toolbar.buttons.tpl_mirror
	for step in 8:
		if scroll.get_global_rect().encloses(mirror.get_global_rect()):
			break
		var wheel := InputEventMouseButton.new()
		wheel.position = scroll.get_global_rect().get_center()
		wheel.button_index = MOUSE_BUTTON_WHEEL_RIGHT
		wheel.pressed = true
		root.push_input(wheel, true)
		wheel.pressed = false
		root.push_input(wheel, true)
		await process_frame
	print("T-01 toolbar scroll=", scroll.scroll_horizontal, " mirror=", mirror.get_global_rect())
	check(scroll.get_global_rect().encloses(mirror.get_global_rect()), "T-01 mirror reachable by scrolling")
	await _click(mirror.get_global_rect().get_center())
	check(app.tools.template.mirror, "T-01 mirror accepts click")
	await _click(mirror.get_global_rect().get_center())
	cam(Vector3(0, 0, 140), 920, 0, 75)
	var location := cam3.unproject_position(Vector3.ZERO)
	app.pointer_at(location)
	var tool = app.tools.template
	check(tool.template_id == "builtin_trumpet" and not tool.anarchy and not tool.mirror and tool.plan != null and tool.plan.ok and app.net.segments.is_empty() and app.view._ghost.mesh != null, "T-01 valid preview on blank map")
	await shot(prefix + "_template_preview")
	await _click(location)
	app.set_tool("road")
	check(not app.net.segments.is_empty() and app.net.segments.size() == tool.snippet.segments.size() and app.net.check().is_empty(), "T-01 full template committed")
	print("T-01 placed nodes=", app.net.nodes.size(), " segments=", app.net.segments.size())
	_check_trumpet()
	await shot(prefix + "_template_placed")
	app.do_action("undo")
	check(app.net.segments.is_empty() and app.net.nodes.is_empty(), "T-01 undo restores blank map")

	var grid: Button = app.toolbar.buttons.snap_grid
	await process_frame
	for step in 12:
		if scroll.get_global_rect().encloses(grid.get_global_rect()):
			break
		var wheel := InputEventMouseButton.new()
		wheel.position = scroll.get_global_rect().get_center()
		wheel.button_index = MOUSE_BUTTON_WHEEL_DOWN
		for down in [true, false]:
			wheel.pressed = down
			root.push_input(wheel, true)
		await process_frame
	await RenderingServer.frame_post_draw
	await process_frame
	print("Snap toolbar scroll=", scroll.scroll_horizontal, " grid=", grid.get_global_rect())
	check(scroll.get_global_rect().encloses(grid.get_global_rect()), "grid toggle reachable in road toolbar")
	await _click(grid.get_global_rect().get_center())
	cam(Vector3(0, 0, 52), 350, 0, 80)
	app.pointer_at(cam3.unproject_position(Vector3(21, 0, -29)))
	var snapped = app.tools.road.hover
	check(grid.button_pressed and snapped.hint == "grid" and snapped.pos.distance_to(Vector3(24, 0, -32)) < 0.1, "grid button snaps a free start")
	await shot(prefix + "_snap_grid")
	var master: Button = app.toolbar.buttons.opt_snap
	scroll.ensure_control_visible(master)
	await process_frame
	await _click(master.get_global_rect().get_center())
	check(grid.disabled and grid.button_pressed and not app.toolbar.buttons.snap_geometry.disabled, "master remembers grid but leaves roads independent")
	app.set_mode(1)
	app.click_at(cam3.unproject_position(Vector3(-80, 0, 0)))
	app.click_at(cam3.unproject_position(Vector3.ZERO))
	app.pointer_at(cam3.unproject_position(Vector3(0, 0, 80)))
	app.overlay.toast = ""
	await RenderingServer.frame_post_draw
	var redrawn := [false]
	app.overlay.draw.connect(func(): redrawn[0] = true, CONNECT_ONE_SHOT)
	app.rig.tilt_by(-0.5)
	await RenderingServer.frame_post_draw
	check(redrawn[0] and app.tools.road.points.size() == 2 and app.view._ghost.mesh != null, "camera tilt reprojects construction guides without losing the elbow")

	for mode_name in ["mode_complex", "mode_arc"]:
		app.do_action("new")
		var mode_button: Button = app.toolbar.buttons[mode_name]
		scroll.ensure_control_visible(mode_button)
		await process_frame
		await _click(mode_button.get_global_rect().get_center())
		cam(Vector3.ZERO, 360, 0, 80)
		var complex_mode: bool = mode_name == "mode_complex"
		var controls := [Vector3(-100, 0, -48), Vector3(-16, 0, -48), Vector3(16, 0, 32)] if complex_mode else [Vector3(0, 0, -80), Vector3.ZERO]
		for control in controls:
			if not app.tools.road.points.is_empty():
				app.pointer_at(cam3.unproject_position(control))
				app.overlay.toast = ""
				check(app.view._ghost.mesh != null if complex_mode else app.tools.road.guides.size() >= 32, mode_name + " reference preview")
				await shot(prefix + "_" + mode_name + "_step" + str(app.tools.road.points.size() + 1))
			app.click_at(cam3.unproject_position(control))
		if not complex_mode:
			for waypoint in [Vector3(80, 0, 0), Vector3(0, 0, 80), Vector3(-80, 0, 0)]:
				app.pointer_at(cam3.unproject_position(waypoint))
			await shot(prefix + "_arc270")
			app.pointer_at(cam3.unproject_position(Vector3(0, 0, 80)))
		var endpoint := Vector3(80, 0, 32) if complex_mode else Vector3(80, 0, 0)
		app.pointer_at(cam3.unproject_position(endpoint))
		app.overlay.toast = ""
		check(mode_button.button_pressed and app.tools.road.plan != null and app.tools.road.plan.ok and app.view._ghost.mesh != null, mode_name + " toolbar and ghost")
		await shot(prefix + "_" + mode_name)
		app.click_at(cam3.unproject_position(endpoint))
		check(not app.net.segments.is_empty(), mode_name + " built")
	app.do_action("new")
	app.set_mode(0)
	app.click_at(cam3.unproject_position(Vector3(48, 0, 0)))
	app.click_at(cam3.unproject_position(Vector3(112, 0, 0)))
	app.secondary_at(Vector2.ZERO)
	app.set_mode(4)
	app.click_at(cam3.unproject_position(Vector3(0, 0, -80)))
	app.click_at(cam3.unproject_position(Vector3.ZERO))
	for point in [Vector3(-80, 0, 0), Vector3(0, 0, 80), Vector3(112, 0, 0)]:
		app.pointer_at(cam3.unproject_position(point))
	app.overlay.toast = ""
	check(app.tools.road.plan.errors.has("arc_target") and app.view._ghost.mesh != null, "off circle long arc reference")
	await shot(prefix + "_arc_reject")
	print("render shots: ", shots)
	print("view chunks ", app.view.chunk_count(), " entities ", app.view.entity_count(), " last rebuild ms ", app.view.stats.last_ms)
