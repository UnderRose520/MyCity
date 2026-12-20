extends "res://tests/mobile_test.gd"
## No fixture, preset geometry or direct document writes. Even toolbar presses
## enter via Input.parse_input_event, including Godot's built-in GUI emulation.
const CASES=[[640,360,0,0],[780,360,0,0],[844,390,0,0],[915,412,0,0],[821,369,52,8],[821,369,8,52]]
var render:=false
var out_dir:=""
var curve
var steps:=[]
var totals:=[]
var phase:=""
var start_count:=0
var pointers:={}
var timings:=[]
var ramps:=[]
var phase_start:=0
var trace:=[]
var rejected:=[]
var button_edge:=false

func checkpoint(name:String):
	if not phase.is_empty():totals.append([tag,phase,steps.size()-start_count])
	if not phase.is_empty():timings.append([tag,phase,(Time.get_ticks_usec()-phase_start)/1000.0])
	phase_start=Time.get_ticks_usec()
	phase=name
	start_count=steps.size()

func send(p:Vector2,down:bool,index:=0):
	var event=InputEventScreenTouch.new()
	event.position=p
	event.index=index
	event.pressed=down
	if down:pointers[index]=p
	else:pointers.erase(index)
	trace.append([tag,phase,Time.get_ticks_usec(),index,"down" if down else "up",p.x,p.y])
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	if not (button_edge and down):await frames(2)

func slide(p:Vector2,index:=0):
	var event=InputEventScreenDrag.new()
	event.position=p
	event.relative=p-pointers[index]
	event.index=index
	pointers[index]=p
	trace.append([tag,phase,Time.get_ticks_usec(),index,"move",p.x,p.y])
	Input.parse_input_event(event)
	Input.flush_buffered_events()
	await frames(1)

func touch(p:Vector2,label:String):
	steps.append([tag,phase,label,str(p)])
	# Flush both edges of a desktop-emulated button tap in one frame so
	# unrelated window/cursor events cannot land between them. Map gestures,
	# long presses and drags retain their original frame spacing.
	button_edge=render and ui.buttons.has(label) and not ui.params.has(label)
	await send(p,true)
	await send(p,false)
	button_edge=false
	await frames(2)

func drag(a:Vector2,b:Vector2,label:String):
	steps.append([tag,phase,label,str(a),str(b)])
	await send(a,true)
	await slide(a.lerp(b,0.5))
	await slide(b)
	await send(b,false)
	await frames(2)

func press(id:String):
	if not ui.buttons.has(id):
		check(false,"Missing "+id+" on "+ui.page+" buttons="+str(ui.buttons.keys()))
		quit(1)
		await process_frame
		return
	var b:Button=ui.buttons[id]
	if ui.scroll and ui.scroll.is_ancestor_of(b):
		var box:Rect2=ui.scroll.get_global_rect()
		for attempt in 5:
			var target=b.get_global_rect()
			if box.grow(1).encloses(target):break
			var bar=ui.scroll.get_v_scroll_bar()
			var rail=bar.get_global_rect()
			var from=rail.position+Vector2(rail.size.x*0.5,rail.size.y*(bar.value+bar.page*0.5)/bar.max_value)
			var to=from+Vector2(0,(target.get_center().y-box.get_center().y)*rail.size.y/bar.max_value)
			await drag(from,to,"scroll")
			await frames(6)
		check(box.grow(1).encloses(b.get_global_rect()),"Button visible "+id)
	var p=b.get_global_rect().get_center()
	check(ui.safe.has_point(p) and not ui.accepts_map(p),"Tool hit "+id)
	await touch(p,id)

func tap(p:Vector2):
	check(ui.accepts_map(p),"Map "+str(p))
	await touch(p,"map")

func shot(state:String):
	await frames(3)
	audit(state)
	if curve.active():
		check(ui.canvas.mouse_filter==Control.MOUSE_FILTER_IGNORE,"Nonblocking guides")
		check(ui.canvas.points==curve.result.get("points",PackedVector3Array()) or not curve.result.ok,"Exact samples")
	if not render:return
	await RenderingServer.frame_post_draw
	var img=root.get_texture().get_image()
	check(img.get_size()==screen and img.save_png(out_dir+tag+"_"+state+".png")==OK,state+" PNG")
	screenshots+=1

func blank():
	await press("menu")
	await press("templates")
	await press("new_empty")
	await press("ok")
	check(app.book.data.kind=="empty" and app.book.roads.is_empty(),"Public empty layout")
	await press("view")
	await press("top")
	check(app.site.pitch>1.5,"Top view")

func enter(via:String):
	await press("draw")
	await press("curve")
	check(curve.active(),"Open curve UI")
	if via=="three":await shot("modes")
	await press("via_"+via)

