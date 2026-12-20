extends SceneTree
## Same driver on both revisions. All interaction timings start at Godot input
## dispatch, not at the glass. Preserve every sample for independent analysis.
const Book = preload("res://core/blueprint.gd")
const CASES := [12,48,144,288,432,-48]
const NAV := 60
const PICKS := 24
const STEPS := 36
const RUNS := 3
const RESULT := "user://p1b_benchmark.json"
var app
var ui
var site
var errors := []
var local_api := false
var state := {}

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, reason: String) -> void:
	if not ok:
		errors.append(reason)
		if errors.size()<10:
			printerr("CHECK FAILED ",reason)

func _anchor(p: Vector3) -> Dictionary:
	return {"id":"","lane":0,"t":0.0,"x":p.x,"y":p.y,"z":p.z}

func _build(n: int):
	var book = Book.new()
	book.data = Book.fresh("empty")
	for i in absi(n):
		var mid := Vector3(((i%3)-1)*350.0,0,(floorf(i/3.0)-(n/3.0-1)*0.5)*24)
		var arm := Vector3.RIGHT*150
		if n<0:
			var level := floori(i/12.0)
			var lateral := (i%12-5.5)*20.0
			mid = Vector3(0,level*10,lateral)
			if level%2==1:
				mid = Vector3(lateral,level*10,0)
				arm = Vector3.BACK*150
		book.add_link({"a":_anchor(mid-arm),"b":_anchor(mid+arm),"lanes":2,"bend":0.0,"lift":0.0})
	return book

func _memory() -> Dictionary:
	return {"static_bytes":OS.get_static_memory_usage(),"static_peak_bytes":OS.get_static_memory_peak_usage(),
		"video_bytes":int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"buffer_bytes":int(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED))}

func _draws(n: int) -> void:
	for i in n:
		await RenderingServer.frame_post_draw

func _finger(p: Vector2, down: bool, index:=0) -> void:
	var event := InputEventScreenTouch.new()
	event.pressed = down
	event.position = p
	event.index = index
	root.push_input(event,true)

func _move(p: Vector2, index:=0) -> void:
	var event := InputEventScreenDrag.new()
	event.position = p
	event.index = index
	root.push_input(event,true)

func _click(p: Vector2) -> void:
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.pressed = down
		event.position = p
		event.global_position = p
		event.button_index = MOUSE_BUTTON_LEFT
		root.push_input(event,true)

func _scene(focus: Vector3, span: float, pitch:=76.0, yaw:=0.0) -> void:
	site.focus = focus
	site.pitch = deg_to_rad(pitch)
	site.yaw = deg_to_rad(yaw)
	site.span = span
	app._cam_moved()

func _reset() -> void:
	app.gestures.reset()
	app.reset_pick()
	ui._clear()
	ui.page = ""
	ui.picks = []
	ui.fold = false
	ui.sync()

func _series() -> Dictionary:
	return {"cpu_ms":[],"input_draw_ms":[],"frame_ms":[]}

func _record(s: Dictionary, last: int, t: int, end: int, draw: int) -> void:
	s.cpu_ms.append((end-t)/1000.0)
	s.input_draw_ms.append((draw-t)/1000.0)
	s.frame_ms.append((draw-last)/1000.0)

func _navigation(span: float, pinch: bool) -> Dictionary:
	_scene(Vector3.ZERO,span,63,24)
	await _draws(5)
	var center: Vector2 = ui.map_rect.get_center()
	var pos := center+Vector2(85.0 if pinch else 0.0,0)
	if pinch:
		_finger(center-Vector2(85,0),true,1)
	_finger(pos,true)
	await _draws(1)
	var s := _series()
	var last := Time.get_ticks_usec()
	var changed := 0
	var ticks := 0
	for i in NAV:
		await process_frame
		var phase := TAU*(i+1)/NAV
		var before: Vector3 = site.focus
		var zoom: float = site.span
		pos = center+Vector2(85+68*sin(phase),0) if pinch else center+Vector2(89*sin(phase),36*cos(phase))
		var t := Time.get_ticks_usec()
		_move(pos)
		var end := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var draw := Time.get_ticks_usec()
		_record(s,last,t,end,draw)
		last = draw
		if (pinch and site.span!=zoom) or (not pinch and site.focus!=before):
			changed += 1
		elif changed==i:
			print("NAV_STALL ",{"step":i,"span":span,"pinch":pinch,"tracking":app.gestures.tracking_map(),
				"position":pos,"focus":site.focus,"mode":app.gestures._mode,"safe":ui.safe,"page":ui.page})
		if local_api:
			ticks += app.cars.stats.updated
	_finger(pos,false)
	if pinch:
		_finger(center-Vector2(85,0),false,1)
	s.changes = changed
	s.span_m = span
	if local_api:
		s.traffic_updates = ticks
		s.last_traffic = app.cars.stats.duplicate(true)
	check(changed==NAV,"Navigation changes %d"%changed)
	return s

