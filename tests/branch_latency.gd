extends "res://tests/curve_ui_test.gd"
## Standalone public touch replay. The same absolute -s path works on 0.3.5 and 0.3.6.
## Drag/commit timestamps start at input dispatch and include the work inside the UI.
const Inspect=preload("res://core/inspect.gd")
const Center=preload("res://core/lane_center.gd")
var previous:=false
var builds:=[]
var misses:=[]
var sample_count:=36
var repetitions:=5
var iteration:=0
var warmup:=true

func summary(values:Array)->Dictionary:
	if values.is_empty():return {}
	values.sort()
	var n=values.size()
	return {"n":n,"median":(values[(n-1)/2]+values[n/2])*0.5,
		"p95":values[ceili(n*0.95)-1],"max":values[-1]}

func stats()->Array:
	var report=[]
	for j in [1,2]:
		var rows=builds.filter(func(r):return not r.warmup and r.branch==j)
		var valid=rows.filter(func(r):return r.get("valid",false))
		var moves=[]
		for r in rows:moves.append_array(r.samples)
		var entry={"branch":j,"valid":valid.size(),"trials":rows.size(),"samples":moves.size(),
			"valid_samples":moves.filter(func(m):return m.valid).size()}
		for k in ["preview_ms","next_frame_ms","post_draw_ms"]:
			entry["drag_"+k]=summary(moves.map(func(m):return m[k]).filter(func(x):return x!=null))
		for k in ["submit_ms","release_next_frame_ms","down_next_frame_ms","release_post_draw_ms","down_post_draw_ms"]:
			entry[k]=summary(rows.map(func(r):return r.get(k)).filter(func(x):return x!=null))
		report.append(entry)
	return report

func dump():
	var f=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	var doc={"version":ProjectSettings.get_setting("application/config/version"),"previous":previous,
		"engine":Engine.get_version_info().string,"screen":screen,"display":DisplayServer.get_name(),
		"cpu":OS.get_processor_name(),"gpu":RenderingServer.get_video_adapter_name() if render else "",
		"vsync":DisplayServer.window_get_vsync_mode() if render else null,"render":render,
		"trials":repetitions,"moves_per_branch":sample_count,"warmup":warmup,"builds":builds,
		"steps":steps,"touch":trace,"misses":misses,"failed":failed,"passed":passed,"errors":errors,
		"summary":stats(),"args":OS.get_cmdline_user_args()}
	f.store_string(JSON.stringify(doc,"\t",true,true))
	f.close()

func abort(msg:String):
	check(false,msg)
	print("STOP ",phase," ",ui.page," ",ui.buttons.keys()," ",ui.note.text)
	dump()
	quit(1)
	await process_frame

func press(id:String):
	if not ui.buttons.has(id):await abort("Missing "+id)
	await super.press(id)

func aim(p:Vector2):
	var n=curve.controls.size()
	await tap(p)
	if curve.controls.size()==n:
		misses.append([tag,phase,str(p)])
		await tap(p)
	if curve.controls.size()==n:await abort("Map tap did not add a point "+str(p))

func camera():
	return [app.site.focus,app.site.span,app.site.pitch,app.site.yaw]

func dispatch(event:InputEvent,kind:String)->int:
	var stamp=Time.get_ticks_usec()
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	var end=Time.get_ticks_usec()
	trace.append([tag,phase,stamp,event.index,kind,event.position.x,event.position.y])
	return end

func touch_event(p:Vector2,down:bool):
	var event=InputEventScreenTouch.new()
	event.position=p
	event.index=0
	event.pressed=down
	return event

