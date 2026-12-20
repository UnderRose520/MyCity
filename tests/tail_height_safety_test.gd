extends "res://tests/tail_grade_test.gd"
## Fault injection at the mobile review boundary. Public gestures are tested separately.
var app
var ui

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	call_deferred("exercise")

func exercise():
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	for i in 5:await process_frame
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	for scenario in ["blocked","cancel","changed","modified","label","expired","rebuilt","valid"]:
		attempt(scenario)
		await process_frame
	print("tail_height_safety_test passed=",passed," failed=",failed)
	quit(int(failed>0))

func attempt(scenario:String):
	var b:=host_case(0,4,0,1)
	var spec:Dictionary=gesture(b,"line",26,1)
	if scenario=="blocked":
		var mid:Vector3=b.roads[0].points[-1]+Vector3(54,4,0)
		var crossing:=D.new()
		crossing.add_point(mid+Vector3.BACK*32)
		crossing.add_point(mid-Vector3.BACK*32,"line")
		check(crossing.commit(b).ok,"third road")
		b.generate()
	app.book=b
	app.rebuild(false,true)
	app.mode="draw"
	app.pairing=false
	app.first=spec.a
	app.last=spec.b
	app.pen={"lanes":spec.lanes,"bend":spec.bend,"lift":spec.lift,"y":spec.b.y}
	ui.flow.enter()
	ui.flow.seed=spec.a.id
	ui._preview()
	ui.sync()
	var review=ui.review.tail
	var original:=snapshot(b)
	var raw=app.link_spec(app.last)
	var camera=[app.site.focus,app.site.span,app.site.pitch,app.site.yaw]
	check(review.eligible(),scenario+" offered")
	ui._press("ok")
	for i in Suggest.MAX_TRIES+3:
		if not review.active() or not review.candidate.is_empty():break
		review.step()
	check(snapshot(b)==original and app.link_spec(app.last)==raw,scenario+" preview immutable")
	if scenario=="blocked":
		print("crossing ",ui.note.text)
		check(not review.active() and ui.note.visible and not ui.note.text.is_empty(),"conflict explained")
		check(review.candidate.is_empty() and review.transaction==null,"no blocked candidate")
		review.confirm()
		check(snapshot(b)==original and app.link_spec(app.last)==raw,"no stale confirmation")
		return
	check(review.active() and not review.candidate.is_empty(),scenario+" ready "+ui.note.text)
	if review.candidate.is_empty():return
	match scenario:
		"cancel":
			app.site.pitch-=0.1
			app.site.yaw+=0.2
			ui._press("cancel")
		"changed":
			app.last.z+=0.05
			raw.b.z=app.last.z
		"modified":review.candidate.points[-1]+=Vector3.UP*0.01
		"label":review.state.to_y+=1.0
		"expired":review.revision+=1
		"rebuilt":app.rebuild(false,true)
	if scenario=="valid":
		ui._press("ok")
		check(b.roads.size()==2 and b.past.size()==original[3].size()+1,"valid once")
		var accepted:=snapshot(b)
		review.confirm()
		check(snapshot(b)==accepted and not review.active(),"double confirm ignored")
		return
	review.confirm()
	check(not review.active() and review.transaction==null,scenario+" closed")
	check(snapshot(b)==original and app.link_spec(app.last)==raw,scenario+" document and draft safe")
	check([app.site.focus,app.site.span,app.site.pitch,app.site.yaw]==camera,scenario+" camera restored")
	print(scenario," roads=",b.roads.size()," history=",b.past.size()," note=",ui.note.text)