func _pick(target: Dictionary, snap: bool) -> Dictionary:
	_reset()
	if snap:
		app.set_mode("link")
		ui.sync()
	_scene(Book.frame(target,0.5).p,185.0,89.5)
	await _draws(4)
	var last := Time.get_ticks_usec()
	var s := _series()
	var hits := 0
	var candidates := []
	for i in PICKS:
		await process_frame
		var lane := 1+i%2
		var v: Vector3 = Book.frame(target,0.20+i*0.025,lane).p
		var p: Vector2 = site.cam.unproject_position(v)
		if snap:
			app.first = {}
			app.last = {}
		check(ui.accepts_map(p),"Input outside map")
		var t := Time.get_ticks_usec()
		_finger(p,true)
		_finger(p,false)
		var end := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var draw := Time.get_ticks_usec()
		_record(s,last,t,end,draw)
		last = draw
		candidates.append(ui.picks.size())
		if snap:
			if app.first.get("id","")==target.id and app.first.get("lane",0)==lane:
				hits += 1
		elif app.selected==target.id and app.lane_index==lane:
			hits += 1
	s.hits = hits
	s.candidates = candidates
	check(hits==PICKS,("Snap" if snap else "Pick")+" hits %d"%hits)
	return s

func _drag(id: String, repeat: int) -> Dictionary:
	_reset()
	var road: Dictionary = app.book.by_id[id]
	var before: Vector3 = Book.frame(road,0.5).p
	app.selected = id
	app.lane_index = 1
	app.station = 0.5
	ui.page = "nodes"
	ui.sync()
	_scene(before,160.0,80.0)
	await _draws(4)
	var center: Vector2 = site.cam.unproject_position(before)
	check(ui.accepts_map(center),"Drag outside map")
	_finger(center,true)
	await _draws(1)
	var last := Time.get_ticks_usec()
	var s := _series()
	var pos := center
	var steps := 0
	var prev := before
	for i in STEPS:
		await process_frame
		var phase := TAU*(i+1)/STEPS
		pos = center+Vector2(7*sin(phase),(-12+5*sin(2*phase))*(1 if repeat%2==0 else -1))
		var t := Time.get_ticks_usec()
		_move(pos)
		var end := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var draw := Time.get_ticks_usec()
		_record(s,last,t,end,draw)
		last = draw
		if not ui.moving.is_empty() and not ui.draft_road.is_empty() and app.road_view.has_node("Draft"):
			var next: Vector3 = Book.frame(ui.draft_road,0.5).p
			if next.distance_to(prev)>0.001:
				steps += 1
			prev = next
	_finger(pos,false)
	await _draws(3)
	s.steps = steps
	check(steps==STEPS,"Drag steps %d"%steps)
	check(ui.buttons.has("ok"),"Missing Apply")
	if not ui.buttons.has("ok"):
		return {"drag":s,"error":"missing Apply"}
	var button: Vector2 = ui.buttons.ok.get_global_rect().get_center()
	var pre := _memory()
	await process_frame
	var t := Time.get_ticks_usec()
	_click(button)
	var end := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	var first := Time.get_ticks_usec()
	# One synchronous readback after the first draw fences the render queue.
	# Report this conservative bound separately from editing work and drawing.
	var im := root.get_texture().get_image()
	var ready := Time.get_ticks_usec()
	var displacement: float = before.distance_to(Book.frame(app.book.by_id[id],0.5).p)
	check(im.get_size()==root.size,"Unexpected image size")
	check(displacement>1.0 and ui.draft.is_empty() and app.book.data.edits.get(id,{}).has("nodes"),"Missing committed edit")
	var update: Dictionary = app.last_update.duplicate(true) if local_api else {"mode":"full","dirty_count":app.book.roads.size()}
	var result := {"drag":s,"displacement_m":displacement,"sync_ms":(end-t)/1000.0,
		"first_draw_ms":(first-t)/1000.0,"complete_ms":(ready-t)/1000.0,"readback_ms":(ready-first)/1000.0,
		"memory_before":pre,"issues":app.report.issues.size(),"update":update}
	im = null
	await _draws(3)
	result.memory_after = _memory()
	return result

