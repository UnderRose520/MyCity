extends Node
## await benchmark.run(app) on a live scene, with editor input suspended.
## Timing uses a monotonic clock. Frame intervals include rendering, scheduling
## and the FPS cap, while *_cpu_ms measures synchronous calls without a frame.
const Book := preload("res://core/blueprint.gd")
const PATH := "user://p1_baseline.json"
const TIERS := [12,48,144]
const FRAMES := 60
var running := false

func _point(x: float, z: float) -> Dictionary:
	return {"id":"","t":0.0,"lane":0,"x":x,"y":0.0,"z":z}

func _blueprint(n: int):
	var book := Book.new()
	book.data = Book.fresh("empty")
	# 300 m x 2 lanes. Three columns of 12, 48, or 144 disjoint roads in total.
	for i in n:
		var x := ((i%3)-1)*350.0
		var z := (floorf(i/3.0)-(n/3.0-1.0)*0.5)*24.0
		book.add_link({"a":_point(x-150.0,z),"b":_point(x+150.0,z),
			"lanes":2,"bend":0.0,"lift":0.0})
	return book

func _elapsed(t: int) -> float:
	return (Time.get_ticks_usec()-t)*0.001

func _stats(samples: Array) -> Dictionary:
	if samples.is_empty():
		return {"n":0}
	samples.sort()
	var n := samples.size()
	return {"n":n,"p50":snappedf(samples[ceili(n*0.50)-1],0.001),
		"p95":snappedf(samples[ceili(n*0.95)-1],0.001),"max":snappedf(samples[-1],0.001)}

func _memory() -> Dictionary:
	# Engine counters can be unsupported (zero) on release platforms.
	return {"static_bytes":OS.get_static_memory_usage(),"static_peak_bytes":OS.get_static_memory_peak_usage(),
		"video_bytes":int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"buffer_bytes":int(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED))}

# Measure the actual responsive UI in addition to the common road editor path.
# The temporary blueprint has its own node journal and cannot commit to the user plan.
func _mobile_actions(app, row: Dictionary, road: Dictionary) -> void:
	var mobile = app.mobile
	var site = app.site
	var taps := []
	var moves := []
	var frames := []
	var hits := 0
	var steps := 0
	mobile._clear()
	mobile.page = ""
	mobile.fold = false
	mobile.picks = []
	mobile.sync()
	site.fit(app.book.roads)
	await get_tree().process_frame
	for i in 24:
		var rd: Dictionary = app.book.roads[(i*17+1)%app.book.roads.size()]
		var pos: Vector2 = site.cam.unproject_position(Book.frame(rd,0.20+0.025*i,1).p)
		var t := Time.get_ticks_usec()
		app.mobile_tap(pos)
		taps.append(_elapsed(t))
		if app.selected==rd.id:
			hits += 1
		await get_tree().process_frame
	row.mobile_tap_cpu_ms = _stats(taps)
	row.mobile_tap_hits = hits
	app.selected = road.id
	app.station = 0.5
	app.lane_index = 1
	mobile.page = "nodes"
	mobile.sync()
	var original: Vector3 = Book.frame(road,0.5).p
	site.focus = original
	site.span = 160.0
	app._cam_moved()
	await get_tree().process_frame
	var point: Vector2 = site.cam.unproject_position(original)
	var start := Time.get_ticks_usec()
	var began: bool = mobile.start_drag(point)
	row.mobile_begin_cpu_ms = _elapsed(start)
	if began:
		var tick := Time.get_ticks_usec()
		for i in 36:
			var delta := Vector3(2.0*sin(i*0.17),0,-4.0+2.0*cos(i*0.17))
			var pos: Vector2 = site.cam.unproject_position(original+delta)
			start = Time.get_ticks_usec()
			mobile.drag_to(pos)
			moves.append(_elapsed(start))
			if not mobile.draft_road.is_empty() and app.road_view.has_node("Draft"):
				steps += 1
			await get_tree().process_frame
			if row.rendered:
				frames.append(_elapsed(tick))
			tick = Time.get_ticks_usec()
		start = Time.get_ticks_usec()
		mobile.end_drag(false)
		row.mobile_end_cpu_ms = _elapsed(start)
		start = Time.get_ticks_usec()
		mobile._commit()
		mobile.sync()
		row.mobile_commit_cpu_ms = _elapsed(start)
		await get_tree().process_frame
		row.mobile_commit_frame_ms = _elapsed(start)
	row.mobile_node_drag_cpu_ms = _stats(moves)
	row.mobile_node_drag_frame_ms = _stats(frames)
	row.mobile_preview_steps = steps
	row.mobile_displacement_m = original.distance_to(Book.frame(app.book.by_id[road.id],0.5).p)
	row.mobile_committed = row.mobile_displacement_m>0.01 and app.book.data.edits.get(road.id,{}).has("nodes")
	row.mobile_validation_issues = app.report.issues.size()
	mobile._clear()
	mobile.page = ""
	mobile.picks = []
	mobile.sync()

