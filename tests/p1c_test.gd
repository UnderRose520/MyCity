extends "res://tests/mobile_test.gd"
## Focused P1C replay. The optional baseline uses the archived 0.3.2 touch UI.
const DEST := "res://.local/qa/p1i/release/"
const CASES := [
	[640,360,0,0],[780,360,0,0],[844,390,0,0],[915,412,0,0],
	[821,369,52,8],[821,369,8,52]
]
var baseline := false
var render := false
var out_dir := ""

func shot(state:String):
	await frames(3)
	audit(state)
	var entry:Dictionary = measures.back()
	entry["camera"] = str(app.site.cam.global_transform)
	entry["span"] = app.site.span
	if not baseline:
		for key in ui.buttons:
			var b:Button=ui.buttons[key]
			var skin=b.get_theme_stylebox("normal")
			var h=b.size.y+skin.expand_margin_top+skin.expand_margin_bottom
			if b.size.y==48:check(h==ui.face,"Visual height "+str(key)+" "+str(h))
			if b.icon:check(b.icon.get_width()==ui.icon_size,"Icon "+str(key))
		check(ui.canvas.mouse_filter==Control.MOUSE_FILTER_IGNORE,"Guides ignore input")
	if not render:return
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	check(img.get_size()==screen and img.save_png(out_dir+tag+"_"+state+".png")==OK,state+" PNG")
	screenshots += 1

func compare(state:String):
	# Same world-to-screen transform, identical blueprint and still traffic.
	ui.note.hide()
	var site=app.site
	var rect:Rect2=site.mobile_rect
	site.mobile_rect=Rect2(Vector2.ZERO,Vector2(screen))
	site.focus=Vector3.ZERO
	site.span=280.0
	site.yaw=deg_to_rad(14)
	site.pitch=deg_to_rad(65)
	site.update_camera()
	site.mobile_rect=rect
	ui.redraw()
	await shot(state)

func comparison():
	await fixture("layers")
	app.cars.visible=false
	await compare("idle")
	await press("view")
	await compare("view")
	await press("view")
	await tap(Vector2(screen)/2)
	check(not app.selected.is_empty() and ui.buttons.has("layers"),"Center tap selects layered road")
	await press("layers")
	await compare("levels")
	await press("layers")
	await compare("fold")
	await press("nodes")
	await compare("nodes")
	await press("add")
	await press("menu")
	await compare("short")
	if not baseline:
		var card:Rect2=ui.blocks.back()
		check(card.size.y<100 and ui.accepts_map(Vector2(card.get_center().x,card.end.y+18)),"Short menu releases space")
	await press("cancel")

func point(id:String)->Vector2:
	return ui.buttons[id].get_global_rect().get_center()

func cancel_finger(pos:Vector2):
	var ev=InputEventScreenTouch.new()
	ev.position=pos
	ev.canceled=true
	ev.pressed=false
	root.push_input(ev,true)

