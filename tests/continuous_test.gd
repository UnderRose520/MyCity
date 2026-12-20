extends "res://tests/curve_ui_test.gd"
## The same public gestures run on the archived 0.3.5 with --old.
## No template, direct blueprint writes or internal tool invocations.
var old:=false
var builds:=[]
var misses:=[]
var counts:=[]
var action_time:=[]
var start_actions:=0

func checkpoint(name:String):
	if phase!="":
		var labels=[]
		for step in steps.slice(start_count):labels.append(step[2])
		var points=labels.count("map")
		var tools=labels.count("draw")+labels.count("link")
		var setting_changes=labels.count("snap")+labels.count("penlanes_plus")
		var elapsed=0.0
		for action in action_time.slice(start_actions):elapsed+=action[3]
		var record={"case":tag,"phase":phase,"actions":labels.size(),"labels":labels,"picks":points,
			"confirms":labels.count("ok"),"tool_entries":tools,"returns":labels.count("back"),
			"new_starts":labels.count("new_start"),"menu":labels.count("menu"),"settings":labels.count("draw_settings"),
			"setting_changes":setting_changes,"repeated_settings":maxi(0,setting_changes-2),
			"retries":misses.filter(func(m):return m[0]==tag and m[1]==phase).size(),"action_ms":elapsed}
		counts.append(record)
		if phase in ["ten","ordinary"]:print("GESTURES ",JSON.stringify(record))
	start_actions=action_time.size()
	super.checkpoint(name)

func touch(p:Vector2,label:String):
	var start=Time.get_ticks_usec()
	await super.touch(p,label)
	action_time.append([tag,phase,label,(Time.get_ticks_usec()-start)*0.001])

func dump():
	var f=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"old":old,"passed":passed,"failed":failed,"errors":errors,"steps":steps,
		"events":trace,"screenshots":screenshots,"pages":measures,"totals":totals,"times_ms":timings,
		"action_times_ms":action_time,"counts":counts,"builds":builds,"misses":misses,"minimum":str(minimum)},"\t"))
	f.close()

func zoom_pair(c:Vector2,scale:float):
	var d=Vector2(74,0)
	steps.append([tag,phase,"pinch",str(c),scale])
	await send(c-d,true)
	await send(c+d,true,1)
	await slide(c-d*scale)
	await slide(c+d*scale,1)
	await send(c-d*scale,false)
	await send(c+d*scale,false,1)
	await frames(3)

func point(p:Vector2):
	var start=app.first.is_empty()
	await tap(p)
	var chosen=app.first if start else app.last
	if chosen.is_empty():
		misses.append([tag,phase,str(p),start])
		await tap(p)

func clear_selection():
	if app.selected!="":await press("back")

func add_record(before,count:int,preview,history:int,camera:Array):
	var ok=app.book.roads.size()==count and app.book.past.size()==mini(64,history+1) and app.book.past.back()==before
	check(ok,"Independent history "+str(count))
	if not ok:
		dump()
		quit(1)
		await process_frame
		return
	var rd=app.book.roads[-1]
	check(rd.points==preview,"Exact preview "+rd.id)
	var stable=camera==_camera()
	if not old:check(stable,"Camera retained "+rd.id)
	builds.append({"case":tag,"phase":phase,"id":rd.id,"source":rd.source,"target":rd.target,
		"lanes":rd.lanes,"start":str(rd.points[0]),"end":str(rd.points[-1]),"camera_stable":stable,
		"history":[history,app.book.past.size()],"grade":app.report.grade,"clearance":app.report.clearance,
		"issues":app.report.issues.duplicate(true),"preview_matches":rd.points==preview})

func _camera()->Array:
	return [app.site.focus,app.site.yaw,app.site.pitch,app.site.span]

func draw_ten():
	checkpoint("ten")
	var c=ui.map_rect.get_center()
	var w=ui.map_rect.size.x
	var h=ui.map_rect.size.y
	# Hand gestures scaled to the safe map. Four independent pairs, plus two isolated roads.
	for i in 10:
		if old or i==0:
			await clear_selection()
			await press("draw")
			await press("snap")
			await press("draw_settings")
			await press("penlanes_plus")
			await press("draw_settings")
		else:await press("new_start")
		var x=(-0.42+0.23*(i/2))*w
		var a=c+Vector2(x,-0.35*h)
		var b=c+Vector2(x+0.15*w,-0.35*h)
		if i%2==1:
			a=c+Vector2(x+0.19*w,-0.18*h)
			b=c+Vector2(x+0.19*w,0.17*h)
			if i==7:b.x+=0.025*w
		if i>=8:
			a=c+Vector2((-0.4+0.38*(i-8))*w,0.38*h)
			b=a+Vector2(0.26*w,-0.06*h)
		if i==0:await shot("empty")
		await point(a)
		await point(b)
		if i==0:await shot("draft")
		var before=app.book.data.duplicate(true)
		var path=ui.preview_points
		var camera=_camera()
		var history=app.book.past.size()
		await press("ok")
		await add_record(before,i+1,path,history,camera)
		check(app.book.roads[-1].lanes==2,"Two lanes")
		if not old:
			check(app.mode=="draw" and not ui.snap and ui.page=="" and app.first.id==app.book.roads[-1].id and app.last.is_empty(),"Repeat with bound tail")
		if i in [0,9]:await shot(str(i+1))
	checkpoint("ten_exit")
	if old:await clear_selection()
	else:await press("done")
	check(app.mode=="select","Exit drawing")
	print(tag," ten built ",app.site.span)