func sample_drag(row:Dictionary):
	var origin=world(curve.controls[-1])
	var base=world(curve.controls[0])
	var forward=origin-base
	var normal=forward.normalized().orthogonal()
	var rev=app.network.revision
	var binding=curve.bindings[0].duplicate()
	var prior=origin
	var old=camera()
	steps.append([tag,phase,"drag end",str(origin),sample_count])
	await process_frame
	dispatch(touch_event(origin,true),"down")
	await process_frame
	for j in sample_count:
		# Pull forward beyond gesture slop, trace a small loop, return to the tapped endpoint.
		var angle=TAU*(j+1)/sample_count
		var at=origin+forward.normalized()*(10.0+4.0*sin(angle))+normal*(4.0*cos(angle))
		if j==sample_count-1:at=origin
		if not ui.accepts_map(at):await abort("Drag point outside map")
		var ev=InputEventScreenDrag.new()
		ev.position=at
		ev.relative=at-prior
		ev.index=0
		var start=Time.get_ticks_usec()
		var after=dispatch(ev,"move")
		var draw=null
		if render:
			await RenderingServer.frame_post_draw
			draw=(Time.get_ticks_usec()-start)*0.001
		await process_frame
		var frame=Time.get_ticks_usec()
		var r=curve.result
		var gap=world(curve.controls[-1]).distance_to(at)
		var cut=r.get("mouths",[]).size()
		var valid=(r.ok and not curve.drag_state.is_empty() and curve.drag_state.i==1 and gap<0.1
			and curve.bindings.get(0)==binding and not curve.bindings.has(1) and camera()==old
			and app.network.revision==rev and cut==(0 if previous else 1)
			and ui.canvas.points==r.get("points") and r.points[-1].distance_to(curve.controls[-1])<0.01)
		row.samples.append({"index":j,"input_us":start,"x":at.x,"y":at.y,"preview_ms":(after-start)*0.001,
			"post_draw_ms":draw,"next_frame_ms":(frame-start)*0.001,"valid":valid,
			"error_px":gap,"cuts":cut,"vertices":r.get("points",[]).size(),"reason":r.get("code",""),
			"preview_ok":r.ok,"revision":app.network.revision,"trim_failure":r.get("trim_failure")})
		check(valid,"Live curve drag "+str([row.branch,j,gap,cut,r.ok]))
		prior=at
	dispatch(touch_event(prior,false),"up")
	await process_frame
	check(curve.drag_state.is_empty() and app.network.revision==rev and curve.bindings[0]==binding,"Drag release preserves binding and document")
	check(world(curve.controls[-1]).distance_to(origin)<0.1,"Drag ends at original location")

func build(n:int):
	if not curve.result.ok:await abort("Preview rejected "+str(curve.result.get("code")))
	if n==1:
		await press("ok")
		if app.book.roads.size()!=1:await abort("Host failed")
		return
	var failures=failed
	var first=curve.bindings[0].duplicate()
	var row={"trial":iteration,"warmup":iteration<0,"branch":n-1,"tag":tag,
		"binding":first,"samples":[],"valid":false,"camera":camera()}
	builds.append(row)
	await sample_drag(row)
	if not curve.result.ok:await abort("Final draft invalid")
	if not ui.buttons.has("ok"):await abort("Build not available")
	var before=app.book.data.duplicate(true)
	var rev=app.network.revision
	var expected=curve.result.points
	var cut=curve.result.get("mouths",[])
	var button=ui.buttons.ok.get_global_rect().get_center()
	check(not ui.accepts_map(button) and ui.safe.has_point(button),"Submit target")
	steps.append([tag,phase,"ok",str(button)])
	await frames(2)
	var down_event=touch_event(button,true)
	var up_event=touch_event(button,false)
	var down=Time.get_ticks_usec()
	dispatch(down_event,"down")
	await process_frame
	var release=Time.get_ticks_usec()
	var after=dispatch(up_event,"up")
	var draw=null
	if render:
		await RenderingServer.frame_post_draw
		draw=Time.get_ticks_usec()
	await process_frame
	var frame=Time.get_ticks_usec()
	row.merge({"down_us":down,"up_us":release,"submit_ms":(after-release)*0.001,
		"release_post_draw_ms":(draw-release)*0.001 if render else null,
		"down_post_draw_ms":(draw-down)*0.001 if render else null,
		"release_next_frame_ms":(frame-release)*0.001,"down_next_frame_ms":(frame-down)*0.001,
		"published":app.book.roads.size()==n and app.network.revision==rev+1,
		"update":app.last_update.duplicate(true),"issues":app.report.issues.duplicate(true)})
	if not row.published:await abort("No commit on next frame")
	var road=app.book.roads[-1]
	var host=app.book.roads.front()
	var spec=app.book.data.extra[-1]
	row.road=road.id
	row.cuts=road.get("mouths",[]).size()
	row.version=spec.get("mouth_v",0)
	row.preview_exact=road.points==expected and road.get("mouths",[])==cut
	row.seam=Center.pair(host,road.source_t,road.source_lane,road,1,true)
	check(row.preview_exact and row.cuts==(0 if previous else 1) and row.version==(0 if previous else 2),"Preview and published geometry")
	check(app.book.past.back()==before and road.source==host.id and road.source_lane==first.lane and road.lanes==1 and not spec.has("fork"),"Single independent branch")
	check(row.seam.code=="" and row.seam.gap<=0.005 and row.seam.dot>0.99,"Lane seam and heading")
	var full=Inspect.analyze(app.book.roads,app.book.data.get("passage",{}))
	check(full.issues==app.report.issues and full.paths==app.report.paths and full.problems==app.report.problems,"Full and local reports")
	row.geometry_ok=full.issues.is_empty()
	check(row.geometry_ok!=(previous and n==3),"Expected legacy conflict only")
	row.valid=failed==failures
	await frames(4)

