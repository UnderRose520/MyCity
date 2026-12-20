extends SceneTree
## Former two-arc failure reduced to a public Draft, without the ramp planner.
const Book = preload("res://core/blueprint.gd")
const Draft = preload("res://core/road_draft.gd")
const Guard = preload("res://core/road_guard.gd")
var passed := 0
var failed := 0

func check(ok:bool, why:String):
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(why)

func free_end(p:Vector3) -> Dictionary:
	return {"id":"","x":p.x,"y":p.y,"z":p.z,"lane":0,"t":0.0}

func host(book, a:Vector3, b:Vector3) -> String:
	var id = book.add_link({"a":free_end(a),"b":free_end(b),"lanes":2,"lift":0.0,"bend":0.0})
	book.generate()
	return id

func number(v:float) -> float:
	return JSON.parse_string(JSON.stringify(v,"",true,true))

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var book := Book.new()
	book.data = Book.fresh("empty")
	var first := host(book,Vector3(-268.94733,0,9.141653),Vector3(268.94733,0,9.141653))
	var last := host(book,Vector3(-6.1000366,9,-265.89725),Vector3(-6.1000366,9,271.9976))
	var d := Draft.new()
	var radius := 34.10396701512754
	var bytes := PackedByteArray([0xc1,0xf8,0x10,0x2d,0xb5,0x7f,0x46,0x40])
	var turn := bytes.decode_double(0)
	check(turn!=number(turn),"Fixture must reproduce full-precision JSON drift")
	var pick := {"id":first,"lane":2,"t":0.5-150.0/537.894653320313}
	var initial := pick.duplicate()
	d.add_point(Vector3.ZERO)
	check(d.bind_end(book,true,pick).ok and pick==initial,"Caller pick retained")
	check(d._start.t==number(d._start.t),"Stable station")
	var raw := {"a":pick,"b":free_end(Vector3.ZERO)}
	check(Book.new_link_spec(raw).a.t==number(pick.t) and pick==initial,"Plain link station with no source edit")
	check(d.bind_end(book,true,{"id":first,"lane":2,"t":0.22113513946533203}).ok,"Start")
	check(d.add_arc(radius,45.00228595051645).ok and d.set_height(1,0,0.0).ok,"First arc")
	check(d.extend_line(152.73536682128906,9,book).ok and d.set_height(2,9,0.0).ok,"Rising tangent")
	check(d.add_arc(radius,turn).ok,"Second arc")
	check(d.bind_end(book,false,{"id":last,"lane":2,"t":0.778864860534668}).ok,"End")
	var plan := d.preview(book)
	check(plan.ok and plan.get("mouths",[]).size()==2,"Two real openings "+str(plan.get("code")))
	var result := d.commit(book)
	check(result.ok,"Commit "+str(result.get("code")))
	if result.ok:
		book.generate()
		var saved := Guard.encode(book)
		print("first save=",saved.get("code","ok")," samples=",plan.points.size())
		check(saved.ok and plan.points==book.roads.back().points,"Save exactly the preview")
		check(book.data.extra[-1].path.knots[-1].turn==number(turn),"Stable new arc")
		var roads := book.roads.duplicate(true)
		check(book.undo() and book.undo(true),"Undo and redo")
		book.generate()
		check(book.roads==roads,"Undo roundtrip")
		for i in 5:
			if not saved.ok:break
			var reopened := Book.new()
			check(reopened.load_json(saved.text),"Reload")
			reopened.generate()
			check(reopened.roads==roads,"No change to samples or tangents")
			saved=Guard.encode(reopened)
			check(saved.ok,"Resave")
		var edit := Draft.new()
		check(edit.reopen(book,result.id).ok,"Open controls")
		check(edit.set_arc(3,turn,turn).ok and edit.knots[3].turn==number(turn) and edit.knots[3].radius==number(turn),"Edited arc")
		check(edit.set_run(2,turn).ok and edit.knots[2].run==number(turn),"Edited tangent")
		check(book.roads==roads,"Draft did not touch the book")
		# Simulate old data. Reopen must not normalize or silently resample it.
		book.data.extra[-1].path.knots[-1].turn=turn
		book.generate()
		check(edit.reopen(book,result.id).ok and edit.knots[-1].turn==turn,"Old scalar preserved")
		var stale := Guard.encode(book)
		check(not stale.ok and stale.code=="cache" and not stale.has("text"),"Unsafe cache still fails")
	var elbow := Draft.new()
	for p in [Vector3.ZERO,Vector3(100,0,0),Vector3(100,0,100)]:
		elbow.add_point(p,"line")
	check(elbow.set_round(1,turn).ok and elbow.knots[1].round==number(turn),"Rounded corner")
	check(elbow.extend_line(turn).ok and elbow.knots[-1].run==number(turn),"New tangent")
	print("curve_precision_test passed=",passed," failed=",failed)
	quit(int(failed!=0))