func world(p:Vector3)->Vector2:
	return app.site.cam.unproject_position(p)

func enter_number(id:String,digits:String):
	await press("param_"+id)
	check(ui.page=="number" and ui.input.has_focus(),"Edit number")
	steps.append([tag,phase,"type",digits])
	for character in digits:
		for down in [true,false]:
			var ev=InputEventKey.new()
			ev.pressed=down
			ev.unicode=character.unicode_at(0)
			ev.keycode=ev.unicode
			Input.parse_input_event(ev)
		await frames(1)
	check(ui.input.text==digits,"Typed "+digits+" got "+ui.input.text)
	await frames(3)
	await press("ok")
	await frames(3)
	check(ui.page!="number","Number submitted "+id)

func spline():
	checkpoint("three")
	await enter("three")
	var c=ui.map_rect.get_center()
	var revision=app.network.revision
	await tap(c+Vector2(-143,35))
	await tap(c+Vector2(-58,-36))
	await press("ok")
	check(curve.active() and app.book.roads.is_empty(),"Incomplete three point cannot commit")
	await tap(c+Vector2(39,15))
	check(curve.result.ok and curve.controls.size()==3,"Three-point preview")
	await shot("three")
	checkpoint("continue")
	await tap(c+Vector2(138,-12))
	check(curve.controls.size()==4 and curve.result.ok,"Multi-point")
	await press("undo")
	check(curve.controls.size()==3,"Remove last point")
	await tap(c+Vector2(132,-10))
	var middle=world(curve.controls[1])
	await drag(middle,middle+Vector2(8,25),"drag point")
	check(world(curve.controls[1]).distance_to(middle+Vector2(8,25))<1,"Drag moved middle point")
	await press("curve_detail")
	await enter_number("c_height","6")
	check(is_equal_approx(curve.controls[1].y,6.0),"Height updated")
	await press("handles")
	var arm=curve._knob()
	await drag(arm,arm+Vector2(-7,8),"steer")
	check(curve.draft.knots[1].has("hx") and curve.result.ok,"Handle applied")
	await shot("handle")
	var old=curve.draft.knots.duplicate(true)
	var p=world(curve.controls[1])
	var span=app.site.span
	steps.append([tag,phase,"pinch-interrupt"])
	await send(p,true)
	await slide(p+Vector2(30,20))
	await send(p+Vector2(95,0),true,1)
	await slide(p+Vector2(115,0),1)
	await send(p+Vector2(115,0),false,1)
	await send(p+Vector2(30,20),false)
	await frames(2)
	check(app.site.span<span and curve.draft.knots==old,"Pinch rolls back drag")
	check(app.network.revision==revision,"No rebuild during gestures")
	await press("ok")
	check(app.book.roads.size()==1 and app.network.revision==revision+1,"Single commit")
	check(app.book.data.extra[0].path.knots.size()==4,"All knots saved")
	check(curve.idle() and curve.mode=="three" and ui.buttons.has("done"),"Keep three-point tool")
	await press("done")
	checkpoint("reopen")
	await press("save")
	var filename=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	await press("menu")
	await press("open")
	await press("file_"+filename)
	check(app.book.roads.size()==1 and app.selected=="","Blueprint reopened")
	var road=app.book.roads[0]
	await tap(world(road.points[road.points.size()/2]))
	await press("curve_edit")
	check(curve.controls.size()==4 and curve.draft.knots[1].has("hx"),"Restored handle")
	await shot("reopen")
	var saved=app.book.data.duplicate(true)
	p=world(curve.controls[2])
	await drag(p,p+Vector2(10,12),"edit")
	await press("cancel")
	check(app.book.data==saved and not curve.active(),"Cancel unchanged")
	await press("curve_edit")
	p=world(curve.controls[2])
	await drag(p,p+Vector2(-15,10),"edit")
	await press("ok")
	check(app.book.data!=saved and app.book.roads.size()==1,"Reshape same road")
	await press("undo")
	check(app.book.data==saved,"Undo re-edit")

func make_line(a:Vector2,b:Vector2,lanes:=1,height:=0):
	await enter("line")
	var end=app.site.ground_at(b,float(height))
	await tap(a)
	if height:
		await press("curve_detail")
		await enter_number("c_height",str(height))
		await press("curve_detail")
		b=world(end)
	await tap(b)
	if lanes>1:
		await press("curve_detail")
		await enter_number("c_lanes",str(lanes))
	check(curve.result.ok,"Line draft")
	await press("ok")
	check(curve.idle() and curve.mode=="line","Line retained")
	await press("done")

