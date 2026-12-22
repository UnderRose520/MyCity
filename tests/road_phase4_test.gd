extends "res://tests/road_check.gd"

const Network = preload("res://road/core/network.gd")
const Lanes = preload("res://road/core/lanes.gd")
const LaneTool = preload("res://road/tools/lane_tool.gd")
const Traffic = preload("res://road/sim/traffic.gd")
const Batch = preload("res://road/view/batch.gd")
const Mesher = preload("res://road/view/mesher.gd")
const Roundabout = preload("res://road/build/roundabout.gd")
const Studio = preload("res://road/app/road_studio.tscn")


func _cases() -> void:
	_weighted()
	_signals()
	_spillback()
	_priority()
	_change_lane()
	_loop()
	await _studio()


func _junction(net: Network) -> Array[int]:
	net.begin("T junction")
	var center := net.add_node(Vector3.ZERO)
	var arms: Array[int] = []
	for axis: Vector3 in [Vector3.LEFT, Vector3.RIGHT, Vector3.FORWARD]:
		arms.append(net.add_straight(net.add_node(axis * 80.0), center, &"road_small"))
	net.commit()
	return arms


func _weighted() -> void:
	var net := Network.new()
	net.begin("bypass")
	var start := net.add_node(Vector3.ZERO)
	var finish := net.add_node(Vector3(200, 0, 0))
	var via := net.add_node(Vector3(100, 0, 65))
	var src := net.add_straight(net.add_node(Vector3(-90, 0, 0)), start, &"ramp")
	var slow := net.add_straight(start, finish, &"oneway_small")
	var fast := net.add_straight(start, via, &"highway_2")
	var back := net.add_straight(via, finish, &"highway_2")
	var dst := net.add_straight(finish, net.add_node(Vector3(290, 0, 0)), &"ramp")
	net.commit()
	var route := Lanes.find_route_weighted(net, src, dst)
	var ids: Array[int] = []
	for key: Vector2i in route:
		ids.append(key.x)
	check(fast in ids and back in ids and slow not in ids, "SIM-01 faster highway beats shorter street: " + str(ids))
	check(not Lanes.find_route_weighted(net, src, slow).is_empty(), "street also reachable")
	check(Lanes.find_route_weighted(net, dst, src).is_empty(), "one-way destination cannot route backwards")
	var sim := Traffic.new()
	sim.bind(net)
	sim.enabled = true
	sim.max_vehicles = 1
	check(sim.spawn_direct(src, dst), "spawn on fast route")
	sim.tick(0.1)
	var car := sim.agents[0]
	var station := car.s
	net.begin("close highway")
	net.remove_segment(fast)
	net.commit()
	check(car in sim.agents and car.s == station and car.route[1].x == slow and car.route[-1].x == dst, "retain car and destination via remaining street")
	net.begin("close street")
	net.remove_segment(slow)
	net.commit()
	check(sim.agent_count() == 0, "no route remains")


