extends "res://tests/curve_ui_test.gd"
## The document is authored exclusively through touch events. Read-back from
## world geometry only aims the next tap, checks the result or exports evidence.
const Inspect=preload("res://core/inspect.gd")
const Center=preload("res://core/lane_center.gd")
var previous:=false
var reject:=false
var builds:=[]
var completed:=[]
var misses:=[]
var frames_saved:=[]
var coverage:=[]

func dump():
	var output=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	output.store_string(JSON.stringify({"passed":passed,"failed":failed,"errors":errors,"cases":completed,
		"pages":measures,"builds":builds,"misses":misses,"steps":steps,"touch":trace,"totals":totals,
		"timings_ms":timings,"screenshots":screenshots,"views":frames_saved,"minimum":str(minimum),
		"lane_sweeps":coverage,"rejected":rejected,"previous":previous},"\t"))
	output.close()

func abort(msg:String):
	check(false,msg)
	print("STOP ",phase," ",ui.page," ",ui.buttons.keys()," ",ui.note.text)
	dump()
	quit(1)
	await process_frame

func press(id:String):
	if not ui.buttons.has(id):await abort("Missing "+id)
	await super.press(id)

func shot(name:String):
	await super.shot(name)
	frames_saved.append({"case":tag,"name":name,"after":steps.size(),"focus":app.site.focus,
		"span":app.site.span,"yaw":app.site.yaw,"pitch":app.site.pitch,"step":phase})

func aim(p:Vector2):
	var n=curve.controls.size()
	await tap(p)
	if curve.controls.size()==n:
		misses.append([tag,phase,str(p)])
		await tap(p)
	if curve.controls.size()==n:await abort("Map tap did not add a point "+str(p))

func camera():
	return [app.site.focus,app.site.span,app.site.pitch,app.site.yaw]

func pair_move(a:Vector2,b:Vector2,u:Vector2,v:Vector2,label:String):
	var rev=app.network.revision
	steps.append([tag,phase,label,str(a),str(b),str(u),str(v)])
	for pos in [a,b,u,v]:check(ui.accepts_map(pos),"Pair stays on map "+str(pos))
	await send(a,true)
	await send(b,true,1)
	for i in range(1,5):
		await slide(a.lerp(u,i/4.0))
		await slide(b.lerp(v,i/4.0),1)
	await send(v,false,1)
	await send(u,false)
	check(app.network.revision==rev,"Pair gesture no rebuild")

func sweeps():
	var env=load("res://core/lane_envelope.gd").new()
	if not env.refresh(app.road_view):await abort("Cannot read back uploaded barriers")
	for rd in app.book.roads:
		for lane in range(1,rd.lanes+1):
			for model in ["car","bus","truck"]:
				var sweep=env.lane(rd.id,lane,model)
				check(sweep.ok and sweep.verified,"Lane envelope "+str([rd.id,lane,model,sweep.code]))
				coverage.append({"case":tag,"id":rd.id,"lane":lane,"vehicle":model,"result":sweep})
				if rd.get("source_lane",0)>0:
					var route=env.branch(rd.id,model)
					check(route.ok and route.verified and route.path.size()==2 and route.path[0].lane==rd.source_lane,"Cross seam from exact lane")
					coverage.append({"case":tag,"id":rd.id,"lane":lane,"vehicle":model,"result":route,"cross_seam":true})
func closeups():
	checkpoint("inspect")
	if not previous:await sweeps()
	# Frame the same points in both releases. Never pass a synthetic cut
	# into the old renderer. Check the real opening extents on new builds.
	var corners=[]
	var middle=Vector3.ZERO
	for road in app.book.roads.slice(1):
		var mid=Book.frame(road,0.1).p
		middle+=mid*0.5
		if not previous:
			var cut=road.mouths[0]
			for span in [cut.open,cut.close]:corners.append(cut.edge+cut.forward*span)
	var c=ui.map_rect.get_center()
	var w=Vector2.RIGHT*ui.map_rect.size.x
	for i in 2:
		var aim_at=world(middle)
		await pair_move(aim_at-w*0.084,aim_at+w*0.084,c-w*0.274,c+w*0.274,"spread")
	check(app.site.span<45,"Mouth close-up")
	for p in corners:check(ui.map_rect.has_point(world(p)),"All four rim endpoints in top view")
	await shot("close_top")
	var h=Vector2.DOWN*ui.map_rect.size.y
	var radius=w*0.118
	var turn=radius.rotated(0.35)
	await pair_move(c+h*0.23-radius,c+h*0.23+radius,c-h*0.22-turn,c-h*0.22+turn,"tilt")
	await drag(world(middle),c,"center")
	check(app.site.pitch<1.1,"Oblique view")
	for p in corners:check(ui.map_rect.has_point(world(p)),"All four rim endpoints in oblique view")
	await shot("close_oblique")