func long_arc():
	checkpoint("blank lanes")
	await blank()
	var c=ui.map_rect.get_center()
	await make_line(c+Vector2(-161,10),c+Vector2(156,10),2)
	await make_line(c+Vector2(-92,99),c+Vector2(-92,-104),1,9)
	check(app.book.roads.size()==2,"Two hand drawn roads")
	check(app.book.by_id.C2.points[0].y==9 and app.book.by_id.C2.points[-1].y==9,"Vertical road at 9 m")
	await shot("cross")
	checkpoint("arc")
	await enter("arc")
	var start=Book.frame(app.book.by_id.C1,0.62,2)
	await tap(world(start.p))
	check(curve.bindings.has(0) and curve.controls.size()==2,"Start on existing lane")
	var knob=ui.buttons.param_c_radius.get_global_rect().get_center()
	await drag(knob,knob+Vector2(22,1),"radius input")
	check(curve.radius==46,"Slider radius")
	await press("long_arc")
	await enter_number("c_radius","48")
	await shot("arc270")
	check(curve.result.ok and curve.result.arcs.size()==1 and absf(curve.result.arcs[0].turn-270)<0.01,"270 degrees")
	check(curve.result.tangents[0].dot(start.d)>0.9999,"Start tangent")
	var before=curve.draft.knots.duplicate(true)
	await press("menu")
	await press("settings")
	await press("lang")
	check(curve.draft.knots==before and ui.page=="curve_detail","Language during arc")
	await press("menu")
	await press("settings")
	await press("lang")
	await press("curve_detail")
	var handle=world(curve.controls[-1])
	await drag(handle,handle+Vector2(-10,9),"radius drag")
	check(curve.result.ok and curve.radius>48,"Drag arc radius")
	await press("curve_detail")
	await press("mirror")
	check(curve.result.ok and curve.turn==-270,"Left long arc")
	await shot("left_arc")
	await press("mirror")
	await enter_number("c_height","9")
	check(absf(curve.controls[-1].y-9)<0.001,"Elevated arc end")
	checkpoint("extend and join")
	await press("extend_run")
	check(curve.result.ok and curve.draft.knots[-1].has("run"),"Extend tangent automatically")
	var tail=Book.frame(app.book.by_id.C2,0.87,1)
	await tap(world(tail.p))
	check(curve.result.ok and curve.bindings.get(3,{}).get("id")=="C2","Finish on vertical lane "+str(curve.result.get("code")))
	await shot("join")
	check(curve.result.tangents[-1].dot(tail.d)>0.9999,"End tangent")
	var expected=curve.result.points
	var peak=curve.result.max_grade
	var tangents=curve.result.tangents
	var radius=curve.result.arcs[0].radius
	var total=curve.result.length
	var preview_road={"lanes":1,"points":expected}
	var begin=curve.result.spec.a
	var end=curve.result.spec.b
	var join_a=Book.Center.pair(app.book.by_id.C1,begin.t,2,preview_road,1,true)
	var join_b=Book.Center.pair(app.book.by_id.C2,end.t,1,preview_road,1,false)
	check(join_a.code=="" and join_b.code=="","Physical lane joins")
	var tick=Time.get_ticks_usec()
	await press("ok")
	check(app.book.roads.size()==3 and app.book.by_id.C3.points==expected,"Exact long arc commit")
	var elapsed=(Time.get_ticks_usec()-tick)/1000.0
	await shot("built")
	var road=app.book.by_id.C3
	var ga=Book.Center.pair(app.book.by_id.C1,begin.t,2,road,1,true)
	var gb=Book.Center.pair(app.book.by_id.C2,end.t,1,road,1,false)
	var sampled_grade=0.0
	for j in range(1,expected.size()):
		var delta=expected[j]-expected[j-1]
		var run=Vector2(delta.x,delta.z).length()
		check(run>0.0001 and delta.y>=-0.0001,"No degenerate spans or descent")
		sampled_grade=maxf(sampled_grade,100.0*absf(delta.y)/maxf(run,0.0001))
	check(ga.code=="" and gb.code=="" and ga.gap<0.001 and gb.gap<0.001,"Both deck joints")
	check(road.source_lane==2 and road.target_lane==1 and road.path_tangents==tangents,"Lane indices and tangent preview")
	check(app.report==app.Inspect.analyze(app.book.roads),"Full and local report")
	check(peak<10 and sampled_grade<10 and app.report.clearance>=6 and app.report.issues.is_empty(),"Ramp audit "+str(app.report))
	var record={"case":tag,"radius_m":radius,"length_m":total,"grade_percent":peak,"sample_grade":sampled_grade,
		"samples":expected.size(),"source":begin,"target":end,"gap_a_m":ga.gap,"gap_b_m":gb.gap,
		"entry_dot":tangents[0].dot(start.d),"exit_dot":tangents[-1].dot(tail.d),"physical_dots":[ga.dot,gb.dot],
		"audit":app.report.duplicate(true),"points_equal":road.points==expected,"tap_and_settle_ms":elapsed,"update":app.last_update.duplicate(true)}
	ramps.append(record)
	print("ARC ",tag," ",radius," grade=",peak," ",app.report)
	check(app.book.by_id.C3.source=="C1" and app.book.by_id.C3.target=="C2","Lane bindings committed")
	check(curve.idle() and curve.mode=="arc" and curve.controls.is_empty(),"Bound arc keeps mode without auto-start")
	await press("done")
	await tap(world(expected[expected.size()/2]))
	check(app.selected==road.id,"Select built ramp")
	await press("curve_edit")
	var first=world(curve.controls[0])
	await tap(first)
	await press("layers")
	await shot("lanes")
	await press("pick_1")
	check(curve.bindings[0].lane==1,"Switch to other lane")
	await press("cancel")
	check(app.book.by_id.C3.source_lane==2,"Cancel keeps original lane")
	await press("undo")
	check(not app.book.by_id.has("C3") and app.book.roads.size()==2,"Undo arc")
	await press("redo")
	check(app.book.by_id.C3.points==expected,"Redo arc")
	await tap(world(expected[31]))
	checkpoint("arc reload")
	await press("save")
	var filename=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	await press("menu")
	await press("open")
	await press("file_"+filename)
	check(app.book.by_id.has("C3") and app.book.by_id.C3.points==expected,"Long arc JSON round trip")
	await tap(world(expected[31]))
	if app.selected!="C3" and ui.buttons.has("layers"):
		await press("layers")
		for j in ui.picks.size():
			if ui.picks[j].id=="C3":
				await press("layer_"+str(j))
				break
	await press("curve_edit")
	check(curve.draft.knots[1].turn==270 and curve.bindings.has(0) and curve.bindings.has(3),"Reopen anchored arc")
	await press("cancel")

