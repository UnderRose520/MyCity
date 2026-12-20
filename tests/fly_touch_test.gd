extends "res://tests/curve_ui_test.gd"
## Touch-only ramp construction. Map taps use projected lane points with deliberate finger error.
var ramp
var s
var events_raw:=[]
var records:=[]
var args:PackedStringArray
var key:=""
var screens:=[]
var base_routes:=[]
var sign_error:=1
const Signed=preload("res://core/signed_turn.gd")


func send(p:Vector2,down:bool,index:=0):
	events_raw.append([tag,key,Time.get_ticks_msec(),"down" if down else "up",index,p.x,p.y])
	await super.send(p,down,index)

func slide(p:Vector2,index:=0):
	events_raw.append([tag,key,Time.get_ticks_msec(),"drag",index,p.x,p.y])
	await super.slide(p,index)

func capture(state:String):
	var label=key+"_"+state
	await frames(2)
	audit(label)
	check(ui.canvas.mouse_filter==Control.MOUSE_FILTER_IGNORE,"Guide pass-through")
	if not render:return
	await RenderingServer.frame_post_draw
	if ramp.active and ui.page=="" and not ui.note.visible:
		check(ramp.status_rect.has_area() and ui.canvas._open(ramp.status_rect),"Visible caption "+state)
		check(not ui.canvas._covers_end(ramp.status_rect),"Caption clears lane picks "+state)
	if state=="verified":
		var line=s.picked.road.points
		var pixels=ui.canvas.trace_px
		check(ui.canvas.caption==ramp._caption() and ui.canvas.caption.contains("%.2f%%"%s.picked.preview.max_grade),"Actual candidate grade visible")
		check(pixels.size()>1 and pixels.size()<=385,"Projected preview visible")
		if pixels.size()>1:
			check(pixels[0].distance_to(world(line[0]))<0.01 and pixels[-1].distance_to(world(line[-1]))<0.01,"Trace meets both selected lanes")
			check(ui.canvas.lane_path.size()>1,"Lane highlight")
	var img=root.get_texture().get_image()
	check(img.get_size()==screen and img.save_png(out_dir+tag+"_"+label+".png")==OK,"PNG "+state)
	screenshots+=1
	screens.append(tag+"_"+label)

func zoom_pair(center:Vector2,ratio:float):
	var d=Vector2(120,0)
	steps.append([tag,phase,"pinch",str(ratio)])
	await send(center-d,true)
	await send(center+d,true,1)
	await slide(center-d*ratio)
	await slide(center+d*ratio,1)
	await send(center-d*ratio,false)
	await send(center+d*ratio,false,1)
	await frames(2)

func roads():
	checkpoint("blank")
	await blank()
	await capture("empty")
	await press("draw")
	await press("mainlines")
	var c=ui.map_rect.get_center()
	await zoom_pair(c,0.38)
	var half=ui.map_rect.size.y*0.4
	var gap=6.1*screen.y/app.site.span
	var a=c+Vector2.DOWN*gap
	var b=c+Vector2.LEFT*gap
	await drag(a-Vector2.RIGHT*half,a+Vector2.RIGHT*half,"ground")
	await press("ml_level")
	await drag(b-Vector2.DOWN*half,b+Vector2.DOWN*half,"upper")
	await press("ok")
	check(app.report.reachable==4 and app.report.required==12,"Four straight directions")
	base_routes=app.report.routes.duplicate()
	print("roads ",app.book.roads.size()," span=",app.site.span," length=",app.book.roads[0].points[0].distance_to(app.book.roads[0].points[-1])," routes=",base_routes)

func lane_point(idx:int,offset:float,lane:=2):
	var road=app.book.roads[idx]
	var l=road.points[0].distance_to(road.points[-1])
	var f=Book.frame(road,0.5+offset/l,lane)
	return world(f.p)

func choose_lane(i:int,id:String,lane:int):
	await press("from" if i==0 else "to")
	for n in ramp.hits[i].size():
		var p=ramp.hits[i][n]
		if p.id==id and p.lane==lane:
			await press("r_lane_"+str(n))
			check(ramp.points[i].id==id and ramp.points[i].lane==lane,"Switch to "+id)
			return
	check(false,"No "+id+" in lane menu "+str(ramp.hits[i]))

func correct(i:int,road:String):
	var p=ramp.points[i]
	if p.get("id")!=road or p.get("lane")!=2:await choose_lane(i,road,2)

