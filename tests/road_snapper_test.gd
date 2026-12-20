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

	rig.queue_free()
