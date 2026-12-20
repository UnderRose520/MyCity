extends "res://tests/road_check.gd"
## 带渲染截图：城市路口、高速立交与桥墩、幽灵预览（有效/无效）、窄屏与英文界面。
## 用法：tools/test_road.py 以 OpenGL 窗口运行；截图写入 --out 指定目录（默认 res://.local/qa/road/）。

const Studio = preload("res://road/app/road_studio.tscn")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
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
	for i in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(out_dir))
	var path := out_dir.path_join(name + ".png")
	var err := img.save_png(path)
	check(err == OK, "save " + name)
	shots.append("%s %dx%d" % [name, img.get_width(), img.get_height()])
	print("shot ", name, " ", img.get_width(), "x", img.get_height())


func road(a: Vector3, b: Vector3, profile: StringName, mode := Plan.Mode.STRAIGHT, extra := Vector3.ZERO, start_seg := false) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.mode = mode
	p.start = _anchor(a, true)
	p.end = _anchor(b, true)
	if mode == Plan.Mode.CURVE:
		p.elbow = extra
		p.has_elbow = true
	elif mode == Plan.Mode.FREEFORM:
		p.start_dir = extra
	var ok := Planner.build(app.net, p)
	check(ok, "demo road %s→%s %s %s" % [a, b, profile, str(p.errors)])
	return p


func _anchor(p: Vector3, on_segment: bool) -> Anchor:
	var net = app.net
	var near: PackedInt32Array = net.nodes_near(p, 1.0)
	if not near.is_empty() and absf(net.nodes[near[0]].pos.y - p.y) < 0.5:
		var a := Anchor.new()
		a.kind = Anchor.Kind.NODE
		a.node = near[0]
		a.pos = net.nodes[near[0]].pos
		return a
	if on_segment:
		for sid in net.segments_near(p, 1.0):
			var c: Vector3 = net.lut(sid).closest(p)
			if c.y < 0.5:
				var a := Anchor.new()
				a.kind = Anchor.Kind.SEGMENT
				a.seg = sid
				a.t = c.x
				a.pos = net.lut(sid).at_t(c.x)
				return a
	return Anchor.free_at(p)


func cam(focus: Vector3, distance: float, yaw_deg: float, pitch_deg: float) -> void:
	app.rig.focus = focus
	app.rig.distance = distance
	app.rig.yaw = deg_to_rad(yaw_deg)
	app.rig.pitch = deg_to_rad(pitch_deg)
	app.rig.apply()


func build_city() -> void:
	road(Vector3(-320, 0, 0), Vector3(320, 0, 0), &"road_large")
	road(Vector3(0, 0, -220), Vector3(0, 0, 220), &"road_medium")
	road(Vector3(-160, 0, -180), Vector3(-160, 0, 0), &"road_small", Plan.Mode.STRAIGHT, Vector3.ZERO, true)
	road(Vector3(150, 0, 0), Vector3(260, 0, -170), &"road_small", Plan.Mode.STRAIGHT, Vector3.ZERO, true)
	road(Vector3(0, 0, 130), Vector3(190, 0, 210), &"road_small", Plan.Mode.CURVE, Vector3(120, 0, 130), true)
	# 五岔路口
	var c := Vector3(-160, 0, 160)
	for k in 5:
		var ang := deg_to_rad(18.0 + k * 72.0)
		road(c, c + Vector3(cos(ang), 0, sin(ang)) * 90.0, &"road_small" if k % 2 else &"road_medium")
	road(Vector3(60, 0, -60), Vector3(120, 0, -140), &"oneway_small")


func build_highway() -> void:
	var o := Vector3(900, 0, 0)
	# 右侧通行：东行（+X）在南（z 大），西行在北
	road(o + Vector3(-330, 0, 24), o + Vector3(330, 0, 24), &"highway")
	road(o + Vector3(330, 0, 0), o + Vector3(-330, 0, 0), &"highway")
	# 高架南行主线（12 m）跨过地面高速
	road(o + Vector3(0, 12, -330), o + Vector3(0, 12, 330), &"highway")
	# 右出匝道：从东行主线分出，爬升后汇入高架南行主线
	road(o + Vector3(-200, 0, 24), o + Vector3(0, 12, 224), &"ramp", Plan.Mode.CURVE, o + Vector3(-40, 6, 64))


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
	build_city()
	build_highway()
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
		smallest = smallest.min(b.size)
	check(smallest.x >= 48.0 and smallest.y >= 44.0, "smallest hot zone %s" % str(smallest))
	print("layout viewport ", vp, " toolbar ", bar.size, " ratio ", snappedf(ratio, 0.01), " smallest button ", smallest)

	cam(Vector3(-20, 0, 40), 520, -20, 58)
	await shot(prefix + "_city_overview")
	cam(Vector3(0, 0, 0), 150, -30, 48)
	await shot(prefix + "_city_cross")
	cam(Vector3(-160, 0, 160), 150, 15, 55)
	await shot(prefix + "_five_way")
	cam(Vector3(170, 0, -60), 170, -60, 45)
	await shot(prefix + "_skew_and_oneway")
	cam(Vector3(880, 6, -40), 420, -35, 38)
	await shot(prefix + "_highway_overpass")
	cam(Vector3(850, 6, -60), 160, -70, 25)
	await shot(prefix + "_pillars_ramp")

	# 幽灵：有效
	app.set_tool("road")
	app.set_profile(&"road_medium")
	cam(Vector3(160, 0, 100), 260, -20, 60)
	var cam3: Camera3D = app.rig.cam
	app.snapper.snapping = false
	app.click_at(cam3.unproject_position(Vector3(100, 0, 60)))
	app.pointer_at(cam3.unproject_position(Vector3(260, 0, 60)))
	await shot(prefix + "_ghost_valid")
	# 幽灵：无效（与已有道路平行重叠）
	app.secondary_at(Vector2.ZERO)
	app.click_at(cam3.unproject_position(Vector3(30, 0, -5)))
	app.pointer_at(cam3.unproject_position(Vector3(140, 0, -5)))
	await shot(prefix + "_ghost_invalid")
	app.secondary_at(Vector2.ZERO)
	print("render shots: ", shots)
	print("view chunks ", app.view.chunk_count(), " entities ", app.view.entity_count(), " last rebuild ms ", app.view.stats.last_ms)