func _signals() -> void:
	var net := Network.new()
	var arms := _junction(net)
	var nid: int = net.segments[arms[0]].b
	var phases := Lanes.signal_phases(net, nid)
	check(phases.size() == 2 and phases.has([arms[2]]), "TM-03 opposing T arms share a phase")
	var auto_marks := _marks(net, nid)
	net.begin("long cycle")
	net.set_node_override(nid, "traffic", {"control": "lights", "cycle": 80.0})
	net.commit()
	var sim := Traffic.new()
	sim.bind(net)
	sim.enabled = true
	sim.max_vehicles = 2
	sim.sim_time = 0.0 if arms[0] in phases[0] else 40.0
	check(Lanes.is_green(net, nid, arms[1], sim.sim_time) and not Lanes.is_green(net, nid, arms[2], sim.sim_time), "main green, side red")
	check(not Lanes.is_green(net, nid, arms[0], sim.sim_time + 39.0), "all-red clearance")
	check(sim.spawn_direct(arms[0], arms[1]) and sim.spawn_direct(arms[1], arms[0]), "spawn opposing cars")
	var parallel := false
	for frame: int in 100:
		sim.tick(0.1)
		if sim._occupied.get(nid, []).size() == 2:
			parallel = true
			break
	check(parallel, "SIM-02 simultaneous opposing green crossings")
	sim.clear()
	net.begin("uncontrolled cross")
	var fourth := net.add_straight(net.add_node(Vector3.BACK * 80.0), nid, &"road_small")
	net.set_node_override(nid, "traffic", null)
	net.commit()
	check(sim.spawn_direct(arms[0], arms[1]) and sim.spawn_direct(arms[2], fourth), "perpendicular approaches")
	var crossing_count := 0
	var overlap := false
	for frame: int in 160:
		sim.tick(0.1)
		var count: int = sim._occupied.get(nid, []).size()
		overlap = overlap or count > 1
		if count > 0:
			crossing_count += 1
	check(crossing_count > 0 and not overlap, "conflicting Beziers cannot cross simultaneously")
	net.undo()
	sim.clear()
	sim.sim_time = 0.0 if arms[0] in phases[0] else 40.0
	check(sim.spawn_direct(arms[2], arms[0]), "spawn red approach")
	var lead := sim.agents[0]
	sim.max_vehicles = 1
	for frame: int in 55:
		sim.tick(0.1)
	var flowing := sim.congestion_of(arms[2])
	sim.max_vehicles = 2
	check(sim.spawn_direct(arms[2], arms[0]), "spawn follower")
	var follower := sim.agents[1]
	var min_gap := INF
	for frame: int in 330:
		sim.tick(0.1)
		min_gap = minf(min_gap, lead.s - follower.s - (lead.length + follower.length) * 0.5)
	check(min_gap >= 2.0, "IDM net gap " + str(min_gap))
	check(lead in sim.agents and lead.wait_time > 25.0 and lead.s + lead.length * 0.5 < lead.cut and lead.speed < 0.1, "legal red wait survives 25 seconds")
	check(sim.congestion_of(arms[2]) > flowing and sim.congestion_of(arms[2]) <= 1.0, "queue increases congestion")
	for frame: int in 120:
		sim.tick(0.1)
	check(lead.seg == arms[0], "green releases queue")
	sim.clear()
	net.begin("yield")
	net.set_node_override(nid, "traffic", {"control": "yield"})
	net.commit()
	check(arms[0] in phases[0] and arms[1] in phases[0], "TM-03 straight T pair leads phase order")
	check(Lanes.is_yield_arm(net, nid, arms[2]) and not Lanes.is_yield_arm(net, nid, arms[0]) and not Lanes.is_yield_arm(net, nid, arms[1]), "equal-width T: stem alone yields")
	check(_marks(net, nid) > auto_marks, "equal-width yield adds dashed stop bars")
	check(sim.spawn_direct(arms[2], arms[0]) and sim.spawn_direct(arms[0], arms[1]), "independent yield pair")
	sim.agents[0].s = sim.agents[0].cut - 12.0
	sim.agents[1].s = sim.agents[1].cut - 15.0
	var concurrent := false
	for frame: int in 36:
		sim.tick(0.1)
		concurrent = concurrent or sim._occupied.get(nid, []).size() == 2
	check(concurrent, "independent turn alongside priority traffic")
	sim.clear()
	check(sim.spawn_direct(arms[2], arms[0]) and sim.spawn_direct(arms[1], arms[0]), "merge conflict yield pair")
	var side := sim.agents[0]
	var priority := sim.agents[1]
	side.s = side.cut - 5.0
	priority.s = priority.cut - 15.0
	for frame: int in 36:
		sim.tick(0.1)
	check(priority.in_node == nid and side.in_node == 0 and side.speed < 0.1, "priority within 18m holds yield arm")
	net.begin("remove priority")
	net.remove_segment(arms[0])
	net.commit()
	check(sim.agent_count() == 0 and sim.congestion_of(arms[0]) == 0.0, "deleted segment invalidates both routes")


