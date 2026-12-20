extends "res://tests/link_safety_test.gd"
const Repair=preload("res://core/grade_repair.gd")
const Draft=preload("res://core/road_draft.gd")

func crest(crossing=false,child=false):
	begin()
	var id=app.book.add_link({"a":point(-110,0,0),"b":point(110,0,0),"lanes":1,"lift":12,"bend":0})
	if crossing:add(point(0,0,-80),point(0,0,80))
	if child:
		app.book.generate()
		add(pick(id,1),point(190,0,0))
	app.rebuild(false,true)
	return grade_issue(id)

func grade_issue(id):
	for issue in app.report.issues:
		if issue.id==id and issue.get("code")=="grade":return issue
	expect(false,"Missing original grade warning "+id)
	return {}

func verify(plan,issue):
	var before=state()
	var checked=plan.preview(app,issue)
	expect(checked.ok and checked.verified and checked.grade<0.01,"Safe even grade "+str(checked))
	if not checked.ok:return
	expect(state()==before,"Preview is read-only")
	var road=plan.candidate
	var old=app.book.by_id[road.id]
	expect(road.points[0].distance_to(old.points[0])<1e-8 and road.points[-1].distance_to(old.points[-1])<1e-8,"Both ends kept")
	expect(road.points.size()==old.points.size(),"Same samples")
	for i in road.points.size():
		var d=road.points[i]-old.points[i]
		expect(Vector2(d.x,d.z).length()<0.0001,"Plan view unchanged")
	expect(plan.confirm(app).ok,"Commit checked shape")
	app.rebuild()
	expect(app.book.by_id[road.id]==road and app.report.issues.is_empty(),"Exact shape committed")
	expect(app.report==Inspect.analyze(app.book.roads),"Incremental and full agree")
	expect(not plan.confirm(app).ok,"Single-use confirmation")
	var saved=Guard.encode(app.book)
	var restored=Book.new()
	var loaded=saved.ok and restored.load_json(saved.text)
	if loaded:restored.generate()
	expect(loaded and restored.by_id[road.id].points==road.points,"Reopen repaired road")
	app.action("undo")
	expect(app.book.data==before[0] and app.book.by_id[road.id].points==old.points,"Undo restores previous profile")
	app.action("redo")
	expect(app.book.by_id[road.id]==road,"Redo restores preview")

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	gate=app.junction.link
	for angle in [0.0,0.463,-1.993]:
		heading=angle
		var issue=crest(true)
		var before=state()
		var plan=Repair.new()
		var bad=plan.preview(app,issue)
		print("Crossing ",angle," ",bad.get("code")," ",bad.get("correction"))
		expect(not bad.ok and bad.get("code")=="surface_gap" and not plan.confirm(app).ok and state()==before,"Removing a bridge would collide")
		issue=crest(false,true)
		before=state()
		expect(not plan.preview(app,issue).ok and state()==before,"Do not move attached children")
		issue=crest()
		expect(plan.preview(app,issue).ok,"Create preview")
		app.rebuild(false,true)
		before=state()
		expect(not plan.confirm(app).ok and state()==before,"Network revision expires preview")
		expect(plan.preview(app,issue).ok,"Re-check after rebuild")
		plan.candidate.points[2].y+=1.0
		expect(not plan.confirm(app).ok and state()==before,"Reject changed proposal")
		verify(Repair.new(),issue)
	begin()
	var draft=Draft.new()
	draft.add_point(Vector3(-110,0,0))
	draft.add_point(Vector3(0,12,25))
	draft.add_point(Vector3(110,0,0))
	var built=draft.commit(app.book)
	expect(built.ok,"Free editable curve fixture")
	if built.ok:
		app.rebuild(false,true)
		verify(Repair.new(),grade_issue(built.id))
		expect(app.book.by_id[built.id].has("path_tangents"),"Retain editable path")
	print("grade_repair_test passed=",passed," failed=",failed)
	quit(int(failed!=0))