func test_values():
	await fixture("empty")
	await press("draw")
	await press("draw_settings")
	var center:Vector2=ui.map_rect.get_center()
	await tap(center-Vector2(95,20))
	await tap(center+Vector2(85,25))
	var focus:Vector3=app.site.focus
	var a:Dictionary=app.first.duplicate()
	var b:Dictionary=app.last.duplicate()
	var revision:int=app.network.revision
	var pos=point("param_bend")
	finger(pos,true)
	finger(pos+Vector2(0,14),false)
	await frames()
	check(ui.page=="draw_settings" and app.pen.bend==0,"UP alone can be a vertical swipe")
	finger(pos,true)
	finger(pos+Vector2(22,0),false)
	await frames()
	check(app.pen.bend==10 and ui.page=="draw_settings","Coalesced slide includes release")
	finger(pos,true)
	finger(pos-Vector2(22,0),false)
	await frames()
	finger(pos,true)
	motion(pos+Vector2(46,2),0)
	finger(point("ok"),true,1)
	finger(point("ok"),false,1)
	await frames()
	check(app.book.roads.is_empty(),"Second finger cannot submit a scrub")
	check(app.pen.bend==20,"Swipe changes bend in preview")
	check(ui.preview_points==app.book.make_custom(app.link_spec(app.last)).points,"Generated line matches preview")
	await shot("scrub")
	finger(pos+Vector2(46,2),false)
	await frames()
	check(app.pen.bend==20 and app.site.focus==focus and app.network.revision==revision,"Swipe doesn't pan or commit")
	pos=point("param_bend")
	finger(pos,true)
	motion(pos-Vector2(28,0),0)
	cancel_finger(pos)
	await frames()
	check(app.pen.bend==20,"Interrupted swipe rolls back")
	finger(center,true)
	finger(pos,true,1)
	motion(pos+Vector2(32,0),1)
	finger(pos,false,1)
	motion(center+Vector2(10,0),0)
	finger(center+Vector2(10,0),false)
	await frames()
	check(app.pen.bend==20 and ui.adjust.is_empty() and not app.gestures.tracking_map(),"Map owns swipe across controls")
	pos=point("bend_minus")
	finger(pos,true)
	await create_timer(0.69).timeout
	finger(pos,false)
	await frames()
	check(app.pen.bend<=10,"Hold repeats")
	await press("param_bend")
	check(ui.page=="number" and ui.input.visible,"Type value")
	ui.input.text="191"
	await press("ok")
	check(ui.page=="number" and ui.note.visible,"Reject out of range")
	ui.input.text="16,5"
	await press("negate")
	ui.sim_keyboard=screen.y-99
	await frames(4)
	await shot("number99")
	check(ui.input.text=="-16,5" and ui.safe.end.y<=99,"Narrow IME and sign")
	ui.input.text="157"
	await press("ok")
	await frames()
	check(ui.page=="number" and not ui.note.get_global_rect().intersects(ui.input.get_global_rect()),"Invalid value hint clear of keyboard field")
	ui.input.text="-16,5"
	ui.sim_keyboard=0
	await frames(4)
	await press("ok")
	check(app.pen.bend==-16.5 and ui.page=="draw_settings","Apply precise value")
	await press("param_penlanes")
	ui.input.text="2.5"
	await press("ok")
	check(ui.page=="number","Reject fractional lane")
	await press("cancel")
	check(app.pen.lanes==1 and app.first==a and app.last==b,"Cancel retains endpoints")
	await press("pair")
	pos=point("param_bend")
	finger(pos,true)
	motion(pos-Vector2(1,64),0)
	finger(pos-Vector2(1,64),false)
	await frames()
	check(ui.scroll.scroll_vertical>0 and app.pen.bend==-16.5,"Vertical drag only scrolls")
	await press("menu")
	await press("settings")
	await press("standard")
	check(not ui.compact and ui.face==38,"Switch density")
	await shot("standard")
	await press("lang")
	check(app.pen.bend==-16.5 and ui.page=="draw_settings","Language retains values")
	await shot("standard_edit")
	await press("menu")
	await press("settings")
	await press("compact")
	await press("lang")
	check(ui.compact and app.first==a and app.last==b,"Compact retains endpoints")
	await press("cancel")

func test_adjust():
	await fixture("empty")
	await press("draw")
	var center:Vector2=ui.map_rect.get_center()
	var a=center-Vector2(115,0)
	var b=center+Vector2(85,29)
	await tap(a)
	await tap(b)
	var start:Dictionary=app.first.duplicate()
	var end:Dictionary=app.last.duplicate()
	var target=center+Vector2(106,3)
	finger(b,true)
	motion(target,0)
	await shot("aligned")
	check(ui.moving.has("axis") and is_equal_approx(app.first.z,app.last.z),"Aligned draft")
	if render:
		check(ui.canvas.lens.has_area() and ui.accepts_map(ui.canvas.lens.get_center()),"Offset target")
		check(ui.canvas.target_px.distance_to(app.site.cam.unproject_position(app.book.anchor(app.last).p))<0.1,"Target projection")
	finger(target+Vector2(7,0),false)
	await frames()
	check(absf(app.site.cam.unproject_position(app.book.anchor(app.last).p).x-target.x-7)<0.1,"Release includes final movement")
	check(ui.moving.is_empty() and not ui.canvas.lens.has_area(),"Release hides guide")
	await press("undo")
	check(app.first==start and app.last==end,"Undo drag keeps both endpoints")
	finger(b,true)
	motion(a+Vector2.ONE,0)
	await shot("too_close")
	check(not ui.moving.get("valid",true),"Too close rejected")
	finger(a+Vector2.ONE,false)
	await frames()
	check(app.last==end,"Too close restores")
	finger(b,true)
	motion(target,0)
	finger(point("ok"),false)
	await frames()
	check(app.last==end and app.book.roads.is_empty(),"Release over Build cancels")
	finger(a,true)
	motion(a+Vector2(33,25),0)
	finger(center,true,1)
	motion(center+Vector2(44,-5),1)
	finger(center+Vector2(44,-5),false,1)
	finger(a,false)
	await frames()
	check(app.first==start and app.last==end and ui.moving.is_empty(),"Pinch restores moved start")
	await press("snap")
	a=app.site.cam.unproject_position(app.book.anchor(app.first).p)
	b=app.site.cam.unproject_position(app.book.anchor(app.last).p)
	target=Vector2(b.x-24,a.y+3)
	finger(b,true)
	motion(target,0)
	finger(target,false)
	await frames()
	check(absf(app.last.z-app.first.z)>1 and ui.picks.is_empty(),"Snap off skips alignment")
	var path:PackedVector3Array=ui.preview_points
	await press("ok")
	check(app.book.roads.size()==1 and app.book.roads[0].points==path,"Built preview point for point")
	await press("undo")
	check(app.book.roads.is_empty(),"Undo committed road")

