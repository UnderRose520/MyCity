extends "res://tests/road_check.gd"
## 带渲染截图：城市路口、分合流导流区、门式墩、桥/坡/隧道与地下视图、一键环岛、
## 苜蓿叶与四层定向立交、幽灵预览（含平行路）、桌面与窄屏中英布局检查。

const Studio = preload("res://road/app/road_studio.tscn")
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

	# 10. 立交模板工具：喇叭立交蓝色幽灵预览
	app.set_tool("template")
	app._on_template_selected("builtin_trumpet")
	cam(Vector3(-750, 10, -150), 540, -30, 48)
	app.pointer_at(cam3.unproject_position(Vector3(-750, 0, -150)))
	await shot(prefix + "_template_preview")
	app.set_tool("road")

	print("render shots: ", shots)
	print("view chunks ", app.view.chunk_count(), " entities ", app.view.entity_count(), " last rebuild ms ", app.view.stats.last_ms)