func settle(all:=false):
	for tick in 2100:
		if ramp.delay==0 and (s.done or (not all and not s.picked.is_empty())):break
		await process_frame
	await frames(2)

func save_read(expected,route):
	check(ramp.active and not ramp.locked(),"Tool stays available")
	await press("done")
	check(app.mode=="select" and not ramp.active,"Exit once")
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	await press("menu")
	await press("open")
	await press("file_"+file)
	check(app.book.roads.size()==5 and app.book.roads[-1].points==expected and app.report.routes.has(route),"JSON round trip")
	var p=expected[expected.size()/2]
	await tap(world(p))
	if app.selected!="C5" and ui.buttons.has("layers"):
		await press("layers")
		for i in ui.picks.size():
			if ui.picks[i].id=="C5":
				await press("layer_"+str(i))
				break
	check(app.selected=="C5" and ui.buttons.has("curve_edit"),"Select after reload")
	await press("curve_edit")
	check(ui.curve.result.ok and ui.curve.bindings[0].lane_frame==1 and ui.curve.bindings[ui.curve.controls.size()-1].lane_frame==1,"Editable controls and lane frames")
	await capture("reopen")
	var mid=ui.curve.controls.size()/2
	await tap(world(ui.curve.controls[mid]))
	await press("curve_detail")
	var panel=ui.scroll.get_global_rect()
	check(panel.grow(1).encloses(ui.buttons.param_c_height.get_global_rect()),"Point height visible without scrolling")
	var original=ui.curve.controls[mid].y
	var height=roundi(original)+1
	await enter_number("c_height",str(height))
	check(is_equal_approx(ui.curve.controls[mid].y,height) and ui.curve.result.ok,"Re-edit internal height")
	await capture("reedit")
	await press("cancel")
	check(app.book.roads[-1].points==expected,"Discard reshape")
	await press("back")

