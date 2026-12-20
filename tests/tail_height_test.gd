extends "res://tests/continuous_test.gd"
## Real mobile controls. No fixture documents, preset networks or direct edits.
var reports:=[]

func proposal():
	await press("ok")
	for frame in 90:
		if not ui.review.tail.active() or not ui.review.tail.candidate.is_empty():break
		await frames(1)
	var ready=ui.review.tail.active() and not ui.review.tail.candidate.is_empty()
	check(ready,"Height proposal "+str(ui.note.text))
	return ready

func example(bend:bool):
	checkpoint("curve" if bend else "ordinary")
	await blank()
	var c=ui.map_rect.get_center()
	await press("draw")
	await tap(c+Vector2(-210,22))
	await tap(c+Vector2(-68,22))
	await press("ok")
	check(app.book.roads.size()==1 and app.first.has("tail_v"),"Free road continues")
	var host=app.book.roads[0].duplicate(true)
	var last=world(host.points[-1])
	if bend:
		await press("curve")
		await press("via_smooth")
	await tap(last+Vector2(119,-43 if bend else 0))
	var panel="curve_detail" if bend else "draw_settings"
	await press(panel)
	await enter_number("c_height" if bend else "y","36")
	await press(panel)
	print(tag," ",phase," reason=",curve.result.get("code","") if bend else ui.tail_error.get("code",""))
	check(ui.review.tail.eligible(),"Offer only for steep continuation")
	if not ui.review.tail.eligible():return
	check((curve.caption() if bend else ui.guide_caption())==ui.review.tail.prompt(),"Actionable grade hint")
	var raw=ui.review.tail.tool._spec(ui.review.tail._input())
	var doc=[app.book.data,app.book.past,app.book.future].duplicate(true)
	var camera=[app.site.focus,app.site.span,app.site.pitch,app.site.yaw]
	if not await proposal():return
	var name="spline" if bend else "line"
	await shot(name+"_height")
	check([app.book.data,app.book.past,app.book.future]==doc,"Review keeps original")
	await zoom_pair(ui.map_rect.get_center(),1.05)
	await press("cancel")
	check([app.site.focus,app.site.span,app.site.pitch,app.site.yaw]==camera,"Cancel restores camera")
	check(ui.review.tail.tool._spec(ui.review.tail._input())==raw and [app.book.data,app.book.past,app.book.future]==doc,"Cancel restores every point")
	if not await proposal():return
	var offer=ui.review.tail.state
	var rd=ui.review.tail.candidate.duplicate(true)
	check(offer.from_y==36 and offer.to_y<36 and offer.peak<=10 and offer.original_peak>10,"Actual height and grade")
	await press("ok")
	check(app.book.roads.size()==2 and app.book.roads[-1]==rd,"Exact reviewed candidate built "+str(ui.note.text))
	if app.book.roads.size()!=2:return
	check(app.book.roads[0]==host,"Host intact")
	var expected=doc[1].duplicate()
	expected.append(doc[0])
	if expected.size()>64:expected.pop_front()
	check(app.book.past==expected and app.book.future.is_empty(),"One checkpoint including history rollover")
	check(app.report.issues.is_empty() and ui.flow.seed==rd.id,"Checked and ready to continue")
	var actual=app.junction.clearance.check_affected(rd,app.road_view.support_snapshot())
	check(actual.clear and actual.supports_verified,"Actual beams and supports")
	await shot(name+"_built")
	var saved=app.Guard.encode(app.book)
	var book=Book.new()
	check(saved.ok and book.load_json(saved.get("text","")),"Load result")
	book.generate()
	check(book.roads==app.book.roads,"Reload geometry")
	await press("undo")
	check(app.book.data==doc[0] and ui.flow.seed==host.id,"Undo corrected road")
	await press("redo")
	check(app.book.roads[-1]==rd and ui.flow.seed==rd.id,"Redo corrected road")
	await press("done")
	check(app.mode=="select" and not curve.active(),"Leave idle tool once")
	reports.append({"case":tag,"kind":name,"before":offer.from_y,"height":offer.to_y,"peak":offer.peak,
		"original_peak":offer.original_peak,"checks":actual.clear,"tried":offer.tried,"history_before":doc[1].size()})

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var args=OS.get_cmdline_user_args()
	render=DisplayServer.get_name()!="headless"
	out_dir="res://.local/qa/p1i/release/tail_height/"+("render/" if render else "logic/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	for v in CASES:
		screen=Vector2i(v[0],v[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,v[0],v[2]]
			app.language(lang)
			ui.sim_insets=Vector4(v[2],3 if v[2] else 0,v[3],9 if v[2] else 0)
			ui.resize()
			await frames(4)
			for bend in [false,true]:
				await example(bend)
				if failed:break
			if failed:break
		if failed or "--quick" in args:break
	var f=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"passed":passed,"failed":failed,"errors":errors,"reports":reports,"steps":steps,
		"touch":trace,"minimum":str(minimum),"screenshots":screenshots,"pages":measures},"\t"))
	f.close()
	print("tail_height_test passed=",passed," failed=",failed," cases=",reports.size()," screenshots=",screenshots," minimum=",minimum)
	quit(int(failed>0))
