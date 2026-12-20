extends SceneTree
const Archive = preload("res://tests/mouth_archive.gd")
const Guard = preload("res://core/road_guard.gd")
const Draft = preload("res://core/road_draft.gd")
const Book = preload("res://core/blueprint.gd")
const Delta = preload("res://core/network_delta.gd")
var passed := 0
var failed := 0
var groups := 0


func expect(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)


func error(r: Dictionary, code: String, id: String) -> void:
	expect(not r.ok and r.get("code")==code and r.get("id")==id and not r.get("hint","").is_empty(),
			"Expected %s on %s, got %s on %s" % [code,id,r.get("code","ok"),r.get("id","?")])


func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	print("Isolated user:// ",OS.get_user_data_dir())
	protect_host()
	nested()
	lanes_and_grades()
	nodes_and_batches()
	deletions()
	conversions()
	tools()
	save_gate()
	template_hosts()
	cuts()
	extra_cases()
	expect(groups==11,"All groups reached end")
	print("road_guard_test groups=",groups," passed=",passed," failed=",failed)
	quit(int(failed!=0))


func legacy(book, origin: Vector3, length := 120.0) -> String:
	var a := {"id":"","lane":0,"t":0.0,"x":origin.x,"y":origin.y,"z":origin.z}
	var b := a.duplicate()
	b.x += length
	return book.add_link({"a":a,"b":b,"lanes":2,"bend":0.0,"lift":0.0})


func attach(book, host: String, fixed: bool, lane := 2, station := 0.5) -> String:
	var d := Draft.new()
	var pick := {"id":host,"lane":lane,"t":station}
	var a: Dictionary = book.anchor(pick)
	d.add_point(a.p)
	d.bind_end(book,true,pick)
	if fixed:
		d.add_point(a.p+Vector3.RIGHT*50,"line")
	else:
		d.extend_line(50.0,-1.0,book)
	var r := d.commit(book)
	expect(r.ok,"Seed attachment")
	book.generate()
	return r.id


func fixture(fixed := true, grandchild := false):
	var book := Book.new()
	book.data = Book.fresh("empty")
	legacy(book,Vector3.ZERO)
	book.generate()
	# Deliberately overlapping historical children exercise the edit guard.
	# The same strokes are rejected as new roads in regression_risk_test.
	expect(Archive.restore(book,"fixed" if fixed else "run").ok,"Load historical attachment")
	if grandchild:
		expect(Archive.restore(book,"nested").ok,"Load historical grandchild")
	legacy(book,Vector3(0,0,90))
	book.generate()
	# Seed real non-empty past and future, so clearing redo cannot go unnoticed.
	book.checkpoint()
	book.edit("C1").lanes = 3
	book.undo()
	book.generate()
	expect(not book.past.is_empty() and book.future.size()==1,"History fixture")
	return book


func snapshot(book) -> Dictionary:
	return {"data":book.data.duplicate(true),"past":book.past.duplicate(true),"future":book.future.duplicate(true),
			"roads":book.roads.duplicate(true),"by_id":book.by_id.duplicate(true)}


func preserved(book, prior: Dictionary, label: String) -> void:
	expect(book.data==prior.data,label+" document and serial")
	expect(book.past==prior.past and book.future==prior.future,label+" both histories")
	expect(book.roads==prior.roads and book.by_id==prior.by_id,label+" ordered cache and geometry")


func compare(book, delta, label: String) -> Dictionary:
	var dirty: Dictionary = delta.apply(book)
	var full := Book.new()
	full.data = book.data.duplicate(true)
	full.generate()
	expect(full.roads==book.roads and full.by_id==book.by_id,label+" incremental/full")
	var encoded := Guard.encode(book)
	expect(encoded.ok,label+" encodable")
	var reopened := Book.new()
	expect(reopened.load_json(encoded.text),label+" reload JSON")
	reopened.generate()
	expect(reopened.roads==book.roads,label+" regenerated geometry")
	return dirty