func _spillback() -> void:
	var net := Network.new()
	var arms := _junction(net)
	var nid: int = net.segments[arms[0]].b
	net.begin("short approach")
	net.set_node_override(nid, "traffic", {"control": "lights", "cycle": 120.0})
	var joint := net.split_segment(arms[2], 0.72)
	var upstream: int = net.nodes[joint].segments[0]
	net.commit()
	var sim := Traffic.new()
	sim.bind(net)
	sim.enabled = true
	sim._spawn_delay = 100.0
	var cars := []
	for frame in 550:
		if frame % 30 == 0 and cars.size() < 3 and sim.spawn_direct(upstream, arms[0]):
			cars.append(sim.agents[-1])
		sim.tick(0.1)
	check(cars.size() == 3 and sim.agents == cars and sim.congestion_of(upstream) > 0.5, "spillback survives long red across segments")
	for frame in 300:
		sim.tick(0.1)
	check(cars.all(func(car): return car.seg == arms[0]) and sim.congestion_of(upstream) == 0.0, "same queue drains through original exit")


func _priority() -> void:
	var net := Network.new()
	var arms := _junction(net)
	var nid: int = net.segments[arms[0]].b
	net.begin("equal cross")
	arms.append(net.add_straight(net.add_node(Vector3.BACK * 80.0), nid, &"road_medium"))
	for sid: int in arms:
		net.set_profile(sid, &"road_medium")
	net.set_node_override(nid, "traffic", {"control": "yield", "cycle": 36.0})
	net.commit()
	var lane := LaneTool.new()
	lane.setup(net, null, null)
	lane.selected = nid
	var phases := Lanes.signal_phases(net, nid)
	check(phases.size() == 2 and phases[0].size() == 2 and phases[1].size() == 2, "equal cross has two opposing pairs")
	var before := net.to_json()
	for sid: int in arms:
		check(Lanes.is_yield_arm(net, nid, sid) == (sid in phases[1]), "equal cross defaults to phase zero priority")
	check(lane.cycle_priority(), "rotate priority")
	var rules := Lanes.traffic_control(net, nid)
	check(rules.cycle == 36.0 and rules.yield_segs.size() == 2 and rules.yield_segs[0] is float and rules.yield_segs[1] is float, "preserve cycle and store float IDs")
	var saved := net.to_json()
	var restored := Network.new()
	check(restored.load_json(saved) == "" and restored.to_json() == saved, "rotated priority v1 byte-identical roundtrip")
	for sid: int in arms:
		check(Lanes.is_yield_arm(net, nid, sid) == (sid in phases[0]) and Lanes.is_yield_arm(restored, nid, sid) == (sid in phases[0]), "both pairs swap priority and persist")
	check(net.undo() and net.to_json() == before and net.redo() and net.to_json() == saved, "rotate priority undo and redo")
	check(lane.cycle_priority() and not Lanes.is_yield_arm(net, nid, phases[0][0]) and Lanes.is_yield_arm(net, nid, phases[1][0]), "priority wraps back to first pair")
	net.begin("wider secondary pair")
	net.set_node_override(nid, "traffic", {"control": "yield"})
	for sid: int in phases[1]:
		net.set_profile(sid, &"road_large")
	net.commit()
	for sid: int in arms:
		check(Lanes.is_yield_arm(net, nid, sid) == (sid in phases[0]), "unequal width keeps wider road priority")
	check(lane.cycle_priority() and Lanes.is_yield_arm(net, nid, phases[1][0]), "rotation starts from actual width priority")
	net.begin("stale yield segs")
	net.set_node_override(nid, "traffic", {"control": "yield", "yield_segs": [999999.0]})
	net.commit()
	check(Lanes.is_yield_arm(net, nid, phases[0][0]) and not Lanes.is_yield_arm(net, nid, phases[1][0]), "stale yield_segs falls back to width/phase priority")
	lane.reset_lane_node()
	check(lane.cycle_priority() and Lanes.traffic_control(net, nid).control == "yield", "direct priority command enters yield mode")


