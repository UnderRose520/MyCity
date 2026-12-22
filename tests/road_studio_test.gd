extends "res://tests/road_check.gd"
## 完整场景回放：工具状态机、吸附、标高、升级、拆除、撤销、存档、语言切换。
## 对应 docs/road/07 中 CS-010–014、CS-020–025、CS-030、CS-070–083、CS-090。

const Studio = preload("res://road/app/road_studio.tscn")
const Junction = preload("res://road/core/junction.gd")

var app


func scr(p: Vector3) -> Vector2:
	return app.rig.cam.unproject_position(p)


func click(p: Vector3) -> void:
	app.click_at(scr(p))


func _cases() -> void:
	app = Studio.instantiate()
	root.add_child(app)
	await process_frame
	await process_frame
	var net = app.net
	app.rig.focus = Vector3(60, 0, 40)
	app.rig.distance = 380.0
	app.rig.yaw = 0.0
	app.rig.pitch = deg_to_rad(70)
	app.rig.apply()
	app.snapper.snapping = false

	# CS-010 直线、CS-013 连续画
	click(Vector3(0, 0, 0))
	click(Vector3(80, 0, 0))
	check(net.segments.size() == 1, "straight: one segment")
	check(app.tools.road.points.size() == 1, "continuous: end becomes next start")
	check(app.tools.road.plan == null, "no zero-length error preview after straight placement")
	click(Vector3(80, 0, 70))
	check(net.segments.size() == 2, "continuous: second segment")
	var corner: int = net.nodes_near(Vector3(80, 0, 0), 1.0)[0]
	check(net.nodes[corner].segments.size() == 2, "continuous shares node")

	# CS-014 次键逐步撤回
	app.secondary_at(scr(Vector3(100, 0, 100)))
	check(app.tools.road.points.is_empty(), "right-click drops start point")
	check(not app.tools.road.secondary(Vector3.ZERO, Vector3.DOWN, Vector2.ZERO), "right-click with nothing returns false")

	# CS-020 吸附节点：点在节点附近（2 m 偏差）
	click(Vector3(1.5, 0, 1.0))
	check(app.tools.road.points[0].kind == 1, "snap start to node")
	click(Vector3(-60, 0, 0))
	var origin_node: int = net.nodes_near(Vector3.ZERO, 0.5)[0]
	check(net.nodes[origin_node].segments.size() == 2, "node snap connects to existing node")
	check(net.shape(origin_node).kind == Junction.Kind.MIDDLE, "collinear continuation is seamless")
	app.secondary_at(Vector2.ZERO)

	# CS-021 吸附路段 → T 字
	click(Vector3(40, 0, 3))
	app.pointer_at(scr(Vector3(40, 0, -70)))
	check(app.tools.road.markers.any(func(marker): return marker[1] == "junction"), "T preview marks the trial junction")
	click(Vector3(40, 0, -70))
	var t_nodes: PackedInt32Array = net.nodes_near(Vector3(40, 0, 0), 1.0)
	check(t_nodes.size() == 1 and net.nodes[t_nodes[0]].segments.size() == 3, "segment snap makes T junction")
	app.secondary_at(Vector2.ZERO)

	# CS-023 角度吸附、CS-025 长度吸附
	app.snapper.snapping = true
	var end_node: int = net.nodes_near(Vector3(80, 0, 70), 0.5)[0]
	click(net.nodes[end_node].pos)
	click(Vector3(80 + 3.0, 0, 70 + 83.0))   # 接近沿原路方向延长，约 2° 偏差，长度 83
	var ext: PackedInt32Array = net.nodes_near(Vector3(80, 0, 150), 0.05)
	check(ext.size() == 1, "angle + length snap lands on (80,0,150)")
	app.secondary_at(Vector2.ZERO)
	app.snapper.snapping = false

	# CS-011 曲线：第一步只画切线导向不画直路幽灵，第二步才出弯道幽灵并支持等长圆弧吸附
	app.set_mode(1)
	click(Vector3(160, 0, 0))
	app.pointer_at(scr(Vector3(240, 0, 0)))
	check(app.tools.road.plan == null and app.view._ghost.mesh == null, "CS-011 curve step 1 shows guide only, no straight ghost")
	check(not app.tools.road.guides.is_empty(), "CS-011 curve step 1 emits tangent guide")
	click(Vector3(240, 0, 0))
	app.snapper.snapping = true
	app.pointer_at(scr(Vector3(241.0, 0, 78.5)))
	check(app.tools.road.hover.hint == "equal", "CS-011 curve step 2 equal-arc snap")
	app.snapper.snapping = false
	click(Vector3(240, 0, 80))
	var curve_end: PackedInt32Array = net.nodes_near(Vector3(240, 0, 80), 0.5)
	check(curve_end.size() == 1, "curve built")
	if curve_end.size() == 1:
		var sid: int = net.nodes[curve_end[0]].segments[0]
		check(net.end_dir(sid, curve_end[0]).dot(Vector3.FORWARD) > 0.99, "curve arrives heading +Z")
	# CS-012 自由曲线：从端点平滑延续
	app.set_mode(2)
	click(Vector3(180, 0, 140))
	var free_end: PackedInt32Array = net.nodes_near(Vector3(180, 0, 140), 0.5)
	check(free_end.size() == 1, "freeform built")
	check(app.tools.road.plan == null, "no zero-length error preview after freeform placement")
	var joint: int = net.nodes_near(Vector3(240, 0, 80), 0.5)[0]
	check(net.shape(joint).kind == Junction.Kind.MIDDLE, "freeform continuation is tangent (middle node)")
	app.secondary_at(Vector2.ZERO)
	app.set_mode(0)

	# CS-030/031 标高与步进选项
	var before_elev: float = app.tools.road.elevation
	app.tools.road.step = 6.0
	app._key(_key_event(KEY_PAGEUP))
	check(is_equal_approx(app.tools.road.elevation, before_elev + 6.0), "CS-031 step 6m raises by 6 m")
	app._key(_key_event(KEY_PAGEUP))
	check(is_equal_approx(app.tools.road.elevation, before_elev + 12.0), "two 6m steps reach 12 m")
	app.tools.road.step = 12.0
	click(Vector3(0, 12, 200))
	app._key(_key_event(KEY_PAGEDOWN))
	app.pointer_at(scr(Vector3(160, 0, 200)))
	check(near(app.tools.road.plan.grade, -0.075, 0.001) and app.tools.road.plan.max_grade > 0, "downhill feedback keeps unsigned slope validation")
	app._key(_key_event(KEY_PAGEUP))
	click(Vector3(90, 12, 200))
	check(not net.nodes_near(Vector3(90, 12, 200), 0.5).is_empty() and absf(net.nodes[net.nodes_near(Vector3(90, 12, 200), 0.5)[0]].pos.y - 12.0) < 0.01, "elevated endpoints at 12 m")
	app.secondary_at(Vector2.ZERO)
	app._key(_key_event(KEY_PAGEDOWN))

	# CS-070/071/072/074 升级、拖动升级合并一步撤销、反向、加宽碰撞校验
	var count_before: int = net.segments.size()
	app.set_profile(&"oneway_small")
	app.set_tool("upgrade")
	var target: int = net.nodes_near(Vector3(-60, 0, 0), 0.5)[0]
	var target_seg: int = net.nodes[target].segments[0]
	var mid: Vector3 = net.lut(target_seg).at_t(0.5)
	app.pointer_at(scr(mid))
	app.press_at(scr(mid))
	var seg_east: int = net.nodes[t_nodes[0]].segments[0]
	var mid_east: Vector3 = net.lut(seg_east).at_t(0.5)
	app.pointer_at(scr(mid_east), true)
	app.release_at(scr(mid_east))
	check(net.segments[target_seg].profile == &"oneway_small", "upgrade changes first segment")
	check(net.segments[seg_east].profile == &"oneway_small", "CS-071 drag upgrade changes second segment")
	check(net.undo(), "CS-071 undo drag upgrade")
	check(net.segments[target_seg].profile == &"road_small" and net.segments[seg_east].profile == &"road_small", "CS-071 drag upgrade undone in one step")
	check(net.redo(), "redo drag upgrade")
	var a_before: int = net.segments[target_seg].a
	app.secondary_at(scr(mid))
	check(net.segments[target_seg].a != a_before, "right-click reverses one-way")
	check(net.segments.size() == count_before, "upgrade keeps segment count")
	# CS-074 加宽碰撞：紧邻 20 m 的另一条双车道，不能升级成 40 m 宽的六车道大道（无政府关闭时）
	app.set_tool("road")
	app.set_profile(&"road_small")
	click(Vector3(-60, 0, 22))
	click(Vector3(-10, 0, 22))
	app.secondary_at(Vector2.ZERO)
	app.set_tool("upgrade")
	app.set_profile(&"road_large")
	app.pointer_at(scr(mid))
	app.press_at(scr(mid))
	app.release_at(scr(mid))
	check(net.segments[target_seg].profile == &"oneway_small", "CS-074 widen collision blocked")
	app.tools.upgrade.anarchy = true
	app.pointer_at(scr(mid))
	app.press_at(scr(mid))
	app.release_at(scr(mid))
	check(net.segments[target_seg].profile == &"road_large", "CS-074 anarchy allows widen")
	app.tools.upgrade.anarchy = false
	net.undo()
	net.undo()

	# CS-080/081/082 拆除，拖动合并为一步
	app.set_tool("bulldoze")
	var hist_json: String = net.to_json()
	var p1: Vector3 = net.lut(target_seg).at_t(0.5)
	app.pointer_at(scr(p1))
	app.press_at(scr(p1))
	var seg_b: int = net.nodes[t_nodes[0]].segments[0]
	var p2: Vector3 = net.lut(seg_b).at_t(0.5)
	app.pointer_at(scr(p2), true)
	app.release_at(scr(p2))
	check(not net.segments.has(target_seg), "bulldoze removed first segment")
	check(net.check().is_empty(), "invariants after bulldoze")
	check(net.undo(), "undo bulldoze group")
	check(net.to_json() == hist_json, "drag bulldoze undone in one step")
	app.set_tool("bulldoze")
	var node_target: int = t_nodes[0]
	app.click_at(scr(net.nodes[node_target].pos))
	check(not net.nodes.has(node_target), "bulldoze node removes node")

	# CS-090 撤销重做
	var after_delete: String = net.to_json()
	app.do_action("undo")
	check(net.nodes.has(node_target), "undo restores node")
	app.do_action("redo")
	check(net.to_json() == after_delete, "redo re-applies")

	# 快速存档
	check(app.save_quick(), "quick save")
	var saved: String = net.to_json()
	app.do_action("new")
	check(net.segments.is_empty(), "new clears")
	check(app.load_quick(), "quick load")
	check(net.to_json() == saved, "quick load restores exact plan")
	app.set_congestion_view(true)
	app._process(0.1)
	check(app.traffic.agent_count() > 0, "active traffic before reloading same IDs")
	check(app.load_quick() and app.traffic.agent_count() == 0 and app.traffic.sim_time == 0.0 and app.traffic_view._cars.multimesh.visible_instance_count == 0, "reload resets transient traffic and draws no stale cars")
	app.set_traffic(false)

	# 语言切换重建界面
	app.do_action("lang")
	await process_frame
	check(app.toolbar.buttons.has("tool_road"), "toolbar rebuilt after language switch")
	app.do_action("lang")
	await process_frame

	# CS-001–006 镜头操作与双指触控
	var f0: Vector3 = app.rig.focus
	var d0: float = app.rig.distance
	var y0: float = app.rig.yaw
	var p0: float = app.rig.pitch
	app.rig.pan_pixels(Vector2(60, 0))
	check(app.rig.focus.distance_to(f0) > 1.0, "CS-005 pan moves focus")
	app.rig.zoom_at(Vector2(720, 450), 0.8)
	check(app.rig.distance < d0, "CS-004 zoom decreases distance")
	app.rig.rotate_by(0.25)
	check(absf(app.rig.yaw - (y0 + 0.25)) < 1e-4, "CS-002 rotate changes yaw")
	app.rig.tilt_by(-0.1)
	check(absf(app.rig.pitch - (p0 - 0.1)) < 1e-4, "CS-003 tilt changes pitch")
	var d_before_pinch: float = app.rig.distance
	var t0 := InputEventScreenTouch.new()
	t0.index = 0
	t0.pressed = true
	t0.position = Vector2(300, 300)
	app._unhandled_input(t0)
	var t1 := InputEventScreenTouch.new()
	t1.index = 1
	t1.pressed = true
	t1.position = Vector2(400, 300)
	app._unhandled_input(t1)
	var dr := InputEventScreenDrag.new()
	dr.index = 1
	dr.position = Vector2(500, 300)
	app._unhandled_input(dr)
	check(app.rig.distance < d_before_pinch, "CS-006 two-finger pinch zooms")
	t0.pressed = false
	t1.pressed = false
	app._unhandled_input(t0)
	app._unhandled_input(t1)

	# E-05 / E-06 场景工具接入：平行路切换、环岛工具与半径键、形态切换与地下视图
	app.set_profile(&"highway")
	app.set_tool("road")
	app._on_option("parallel", true)
	var before_par: int = net.segments.size()
	click(Vector3(-240, 0, -240))
	click(Vector3(-160, 0, -240))
	check(net.segments.size() == before_par + 2, "E-05 studio parallel builds 2 segments")
	app.secondary_at(Vector2.ZERO)
	app._on_option("parallel", false)
	app.set_tool("roundabout")
	check(app.tools.roundabout.profile == &"oneway_small", "E-06 roundabout defaults to oneway_small")
	check(app.toolbar.buttons["profile_oneway_small"].button_pressed, "E-06 toolbar highlights roundabout profile")
	var r0: float = app.tools.roundabout.radius
	app._key(_key_event(KEY_BRACKETRIGHT))
	check(app.tools.roundabout.radius > r0, "E-06 ] increases roundabout radius")
	var before_rb: int = net.segments.size()
	app.click_at(scr(Vector3(-220, 0, -100)))
	check(net.segments.size() >= before_rb + 4, "E-06 studio roundabout tool places ring")
	app._key(_key_event(KEY_ESCAPE))
	check(app.current_name == "" and not app.toolbar.buttons["tool_roundabout"].button_pressed, "ESC clears tool and button highlight")
	app.set_elev_mode(&"tunnel")
	check(app._ground.material_override == app._mat_ground_under and app.snapper.underground, "E-02 tunnel mode switches to underground view + snapper")
	app.set_elev_mode(&"auto")
	check(app._ground.material_override == app._mat_ground and not app.snapper.underground, "E-02 auto surface restores normal ground + snapper")

	check(net.check().is_empty(), "final invariants")
	check(app.view.entity_count() == net.nodes.size() + net.segments.size(), "view entities match network")

	app.do_action("new")
	app.set_profile(&"road_small")
	app.set_mode(2)
	var elbow := Vector3(80, 0, 0)
	click(Vector3.ZERO)
	app.pointer_at(scr(elbow))
	check(app.tools.road.plan == null and not app.tools.road.guides.is_empty(), "free start previews only the tangent")
	click(elbow)
	check(net.nodes.is_empty() and app.tools.road.points.size() == 2, "free elbow does not build a straight road")
	app.secondary_at(scr(elbow))
	check(app.tools.road.points.size() == 1 and net.nodes.is_empty(), "right click drops only the free elbow")
	click(elbow)
	click(elbow)
	check(net.nodes.is_empty(), "repeated elbow cannot commit a degenerate curve")
	click(Vector3(80, 0, 64))
	check(net.nodes_near(elbow, 1).is_empty() and net.nodes_near(Vector3(80, 0, 64), 1).size() == 1, "third free point commits a bend, not a corner")

	app.do_action("new")
	app.set_mode(0)
	var first := Vector3(-48, 0, 0)
	var control := Vector3(48, 0, 0)
	var last := Vector3(48, 0, 48)
	click(Vector3(-112, 0, 0))
	click(first)
	app.secondary_at(scr(first))
	click(Vector3(48, 0, 112))
	click(last)
	app.secondary_at(scr(last))
	var original: String = net.to_json()
	var depth: int = net._past.size()
	app.set_mode(2)
	click(first)
	click(control)
	check(net.to_json() == original and net._past.size() == depth and app.tools.road.points.size() == 2, "dead-end elbow leaves both roads and history intact")
	app.secondary_at(scr(control))
	check(app.tools.road.points.size() == 1 and net.to_json() == original, "dead-end back keeps the start only")
	click(control)
	app.pointer_at(scr(last))
	var preview = app.tools.road.plan
	check(preview != null and preview.ok and preview.has_elbow and net.to_json() == original, "dead-end preview before commit")
	click(last)
	check(net._past.size() == depth + 1 and net.nodes_near(control, 0.5).is_empty(), "one connected bend without a corner node")
	for endpoint in [first, last]:
		var ids: PackedInt32Array = net.nodes_near(endpoint, 0.5)
		check(ids.size() == 1 and net.nodes[ids[0]].segments.size() == 2 and net.shape(ids[0]).kind == Junction.Kind.MIDDLE, "shared tangent at " + str(endpoint))
	app.do_action("undo")
	check(net.to_json() == original, "one undo restores both disconnected roads")
	app.do_action("new")
	app.snapper.snapping = false
	app.set_mode(3)
	click(Vector3.ZERO)
	app.pointer_at(scr(Vector3(64, 0, 0)))
	check(app.view._ghost.mesh != null and app.tools.road.plan == null and net.nodes.is_empty(), "entry width only")
	click(Vector3(64, 0, 0))
	app.pointer_at(scr(Vector3(96, 0, 80)))
	check(app.view._ghost.mesh != null and app.tools.road.plan == null and net.nodes.is_empty(), "exit width only")
	click(Vector3(96, 0, 80))
	app.secondary_at(Vector2.ZERO)
	check(app.tools.road.points.size() == 2 and net.nodes.is_empty(), "four-point back removes just exit handle")
	click(Vector3(96, 0, 80))
	click(Vector3.ZERO)
	check(app.tools.road.points.size() == 3 and net.nodes.is_empty(), "invalid end keeps both handles")
	app.pointer_at(scr(Vector3(144, 0, 80)))
	var bend = app.tools.road.plan
	check(bend.ok and bend.p1.distance_to(Vector3(64, 0, 0)) < 0.01 and bend.p2.distance_to(Vector3(96, 0, 80)) < 0.01, "independent unequal S handles survive retry")
	click(Vector3(144, 0, 80))
	check(net.segments.size() > 0 and net.check().is_empty(), "four-point committed")
	app.do_action("undo")
	check(net.nodes.is_empty(), "one undo removes entire S")
	app.snapper.snapping = true
	var old_grid: bool = app.snapper.options.grid
	app.snapper.options.grid = true
	app.do_action("new")
	app.set_mode(3)
	click(Vector3.ZERO)
	click(Vector3(64, 0, 0))
	click(Vector3(96, 0, 80))
	var return_depth: int = net._past.size()
	app.pointer_at(scr(Vector3(1, 0, 1)))
	check(not app.tools.road.plan.ok and app.tools.road.hover.same_place(app.tools.road.points[0]), "grid return wins over exit arm length")
	click(Vector3.ZERO)
	check(net.nodes.is_empty() and net._past.size() == return_depth and app.tools.road.points.size() == 3, "no snapped loop on return")
	click(Vector3(144, 0, 80))
	check(not net.nodes.is_empty() and net._past.size() == return_depth + 1, "retry after length snap return")
	app.snapper.options.grid = old_grid
	app.snapper.snapping = false
	app.do_action("new")
	app.set_mode(4)
	click(Vector3(0, 0, -80))
	click(Vector3.ZERO)
	var arc_depth: int = net._past.size()
	for arc_target in [Vector3(80, 0, 0), Vector3(0, 0, 80), Vector3(-80, 0, 0)]:
		app.pointer_at(scr(arc_target))
		var arc = app.tools.road.plan
		check(arc.ok and arc.end.pos.distance_to(arc_target) < 0.01 and absf(arc.radius - 80) < 0.01, "same-center arc preview " + str(arc_target))
		click(arc_target)
	check(net._past.size() == arc_depth + 3 and net.check().is_empty(), "270 degrees in three transactions")
	var deviation := 0.0
	for segment in net.segments:
		for index in 101:
			deviation = maxf(deviation, absf(net.lut(segment).at_t(index / 100.0).length() - 80.0))
	check(deviation < 0.023, "80m radius max error " + str(deviation))
	for node in net.nodes:
		var arms = net.nodes[node].segments
		if arms.size() == 2:
			check(net.end_dir(arms[0], node).dot(net.end_dir(arms[1], node)) < -0.999999, "arc seam tangent")
	app.do_action("undo")
	check(net.nodes_near(Vector3(-80, 0, 0), 1).is_empty() and net.nodes_near(Vector3(0, 0, 80), 1).size() == 1, "undo only last quarter")
	app.do_action("new")
	app.set_mode(0)
	click(Vector3(80, 0, 0))
	click(Vector3(144, 0, 0))
	app.secondary_at(Vector2.ZERO)
	var dead_end_map: String = net.to_json()
	app.set_mode(4)
	click(Vector3(0, 0, -80))
	click(Vector3.ZERO)
	check(app.tools.road.plan == null, "no spurious arc under center")
	app.pointer_at(scr(Vector3(144, 0, 0)))
	check(app.tools.road.plan.errors.has("arc_target"), "off-circle road rejected")
	click(Vector3(144, 0, 0))
	app.pointer_at(scr(Vector3(80, 0, 0)))
	check(app.tools.road.plan.errors.has("arc_tangent"), "incompatible dead-end tangent rejected")
	click(Vector3(80, 0, 0))
	check(net.to_json() == dead_end_map and app.tools.road.points.size() == 2, "arc rejection leaves map and center intact")
	var old_depth: int = net._past.size()
	click(Vector3(112, 0, 0))
	check(app.tools.road.plan.errors.has("arc_target") and net.to_json() == dead_end_map and net._past.size() == old_depth, "off-circle segment rollback")
	for direction in [-1, 1]:
		app.do_action("new")
		app.set_mode(4)
		click(Vector3(0, 0, -80))
		app.pointer_at(scr(Vector3.ZERO))
		check(app.tools.road.guides.size() >= 32, "circle during center selection")
		click(Vector3.ZERO)
		var before: String = net.to_json()
		for degrees in [90, 175, 185, 175, 180, 230, 270]:
			var sweep_target := Vector3(0, 0, -80).rotated(Vector3.DOWN, deg_to_rad(degrees * direction))
			app.pointer_at(scr(sweep_target))
			var long_arc = app.tools.road.plan
			check(long_arc.ok and absf(rad_to_deg(long_arc.sweep) - degrees * direction) < 0.01 and net.to_json() == before, "unwrapped preview %d" % degrees)
		click(Vector3(-80 * direction, 0, 0))
		check(net.segments.size() == 6 and net.check().is_empty(), "single 270 build")
		for segment in net.segments:
			var drift := 0.0
			for index in 1001:
				drift = maxf(drift, absf(net.lut(segment).at_t(index / 1000.0).length() - 80))
			check(drift < 0.023, "single 270 radius")
		app.do_action("undo")
		check(net.to_json() == before, "single undo restores entire 270")
	for radius_target in [48, 80, 112]:
		app.do_action("new")
		app.set_mode(0)
		click(Vector3(radius_target - 32, 0, 0))
		click(Vector3(radius_target + 32, 0, 0))
		app.secondary_at(Vector2.ZERO)
		var initial_map: String = net.to_json()
		var initial_depth: int = net._past.size()
		app.set_mode(4)
		click(Vector3(0, 0, -80))
		click(Vector3.ZERO)
		app.pointer_at(scr(Vector3(-80, 0, 0)))
		app.pointer_at(scr(Vector3(0, 0, 80)))
		var landing := Vector3(radius_target, 0, 0)
		app.pointer_at(scr(landing))
		var draft = app.tools.road.plan
		check(draft.end.pos.distance_to(landing) < 0.001, "perspective straight segment hit")
		check(draft.ok == (radius_target == 80) and absf(draft.sweep + PI * 1.5) < 0.001, "long sweep segment preview %d" % radius_target)
		click(landing)
		if radius_target == 80:
			check(net._past.size() == initial_depth + 1 and net.nodes[draft.end_node].segments.size() == 3, "long arc connects to segment")
			app.do_action("undo")
		else:
			check(app.view._ghost.mesh != null and str(app.tools.road.info).contains("ΔR"), "off-circle full reference and radius delta")
			check(draft.errors.has("arc_target") and app.tools.road.points.size() == 2 and app.tools.road.points[1].pos.length() < 0.001, "radial mismatch retains center")
			app.secondary_at(scr(landing))
			check(app.tools.road.points.size() == 1 and app.tools.road.plan == null, "right click backs up to center selection")
		check(net.to_json() == initial_map and net._past.size() == initial_depth, "segment unchanged on rejection or undo")
	app.do_action("new")
	app.set_mode(0)
	click(Vector3(80, 0, 0))
	click(Vector3(80, 0, 64))
	app.secondary_at(Vector2.ZERO)
	app.set_mode(4)
	click(Vector3(0, 0, -80))
	click(Vector3.ZERO)
	click(Vector3(80, 0, 0))
	check(net.nodes[app.tools.road.points[0].node].segments.size() == 2 and net.check().is_empty(), "compatible tangent node connects")


func _key_event(code: Key) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	return e