func protect_host() -> void:
	var book = fixture()
	var delta := Delta.new()
	delta.apply(book)
	var state := snapshot(book)
	var sketch := Draft.new()
	sketch.reopen(book,"C2")
	sketch.begin_drag()
	sketch.move_point(1,Vector3(146,0,1.8))
	var pending := sketch.preview(book)
	var t := Guard.new(book)
	t.stage.checkpoint()
	t.stage.transform_group(["C1"],Vector3(0,0,12),0.0)
	var r := t.check()
	error(r,"join","C2")
	expect(r.side=="a" and r.parent=="C1" and r.lane==2 and r.position.z>12,"Location of bad binding")
	error(t.commit(),"join","C2")
	preserved(book,state,"Impossible lateral motion")
	expect(sketch.preview(book).spec==pending.spec and sketch.preview(book).points==pending.points,"Retain unsubmitted gesture")
	sketch.end_drag(false)
	expect(sketch.preview(book).points==book.by_id.C2.points,"Draft still cancellable")
	expect(delta.revision==1 and delta.apply(book).is_empty(),"No hidden delta commit")
	print("Guard blocked ",r.code," id=",r.id," parent=",r.parent," lane=",r.lane," position=",r.position,
			" past=",book.past.size()," future=",book.future.size()," roads=",book.roads.size())
	t.stage.data.edits.clear()
	t.stage.transform_group(["C1"],Vector3.ZERO,35)
	error(t.commit(),"join","C2")
	preserved(book,state,"Invalid rotation")
	t.stage.data.edits.clear()
	t.stage.transform_group(["C1"],Vector3(4,0,0),0.0)
	var checked := t.check()
	expect(checked.ok and checked.rebuilt==["C1","C2"] and not checked.base_rebuilt,"Corrected, unrelated road not solved")
	var success := t.commit()
	expect(success.ok and book.past.size()==state.past.size()+1 and book.future.is_empty(),"One checkpoint")
	var dirty := compare(book,delta,"Legal motion")
	expect(dirty.size()==2 and book.by_id.C2.points==checked.preview[-1].points,"Preview matches committed")
	var updated := snapshot(book)
	expect(book.undo(),"Undo legal move")
	compare(book,delta,"Undo")
	expect(book.data==state.data and book.roads==state.roads,"Undo baseline exact")
	expect(book.undo(true),"Redo legal move")
	compare(book,delta,"Redo")
	expect(book.roads==updated.roads and book.data==updated.data,"Redo exact")
	error(t.commit(),"stale","")
	var old := Guard.new(book)
	book.undo()
	delta.apply(book)
	var undone := snapshot(book)
	error(old.commit(),"stale","")
	preserved(book,undone,"Gesture released after undo")
	var noop := Guard.new(book).commit()
	expect(noop.ok and not noop.changed,"No-op")
	preserved(book,undone,"No-op keeps redo")
	groups += 1


func nested() -> void:
	var book = fixture(false,true)
	var delta := Delta.new()
	delta.apply(book)
	var state := snapshot(book)
	var t := Guard.new(book)
	t.stage.transform_group(["C1"],Vector3(0,0,9),0)
	var bad := t.commit()
	error(bad,"join","C3")
	expect(bad.parent=="C2","Nested cause points at actual parent")
	preserved(book,state,"Nested fixed grandchild")
	t.stage.data.edits.clear()
	t.stage.transform_group(["C1"],Vector3(7,0,0),0)
	var r := t.commit()
	expect(r.ok and r.rebuilt==["C1","C2","C3"],"Forward transitive propagation")
	var dirty := compare(book,delta,"Nested correction")
	expect(dirty.size()==3 and not dirty.has("C4"),"Delta minimal")
	print("Nested affected=",r.rebuilt," unrelated=C4 unchanged")
	var follow = fixture(false)
	delta = Delta.new()
	delta.apply(follow)
	t = Guard.new(follow)
	t.stage.transform_group(["C1"],Vector3(2,3,14),28)
	expect(t.commit().ok,"Tangent child follows legal rotation")
	compare(follow,delta,"Rotation with tangent run")
	expect(follow.by_id.C2.points[0]==follow.anchor(follow.data.extra[1].a).p,"Following anchor exact")
	groups += 1