func test_lane_drag():
	await fixture("layers")
	await press("link")
	var p=app.site.cam.unproject_position(Book.frame(app.book.by_id.C1,0.23,3).p)
	var q=app.site.cam.unproject_position(Book.frame(app.book.by_id.C2,0.76,2).p)
	await tap(p)
	await tap(q)
	var revision=app.network.revision
	var other:Dictionary=app.last.duplicate()
	var target=app.site.cam.unproject_position(Book.frame(app.book.by_id.C1,0.32,6).p)
	finger(p,true)
	motion(target,0)
	await shot("lane_drag")
	check(ui.active_end()=="first" and app.first.lane==6,"Adjust start lane only")
	if render:
		check(ui.canvas.lane_path.size()>2 and ui.canvas.lens.has_area(),"Lane highlighted")
		check(ui.canvas.target_axis.dot(Vector2.RIGHT)>0.95,"Arrow follows lane")
	finger(target,false)
	await frames()
	check(app.last==other and app.network.revision==revision,"Other end and committed network unchanged")
	await press("layers")
	await press("layer_1")
	check(app.first.lane==ui.picks[1].lane and app.last==other,"Choose alternate lane for start")
	check(ui.preview_points==app.book.make_custom(app.link_spec(app.last)).points,"Alternate preview refreshed")
	q=app.site.cam.unproject_position(app.book.anchor(app.last).p)
	var empty:Vector2=ui.map_rect.get_center()+Vector2(101,-80)
	finger(q,true)
	motion(empty,0)
	finger(empty,false)
	await frames()
	check(app.last==other,"Free drop cannot break lane link")
	var path=ui.preview_points
	var lane=app.first.lane
	var result=app.junction.link.result
	var history=app.book.past.duplicate(true)
	await press("ok")
	if not result.ok:
		var strip=app.audit.probe_link(app.book.make_custom(app.link_spec(app.last)))
		check(strip.issues.any(func(hit):return hit.get("code")=="grade" and hit.grade_percent>hit.limit),"Short ramp exceeds grade recommendation")
		check(result.code=="surface_gap" and result.other=="C1" and absf(result.issue.gap-1.09)<0.02 and not app.junction.link.keeping_grade(app),"Actual crossing blocks the steep lane change")
		print("Lane drag refused ",tag," ",result.code," ",result.correction)
		check(not app.book.by_id.has("C3") and app.book.past==history and app.first.lane==lane and app.last==other and ui.preview_points==path,"Unsafe alternate lane stays a draft")
		check(app.junction.last.code==result.code and ui.buttons.has("repick_start"),"Same reason and in-place correction")
		await shot("alternate_blocked")
	else:check(app.book.by_id.C3.source_lane==lane and app.book.by_id.C3.points==path,"Built exact lane and points")

func test_handles():
	await fixture("six")
	await tap(ui.map_rect.get_center())
	await press("nodes")
	await press("add")
	await press("add")
	await press("param_height")
	await press("ok")
	await press("undo")
	check(ui.draft.is_empty(),"Repeated add and identical height preserve undo")
	await press("add")
	await press("rise")
	await press("param_height")
	ui.input.text="3.5"
	await press("ok")
	check(is_equal_approx(ui._point().y,3.5),"Type node height")
	var before:Dictionary=ui.draft.duplicate(true)
	var center:Vector2=app.site.cam.unproject_position(ui._point())
	var target=center+Vector2(-24,42)
	finger(center,true)
	motion(target,0)
	await shot("node_drag")
	if render:check(ui.canvas.lens.has_area(),"Node guide")
	cancel_finger(target)
	await frames()
	check(ui.draft==before,"Node cancellation preserves earlier edits")
	finger(center,true)
	motion(target,0)
	finger(target,false)
	await frames()
	await press("undo")
	check(ui.draft==before and ui.page=="nodes","Undo node drag without losing height")
	finger(center,true)
	motion(target,0)
	finger(target,false)
	await frames()
	var path=ui.draft_road.points
	await press("ok")
	var actual=app.book.by_id.C1.points
	var error:=0.0
	for i in actual.size():error=maxf(error,actual[i].distance_to(path[i]))
	check(error<0.001,"Node geometry within 1 mm")
	ui.set_curve_preview(actual,actual[actual.size()/2],Vector3.RIGHT)
	await shot("external")
	check(ui.canvas.points==actual and ui.canvas.control!=null,"Generic preview")
	ui.set_curve_preview(PackedVector3Array())
	check(ui.canvas.points.is_empty() and ui.canvas.control==null,"Clear generic preview")

