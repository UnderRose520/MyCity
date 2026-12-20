extends SceneTree

const Nodes = preload("res://core/nodes.gd")
const Book = preload("res://core/blueprint.gd")
const Inspect = preload("res://core/inspect.gd")
var passed := 0
var failed := 0

func check(ok:bool, message:String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(message)


func point(x:float,z:float,id:String="",t:float=0.0,lane:int=0) -> Dictionary:
	return {"x":x,"y":0.0,"z":z,"id":id,"t":t,"lane":lane}


func link(a:Dictionary,b:Dictionary,lanes:int=1) -> Dictionary:
	return {"a":a,"b":b,"lanes":lanes,"bend":0.0,"lift":0.0}


func matching(a:PackedVector3Array,b:PackedVector3Array) -> bool:
	if a.size()!=b.size(): return false
	for i in a.size():
		if a[i].distance_to(b[i])>0.001:
			return false
	return true


func _initialize() -> void:
	test_nodes()
	test_stations()
	test_fork()
	test_movement()
	test_pose()
	test_data()
	print("nodes_test passed=",passed," failed=",failed)
	quit(1 if failed else 0)


func test_nodes() -> void:
	var b := Book.new()
	b.data = Book.fresh("empty")
	var id := b.add_link(link(point(0,0),point(300,0)))
	b.generate()
	var raw:PackedVector3Array = b.by_id[id].points
	check(not Nodes.insert(b,id,0.0) and not Nodes.insert(b,id,1.0),"Endpoints fixed")
	check(not Nodes.insert(b,"bad",0.5) and not Nodes.erase(b,"bad",0.5),"Unknown ids")
	for t in [0.75,0.25,0.5]:
		check(Nodes.insert(b,id,t),"Insert " +str(t))
	check(not Nodes.insert(b,id,0.5),"Reject duplicate")
	var nodes:Array = b.edit(id).nodes
	check(Nodes.valid_nodes(nodes),"Node order")
	nodes[1].z = 34.0
	nodes[1].y = 6.0
	var moved := Nodes.deform(raw,nodes)
	check(moved[0]==raw[0] and moved[-1]==raw[-1],"Fixed endpoints")
	check(moved[15]==raw[15] and moved[-15]==raw[-15],"Local span only")
	check(moved[50].distance_to(raw[50]+Vector3(0,6,34))<0.001,"Exact handle drag")
	check(Nodes.insert(b,id,0.37),"Split shaped span")
	check(matching(moved,Nodes.deform(raw,nodes)),"Hermite subdivision preserves geometry")
	check(Nodes.erase(b,id,0.375) and nodes.size()==3,"Remove nearest")
	check(matching(moved,Nodes.deform(raw,nodes)),"Deletion restores span")
	b.generate()
	check(matching(b.by_id[id].points,moved),"Nodes applied by blueprint")
	var reload := Book.new()
	check(reload.load_json(JSON.stringify(b.data)),"Node JSON round trip")
	reload.generate()
	check(matching(reload.by_id[id].points,moved),"Node geometry on reload")
	check(b.past.is_empty(),"Editor owns checkpoints")


func test_stations() -> void:
	var book := Book.new()
	book.data = Book.fresh("empty")
	var id := book.add_link(link(point(-150,0),point(150,0),2))
	book.edit(id).kinds = {"1":"bus"}
	book.generate()
	Nodes.insert(book,id,0.25)
	Nodes.insert(book,id,0.75)
	book.edit(id).nodes[0].y = 4.0
	book.edit(id).nodes[1].z = 9.0
	var child_ids := []
	for t in [0.2,0.431,0.433,0.435,0.8]:
		child_ids.append(book.add_link(link(point(0,0,id,t),point(0,80))))
	var back := book.add_link(link(point(300,120),point(0,0,id,0.789)))
	book.generate()
	var before:PackedVector3Array = book.by_id[id].points
	var original_anchors := {}
	for child in child_ids:
		original_anchors[child] = book.by_id[child].points[0]
	original_anchors[back] = book.by_id[back].points[-1]
	check(Nodes.split(book,id,0.0).is_empty(),"Cannot split at start")
	check(Nodes.split(book,id,0.999).is_empty(),"Reject too short")
	book.checkpoint()
	var tail := Nodes.split(book,id,0.433)
	check(tail=="C8","Stable id with dependencies")
	if tail.is_empty(): return
	check(book.past.size()==1 and not book.by_id.has(tail),"No implicit rebuild or checkpoint")
	book.generate()
	check(book.by_id[tail].source==id and book.by_id[tail].source_t==1,"Link to first half")
	check(book.by_id[tail].points[0]==book.by_id[id].points[-1],"Coincident cut faces")
	check(book.by_id[id].points[-1].distance_to(before[43].lerp(before[44],0.3))<0.001,"Fractional cut")
	check(book.data.edits[id].nodes.size()==1 and book.data.edits[tail].nodes.size()==1,"Retain handles")
	check(book.data.edits[id].kinds==book.data.edits[tail].kinds,"Preserve lane metadata")
	var reunited:PackedVector3Array = book.by_id[id].points.slice(0,-1)
	reunited.append_array(book.by_id[tail].points.slice(1))
	check(matching(reunited,before),"Bake offsets once")
	for child in child_ids:
		check(book.by_id[child].points[0].distance_to(original_anchors[child])<0.001,"Remap start "+child)
	check(book.by_id[back].points[-1].distance_to(original_anchors[back])<0.001,"Remap finish")
	var reload := Book.new()
	check(reload.load_json(JSON.stringify(book.data)),"Cut reload")
	reload.generate()
	check(matching(book.by_id[tail].points,reload.by_id[tail].points),"Second section on load")
	check(book.undo(),"Undo cut")
	book.generate()
	check(not book.by_id.has(tail) and matching(book.by_id[id].points,before),"Restore original")
	check(book.undo(true),"Redo cut")
	book.generate()
	check(book.by_id.has(tail) and book.by_id[back].target==tail,"Restore target")
	var mid := Nodes.split(book,id,0.5)
	book.generate()
	check(not mid.is_empty() and book.by_id[tail].source==mid,"Repeated cuts reconnect")
	book.remove(id)
	book.generate()
	check(not book.by_id.has(id) and book.by_id.has(mid) and book.by_id.has(tail) and book.by_id[mid].source=="","Independent cut sections after deletion")


func test_fork() -> void:
	var book := Book.new()
	book.data = Book.fresh("empty")
	var id := book.add_link(link(point(0,0),point(180,0),4))
	book.generate()
	book.split_tail(id,2)
	book.generate()
	check(Nodes.split(book,"C2",0.5).is_empty(),"Reject derived fork")
	var tail := Nodes.split(book,id,0.5)
	book.generate()
	check(book.by_id.C2.source==tail and book.by_id.C3.source==tail,"Fork follows tail")
	var parallel := link(point(0,0),point(120,0))
	parallel.parallel = id
	parallel.offset = 22.0
	parallel.reverse = true
	var copy := book.add_link(parallel)
	book.generate()
	check(Nodes.split(book,copy,0.5).is_empty() and Nodes.split(book,id,0.5).is_empty(),"Reject parallel pair")


func test_movement() -> void:
	var b := Book.new()
	b.data = Book.fresh("cross")
	b.generate()
	check(Nodes.split(b,"W_E",0.4).is_empty(),"Template protected")
	var id := b.add_link(link(point(0,0,"W_E",0.17,3),point(0,0,"N_S",0.83,3)))
	b.generate()
	var original := Inspect.analyze(b.roads)
	check(original.reachable==5 and original.issues.is_empty(),"Control")
	var tail := Nodes.split(b,id,0.5)
	b.generate()
	var report := Inspect.analyze(b.roads)
	check(report.reachable==5 and report.issues.is_empty(),"Connected ramp after cut "+str(report.issues))
	check(b.by_id[id].source=="W_E" and b.by_id[tail].target=="N_S","Keep original ends")
	b.data.params.rotation = 12.0
	b.generate()
	check(b.by_id[id].points[0].distance_to(b.frame(b.by_id.W_E,0.17,3).p)<0.01,"Moving source")
	check(b.by_id[tail].points[-1].distance_to(b.frame(b.by_id.N_S,0.83,3).p)<0.01,"Moving target")


func test_pose() -> void:
	var b := Book.new()
	b.data = Book.fresh("empty")
	var id := b.add_link(link(point(0,0),point(228,48)))
	var edit := b.edit(id)
	edit.lanes = 3
	edit.lift = 4.0
	edit.bend = -11.0
	edit.moves = [{"t":0.35,"x":4.0,"y":1.0,"z":-5.0}]
	edit.pose = {"dx":37.0,"dy":12.0,"dz":45.0,"yaw":35.0}
	edit.taper = {"lanes":2,"start":30,"end":80,"fade":20}
	b.generate()
	check(Nodes.split(b,id,0.37).is_empty(),"Refuse a tapered road")
	edit.erase("taper")
	b.generate()
	var line:PackedVector3Array = b.by_id[id].points
	# Exercise the world-space capture independently of the pose UI. Both ends
	# differ from the stored free anchors when the cut is requested.
	for i in line.size():
		line[i] = line[i].rotated(Vector3.UP,0.35)+Vector3(72,8,-23)
	b.by_id[id].points = line
	var original := line.duplicate()
	var cut := 23
	var tail := Nodes.split(b,id,float(cut)/(line.size()-1))
	if tail.is_empty():
		check(false,"Cut posed road")
		return
	b.generate()
	check(b.by_id[id].lanes==3 and b.by_id[tail].lanes==3,"Preserve adjusted lanes")
	check(not b.data.edits.get(id,{}).has("pose") and not b.data.edits.get(tail,{}).has("pose"),"Clear baked pose")
	check(matching(b.by_id[id].points,original.slice(0,cut+1)),"Bake first section")
	check(matching(b.by_id[tail].points,original.slice(cut)),"Bake second section")
	var reload := Book.new()
	check(reload.load_json(JSON.stringify(b.data)),"Pose cut reload")
	reload.generate()
	check(matching(reload.by_id[tail].points,original.slice(cut)),"Baked tail survives save")
	var corrupt := b.data.duplicate(true)
	corrupt.extra[0].samples[1][2] = "invalid"
	check(not reload.load_json(JSON.stringify(corrupt)),"Reject malformed baked geometry")


func test_data() -> void:
	check(not Nodes.valid_nodes([{"t":0.5,"x":0,"y":0,"z":INF}]),"Reject infinity")
	check(not Nodes.valid_nodes([{"t":0.5,"x":0,"y":0,"z":0},{"t":0.3,"x":0,"y":0,"z":0}]),"Reject unordered nodes")
	check(Nodes.valid_samples({}) and Nodes.valid_samples({"samples":[[0,0,0],[1,2,3]]}),"Samples valid")
	for bad in [42,[],[[0,0,0]],[[0,0],[1,2,3]],[[0,0,0],[1,NAN,3]],[[0,0,0],[1,2,"3"]]]:
		check(not Nodes.valid_samples({"samples":bad}),"Reject malformed samples")