func lanes_and_grades() -> void:
	var book = fixture()
	var state := snapshot(book)
	for overlay in [{"lanes":1},{"kinds":{"2":"closed"}},{"kinds":{"2":"shoulder"}},
			{"taper":{"start":5,"end":95,"fade":5,"lanes":1}}]:
		var t := Guard.new(book)
		t.stage.data.edits.C1 = overlay
		var r := t.commit()
		error(r,"lane","C2")
		expect(r.lane==2 and r.side=="a" and r.t==0.5,"Bad lane localized")
		preserved(book,state,"Lane reduction")
	var t := Guard.new(book)
	t.stage.edit("C1").kinds = {"2":"bus"}
	expect(t.check().ok,"Bus lane is drivable")
	t.stage.edit("C1").lift = 16
	t.stage.data.extra[1].path.grade_limit = 10
	error(t.commit(),"grade_limit","C2")
	preserved(book,state,"Excessive grade")
	t.stage.edit("C1").lift = 1.5
	var delta := Delta.new()
	delta.apply(book)
	expect(t.commit().ok,"Lower lift succeeds")
	compare(book,delta,"Lift and grade")
	expect(book.by_id.C2.points[0].y>1.4,"Elevation followed")
	groups += 1


func nodes_and_batches() -> void:
	var book = fixture()
	var before := snapshot(book)
	var tx := Guard.new(book)
	expect(Book.Nodes.insert(tx.stage,"C1",0.5),"Legacy node insert")
	tx.stage.edit("C1").nodes[0].z = 8.0
	tx.stage.edit("C3").lanes = 4
	error(tx.commit(),"join","C2")
	preserved(book,before,"Atomic reject mixed batch")
	expect(tx.stage.data.edits.C3.lanes==4,"Staged values survive rejection")
	tx.stage.edit("C1").nodes[0].z = 0
	tx.stage.edit("C1").nodes[0].y = 1
	var delta := Delta.new()
	delta.apply(book)
	expect(tx.commit().ok,"Batch node height and other lanes")
	compare(book,delta,"Node batch")
	expect(book.by_id.C3.lanes==4 and book.by_id.C2.points[0].y>0.9,"Batch applied together")
	expect(book.past.size()==before.past.size()+1 and book.undo(),"Single batch undo")
	compare(book,delta,"Batch undo")
	expect(book.data==before.data,"Batch undo all")
	tx = Guard.new(book)
	var tail := Book.Nodes.split(tx.stage,"C1",0.28)
	expect(tail!="" and tx.stage.data.extra[2].a.id==tail,"Legacy split remaps parameter child")
	expect(tx.commit().ok,"Cut valid ordinary host")
	compare(book,delta,"Split and remap")
	groups += 1


func deletions() -> void:
	var book = fixture(false,true)
	var before := snapshot(book)
	var tx := Guard.new(book)
	tx.stage.data.extra.remove_at(2)
	error(tx.commit(),"lost","C3")
	preserved(book,before,"Silent spec loss")
	tx = Guard.new(book)
	tx.stage.edit("C2").deleted = true
	error(tx.commit(),"lost","C2")
	preserved(book,before,"Unexpected tombstone")
	tx = Guard.new(book)
	tx.stage.data.extra[1].erase("path")
	error(tx.commit(),"controls","C2")
	preserved(book,before,"Unexpected conversion")
	tx = Guard.new(book)
	tx.stage.remove("C1")
	error(tx.commit(),"lost","C1")
	preserved(book,before,"Undeclared deletion")
	var delta := Delta.new()
	delta.apply(book)
	tx = Guard.new(book)
	var result := tx.remove(["C1","C2"])
	expect(result.ok and result.removed==["C1","C2","C3"],"Authorized cascade")
	expect(tx.commit().ok,"Delete entire family")
	compare(book,delta,"Cascade")
	expect(book.roads.size()==1 and book.by_id.has("C4"),"Unrelated road retained")
	book.undo()
	compare(book,delta,"Undo removal")
	expect(book.data==before.data,"Nested deletion undo")
	groups += 1