func tap_host(i:int,t:float,lane:int):
	var rd=app.book.roads[i]
	var pos=world(Book.frame(rd,t,lane).p)
	if t==0 or t==1:
		var inner=world(Book.frame(rd,0.5,lane).p)
		pos+=inner.direction_to(pos)*5.0
	await point(pos)

func regular():
	checkpoint("ordinary")
	for i in 3:
		if old or i==0:
			await clear_selection()
			await press("link")
		var before=app.book.data.duplicate(true)
		await tap_host(i*2,1.0,2)
		await tap_host(i*2+1,0.0,2)
		check(app.first.get("id")==app.book.roads[i*2].id and app.last.get("id")==app.book.roads[i*2+1].id and app.first.get("lane")==2 and app.last.get("lane")==2,"Picked ordinary pair")
		await shot("draft"+str(i))
		var path=ui.preview_points
		var camera=_camera()
		var history=app.book.past.size()
		var source=app.first.duplicate()
		var target=app.last.duplicate()
		await press("ok")
		await add_record(before,11+i,path,history,camera)
		var road=app.book.roads.back()
		check(road.source==source.id and road.source_lane==source.lane and road.target==target.id and road.target_lane==target.lane,"Actual lane pair")
		check(road.points[0].distance_to(app.book.anchor(source).p)<0.001 and road.points[-1].distance_to(app.book.anchor(target).p)<0.001,"True lane anchors")
		if not old:check(app.mode=="link" and app.first.is_empty() and app.last.is_empty() and ui.page=="","Next pair")
		await shot("built"+str(i))
	checkpoint("ordinary_exit")
	if old:await clear_selection()
	else:await press("done")
	check(app.mode=="select","Exit connection tool")

func history_reload():
	checkpoint("history")
	var saved=app.book.data.duplicate(true)
	for i in 13:
		await press("undo")
		check(app.book.roads.size()==12-i,"Undo "+str(i))
	for i in 13:
		await press("redo")
		check(app.book.roads.size()==i+1,"Redo "+str(i))
	check(saved==app.book.data,"Restore all")
	var geometry=app.book.roads.map(func(rd):return rd.points.duplicate())
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	await press("menu")
	await press("settings")
	var original=Lang.code
	await press("lang")
	check(original!=Lang.code,"Save and reload across languages")
	await press("menu")
	await press("open")
	await press("file_"+file)
	check(app.book.roads.size()==13,"Reload network")
	for i in 13:
		var road=app.book.roads[i]
		var spec=saved.extra[i]
		check(road.source==spec.a.id and road.target==spec.b.id and road.lanes==spec.lanes,"Bindings on reload")
		check(geometry[i]==road.points,"Exact link geometry on reload")
		if i>=10:
			check(road.source_lane==spec.a.lane and road.target_lane==spec.b.lane and road.source_t==spec.a.t and road.target_t==spec.b.t,"Exact source and target lanes and stations")
			check(not app.report.issues.any(func(p):return p.id==road.id or p.get("other")==road.id),"No reloaded link hazards")
	await shot("reopened")
	await press("menu")
	await press("settings")
	await press("lang")
	check(original==Lang.code,"Restore language")

