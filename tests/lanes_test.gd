extends SceneTree

const Inspect = preload("res://core/inspect.gd")
const Layout = preload("res://core/layout.gd")
const Book = preload("res://core/blueprint.gd")
var passed := 0
var failed := 0


func check(ok: bool, description: String) -> void:
	if ok:
		passed += 1
	else:
		push_error(description)
		failed += 1


func road(id: String, pts: Array, lanes := 1, entry := "", exit := "") -> Dictionary:
	return {"id":id, "name":id, "points":PackedVector3Array(pts), "lanes":lanes, "role":"main" if entry else "custom", "from":entry, "to":exit}


func _initialize() -> void:
	# With one lane centred on Z=0, adding two lanes to the right moves
	# the right edge from Z=2.8 to Z=10.0. Left edge remains Z=-2.8.
	var main := road("A",[Vector3(-80,0,0),Vector3.ZERO,Vector3(80,0,0)],1,"W","E")
	var other := road("B",[Vector3(-80,0,11),Vector3(80,0,11)])
	check(Inspect.analyze([main,other]).issues.is_empty(),"Constant shoulder clears adjacent road")
	main.widths = PackedFloat32Array([1,3,1])
	check(Inspect.analyze([main,other]).issues.size()==1,"Right-side taper overlaps adjacent road")
	other.points = PackedVector3Array([Vector3(-80,0,-7),Vector3(80,0,-7)])
	check(Inspect.analyze([main,other]).issues.is_empty(),"Left edge does not move")
	other.points = PackedVector3Array([Vector3(80,0,11),Vector3(40,0,11)])
	check(Inspect.analyze([main,other]).issues.is_empty(),"Narrow end of taper clears adjacent road")
	var south := road("B",[Vector3(0,9,-80), Vector3(0,9,80)],1,"N","S")
	var turn := road("C1",[Vector3(0,0,7.2),Vector3(5,0,7.2),Vector3(0,9,30),Vector3(0,9,40)])
	turn.merge({"source":"A","source_t":0.5,"source_lane":3,"target":"B","target_t":0.75,"target_lane":1})
	check("W>S" in Inspect.analyze([main,south,turn]).routes,"Add connector on widened third lane")
	main.kinds = {"3":"closed"}
	var report := Inspect.analyze([main,south,turn])
	check(not "W>S" in report.routes and "W>E" in report.routes,"Closed anchor blocks branch only")
	check(report.issues.any(func(i):return "封闭" in i.text and i.id=="C1"),"Closed anchor reports lane type")
	main.kinds = {"3":"shoulder"}
	check(not "W>S" in Inspect.analyze([main,south,turn]).routes,"Shoulder not drivable")
	main.kinds = {"3":"bus"}
	check("W>S" in Inspect.analyze([main,south,turn]).routes,"Bus lane drivable")
	main.widths = PackedFloat32Array([1,2.65,1])
	check(not "W>S" in Inspect.analyze([main,south,turn]).routes,"Partial lane is not drivable")
	main.kinds = {"1":"closed"}
	main.widths = PackedFloat32Array([3,3,1])
	report = Inspect.analyze([main,south,turn])
	check("W>S" in report.routes and not "W>E" in report.routes,"Exit ahead of pinch point still reachable")
	main.widths = PackedFloat32Array([1,3,3])
	check(not "W>S" in Inspect.analyze([main,south,turn]).routes,"Pinch point before exit blocks access")
	main.widths = PackedFloat32Array([3,1,3])
	check(not "W>E" in Inspect.analyze([main]).routes,"Broken middle lane prevents through traffic")
	var inter := Layout.generate("clover",{})
	for r in inter:
		if r.id == "W_E":
			r.kinds = {"3":"closed"}
	report = Inspect.analyze(inter)
	check(report.reachable==8 and "W>E" in report.routes,"Closing outside lane affects only four dependent turns")
	check(report.issues.size()==4 and report.issues.all(func(i):return "封闭" in i.text),"No spurious overlap warnings on closed anchors")
	var a := road("A",[Vector3(-50,0,0),Vector3(-30,0,0)],2,"W","E")
	var b := road("B",[Vector3(0,0,0),Vector3(50,0,0)],2,"N","S")
	var head := road("head",[Vector3(-30,0,0),Vector3(-15,0,0)],2)
	var tail := road("tail",[Vector3(-15,0,0),Vector3(0,0,0)],2)
	head.merge({"source":"A","source_lane":0,"source_t":1.0})
	tail.merge({"source":"head","source_lane":0,"source_t":1.0,"target":"B","target_lane":0,"target_t":0.0})
	head.kinds = {"1":"closed"}
	check("W>S" in Inspect.analyze([a,b,head,tail]).routes,"Cut with one through lane open")
	tail.kinds = {"2":"closed"}
	check(not "W>S" in Inspect.analyze([a,b,head,tail]).routes,"Cut with no matching through lane")
	tail.kinds.clear()
	head.kinds["2"] = "shoulder"
	check(not "W>S" in Inspect.analyze([a,b,head,tail]).routes,"Cut with all lanes closed")
	check(not "W>S" in Inspect.analyze([a,b,tail]).routes,"Removing cut piece breaks the link")
	test_blueprint()
	print("lanes_test  passed=",passed,"  failed=",failed)
	quit(int(failed > 0))


func test_blueprint() -> void:
	var book := Book.new()
	book.data = Book.fresh("cross")
	var entry := {"id":"W_E","t":0.17,"lane":4,"x":0.0,"y":0.0,"z":0.0}
	var exit := {"id":"N_S","t":0.83,"lane":3,"x":0.0,"y":0.0,"z":0.0}
	book.edit("W_E").taper = {"start":5.0,"end":26.0,"lanes":4,"fade":22.0}
	var id := book.add_link({"a":entry,"b":exit,"bend":0.0,"lift":0.0,"lanes":1})
	book.generate()
	var report := Inspect.analyze(book.roads)
	check("W>S" in report.routes and report.issues.is_empty(),"Blueprint tapered anchor " + str(report.issues))
	book.edit("W_E").kinds = {"4":"shoulder"}
	book.generate()
	report = Inspect.analyze(book.roads)
	check(not "W>S" in report.routes and report.issues.any(func(i):return i.id == id and "应急" in i.text),"Blueprint closes auxiliary lane")
	book.edit("W_E").kinds = {"4":"bus"}
	book.generate()
	check("W>S" in Inspect.analyze(book.roads).routes,"Bus-only tapered lane")
	var tail := Book.Nodes.split(book,id,0.47)
	book.generate()
	report = Inspect.analyze(book.roads)
	check("W>S" in report.routes and report.route_ids.get("W>S")==tail,"Tapered branch cut remains connected")
	book.edit(tail).kinds = {"1":"closed"}
	book.generate()
	check(not "W>S" in Inspect.analyze(book.roads).routes,"Closed downstream section")
	var other := Book.new()
	other.data = Book.fresh("empty")
	var start := {"id":"","t":0.0,"lane":0,"x":0.0,"y":0.0,"z":0.0}
	var finish := {"id":"","t":0.0,"lane":0,"x":220.0,"y":0.0,"z":0.0}
	var base := other.add_link({"a":start,"b":finish,"bend":0.0,"lift":0.0,"lanes":4})
	other.generate()
	other.split_tail(base,2)
	other.edit(base).kinds = {"1":"closed","2":"shoulder"}
	other.generate()
	report = Inspect.analyze(other.roads)
	check(report.issues.size()==1 and report.issues[0].id=="C2","Blocked group isolated to left side of fork " + str(report.issues))
