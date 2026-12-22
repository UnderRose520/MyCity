extends "res://tests/road_check.gd"
## 吸附与道路资源目录测试：节点、路段、导向线及交点、90°/15° 角度、8 m 长度、关闭吸附、全部资源合法性。
## 对应 docs/road/07 中 CS-020–027、05 §4。

const Network = preload("res://road/core/network.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Snapper = preload("res://road/tools/snapper.gd")
const CameraRig = preload("res://road/app/camera_rig.gd")


func _cases() -> void:
	# 全部道路资源合法性（05 §4）
	for prof in Catalog.all():
		check(prof.problems().is_empty(), "profile %s valid: %s" % [prof.id, str(prof.problems())])
	check(Catalog.has(&"highway_4"), "highway_4 registered")

	var rig := CameraRig.new()
	root.add_child(rig)
	await process_frame
	rig.focus = Vector3(50, 0, 50)
	rig.distance = 360.0
	rig.yaw = 0.0
	rig.pitch = deg_to_rad(75.0)
	rig.apply()

	var net := Network.new()
	net.begin("setup")
	var a := net.add_node(Vector3(0, 0, 0))
	var b := net.add_node(Vector3(80, 0, 0))
	net.add_straight(a, b, &"road_small")
	var c := net.add_node(Vector3(160, 0, 120))
	var d := net.add_node(Vector3(160, 0, 40))
	net.add_straight(c, d, &"road_small")
	net.commit()

	var snap := Snapper.new(net, rig.cam)

	var probe := func(world: Vector3, elev: float, start: Anchor, sdir: Vector3, straight: bool) -> Anchor:
		var scr: Vector2 = rig.cam.unproject_position(world)
		var r: Array = rig.ray(scr)
		return snap.snap(r[0], r[1], scr, elev, start, sdir, straight)

	# CS-020 节点吸附
	var h1: Anchor = probe.call(Vector3(81.5, 0, 1.0), 0.0, null, Vector3.ZERO, true)
	check(h1.kind == Anchor.Kind.NODE and h1.node == b and h1.hint == "node", "CS-020 node snap")

	# CS-021 路段吸附
	var h2: Anchor = probe.call(Vector3(40.0, 0, 2.0), 0.0, null, Vector3.ZERO, true)
	check(h2.kind == Anchor.Kind.SEGMENT and h2.hint == "segment", "CS-021 segment snap")

	# CS-022 导向线（单条延长线）
	var h3: Anchor = probe.call(Vector3(120.0, 0, 1.2), 0.0, null, Vector3.ZERO, true)
	check(h3.kind == Anchor.Kind.FREE and h3.hint == "guide", "CS-022 single guide line")
	check(near(h3.pos.z, 0.0, 0.05) and not h3.guides.is_empty(), "CS-022 snapped onto z=0 guide")

	# CS-022 两条导向线交点：(80,0,0) 向 +X 与 (160,0,40) 向 -Z 相交于 (160,0,0)
	var h4: Anchor = probe.call(Vector3(158.8, 0, 1.0), 0.0, null, Vector3.ZERO, true)
	check(h4.hint == "guide2", "CS-022 guide intersection hint=" + h4.hint)
	check(vnear(h4.pos, Vector3(160, 0, 0), 0.1), "CS-022 guide2 pos=" + str(h4.pos))
	check(h4.guides.size() == 2, "CS-022 two guide lines drawn")

	# CS-023 角度吸附 (90°) + CS-025 长度吸附 (8 m)
	var h5: Anchor = probe.call(Vector3(82.0, 0, 62.0), 0.0, h1, Vector3.ZERO, true)
	check(h5.hint == "length", "CS-023/025 90 deg + 8m length hint=" + h5.hint)
	check(vnear(h5.pos, Vector3(80, 0, 64), 0.1), "CS-023/025 pos=" + str(h5.pos))

	# CS-024 精细角度吸附 (Shift = 15°)
	snap.fine = true
	var ang30 := deg_to_rad(30.0)
	var approx := Vector3(80.0 + cos(ang30 + 0.03) * 64.0, 0.0, sin(ang30 + 0.03) * 64.0)
	var h6: Anchor = probe.call(approx, 0.0, h1, Vector3.ZERO, true)
	check(h6.hint == "length" or h6.hint == "angle", "CS-024 15 deg fine snap hint=" + h6.hint)
	var actual_dir := Vector2(h6.pos.x - 80.0, h6.pos.z).normalized()
	check(near(rad_to_deg(actual_dir.angle()), 30.0, 0.2), "CS-024 snapped to 30 deg")
	snap.fine = false

	# CS-026 关闭吸附仍保留节点/路段吸附，但不再吸附导向/角度/长度
	snap.snapping = false
	var h7: Anchor = probe.call(Vector3(120.0, 0, 1.2), 0.0, null, Vector3.ZERO, true)
	check(h7.hint == "" and absf(h7.pos.z - 1.2) < 0.2, "CS-026 snapping off ignores guides")
	var h8: Anchor = probe.call(Vector3(81.0, 0, 0.5), 0.0, null, Vector3.ZERO, true)
	check(h8.kind == Anchor.Kind.NODE and h8.node == b, "CS-026 snapping off keeps node snap")
	snap.options.geometry = false
	var beside: Anchor = probe.call(Vector3(81.0, 0, 0.5), 0.0, null, Vector3.ZERO, true)
	check(beside.kind == Anchor.Kind.FREE and vnear(beside.pos, Vector3(81.0, 0, 0.5), 0.1), "roads toggle releases the same node target")
	snap.options.geometry = true
	snap.snapping = true

	# 空地首条路（无 Shift）自动世界正交 90° + 8 m 长度吸附
	var blank_start := Anchor.free_at(Vector3(-200, 0, -200))
	var h_blank: Anchor = probe.call(Vector3(-135.0, 0, -198.5), 0.0, blank_start, Vector3.ZERO, true)
	check(h_blank.hint == "length", "blank-map 90 deg + 8m snap hint=" + h_blank.hint)
	check(vnear(h_blank.pos, Vector3(-136.0, 0, -200.0), 0.1), "blank-map snapped to world axis + 64m: " + str(h_blank.pos))
	var oblique := Vector3(54, 0, 37)
	snap.options.angle = false
	snap.options.guides = false
	var radial: Anchor = probe.call(blank_start.pos + oblique, 0.0, blank_start, Vector3.ZERO, true)
	check(radial.hint == "length" and vnear(radial.pos, blank_start.pos + oblique.normalized() * 64, 0.1), "length works off-axis without changing bearing")
	var origin := Anchor.free_at(Vector3(64, 0, -64))
	var target := Vector3(160, 0, 0)
	var rounded: Anchor = probe.call(target, 0.0, origin, Vector3.ZERO, true)
	check(rounded.hint == "length" and rounded.guides.is_empty() and near(rounded.pos.distance_to(origin.pos), 112, 0.1), "only length rounds to 112 m")
	snap.options.guides = true
	var crossing: Anchor = probe.call(target, 0.0, origin, Vector3.ZERO, true)
	check(crossing.hint == "guide2" and crossing.guides.size() == 2 and vnear(crossing.pos, target, 0.1), "guide intersection overrides rounded length and hint")
	snap.options.angle = true

	# 曲线第二步：以折点为枢轴 90° + 等长圆弧吸附
	var elbow := Anchor.free_at(Vector3(-120, 0, -200))
	var leg1_dir := Vector3.RIGHT
	var scr_eq: Vector2 = rig.cam.unproject_position(Vector3(-118.5, 0, -122.0))
	var r_eq: Array = rig.ray(scr_eq)
	var h_eq: Anchor = snap.snap(r_eq[0], r_eq[1], scr_eq, 0.0, elbow, leg1_dir, true, 80.0)
	check(h_eq.hint == "equal", "curve step 2 equal-leg snap hint=" + h_eq.hint)
	check(vnear(h_eq.pos, Vector3(-120.0, 0, -120.0), 0.1), "curve step 2 equal-leg pos=" + str(h_eq.pos))

	# 多层拾取：地表视图不误选地下隧道、地下视图优先隧道、高架跨线不被底层拉偏、多层叠放优先近相机上层
	net.begin("layers")
	var tun_a := net.add_node(Vector3(0, -12, 0))
	var tun_b := net.add_node(Vector3(80, -12, 0))
	var s_tun := net.add_straight(tun_a, tun_b, &"highway")
	var ov_a := net.add_node(Vector3(40, 12, -60))
	var ov_b := net.add_node(Vector3(40, 12, 60))
	var s_ov := net.add_straight(ov_a, ov_b, &"highway")
	net.commit()
	# 地表视图点隧道正上方空地（(40,0,-12) -> 只落地面附近，选不到隧道）
	var scr_surf: Vector2 = rig.cam.unproject_position(Vector3(40, 0, 0))
	var r_surf: Array = rig.ray(scr_surf)
	snap.underground = false
	var hit_surf := snap.pick(r_surf[0], r_surf[1], scr_surf, {}, 0.0)
	check(hit_surf.x == 1 and hit_surf.y != s_tun, "surface view ignores underground tunnel")
	# 地下视图优先隧道
	snap.underground = true
	var scr_tun: Vector2 = rig.cam.unproject_position(Vector3(40, -12, 0))
	var r_tun: Array = rig.ray(scr_tun)
	var hit_tun := snap.pick(r_tun[0], r_tun[1], scr_tun, {}, -12.0)
	check(hit_tun.x == 1 and hit_tun.y == s_tun, "underground view prefers tunnel")
	snap.underground = false
	# 12 m 高架跨过 0 m 道路中段时不拉回地面
	var h_over: Anchor = probe.call(Vector3(20, 12, 0), 12.0, null, Vector3.ZERO, true)
	check(h_over.kind == Anchor.Kind.FREE and near(h_over.pos.y, 12.0, 0.1), "12m overpass does not snap down to 0m road")
	# 拆除/无标高偏好时，叠放处优先离相机更近的上层高架
	var scr_cross: Vector2 = rig.cam.unproject_position(Vector3(40, 12, 0))
	var r_cross: Array = rig.ray(scr_cross)
	var hit_top := snap.pick(r_cross[0], r_cross[1], scr_cross)
	check(hit_top.x == 1 and hit_top.y == s_ov, "stacked pick prefers upper overpass closer to camera")
	net.begin("lower junction under elevated segment")
	var lower_node := net.split_segment(h2.seg, 0.5)
	net.commit()
	rig.pitch = deg_to_rad(80.0)
	rig.apply()
	var upper: Anchor = probe.call(Vector3(40, 12, 0), 12.0, null, Vector3.ZERO, true)
	check(upper.seg == s_ov and near(upper.pos.y, 12, 0.01), "elevated segment beats the lower node in the same screen radius")
	var lower: Anchor = probe.call(Vector3(40, 0, 0), 0.0, null, Vector3.ZERO, true)
	check(lower.node == lower_node, "same-level node keeps priority")
	var explicit: Anchor = probe.call(Vector3(80, 0, 0), 12.0, null, Vector3.ZERO, true)
	check(explicit.node == b, "isolated ground endpoint remains reachable from elevation")
	rig.focus = Vector3(0, 0, -300)
	rig.pitch = deg_to_rad(85.0)
	rig.distance = rig.get_viewport().get_visible_rect().size.y * 1.6
	rig.apply()
	net.begin("parallel carriageways")
	var near_node := net.add_node(Vector3(0, 0, -282))
	net.add_straight(near_node, net.add_node(Vector3(120, 0, -282)), &"highway")
	var opposite := net.add_straight(net.add_node(Vector3(100, 0, -300)), net.add_node(Vector3(-100, 0, -300)), &"highway")
	net.commit()
	var across: Anchor = probe.call(Vector3(5, 0, -300), 0.0, null, Vector3.ZERO, true)
	check(across.seg == opposite, "opposite carriageway node must not steal road center")
	var along: Anchor = probe.call(Vector3(21, 0, -282), 0.0, null, Vector3.ZERO, true)
	check(along.node == near_node, "same carriageway retains node priority")
	var between: Anchor = probe.call(Vector3(5, 0, -291), 0.0, null, Vector3.ZERO, true)
	check(between.node == near_node, "median retains node priority")

	# 相机后方顶点不产生幽灵命中
	rig.focus = Vector3(40, 0, 0)
	rig.distance = 30.0
	rig.pitch = deg_to_rad(25.0)
	rig.apply()
	var far_corner := Vector2(10.0, 10.0)
	var r_behind: Array = rig.ray(far_corner)
	var hit_behind := snap.pick(r_behind[0], r_behind[1], far_corner)
	check(hit_behind.x == -1, "segment starting behind camera produces no phantom screen hit")

	rig.queue_free()