func _tier(n: int) -> Dictionary:
	_reset()
	app.book = _build(n)
	var row := {"case":"grid_%d"%n if n>0 else "dense_48","roads":absi(n),"samples":0,
		"lanes":2,"length_m":300,"layers":1 if n>0 else 4,"cars":0,"instances":0,"moving":0,"commits":[]}
	var t := Time.get_ticks_usec()
	app.rebuild(true)
	row.initial_build_ms = (Time.get_ticks_usec()-t)/1000.0
	ui.sync()
	await _draws(15)
	row.memory_loaded = _memory()
	for road in app.book.roads:
		row.samples += road.points.size()
	var distances := {}
	for batch in app.cars._cars.values():
		for c in batch:
			distances[c] = c.distance
	for child in app.cars.get_children():
		if child is MultiMeshInstance3D:
			row.instances += child.multimesh.instance_count
	row.cars = distances.size()
	var target: Dictionary = app.book.roads[n/2+1 if n>0 else 6]
	# Keep the far camera identical across compact and standard UI margins.
	var span: float = {12:735.0,48:845.0,144:1590.0,288:2709.0,432:3828.0,-48:416.0}[n]
	row.far_pan = await _navigation(span,false)
	row.far_zoom = await _navigation(span,true)
	row.near_pan = await _navigation(165,false)
	row.near_zoom = await _navigation(165,true)
	for c in distances:
		if absf(distances[c]-c.distance)>0.001:
			row.moving += 1
	distances.clear()
	check(row.moving==row.cars and row.cars==row.instances and row.cars==2*absi(n),"Car population")
	row.pick = await _pick(target,false)
	row.snap = await _pick(target,true)
	for i in RUNS:
		row.commits.append(await _drag(target.id,i))
	row.memory_end = _memory()
	return row

func _save() -> void:
	var f := FileAccess.open(RESULT,FileAccess.WRITE)
	f.store_string(JSON.stringify(state))
	f.close()

func _run() -> void:
	if DisplayServer.get_name()=="headless" or not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		printerr("Use rendered Godot with isolated APPDATA")
		quit(2)
		return
	# A desktop task switch during the replay would send FOCUS_OUT and cancel
	# the in-progress drag. Only injected viewport events drive this window.
	root.unfocusable = true
	DisplayServer.window_set_input_event_callback(Callable(),root.get_window_id())
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	ui = app.mobile
	site = app.site
	local_api = "last_update" in app
	await _draws(12)
	var res := root.get_visible_rect().size
	state = {"utc":Time.get_datetime_string_from_system(true),"engine":Engine.get_version_info().string,
		"version":ProjectSettings.get_setting("application/config/version"),"platform":OS.get_name(),
		"cpu":OS.get_processor_name(),"threads":OS.get_processor_count(),"display":DisplayServer.get_name(),
		"renderer":RenderingServer.get_current_rendering_method(),"gpu":RenderingServer.get_video_adapter_name(),
		"max_fps":Engine.max_fps,"vsync":DisplayServer.window_get_vsync_mode(),"mobile":app.mobile_enabled,
		"pixels":[root.size.x,root.size.y],"viewport":[res.x,res.y],"local_api":local_api,
		"tiers":[],"errors":errors,"script_sha256":FileAccess.get_sha256("res://tests/p1b_benchmark.gd")}
	check(app.mobile_enabled and root.size==Vector2i(1440,900),"Window")
	print("P1B ",JSON.stringify(state))
	for n in CASES:
		if "--quick" in OS.get_cmdline_user_args() and n not in [12,-48]:
			continue
		var row := await _tier(n)
		state.tiers.append(row)
		print("P1B ",row.case," moving=",row.moving," issues=",errors.size()," sync_ms=",row.commits.map(func(c):return c.get("sync_ms",-1)))
		_save()
	print("P1B complete failures=",errors.size())
	quit(mini(errors.size(),1))