func _tier(app, n: int) -> Dictionary:
	var cpu_pick := []
	var cpu_drag := []
	var frame_drag := []
	var frame_pan := []
	var frame_zoom := []
	var rendered := DisplayServer.get_name()!="headless"
	var res := get_viewport().get_visible_rect().size
	var row := {"roads":n,"lanes_per_road":2,"metres_per_road":300,"samples":0,"cars":0,
		"platform":OS.get_name(),"rendered":rendered,"display":DisplayServer.get_name(),
		"renderer":RenderingServer.get_current_rendering_method(),"max_fps":Engine.max_fps,
		"mobile_ui":app.mobile_enabled,"gpu":RenderingServer.get_video_adapter_name() if rendered else "",
		"pixels":[get_window().size.x,get_window().size.y],"viewport":[res.x,res.y],
		"memory_before":_memory()}
	app.reset_pick()
	app.book = _blueprint(n)
	var start := Time.get_ticks_usec()
	app.rebuild(true)
	row.initial_build_cpu_ms = _elapsed(start)
	for road in app.book.roads:
		row.samples += road.points.size()
	for batch in app.cars._cars.values():
		row.cars += batch.size()
	row.car_instances = 0
	for child in app.cars.get_children():
		if child is MultiMeshInstance3D:
			row.car_instances += child.multimesh.instance_count
	row.validation_issues = app.report.issues.size()
	for i in 20:
		await get_tree().process_frame
	var site = app.site
	var origin: Vector3 = site.focus
	var initial: float = site.span
	var center: Vector2 = site.cam.unproject_position(origin)
	for phase in 2:
		var tick := Time.get_ticks_usec()
		for i in FRAMES:
			var fraction := TAU * (i+1)/FRAMES
			if phase==0:
				site.focus = origin + Vector3(0.06*sin(fraction),0,0.045*(1-cos(fraction)))*initial
			else:
				site.zoom(initial*(0.87+0.13*cos(fraction))/site.span,center)
			app._cam_moved()
			await get_tree().process_frame
			if rendered:
				var samples := frame_pan if phase==0 else frame_zoom
				samples.append(_elapsed(tick))
			tick = Time.get_ticks_usec()
	var hits := 0
	for i in 24:
		var rd: Dictionary = app.book.roads[(i*17+1)%n]
		var pos: Vector2 = site.cam.unproject_position(Book.frame(rd,0.20+0.025*i,1).p)
		start = Time.get_ticks_usec()
		var found: Array = app._pick(pos)
		cpu_pick.append(_elapsed(start))
		if not found.is_empty() and found[0].id==rd.id:
			hits += 1
		await get_tree().process_frame
	row.pick_hits = hits
	var road: Dictionary = app.book.roads[n/2+1]
	app.selected = road.id
	var before: Vector3 = Book.frame(road,0.5).p
	site.focus = before
	site.span = 160.0
	app._cam_moved()
	await get_tree().process_frame
	var point: Vector2 = site.cam.unproject_position(before)
	app.drag = {"start":point,"t":0.5,"original":road.points,"move":{}}
	var changed := 0
	var tick := Time.get_ticks_usec()
	for i in 36:
		var target: Vector2 = site.cam.unproject_position(before + Vector3(4.0+2.0*sin(i*0.17),0,4.0+2.0*cos(i*0.17)))
		start = Time.get_ticks_usec()
		app.move_point(target,false)
		cpu_drag.append(_elapsed(start))
		if not app.drag.move.is_empty() and app.road_view.has_node("Draft"):
			changed += 1
		await get_tree().process_frame
		if rendered:
			frame_drag.append(_elapsed(tick))
		tick = Time.get_ticks_usec()
	start = Time.get_ticks_usec()
	app.finish_drag()
	row.commit_rebuild_cpu_ms = _elapsed(start)
	row.preview_steps = changed
	row.commit_displacement_m = before.distance_to(Book.frame(app.book.by_id[road.id],0.5).p)
	row.committed = app.book.data.edits.has(road.id) and row.commit_displacement_m>0.01
	row.commit_validation_issues = app.report.issues.size()
	await get_tree().process_frame
	row.commit_to_next_frame_ms = _elapsed(start)
	row.pick_cpu_ms = _stats(cpu_pick)
	row.drag_preview_cpu_ms = _stats(cpu_drag)
	row.drag_frame_ms = _stats(frame_drag)
	row.pan_frame_ms = _stats(frame_pan)
	row.zoom_frame_ms = _stats(frame_zoom)
	if app.mobile_enabled:
		await _mobile_actions(app, row, app.book.by_id[road.id])
	row.memory_after = _memory()
	return row

func run(app) -> Dictionary:
	if running:
		return {"error":"already running"}
	running = true
	app.commit_changes()
	var original := {}
	var before := JSON.stringify(app.book.data)
	for field in ["book","selected","multi","tab","station","pairing","pick_anchor","mode","first",
			"last","hover","drag","cycle","pointer","candidates","lane_index","pen"]:
		original[field]=app.get(field)
	var camera := [app.site.focus,app.site.span,app.site.yaw,app.site.pitch]
	var mobile_original := {}
	if app.mobile_enabled:
		for field in ["page","picks","draft","moving","draft_road","fold","last_page","scroll_value"]:
			mobile_original[field] = app.mobile.get(field)
		app.mobile._clear()
		app.mobile.page = ""
		app.mobile.sync()
	var cars_enabled: bool = app.cars.visible
	app.cars.visible = true
	var result := {"platform":OS.get_name(),"engine":Engine.get_version_info().string,
		"utc":Time.get_datetime_string_from_system(true),"tiers":[],"file":PATH}
	for n in TIERS:
		var row := await _tier(app,n)
		result.tiers.append(row)
		print("P1BENCH "+JSON.stringify(row))
	for field in original:
		app.set(field,original[field])
	app.cars.visible = cars_enabled
	app.site.focus = camera[0]
	app.site.span = camera[1]
	app.site.yaw = camera[2]
	app.site.pitch = camera[3]
	app.rebuild()
	if app.mobile_enabled:
		for field in mobile_original:
			app.mobile.set(field,mobile_original[field])
		app.mobile.sync()
		app.mobile._preview()
	result.restored = app.book==original.book and JSON.stringify(app.book.data)==before
	var file := FileAccess.open(PATH,FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(result,"  "))
		file.close()
	else:
		result.error = error_string(FileAccess.get_open_error())
	running = false
	return result