func build(n:int):
	if not curve.result.ok:await abort("Preview rejected "+str(curve.result.get("code")))
	var expected=curve.result.points
	var mouths=curve.result.get("mouths",[])
	var before=app.book.data.duplicate(true)
	var rev=app.network.revision
	var old=camera()
	var first=curve.bindings.get(0,{})
	var shape=curve.mode if previous else curve.repeat_mode
	var lanes=curve.draft.lanes
	var snap=ui.snap
	if n>1:
		print(tag," preview ",n," ",first," mouths=",mouths.size()," trim=",curve.result.get("trim_failure"))
		check(mouths.size()==(0 if previous else 1),"Versioned opening in preview")
	await shot("preview_"+str(n))
	var start=Time.get_ticks_usec()
	await press("ok")
	var elapsed=(Time.get_ticks_usec()-start)*0.001
	if app.book.roads.size()!=n:await abort("Commit failed at "+str(n))
	var road=app.book.roads[-1]
	var spec=app.book.data.extra[-1]
	var record={"tag":tag,"index":n,"road":road.id,"lanes":road.lanes,"binding":first,"commit_touch_ms":elapsed,
		"history":app.book.past.size(),"revision":app.network.revision,"camera_stable":camera()==old,"issues":app.report.issues,
		"mouths":road.get("mouths",[]),"points":road.points.size(),"mode":shape}
	builds.append(record)
	check(app.network.revision==rev+1 and app.book.past[-1]==before,"One history step")
	if previous:
		check(not curve.active() and app.selected==road.id,"Previous tool exited")
	else:
		check(curve.active() and curve.idle() and curve.mode==shape and curve.draft.lanes==lanes and ui.snap==snap,"Retained idle tool")
		check(camera()==old,"Commit keeps camera")
		check(curve.bindings[0].id==road.id and curve.bindings[0].t==1 and curve.bindings[0].lane==0,"Free tail bound to actual road end")
	check(road.points==expected and road.get("mouths",[])==mouths,"Preview equals built road and cut")
	check(not spec.has("fork") and not road.has("fork_side") and not spec.has("parallel"),"Ordinary individual draw")
	if n>1:
		var host=app.book.roads.front()
		check(spec.get("mouth_v",0)==(0 if previous else 2) and spec.a.get("lane_frame")==1,"Persisted real lane and cut version")
		check(road.source==host.id and road.source_lane==first.lane and road.target=="" and road.lanes==1,"Independent one-lane branch")
		record.seam=Center.pair(host,road.source_t,road.source_lane,road,1,true)
		check(record.seam.code=="" and record.seam.gap<=0.005 and record.seam.dot>0.99,"Real lane seam and direction")
	var full=Inspect.analyze(app.book.roads,app.book.data.get("passage",{}))
	check(full.issues==app.report.issues and full.paths==app.report.paths and full.problems==app.report.problems,"Local/full inspection parity")
	if previous and n==3:
		check(not full.issues.is_empty(),"Untrimmed pair exposes previous conflict")
	else:check(full.issues.is_empty(),"No geometry conflicts "+str(full.issues))
	await shot("built_"+str(n))

func choose(host,lane:int):
	var found=-1
	for i in curve.choices.size():
		if curve.choices[i].id==host.id and curve.choices[i].lane==lane:found=i
	if found<0:await abort("Missing candidate "+str(curve.choices))
	await press("layers")
	await shot("lane_choice")
	await press("pick_"+str(found))