func _change_lane() -> void:
	var net := Network.new()
	net.begin("lane change")
	var ids: Array[int] = []
	for idx: int in 4:
		ids.append(net.add_node(Vector3.RIGHT * idx * 65.0))
	var first := net.add_straight(ids[0], ids[1], &"ramp")
	var second := net.add_straight(ids[1], ids[2], &"highway_2")
	var third := net.add_straight(ids[2], ids[3], &"ramp")
	var branch := net.add_straight(ids[2], net.add_node(Vector3(200, 0, 45)), &"ramp")
	net.set_node_override(ids[1], "lane_links", [[first, 0, second, 0]])
	net.set_node_override(ids[2], "lane_links", [[second, 0, branch, 0], [second, 1, third, 0]])
	net.commit()
	var sim := Traffic.new()
	sim.bind(net)
	sim.enabled = true
	sim.max_vehicles = 1
	check(Lanes.find_route_weighted(net, first, third, 1, false).is_empty(), "TM-02 manual fork blocks direct path")
	check(sim.spawn_direct(first, third), "SIM-01 adjacent change restores path")
	var car := sim.agents[0]
	var lateral := false
	for frame: int in 260:
		sim.tick(0.1)
		if car.lat_t > 0.0 and car.lat_t < 1.0 and car.lane == 1:
			lateral = true
		if car not in sim.agents:
			break
	check(lateral and car.seg == third and car not in sim.agents, "SIM-02 change finishes before fork and despawns")


func _loop() -> void:
	var net := Network.new()
	var spec := Roundabout.Spec.new()
	spec.radius = 36.0
	check(Roundabout.build(net, spec).ok, "roundabout built")
	var sim := Traffic.new()
	sim.bind(net)
	sim.enabled = true
	var moved := false
	for frame: int in 300:
		sim.tick(0.1)
		for car: Traffic.Agent in sim.agents:
			if car.seg != car.route[0].x:
				moved = true
	check(moved and sim.agent_count() > 1, "SIM-02 no terminals: cars circulate")


func _marks(net: Network, nid: int, sid := 0) -> int:
	var marks := Batch.new()
	if sid == 0:
		Mesher.build_node(net, nid, Batch.new(), marks)
	else:
		Mesher.build_segment(net, sid, Batch.new(), marks)
	return marks.verts.size()