func arc_book():
	var book := Book.new()
	book.data = Book.fresh("empty")
	var d := Draft.new()
	d.add_point(Vector3(4,1,0))
	d.set_handle(0,Vector2(15,0))
	d.add_arc(42,270,8)
	d.extend_line(42,10)
	d.commit(book)
	book.generate()
	return book


func conversions() -> void:
	var book = arc_book()
	var delta := Delta.new()
	delta.apply(book)
	var tx := Guard.new(book)
	var original: PackedVector3Array = book.by_id.C1.points
	tx.stage.transform_group(["C1"],Vector3(4,2,7),30)
	var old_pose: Dictionary = tx.stage.data.edits.C1.pose
	var r := tx.commit()
	expect(r.ok and r.converted==["C1"] and not book.data.edits.has("C1"),"Pose converted to editable knots")
	compare(book,delta,"Pose conversion")
	var draft := Draft.new()
	expect(draft.reopen(book,"C1").ok and draft.knots[1].radius==42 and draft.knots[2].run==42,"Arc and run still editable")
	var drift := 0.0
	var rot := Basis(Vector3.UP,deg_to_rad(old_pose.yaw))
	var offset := Vector3(old_pose.dx,old_pose.dy,old_pose.dz)
	for i in original.size():
		drift = maxf(drift,book.by_id.C1.points[i].distance_to(rot*original[i]+offset))
	expect(drift<0.0002,"Rigid transform preserves points")
	print("Rigid conversion deviation_m=",drift)
	tx = Guard.new(book)
	tx.stage.edit("C1").grade = true
	expect(tx.commit().ok,"Grade converted")
	compare(book,delta,"Grade conversion")
	draft.reopen(book,"C1")
	var preview := draft.preview(book)
	var small := INF
	var big := -INF
	for value in preview.grades:
		small = minf(small,value)
		big = maxf(big,value)
	expect(big-small<0.0001 and small>0.0,"Constant positive slope in control space")
	draft.set_arc(1,44,265)
	expect(draft.commit(book).ok,"Further edit after both conversions")
	compare(book,delta,"Re-edit")
	groups += 1


func tools() -> void:
	var book = fixture()
	var before := snapshot(book)
	for op in ["pose","grade","nodes","moves","lift","bend","split"]:
		var cap := Guard.Legacy.capability(book,"C2",op)
		error(cap,"controls","C2")
		expect(cap.op==op,"Action-specific issue")
	for op in ["lanes","taper","kinds","remove"]:
		expect(Guard.Legacy.capability(book,"C2",op).ok,"Section tool retained")
	expect(Guard.Legacy.capability(book,"C1","split").ok,"Ordinary host can split")
	var tx := Guard.new(book)
	expect(Book.Nodes.split(tx.stage,"C2",0.5)=="","No legacy destructive split")
	for edit in [{"bend":4.0},{"lift":2.0},{"grade":true},{"moves":[{"x":1,"y":0,"z":0,"t":0.3}]}]:
		tx.stage.data.edits.C2 = edit
		error(tx.commit(),"controls","C2")
		preserved(book,before,"No unguarded deformation")
	tx = Guard.new(book)
	tx.stage.transform_group(["C1","C2"],Vector3(2,1,0),0)
	error(tx.commit(),"controls","C2")
	preserved(book,before,"Anchored pose refused atomically")
	tx = Guard.new(book)
	Book.Nodes.insert(tx.stage,"C2",0.5)
	error(tx.commit(),"controls","C2")
	preserved(book,before,"Parametric node insert")
	groups += 1


