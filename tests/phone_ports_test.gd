extends SceneTree
## Offline validation of the blueprint saved through the public Android UI.
## Never loaded by the editor or by any touch replay.
const Book=preload("res://core/blueprint.gd")
const Guard=preload("res://core/road_guard.gd")
const Inspect=preload("res://core/inspect.gd")
const Trace=preload("res://core/passage_trace.gd")
var failed:=0
var passed:=0

func check(ok:bool, note:String)->bool:
	if ok:passed+=1
	else:
		failed+=1
		push_error(note)
	return ok

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	review()
	print("phone_ports_test passed=",passed," failed=",failed)
	quit(mini(failed,1))

func review():
	var path="res://build/P1E/phone/public-drawing.json"
	if not FileAccess.file_exists(path):path="res://.local/qa/p1e/phone/public-drawing.json"
	if not check(FileAccess.file_exists(path),"Missing public capture"):return
	var book=Book.new()
	if not check(book.load_json(FileAccess.get_file_as_string(path)),"Load saved plan"):return
	book.generate()
	var config=book.data.get("passage",{})
	if not check(book.data.kind=="empty" and book.roads.size()==5 and config.get("ports",[]).size()==4,"Four approaches and one connector"):return
	var report=Inspect.analyze(book.roads,config)
	check(report.mode=="manual" and report.required==12 and report.reachable==5 and not report.complete,"Manual count")
	check(report.problems.is_empty() and report.issues.is_empty(),"Geometry and pairing")
	check(report.grade<=10 and report.clearance>=6,"Grade and surface clearance")
	var trace=Trace.new()
	trace.bind(book.by_id,report,config)
	var result=trace.audit_four()
	check(result.verified==5 and result.counts.straight==4 and result.counts.right==1,"Turn distribution")
	var turns=result.traces.values().filter(func(item):return item.ok and item.turn=="right")
	if not check(turns.size()==1,"One right turn"):return
	var turn=turns[0]
	check("%.1f"%turn.length=="325.7","Length shown on device")
	check(turn.segments.map(func(part):return part.lane)==[2,1,2],"Lane sequence shown on device")
	check(turn.joints.size()==2,"Two joints")
	for joint in turn.joints:
		check(joint.code.is_empty() and joint.gap<=Book.Center.JOIN_EPS and joint.dot>0.99,"Measured lane joint")
	var saved=Guard.encode(book)
	var copy=Book.new()
	if not check(saved.ok and copy.load_json(saved.get("text","")),"Protected save"):return
	copy.generate()
	check(Inspect.analyze(copy.roads,copy.data.passage)==report,"Same audit after re-encoding")
	print("offline ",JSON.stringify({"sha256":FileAccess.get_sha256(path),"route":report.paths[turn.key],"joints":turn.joints,
		"length_m":turn.length,"turn":turn.turn,"counts":result.counts,"max_grade_percent":report.grade,"clearance_m":report.clearance,"issues":report.issues}))