var builds:=[]
func visible_path(path:PackedVector3Array)->bool:
	var obstacles=ui.blocks.duplicate()
	for r in [ui.canvas.label_rect,ui.canvas.lens]:
		if r.has_area():obstacles.append(r)
	if ui.note.visible:obstacles.append(ui.note.get_global_rect())
	for p in path:
		var pos=app.site.cam.unproject_position(p)
		if not ui.safe.grow(-10).has_point(pos):return false
		for rect in obstacles:
			if rect.grow(10).has_point(pos):return false
	return true

func test_public_build():
	# Leave the previous test through UI, then create an empty document.
	# From this point onward, drive the editor exclusively through public controls.
	if ui.buttons.has("cancel"):await press("cancel")
	if app.selected!="":await press("back")
	var previous:int=clicks
	await press("menu")
	await press("templates")
	await press("new_empty")
	await press("ok")
	await press("view")
	await press("top")
	check(app.book.roads.is_empty() and app.book.data.kind=="empty","Blank plan via menu")
	var center:Vector2=ui.map_rect.get_center()
	var taps:=[]
	for axis in [Vector2(202,0),Vector2(0,119)]:
		await press("draw")
		await press("draw_settings")
		await press("penlanes_plus")
		await press("draw_settings")
		axis=axis*(screen.y/360.0)
		for pos in [center-axis,center+axis]:
			taps.append(str(pos))
			await tap(pos)
		await press("ok")
		await press("done")
	await tap(app.site.cam.unproject_position(Book.frame(app.book.by_id.C2,0.72).p))
	check(app.selected=="C2","Select second road")
	await press("lift")
	await press("lower")
	check(ui.draft.is_empty() and not ui.buttons.has("ok"),"Ground clamp cannot create zero edit")
	await press("param_shift")
	ui.input.clear()
	ui.input.insert_text_at_caret("9")
	await press("ok")
	await shot("lift_preview")
	var lift:PackedVector3Array=ui.draft_road.points
	await press("ok")
	await press("back")
	check(app.book.roads.size()==2 and app.book.by_id.C2.points==lift,"Elevated road matches preview")
	var a=app.book.by_id.C1
	var b=app.book.by_id.C2
	check(a.lanes==2 and b.lanes==2,"Two lanes each")
	check(is_equal_approx(app.report.clearance,9.0),"Two roads cross 9 m apart")
	await press("link")
	# Deliberately hit lane 1. Move to lane 2, with the far endpoint untouched.
	for pos in [app.site.cam.unproject_position(Book.frame(a,0.12,1).p),app.site.cam.unproject_position(Book.frame(b,0.969,2).p)]:
		taps.append(str(pos))
		await tap(pos)
	print("CHOICES ",app.first," ",app.last)
	check(app.first.id=="C1" and app.first.lane==1 and app.last.id=="C2" and app.last.lane==2,"Initial selected lanes")
	await shot("mistake")
	var saved=app.last.duplicate()
	var pin=app.site.cam.unproject_position(app.book.anchor(app.first).p)
	var target=app.site.cam.unproject_position(Book.frame(a,0.16,2).p)
	finger(pin,true)
	motion(target,0)
	await shot("correct")
	if render:
		check(ui.canvas.lens.has_area() and not ui.canvas._covers_end(ui.canvas.lens),"Loupe keeps both handles clear")
		check(ui.canvas.label_rect.has_area() and not ui.canvas._covers_end(ui.canvas.label_rect),"Caption keeps both handles clear")
	finger(target,false)
	await frames()
	check(app.first.lane==2 and app.last==saved,"Corrected to lane 2")
	var start=app.book.anchor(app.first)
	var end=app.book.anchor(app.last)
	var preview:PackedVector3Array=ui.preview_points
	await shot("from_blank")
	check(visible_path(preview),"Preview centerline, labels and endpoints clear")
	await press("ok")
	await shot("built")
	var road=app.book.by_id.C3
	var pts:PackedVector3Array=road.points
	check(visible_path(pts),"Built centerline and endpoints clear")
	check(app.book.data.kind=="empty" and app.book.roads.size()==3 and road.source=="C1" and road.target=="C2" and road.source_lane==2 and road.target_lane==2,"Built requested ramp")
	check(pts==preview and pts[0].distance_to(start.p)<0.001 and pts[-1].distance_to(end.p)<0.001,"Ramp exact preview and lane anchors")
	var entry=start.d.dot(pts[0].direction_to(pts[1]))
	var exit_dot=end.d.dot(pts[-2].direction_to(pts[-1]))
	var peak=0.0
	var length=0.0
	for i in range(1,pts.size()):
		var d=pts[i]-pts[i-1]
		var run=Vector2(d.x,d.z).length()
		check(d.is_finite() and run>0.001 and d.dot(start.d)>-0.001 and d.dot(end.d)>-0.001 and d.y>=-0.001,"No reverse or descent")
		peak=maxf(peak,100*absf(d.y)/maxf(0.001,run))
		length+=d.length()
	check(peak<=10.0 and entry>0.98 and exit_dot>0.98,"Grade and direction")
	check(app.report.issues.is_empty() and app.report.clearance>=6.0 and app.report==app.Inspect.analyze(app.book.roads),"All checks "+str(app.report.issues))
	var record={"tag":tag,"buttons":clicks-previous,"map_taps":taps,"drag":[str(pin),str(target)],"length_m":length,
		"grade_percent":peak,"entry_dot":entry,"exit_dot":exit_dot,"gap_m":app.report.clearance,"issues":app.report.issues.size(),
		"from":road.source,"source_lane":road.source_lane,"target":road.target,"target_lane":road.target_lane,"samples":pts.size(),
		"preview_matches":preview==pts,"start_m":str(pts[0]),"end_m":str(pts[-1])}
	builds.append(record)
	print("P1C BUILD ",JSON.stringify(record))
	await press("undo")
	check(app.book.roads.size()==2,"Restore crossing")
	await press("redo")
	check(app.book.by_id.C3.points==preview,"Redo ramp")
	await press("done")
	await tap(app.site.cam.unproject_position(Book.frame(app.book.by_id.C3,0.5).p))
	await press("parallel")
	await press("gap_plus")
	check(not ui.buttons.has("undo") and app.book.roads.size()==3,"Uncommitted parallel protects history")
	await press("cancel")
	await press("back")
	await press("save")
	ui.input.clear()
	ui.input.insert_text_at_caret("P1C-"+tag)
	await press("ok")
	await press("menu")
	await press("open")
	await press("file_P1C-"+tag+".json")
	check(app.book.by_id.C3.points==preview and app.report.issues.is_empty(),"Saved ramp reopened")
	await shot("reopened")