func save_gate() -> void:
	var book = fixture()
	var before := snapshot(book)
	var encoded := Guard.encode(book)
	expect(encoded.ok,"Save allowed")
	var file := FileAccess.open("user://guard-plan.json",FileAccess.WRITE)
	file.store_string(encoded.text)
	file.close()
	var saved := FileAccess.get_file_as_string("user://guard-plan.json")
	var reopened := Book.new()
	expect(reopened.load_json(saved),"Disk roundtrip")
	reopened.generate()
	expect(reopened.roads==book.roads,"Saved geometry matches")
	preserved(book,before,"Read-only save")
	var tx := Guard.new(book)
	tx.stage.transform_group(["C1"],Vector3(0,0,8),0)
	var rejected := Guard.encode(tx.stage)
	error(rejected,"join","C2")
	expect(not rejected.has("text") and FileAccess.get_file_as_string("user://guard-plan.json")==saved,"No bad payload, old file intact")
	tx.stage.generate()
	expect(not tx.stage.by_id.has("C2"),"Simulated old-tool dropped road")
	error(Guard.encode(tx.stage),"join","C2")
	tx = Guard.new(book)
	tx.stage.data.extra[1].a.id = "C99"
	error(Guard.encode(tx.stage),"binding","C2")
	tx.stage.data.extra[1].a.id = "C3"
	error(tx.check(),"binding","C2")
	tx = Guard.new(book)
	tx.stage.data.edits.C1 = {"lanes":1}
	error(Guard.encode(tx.stage),"lane","C2")
	preserved(book,before,"Bad save never mutates live")
	groups += 1


func template_hosts() -> void:
	var book := Book.new()
	book.data = Book.fresh("cross")
	book.generate()
	var pick := {"id":"W_E","t":0.25,"lane":3}
	var d := Draft.new()
	d.add_point(book.anchor(pick).p)
	d.bind_end(book,true,pick)
	d.extend_line(30,-1,book)
	d.commit(book)
	var delta := Delta.new()
	delta.apply(book)
	var tx := Guard.new(book)
	tx.stage.data.params.lanes = 2
	error(tx.commit(),"lane","C1")
	tx.stage.data.params.lanes = 3
	tx.stage.data.params.rotation = 40
	var result := tx.commit()
	expect(result.ok and result.base_rebuilt and result.rebuilt==["C1"],"Recompute changed template family")
	compare(book,delta,"Template rotation")
	tx = Guard.new(book)
	tx.stage.transform_group(["W_E"],Vector3(10,2,4),12)
	expect(tx.commit().ok,"Main road pose")
	compare(book,delta,"Main road move")
	tx = Guard.new(book)
	tx.stage.edit("W_E").deleted = true
	error(tx.commit(),"lost","W_E")
	tx = Guard.new(book)
	tx.remove(["W_E"])
	expect(tx.commit().ok,"Authorized removal of template host")
	compare(book,delta,"Main road removal")
	expect(not book.by_id.has("W_E") and not book.by_id.has("C1"),"Host and attachment gone")
	groups += 1

func cuts() -> void:
	var book = arc_book()
	var child := attach(book,"C1",false,1,0.96)
	var delta := Delta.new()
	delta.apply(book)
	var old := snapshot(book)
	var tx := Guard.new(book)
	var plan := Guard.Legacy.capability(book,"C1","split",1)
	expect(plan.ok and plan.mode=="controls","Cut precisely at arc exit")
	var cut := Guard.Legacy.cut_control(tx.stage,"C1",1)
	expect(cut.ok and cut.id=="C3","New editable tail inserted ahead of existing child")
	expect(tx.commit().ok,"Commit lossless split")
	compare(book,delta,"Cut arc/line")
	var merged: PackedVector3Array = book.by_id.C1.points.duplicate()
	merged.append_array(book.by_id.C3.points.slice(1))
	expect(merged==old.by_id.C1.points,"All original arc samples retained")
	expect(book.by_id[child].source=="C3" and book.by_id[child].points[0].distance_to(old.by_id[child].points[0])<0.0001,"Remap child without drift")
	var d := Draft.new()
	expect(d.reopen(book,"C1").ok and d.knots[1].turn==270,"Head arc parameters retained")
	expect(d.reopen(book,"C3").ok and d.knots[1].run==42,"Tail run retained")
	book.undo()
	compare(book,delta,"Undo parameter split")
	expect(book.data==old.data,"Undo restores IDs and dependencies")
	book.undo(true)
	compare(book,delta,"Redo parameter split")
	book = Book.new()
	book.data = Book.fresh("empty")
	d = Draft.new()
	d.add_point(Vector3.ZERO)
	d.add_point(Vector3(50,2,25))
	d.add_point(Vector3(120,5,0))
	d.commit(book)
	book.generate()
	tx = Guard.new(book)
	old = snapshot(book)
	expect(Guard.Legacy.cut_control(tx.stage,"C1",1).ok,"Implicit tangent frozen at smooth split")
	expect(tx.commit().ok,"Editable smooth halves")
	book.generate()
	expect(book.by_id.C1.path_tangents[-1].distance_to(book.by_id.C2.path_tangents[0])<0.0001,"Joint tangent and grade exact")
	book.undo()
	book.generate()
	d = Draft.new()
	d.reopen(book,"C1")
	d.set_handle(1,Vector2(7,3))
	d.commit(book)
	book.generate()
	tx = Guard.new(book)
	old = snapshot(book)
	error(Guard.Legacy.cut_control(tx.stage,"C1",1),"controls","C1")
	expect(tx.stage.data==old.data,"Incompatible handle stays intact")
	preserved(book,old,"Unsafe cut")
	groups += 1