func repair():
	checkpoint("repair")
	await blank()
	await enter("s")
	var c=ui.map_rect.get_center()
	await tap(c-Vector2(86,0))
	await tap(c+Vector2(86,0))
	var past=app.book.past.size()
	var revision=app.network.revision
	await press("curve_detail")
	await enter_number("c_sway","199")
	check(not curve.result.ok and curve.result.code=="handle","Impossible S")
	await press("ok")
	await shot("failure")
	rejected.append({"case":tag,"code":curve.result.code,"input_m":199,"past":past,"revision":revision,"after":app.network.revision})
	check(curve.active() and app.book.past.size()==past and app.network.revision==revision,"Failed submit keeps draft and history")
	await enter_number("c_sway","22")
	await press("mirror")
	check(curve.result.ok and curve.sway==-22,"S bend repaired")
	await shot("s")
	await press("ok")
	check(app.book.data.extra[0].path.knots[1].sway==-22,"S bend committed")
	check(curve.idle() and curve.mode=="s" and curve.sway==-22,"Repeat mirrored S")
	await press("back")
	checkpoint("free arc")
	await enter("arc")
	await tap(c+Vector2(55,-85))
	await tap(c+Vector2(120,-85))
	await enter_number("c_turn","145")
	check(curve.result.ok and curve.turn==145,"Free arc by two taps")
	await shot("free_arc")
	await press("cancel")
	check(curve.idle() and curve.mode=="arc" and curve.turn==145,"Cancel this arc only")
	await press("done")

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	render=DisplayServer.get_name()!="headless"
	out_dir="res://.local/qa/p1i/release/curve/"+("render/" if render else "logic/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	check(Input.is_emulating_mouse_from_touch(),"Native touch-to-GUI enabled")
	for size in CASES:
		if "--narrow" in OS.get_cmdline_user_args() and size[0] not in [640,821]:continue
		screen=Vector2i(size[0],size[1])
		root.size=screen
		await frames(16)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,size[0],size[2]]
			app.language(lang)
			ui.sim_insets=Vector4(size[2],3 if size[2] else 0,size[3],9 if size[2] else 0)
			ui.resize()
			await frames(8)
			print(tag," ",ui.safe)
			checkpoint("blank")
			await blank()
			await spline()
			await long_arc()
			await repair()
			checkpoint("")
			if "--quick" in OS.get_cmdline_user_args():break
		if "--quick" in OS.get_cmdline_user_args():break
	var report=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	report.store_string(JSON.stringify({"passed":passed,"failed":failed,"errors":errors,"pages":measures,
		"ramps":ramps,"rejected":rejected,"timings_ms":timings,"touch":trace,"screenshots":screenshots,"steps":steps,"totals":totals,"minimum":str(minimum)},"\t"))
	report.close()
	print("curve_ui_test passed=",passed," failed=",failed," screenshots=",screenshots," minimum=",minimum," steps=",steps.size())
	quit(mini(1,failed))