func curves_and_pairs():
	checkpoint("curves")
	await blank()
	await press("draw")
	await press("snap")
	await press("curve")
	await press("via_smooth")
	var c=ui.map_rect.get_center()
	await tap(c+Vector2(-190,30))
	await tap(c+Vector2(-90,-5))
	await press("curve_detail")
	await press("c_lanes_plus")
	await press("curve_detail")
	await press("ok")
	check(curve.idle() and curve.draft.lanes==2 and not ui.snap and curve.bindings[0].id=="C1","Free curve tail seeded")
	await shot("tail")
	await tap(c+Vector2(35,-40))
	var copy=curve.draft.knots.duplicate(true)
	await zoom_pair(c,1.05)
	await press("view")
	await press("view")
	check(curve.draft.knots==copy,"Camera and view keep knots")
	await press("undo")
	check(curve.idle() and app.book.roads.size()==1,"Undo point")
	await tap(c+Vector2(30,-25))
	await press("ok")
	check(app.book.roads[1].source=="C1" and app.book.roads[1].path_tangents[0].dot(app.book.roads[0].path_tangents[-1])>0.999,"Tangent")
	await press("undo")
	check(app.book.roads.size()==1 and curve.bindings[0].id=="C1","Undo build")
	await shot("undo")
	await press("redo")
	check(app.book.roads.size()==2 and curve.bindings[0].id=="C2","Redo build")
	await press("curve")
	await press("via_line")
	await tap(c+Vector2(-100,35))
	check(curve.idle(),"Wrong side remains idle")
	await tap(c+Vector2(159,8))
	await press("ok")
	check(app.book.roads.size()==3 and curve.mode=="line","Switch to line")
	await press("new_start")
	await tap(c+Vector2(-100,72))
	await press("curve")
	await press("via_arc")
	await tap(c+Vector2(20,65))
	await enter_number("c_radius","32")
	await press("ok")
	check(curve.idle() and curve.mode=="arc" and curve.radius==32,"Remember arc")
	await tap(c+Vector2(70,-10))
	await shot("repeat_arc")
	await press("ok")
	check(app.book.roads.size()==5 and curve.mode=="arc" and curve.radius==32,"Second arc")
	await press("new_start")
	await press("curve")
	await press("via_smooth")
	await tap(c+Vector2(100,66))
	await press("cancel")
	check(curve.idle() and app.book.roads.size()==5,"Cancel draft")
	await press("done")
	await tap(world(app.book.roads[4].points[-1]))
	var selected=app.selected
	await press("curve_edit")
	await press("curve_detail")
	var prior_edit=app.book.data.duplicate(true)
	var prior_history=app.book.past.size()
	await press("c_lanes_plus")
	await press("ok")
	check(curve.active() and curve.result.get("code")=="tail_width" and app.book.data==prior_edit and app.book.past.size()==prior_history,"Refuse a width change across an intact full-width seam")
	await shot("width_blocked")
	await press("c_lanes_minus")
	await press("c_radius_plus")
	await press("ok")
	check(app.selected==selected and app.mode=="select" and not curve.active(),"Reshape stays selected")
	check(app.book.data!=prior_edit and app.book.roads[-1].get("tail_v")==1,"Radius edit preserves explicit tail")
	check(app.book.past.size()==mini(64,prior_history+1) and app.book.past.back()==prior_edit,"Independent history at the 64-entry cap")
	var edited=app.book.data.duplicate(true)
	await clear_selection()
	await press("undo")
	check(app.book.data==prior_edit,"One undo restores original radius")
	await press("redo")
	check(app.book.data==edited,"Redo restores edited radius")
	checkpoint("pair")
	await blank()
	await press("draw")
	await press("snap")
	await press("pair")
	await press("gap_plus")
	await press("y_plus")
	var gap=app.tools.gap
	await press("draw_settings")
	for j in 2:
		var a=c+Vector2(-153,-60+100*j)
		await tap(a)
		await tap(a+Vector2(284,28))
		await press("ok")
		check(app.pairing and app.tools.gap==gap and app.pen.y==1 and not ui.snap and app.book.roads.size()==2*(j+1),"Pair settings kept")
		await shot("idle"+str(j))
		await press("new_start")
	await press("done")
	checkpoint("tangent")
	await blank()
	await press("draw")
	await press("snap")
	await tap(c-Vector2(180,50))
	await tap(c-Vector2(92,32))
	await press("ok")
	await tap(c+Vector2(68,27))
	await press("ok")
	check(app.book.roads.size()==2 and app.book.roads[1].source=="C1","Regular continuation")
	await press("undo")
	await shot("redo")
	await press("redo")
	await press("new_start")
	await press("snap")
	await tap(c+Vector2(87,-61))
	await tap(world(app.book.roads[1].points[-1]))
	check(app.last.id=="C2","Host chosen")
	await press("ok")
	check(app.first.is_empty() and app.book.roads[-1].target=="C2","Preserve host and clear next start")
	await press("done")

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var args=OS.get_cmdline_user_args()
	old="--old" in args
	render=DisplayServer.get_name()!="headless"
	out_dir="res://.local/qa/p1i/release/continuous_replay/"+("old/" if old else "new/")+("render/" if render else "logic/")+("quick/" if "--quick" in args else "")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	for idx in CASES.size():
		if "--single" in args and idx!=int(args[args.find("--single")+1]):continue
		var item=CASES[idx]
		screen=Vector2i(item[0],item[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,item[0],item[2]]
			app.language(lang)
			ui.sim_insets=Vector4(item[2],3 if item[2] else 0,item[3],9 if item[2] else 0)
			ui.resize()
			await frames(4)
			print(tag," start old=",old)
			checkpoint("blank")
			await blank()
			await zoom_pair(ui.map_rect.get_center(),0.49)
			await draw_ten()
			await regular()
			await history_reload()
			if not old and idx in [0,4,5]:await curves_and_pairs()
			checkpoint("")
			dump()
			if "--quick" in args:break
		if "--quick" in args:break
	print("continuous_test passed=",passed," failed=",failed," builds=",builds.size()," steps=",steps.size()," min=",minimum," misses=",misses," screenshots=",screenshots)
	quit(mini(failed,1))