func extra_cases() -> void:
	var book = fixture(false)
	var before := snapshot(book)
	var tx := Guard.new(book)
	tx.stage.by_id.C1.points[0] += Vector3.RIGHT*5
	tx.stage.roads[0].kinds["1"] = "closed"
	preserved(book,before,"Staging frame storage isolated")
	tx = Guard.new(book)
	tx.stage.data.extra[1].a.lane = 0
	tx.stage.edit("C1").kinds = {"1":"closed","2":"shoulder"}
	error(tx.commit(),"lane","C2")
	preserved(book,before,"No through lane left")
	tx = Guard.new(book)
	tx.stage.data.extra.remove_at(1)
	error(Guard.encode(tx.stage),"lost","C2")
	tx = Guard.new(book)
	tx.stage.edit("C3").lanes = 5
	error(Guard.encode(tx.stage),"cache","C3")
	tx = Guard.new(book)
	tx.stage.data.extra[1].path.knots[1].run = -1
	error(tx.commit(),"invalid","")
	preserved(book,before,"Malformed edit")
	var delta := Delta.new()
	delta.apply(book)
	tx = Guard.new(book)
	var cut := Book.Nodes.split(tx.stage,"C3",0.5)
	expect(cut!="" and tx.commit().ok,"Split unrelated sampled road")
	compare(book,delta,"Sampled tail")
	tx = Guard.new(book)
	tx.remove(["C3"])
	expect(tx.commit().ok,"Intentional deletion detaches sampled tail")
	compare(book,delta,"Detached sampled tail")
	expect(book.by_id.has(cut) and book.by_id[cut].source=="","Detached tail survives")
	book = arc_book()
	var p := Draft.parallel(book,"C1",8,false,true)
	book.generate()
	before = snapshot(book)
	tx = Guard.new(book)
	tx.stage.data.extra[0].path.knots[1].radius = 5
	error(tx.commit(),"offset",p.id)
	preserved(book,before,"No folded dependent")
	error(Guard.Legacy.capability(book,"C1","split",1),"controls","C1")
	tx = Guard.new(book)
	tx.stage.transform_group(["C1"],Vector3(1,3,6),-22)
	expect(tx.commit().ok,"Arc with parallel converts safely")
	book.generate()
	expect(Guard.encode(book).ok,"Converted parent with parallel reloads")
	book = Book.new()
	book.data = Book.fresh("empty")
	legacy(book,Vector3.ZERO)
	legacy(book,Vector3(220,0,0))
	book.generate()
	var d := Draft.new()
	d.add_point(Vector3(140,0,30))
	d.add_point(Vector3(230,0,5))
	d.bind_end(book,false,{"id":"C2","t":0.3,"lane":2})
	var blocked := d.commit(book)
	expect(not blocked.ok and blocked.code=="mouth_host","Reject unsafe destination-only stroke")
	expect(Archive.restore(book,"destination").ok,"Open historical destination-only connection")
	book.generate()
	tx = Guard.new(book)
	tx.stage.edit("C2").lanes = 1
	var bad := tx.commit()
	error(bad,"lane","C3")
	expect(bad.side=="b" and bad.parent=="C2","Target identified")
	groups += 1
