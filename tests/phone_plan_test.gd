extends SceneTree
## Offline audit only. These two files came from public touch operations on
## the Xiaomi 15. Never use the captures to populate a build or UI replay.
const Book = preload("res://core/blueprint.gd")
const Draft = preload("res://core/road_draft.gd")
const Guard = preload("res://core/road_guard.gd")
const Inspect = preload("res://core/inspect.gd")
var passed := 0
var failed := 0
var reviewed := 0


func check(ok: bool, label: String) -> bool:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)
	return ok


func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		printerr("Requires isolated APPDATA under .local/qa/")
		quit(2)
		return
	review(58,"442.9","152f1d5a806aa7702d5b5bfca741344aa9b5fc95b44acf5d5f21189a421a370e")
	review(50,"404.1","b15943f091549dd86c24da7b8a1fc6f1fb0f7cd620c23996016ec0d8453c6427")
	check(reviewed==2,"Both original device saves must be reviewed")
	print("phone_plan_test passed=",passed," failed=",failed," reviewed=",reviewed)
	quit(0 if failed==0 else 1)


func review(radius: int, shown_length: String, expected_hash: String) -> void:
	var file := "plan-%d.json"%radius
	var path := "res://.local/qa/p1d/phone/"+file
	if not FileAccess.file_exists(path):
		path = "res://build/P1D/phone/"+file
	if not check(FileAccess.file_exists(path),file+" missing original capture"):
		return
	if not check(FileAccess.get_sha256(path)==expected_hash,file+" SHA256 mismatch"):
		return
	var book = Book.new()
	if not check(book.load_json(FileAccess.get_file_as_string(path)),file+" load"):
		return
	book.generate()
	if not check(book.data.kind=="empty" and book.roads.size()==3 and book.by_id.has_all(["C1","C2","C3"]),file+" hand-drawn roads"):
		return
	var state := [book.data,book.roads,book.by_id,book.past,book.future].duplicate(true)
	var road: Dictionary = book.by_id.C3
	var draft = Draft.new()
	if not check(draft.reopen(book,"C3").ok,file+" reopen"):
		return
	var preview: Dictionary = draft.preview(book)
	if not check(preview.ok,file+" preview "+str(preview.get("code",""))):
		return
	if not check(preview.arcs.size()==1 and draft.knots.size()==4,file+" retained curve controls"):
		return
	var arc: Dictionary = preview.arcs[0]
	check(arc.radius==radius and absf(arc.turn-270.0)<0.001 and draft.knots[2].get("run",0)==35,file+" arc and extension")
	check(road.lanes==1 and road.source=="C1" and road.target=="C2" and road.source_lane==2 and road.target_lane==1,file+" lane IDs")
	check(preview.spec.a.get("lane_frame",0)==1 and preview.spec.b.get("lane_frame",0)==1,file+" physical lane anchors")
	check(road.points==preview.points and road.path_tangents==preview.tangents,file+" exact preview samples and tangents")
	var joints := []
	for entry in [true,false]:
		var host: Dictionary = book.by_id.C1 if entry else book.by_id.C2
		var lane := 2 if entry else 1
		var t: float = road.source_t if entry else road.target_t
		var idx := 0 if entry else -1
		var frame := Book.frame(host,t,lane)
		var joint := Book.Center.pair(host,t,lane,road,1,entry)
		if not check(joint.code=="",file+" "+host.id+" "+joint.code):
			return
		var dot: float = road.path_tangents[idx].dot(frame.d)
		check(joint.gap<0.001 and road.points[idx].distance_to(frame.p)<0.001,file+" "+host.id+" lane gap")
		check(dot>0.9999 and joint.dot>0.999,file+" "+host.id+" heading")
		joints.append({"host":host.id,"lane":lane,"station":t,"gap_m":joint.gap,"physical_dot":joint.dot,"tangent_dot":dot})
	var length_m := 0.0
	var peak := 0.0
	var pts: PackedVector3Array = road.points
	for i in range(1,pts.size()):
		var delta := pts[i]-pts[i-1]
		var run := Vector2(delta.x,delta.z).length()
		if not check(run>0.0001 and delta.y>=-0.0001,file+" degenerate span or descent "+str(i)):
			return
		length_m += delta.length()
		peak = maxf(peak,100.0*absf(delta.y)/run)
	check(absf(pts[-1].y-pts[0].y-9.0)<0.001,file+" total rise")
	check(absf(length_m-preview.length)<0.001 and "%.1f"%length_m==shown_length,file+" screen length")
	check(peak<10.0 and preview.max_grade<10.0,file+" slope")
	var audit := Inspect.analyze(book.roads)
	check(audit.issues.is_empty() and audit.clearance>=6.0,file+" full conflict audit "+str(audit))
	var encoded := Guard.encode(book)
	if not check(encoded.ok,file+" encode "+str(encoded.get("code",""))):
		return
	var copy = Book.new()
	if not check(copy.load_json(encoded.text),file+" in-memory round trip"):
		return
	copy.generate()
	check(copy.by_id.keys()==book.by_id.keys() and Inspect.analyze(copy.roads)==audit,file+" reloaded roads and audit")
	for id in book.by_id:
		var out: Dictionary = copy.by_id.get(id,{})
		check(out.get("points")==book.by_id[id].points and out.get("path_tangents")==book.by_id[id].path_tangents,file+" "+id+" geometry after encode")
	check(state==[book.data,book.roads,book.by_id,book.past,book.future],file+" original book and history unchanged")
	check(FileAccess.get_sha256(path)==expected_hash,file+" original bytes unchanged")
	print("PHONE_PLAN ",JSON.stringify({"file":file,"sha256":expected_hash,"radius_m":arc.radius,"turn_deg":arc.turn,
		"length_m":length_m,"samples":pts.size(),"grade_percent":preview.max_grade,"sample_grade_percent":peak,
		"joints":joints,"audit":audit,"restored_points":road.points==preview.points,"guard_encode":encoded.ok}))
	reviewed += 1