func reject_same(host,station:float,lane:int,box:Rect2):
	checkpoint("same_lane")
	var first=curve.bindings.get(0,{})
	if first.get("id")!=host.id or first.get("lane")!=lane:
		await choose(host,lane)
		first=curve.bindings.get(0,{})
	check(first.id==host.id and first.lane==lane,"Negative uses occupied lane")
	var start=Book.frame(host,station,lane)
	var forward=world(start.p+start.d*20)-world(start.p)
	var out=world(start.p)-world(Book.frame(host,station).p)
	var p=world(start.p)+(forward.normalized()*0.52+out.normalized()*0.32)*box.size.y
	await aim(p)
	check(not curve.bindings.has(1) and curve.result.ok and curve.result.get("mouths",[]).size()==1,"Valid independent candidate on wrong lane")
	var old=app.book.data.duplicate(true)
	var hist=app.book.past.duplicate(true)
	var future=app.book.future.duplicate(true)
	var rev=app.network.revision
	var draft=curve.draft.knots.duplicate(true)
	var anchors=curve.bindings.duplicate(true)
	var c=box.get_center()
	var d=Vector2.RIGHT*box.size.y*0.22
	await pair_move(c-d,c+d,c-d*1.07,c+d*1.07,"pinch_draft")
	check(curve.draft.knots==draft and curve.bindings==anchors,"Two fingers keep mistaken draft")
	await shot("same_lane_preview")
	await press("ok")
	if app.network.revision!=rev or not curve.active():await abort("Published overlapping same-lane draft")
	check(app.book.data==old and app.book.past==hist and app.book.future==future,"Rejected draft keeps document and both stacks")
	check(curve.draft.knots==draft and curve.bindings==anchors,"Same-lane rejection preserves draft")
	var message=ui.note.text
	check(ui.note.visible and not message.is_empty(),"Visible correction prompt")
	check(("道" in message if Lang.code=="zh" else "lane" in message.to_lower()),"Lane-specific localized correction "+message)
	rejected.append({"case":tag,"binding":first,"knots":draft,"message":message,"camera":camera()})
	await shot("same_lane_rejected")
	await press("undo")
	check(curve.draft.knots.size()==1 and app.book.data==old,"Remove only wrong endpoint")
	checkpoint("correct")

func draw_both(idx:int,mirror:bool):
	checkpoint("empty")
	await blank()
	var before=steps.size()
	var at=Time.get_ticks_usec()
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
		if i==1 and reject:await reject_same(host,station,order[0],rect)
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
	var labels=steps.slice(before).map(func(row):return row[2])
	completed.append({"case":tag,"gestures":labels.size(),"labels":labels,"picks":labels.count("map"),
		"confirms":labels.count("ok"),"retries":maxi(0,labels.count("map")-6-int(reject)),"order":order,
		"wall_ms":(Time.get_ticks_usec()-at)*0.001})
	await shot("pair")
	checkpoint("history")
	var saved=app.book.data.duplicate(true)
	await press("undo")
	check(app.book.roads.size()==2 and app.book.roads[0].points==straight,"Undo only second exit")
	await press("redo")
	check(app.book.data==saved,"Redo exact")
	await closeups()
	check(app.book.data==saved,"Inspection preserves document")
	checkpoint("save")
	await press("save")
	var filename=ui.input.text+".json"
	await touch(ui.input.get_global_rect().get_center(),"name")
	ui.sim_keyboard=float(screen.y-99)
	await frames(5)
	check(ui.safe.end.y<=99 and ui.buttons.has("ok") and ui.buttons.has("cancel"),"Keyboard controls remain accessible")
	await shot("keyboard")
	ui.sim_keyboard=0.0
	await frames(5)
	await press("ok")
	if ui.page=="confirm":await press("ok")
	var source=ProjectSettings.globalize_path("user://plans/"+filename)
	check(DirAccess.copy_absolute(source,out_dir+tag+"_plan.json")==OK,"Copy publicly saved plan")
	var original=Lang.code
	await press("menu")
	await press("settings")
	await press("lang")
	check(Lang.code!=original,"Language changed before reopening")
	await press("menu")
	await press("open")
	await press("file_"+filename)
	check(app.book.roads.size()==3 and (not app.report.issues.is_empty())==previous,"Opposite locale reload")
	for i in 3:
		var e=app.book.data.extra[i]
		check(e.a.id==saved.extra[i].a.id and e.a.lane==saved.extra[i].a.lane and e.get("mouth_v")==saved.extra[i].get("mouth_v"),"Bindings after reload")
	await shot("reload")
	checkpoint("")
	print(tag," finished ",completed[-1])
	dump()

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	render=DisplayServer.get_name()!="headless"
	var quick="--quick" in OS.get_cmdline_user_args()
	previous="--old" in OS.get_cmdline_user_args()
	reject="--reject" in OS.get_cmdline_user_args()
	if previous and reject:
		quit(2)
		return
	out_dir=ProjectSettings.globalize_path("res://.local/qa/p1i/release/touch/")+("render/" if render else "logic/")+("quick/" if quick else "")
	if previous:out_dir+="previous/"
	if reject:out_dir+="reject/"
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	check(Input.is_emulating_mouse_from_touch(),"Touch GUI")
	for i in CASES.size():
		var size=CASES[i]
		screen=Vector2i(size[0],size[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,size[0],size[2]]
			app.language(lang)
			ui.sim_insets=Vector4(size[2],3 if size[2] else 0,size[3],9 if size[2] else 0)
			ui.resize()
			await frames(6)
			await draw_both(i,lang=="en")
			if quick:break
		if quick:break
	dump()
	print("branch_touch_test passed=",passed," failed=",failed," screenshots=",screenshots," minimum=",minimum," steps=",steps.size())
	quit(mini(1,failed))