func choose(host,lane:int):
	var found=-1
	for i in curve.choices.size():
		if curve.choices[i].id==host.id and curve.choices[i].lane==lane:found=i
	if found<0:await abort("Missing candidate "+str(curve.choices))
	await press("layers")
	await press("pick_"+str(found))

func draw_both(idx:int,mirror:bool):
	checkpoint("empty")
	await blank()
	checkpoint("host")
	await enter("line")
	await press("curve_detail")
	if curve.draft.lanes==1:await press("c_lanes_plus")
	await press("curve_detail")
	var rect:Rect2=ui.map_rect
	var axis=Vector2.RIGHT.rotated((idx-2)*0.048)*( -1.0 if mirror else 1.0)
	var delta=axis*rect.size.x*0.24
	var c=rect.get_center()
	await aim(c-delta)
	await aim(c+delta)
	await build(1)
	var host=app.book.roads.front()
	var straight=host.points.duplicate()
	check(host.lanes==2,"Two-lane through road")
	var order=[1,host.lanes]
	if (idx%2==0)==mirror:order.reverse()
	var t=0.432+0.009*idx
	for i in 2:
		checkpoint("exit_"+str(i+1))
		if previous:
			await press("back")
			await enter("smooth")
		else:await press("new_start")
		check(curve.bindings.is_empty() and curve.controls.is_empty(),"New branch no longer tied to previous tail")
		if i==0 and not previous:
			await press("curve")
			await press("via_smooth")
			await press("curve_detail")
			await press("c_lanes_minus")
			await press("curve_detail")
		check(curve.draft.lanes==1 and curve.mode=="smooth" and ui.snap,"Single lane curve ready")
		var lane=order[i]
		var station=t+(0.00019*idx if i else 0.0)
		var start=Book.frame(host,station,lane)
		var pick=start if i==0 else Book.frame(host,station,order[0])
		await aim(world(pick.p))
		if i==1 or curve.bindings.get(0,{}).get("lane")!=lane:await choose(host,lane)
		var selected=curve.bindings.get(0,{})
		if selected.get("id")!=host.id or selected.get("lane")!=lane:await abort("Wrong host or lane "+str(selected))
		check(absf(selected.t-station)<0.001,"Requested station")
		var forward=world(start.p+start.d*20)-world(start.p)
		var out=world(start.p)-world(Book.frame(host,station).p)
		var run=rect.size.y*(0.31+0.011*i)
		await aim(world(start.p)+forward.normalized()*run+out.normalized()*run*0.78)
		await build(2+i)
		check(app.book.roads.front().points==straight and app.book.roads.front().lanes==host.lanes,"Straight lanes unchanged")
	checkpoint("exit")
	await press("back" if previous else "done")
	check(app.mode=="select" and not curve.active(),"One-touch exit")
	checkpoint("")

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var args=OS.get_cmdline_user_args()
	render=DisplayServer.get_name()!="headless"
	previous="--old" in args
	if "--quick" in args:
		repetitions=1
		sample_count=12
		warmup=false
	for arg in args:
		if arg.begins_with("--runs="):repetitions=clampi(int(arg.trim_prefix("--runs=")),1,100)
		if arg.begins_with("--moves="):sample_count=clampi(int(arg.trim_prefix("--moves=")),12,180)
		if arg.begins_with("--dest="):out_dir=arg.trim_prefix("--dest=").replace("\\","/").trim_suffix("/")+"/"
	if out_dir=="":out_dir=ProjectSettings.globalize_path("res://.local/qa/p1f/branch_latency/")+("previous/" if previous else "new/")+("render/" if render else "logic/")
	if not out_dir.contains("/.local/qa/") or DirAccess.make_dir_recursive_absolute(out_dir)!=OK:
		quit(2)
		return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	check(Input.is_emulating_mouse_from_touch(),"Touch GUI")
	var idx=4
	var size=CASES[idx]
	screen=Vector2i(size[0],size[1])
	root.size=screen
	await frames(6)
	app.language("zh")
	ui.sim_insets=Vector4(size[2],3,size[3],9)
	ui.resize()
	await frames(7)
	for i in range(-1 if warmup else 0,repetitions):
		iteration=i
		tag="zh_821_%d"%i
		await draw_both(idx,false)
		dump()
		print("TRIAL ",i," complete  failed=",failed)
		if failed:break
	dump()
	print("branch_latency passed=",passed," failed=",failed," summary=",JSON.stringify(stats()))
	quit(mini(1,failed))