func flyover(offset:float,tail:float):
	key="flyover"
	checkpoint(key)
	var rev=app.network.revision
	var sr=app.road_view.support_revision
	var history=app.book.past.size()
	var before=app.book.data.duplicate(true)
	var j=3
	await press("link")
	await press("ramp")
	await press(key)
	await capture("start")
	var err=sign_error
	var a=lane_point(0,offset)+Vector2(2*err,5)
	var b=lane_point(j,tail)+Vector2(5,-2*err)
	await tap(a.round())
	await correct(0,"C1")
	await capture("origin")
	await tap(b.round())
	await correct(1,"C4")
	if s.picked.is_empty():
		check(not ui.buttons.has("ok"),"Pending cannot build")
		await capture("pending")
		for n in 300:
			if s.done or not s.picked.is_empty():break
			if not s.pending.is_empty():
				check(not s.pending.verified and not s.pending.selectable and not ui.buttons.has("ok"),"Pending geometry unselectable")
				await capture("provisional")
				break
			await process_frame
	await settle(true)
	var search_elapsed=Time.get_ticks_usec()-s.started
	print(tag," ",key," ticket=",s.ticket," count=",s.choices.size()," code=",s.failure.get("code")," ",s.failure.get("support")," picks=",ramp.points)
	if s.picked.is_empty():
		check(false,"Cannot build "+key+" "+str(s.failure.get("code")))
		await press("cancel")
		return
	await capture("verified")
	var c=s.picked
	var expected=c.road.points
	var time=s.first_option
	var count=s.choices.size()
	var chosen=s.choices.find(c)+1
	check(chosen==1,"First option, no retries")
	check(c.verified and c.clearance.verified and c.clearance.clear and c.clearance.supports_verified and c.snapshot.complete,"Real support verification")
	var family=Signed.reverse_turn(c.preview.controls)
	check(c.plan.arcs.size()==3 and not family.is_empty() and family.get("family","")==c.plan.get("reverse_family","missing"),"Reverse bend family")
	var inputs=ramp.points.duplicate(true)
	var phases=[]
	var durations=[]
	await press("ok")
	check(ramp.locked(),"Transaction starts")
	for tick in 1800:
		if not ramp.locked():break
		durations.append(s.last_us)
		if not phases.has(s.phase):
			phases.append(s.phase)
			if s.phase in ["post","mesh"]:await capture(s.phase)
		if ramp.locked():check(not ui.buttons.has("save") and not ui.buttons.has("ok") and not ui.buttons.has("undo"),"Busy locked")
		await process_frame
	await frames(3)
	var r=ramp.last_result
	print(key," confirmed=",r.get("ok")," code=",r.get("code")," id=",r.get("id")," routes=",app.report.routes," phases=",phases)
	if not r.get("ok",false):
		check(false,"Confirmation failed "+key)
		await capture("failure")
		report_now()
		await press("cancel")
		return
	check(r.done and r.state=="complete" and r.actual.complete and s.publish_count==1 and phases.has("post"),"Once and post")
	check(r.dirty=={"C5":true} and app.network.revision==rev+1 and app.road_view.support_revision==sr+1,"Local only")
	check(app.book.past.size()==mini(64,history+1) and app.book.past[-1]==before,"One checkpoint")
	var rd=app.book.roads[-1]
	var spec=app.book.data.extra[-1]
	check(rd.points==expected and spec.a.lane_frame==1 and spec.b.lane_frame==1,"Exact samples and lane convention")
	check(rd.source=="C1" and rd.target==("C4") and rd.source_lane==2 and rd.target_lane==2,"Right lanes")
	for i in 2:
		var host=app.book.anchor(inputs[i])
		var at=0 if i==0 else -1
		check(host.p.distance_to(expected[at])<0.001 and c.preview.tangents[at].dot(host.d)>0.9999,"Bound direction")
	var route="p-C1>p-C3"
	check(app.report.routes.has(route) and app.report.routes.size()==5 and app.report.required==12 and app.report.problems.is_empty(),"Fifth route")
	check(app.report.issues.is_empty() and c.clearance.minimum.gap>=c.clearance.minimum.required,"No issues or clearance deficit")
	check(app.report.paths[route].map(func(x):return x.id)==["C1","C5",rd.target],"Via ramp")
	check(app.report.paths[route][0].lane==2 and app.report.paths[route][-1].lane==2,"Passage on intended lanes")
	check(r.clearance==c.clearance and r.actual.items==c.snapshot.items and r.actual.beams==c.snapshot.beams,"Built piers and beams")
	records.append({"case":tag,"style":key,"options":count,"choice":chosen,"all_us":search_elapsed,"picks":inputs,"route":route,"path":app.report.paths[route],
		"issues":app.report.issues,"plan":c.plan,"grade":c.preview.max_grade,"minimum":c.clearance.minimum,
		"supports":r.actual.items.size(),"beams":r.actual.beams.size(),"first_us":time,"phases":phases,
		"commit_us":ramp.build_us,"ticks_us":durations,"published":s.publish_count})
	await capture("complete")
	checkpoint(key+"_history")
	await press("undo")
	check(app.report.routes==base_routes and app.book.data==before,"Undo to 4")
	await press("redo")
	check(app.report.routes.has(route) and app.book.roads[-1].points==expected,"Redo")
	await save_read(expected,route)

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	args=OS.get_cmdline_user_args()
	render=DisplayServer.get_name()!="headless"
	out_dir=ProjectSettings.globalize_path("res://").path_join(".local/qa/p1i/release/fly_touch/").simplify_path()+"/"+("render/" if render else "logic/")
	if "--insets" in args:out_dir+="insets/"
	if "--quick" in args:out_dir+="quick/"
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	ramp=ui.ramp
	s=ramp.session
	check(Input.is_emulating_mouse_from_touch(),"Touch GUI")
	for idx in CASES.size():
		if "--single" in args and idx!=int(args[args.find("--single")+1]):continue
		var item=CASES[idx]
		if "--insets" in args and item[2]==0:continue
		screen=Vector2i(item[0],item[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,item[0],item[2]]
			key="roads"
			sign_error=1 if lang=="zh" else -1
			app.language(lang)
			ui.sim_insets=Vector4(item[2],3 if item[2] else 0,item[3],9 if item[2] else 0)
			ui.resize()
			await frames(3)
			print(tag," ",ui.safe)
			await roads()
			await capture("hosts")
			await flyover(-230,230)
			checkpoint("")
			report_now()
			if failed:break
		if failed or "--quick" in args:break
	print("fly_touch_test passed=",passed," failed=",failed," minimum=",minimum," builds=",records.size()," screenshots=",screenshots," steps=",steps.size())
	quit(mini(failed,1))

func report_now():
	var f=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"passed":passed,"failed":failed,"minimum":str(minimum),"errors":errors,"screens":screens,"pages":measures,
		"records":records,"steps":steps,"events":events_raw,"totals":totals},"\t"))
	f.close()