func run():
	if DisplayServer.get_name()!="headless":
		DisplayServer.window_set_input_event_callback(Callable(),root.get_window_id())
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	baseline="--before" in OS.get_cmdline_user_args()
	render=DisplayServer.get_name()!="headless"
	out_dir=DEST+("before/" if baseline else ("after/" if render else "logic/"))
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	if baseline:
		for child in [app.mobile.root,app.mobile.canvas,app.mobile.note,app.mobile.input]:
			child.free()
		app.mobile.free()
		app.mobile=load(DEST+"previous/mobile.gd").new()
		app.gestures=load(DEST+"previous/touch_map.gd").new()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	await frames(3)
	for c in CASES:
		screen=Vector2i(c[0],c[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,c[0],c[2]]
			app.language(lang)
			ui.sim_insets=Vector4(c[2],3 if c[2] else 0,c[3],9 if c[2] else 0)
			ui.resize()
			await frames(3)
			check(root.get_visible_rect().size==Vector2(screen),"viewport")
			print(tag," ",ui.safe)
			await comparison()
			if not baseline:
				await test_values()
				await test_adjust()
				await test_lane_drag()
				await test_handles()
				await test_public_build()
			if "--quick" in OS.get_cmdline_user_args():break
		if "--quick" in OS.get_cmdline_user_args():break
	var report=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	report.store_string(JSON.stringify({"passed":passed,"failed":failed,"failures":errors,"pages":measures,
		"builds":builds,"screenshots":screenshots,"clicks":clicks,"events":events,"minimum":str(minimum)},"\t"))
	report.close()
	print("p1c_test passed=",passed," failed=",failed," screenshots=",screenshots," minimum=",minimum)
	quit(mini(1,failed))