func _studio() -> void:
	var app = Studio.instantiate()
	root.add_child(app)
	await process_frame
	var net: Network = app.net
	var arms := _junction(net)
	var nid: int = net.segments[arms[0]].b
	app.rig.distance = 75.0
	app.rig.apply()
	app.set_tool("lane")
	app.click_at(app.rig.cam.unproject_position(Vector3.ZERO))
	var lane = app.tools.lane
	check(lane.selected == nid and lane.lane_dots.size() == 6 and lane.lane_arcs.size() == 6, "TM-01 selected T displays six cuts and connections")
	var before := net.to_json()
	var arrows := _marks(net, nid, arms[0])
	var entry: Vector3 = Lanes.lane_cut(net, arms[0], 1, nid, true)[0]
	var exit: Vector3 = Lanes.lane_cut(net, arms[2], 0, nid, false)[0]
	app.click_at(app.rig.cam.unproject_position(entry))
	check(lane._src_seg == arms[0] and lane._src_lane == 1, "TM-02 select source")
	app.click_at(app.rig.cam.unproject_position(exit))
	check(Lanes.find_route_weighted(net, arms[0], arms[1]).is_empty() and not Lanes.find_route_weighted(net, arms[0], arms[2]).is_empty(), "TM-02 restrict to side road")
	check(arrows > _marks(net, nid, arms[0]), "TM-03 combo arrow loses straight branch")
	var linked := net.to_json()
	check(net.undo() and net.to_json() == before and net.redo() and net.to_json() == linked, "TM-02 one undo/redo")
	net.begin("stale exit")
	net.remove_segment(arms[2])
	net.commit()
	check(not Lanes.find_route_weighted(net, arms[0], arms[1]).is_empty(), "TM-02 stale link falls back to auto")
	check(net.undo() and net.to_json() == linked, "restore exit and manual link")
	var buttons: Dictionary = app.toolbar.buttons
	check(buttons.lane_priority.visible and buttons.lane_priority.disabled, "priority disabled in auto mode")
	buttons.lane_control.pressed.emit()
	check(not buttons.lane_priority.disabled, "priority enabled in yield mode")
	buttons.lane_priority.pressed.emit()
	check(not Lanes.is_yield_arm(net, nid, arms[2]) and Lanes.is_yield_arm(net, nid, arms[1]), "priority button rotates T priority")
	check(net.undo() and Lanes.is_yield_arm(net, nid, arms[2]), "undo priority button")
	buttons.lane_control.pressed.emit()
	check(buttons.lane_priority.disabled, "priority disabled at lights")
	check(Lanes.traffic_control(net, nid).control == "lights", "TM-03 context control")
	lane.cycle_crosswalks()
	var zebra := _marks(net, nid)
	lane.cycle_crosswalks()
	var bare := _marks(net, nid)
	check(zebra > bare, "IMT-01 all vs none")
	buttons.lane_guides.pressed.emit()
	var guides := _marks(net, nid)
	check(guides > bare, "IMT-01 dashed guides")
	lane.cycle_filler()
	var chevron := _marks(net, nid)
	lane.cycle_filler()
	var solid := _marks(net, nid)
	check(chevron > solid and solid > guides, "IMT-01 chevron and solid geometry")
	var saved := net.to_json()
	var restored := Network.new()
	check(restored.load_json(saved) == "" and restored.to_json() == saved, "TM-02 IMT-01 v1 byte-identical roundtrip")
	check(_marks(restored, nid) == solid and Lanes.find_route_weighted(restored, arms[0], arms[1]).is_empty(), "marks and routing persist")
	app.secondary_at(Vector2.ZERO)
	check(lane._src_seg == 0 and lane.selected == nid, "secondary clears source first")
	lane.clear_lane_links()
	check(not net.nodes[nid].overrides.has("lane_links") and net.undo() and net.to_json() == saved, "clear links undo")
	lane.reset_lane_node()
	check(net.to_json() == before and net.undo() and net.to_json() == saved, "reset all three groups in one transaction")
	await process_frame
	await process_frame
	check(app.toolbar.blocking_rect().size.y <= 390 * 0.35 and not buttons.elev_up.visible and not buttons.opt_anarchy.visible, "compact lane context")
	var smallest := Vector2(INF, INF)
	for button: Control in buttons.values():
		if button.visible:
			smallest = smallest.min(button.size)
	check(smallest.x >= 48.0 and smallest.y >= 48.0, "48px targets " + str(smallest))
	app.secondary_at(Vector2.ZERO)
	check(lane.selected == 0 and lane.lane_dots.is_empty() and buttons.lane_control.disabled and buttons.lane_priority.disabled, "secondary clears selection")
	app.set_traffic(true)
	for frame: int in 100:
		app._process(0.05)
	check(app.traffic_view._cars.multimesh.visible_instance_count > 0 and app.traffic_view._lights.mesh != null, "studio multimesh and lights")
	app.set_congestion_view(true)
	check(app.traffic_view._heat.visible and app.traffic_view._heat.mesh != null, "studio congestion overlay")
	net.begin("raised median")
	net.set_profile(arms[0], &"road_large")
	net.commit()
	app.traffic_view.sync()
	var vertices: PackedVector3Array = app.traffic_view._heat.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var found_median := false
	var above_median := true
	for point: Vector3 in vertices:
		if point.x < -10.0:
			found_median = true
			above_median = above_median and point.y > 0.2
	check(found_median and above_median, "heatmap clears raised median after profile change")
	var key := InputEventKey.new()
	key.keycode = KEY_T
	app._key(key)
	check(not app.traffic.enabled and app.traffic_view._cars.multimesh.instance_count == 0, "T hides traffic")
	check(not buttons.opt_heat.button_pressed and not app.traffic_view._heat.visible, "hidden heat is not toggled on")
	app.free()
