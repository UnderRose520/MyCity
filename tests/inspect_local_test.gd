extends SceneTree

const Inspect = preload("res://core/inspect.gd")
const Layout = preload("res://core/layout.gd")
const Section = preload("res://core/section.gd")
const Lang = preload("res://core/i18n.gd")
const Book = preload("res://core/blueprint.gd")
const Network = preload("res://core/network_delta.gd")

var audit := Inspect.new()
var passed := 0
var failed := 0
var comparisons := 0


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		if failed <= 4:
			push_error(label)


func road(id: String, points: Array, role := "custom", entry := "", exit := "") -> Dictionary:
	return {"id":id, "name":id, "points":PackedVector3Array(points),
		"lanes":1, "role":role, "from":entry, "to":exit}


func verify(roads: Array, dirty: Dictionary, label: String, reset := false) -> Dictionary:
	var result := audit.rebuild(roads) if reset else audit.update_local(roads,dirty)
	var reference := Inspect.analyze(roads)
	comparisons += 1
	# Compare positions, issue ordering, translated names, ports, route IDs,
	# minimum clearance, maximum grade and total length without rounding.
	for field in reference:
		if result.get(field) != reference[field]:
			print(label," ",field,": ",result.get(field)," expected ",reference[field])
		check(result.get(field) == reference[field],label + " " + field)
	return result


func movement() -> void:
	verify([],{},"cold start")
	var west := road("west",[Vector3(-140,0,0),Vector3(-60,0,0)])
	var east := road("east",[Vector3(60,0,0),Vector3(140,0,0)])
	var fly := road("fly",[Vector3(100,7,-50),Vector3(100,7,50)])
	var move := road("move",[Vector3(-100,0,-50),Vector3(-100,0,50)])
	var roads := [west,move,east,fly]
	var first := verify(roads,{},"two separate crossings",true)
	check(first.issues.size()==1 and first.issues[0].other=="west","initial conflict")
	move.points = PackedVector3Array([Vector3(100,3,-50),Vector3(100,3,50)])
	var now := verify(roads,{"move":true},"move into another column")
	check(now.issues.size()==2 and now.clearance==3.0,"two new conflicts")
	check(audit.stats.reused_hits==1 and audit.stats.rebuilt==1,"clear crossing retained")
	check(now.issues[0].other=="move" and now.issues[1].other=="move","old conflict gone")
	roads.erase(move)
	now = verify(roads,{"move":true},"remove")
	check(now.issues.is_empty() and now.clearance==7.0,"safe clearance recovered")
	check(audit.stats.checked==0,"deletion needs no fresh geometry")
	roads.insert(0,move)
	verify(roads,{"move":true},"insert at front")
	roads.reverse()
	verify(roads,{},"reordered roads")
	check(audit.stats.full,"order reversal rebuild")
	move.points = PackedVector3Array([Vector3.ZERO])
	verify(roads,{"move":true},"lost endpoint")
	move.points = PackedVector3Array([Vector3(-50,0,0),Vector3(50,0,0),Vector3(0,0,-50),Vector3(0,0,50)])
	verify(roads,{"move":true},"self intersection")
	roads[0] = road(roads[0].id,[Vector3(0,-1,0),Vector3(0,25,15)])
	var broken := verify(roads,{},"identity change with same ID")
	broken.issues[0].text = "external mutation"
	verify(roads,{},"fresh warning dictionaries")
	check(audit.stats.rebuilt==0 and audit.stats.candidates==0,"no-op reuses cache")
	var language := Lang.code
	Lang.code = "en" if language=="zh" else "zh"
	roads[0].name = "Renamed"
	verify(roads,{},"language change")
	check(audit.stats.rebuilt==0 and audit.stats.checked==0,"locale reuses geometry")
	Lang.code = language
	verify(roads,{},"language restore")
	verify([],{},"clear all")
	check(audit.stats.grid_cells==0 and audit.stats.reused_hits==0,"grid cleared")


func routes() -> void:
	var east := road("east",[Vector3(-80,0,0),Vector3(80,0,0)],"main","W","E")
	var south := road("south",[Vector3(0,8,-80),Vector3(0,8,80)],"main","N","S")
	var turn := road("turn",[Vector3(-40,0,0),Vector3(-30,0,0),Vector3(0,8,30),Vector3(0,8,40)])
	turn.merge({"source":"east","target":"south","source_t":0.25,"target_t":0.75,
		"source_lane":1,"target_lane":1})
	var roads := [turn,east,south]
	var data := verify(roads,{},"manual link",true)
	check(data.route_ids.get("W>S")=="turn","connected through turn")
	east.kinds = {"1":"closed"}
	data = verify(roads,{"east":true},"host closed")
	check(data.routes==["N>S"],"closure removed two directions")
	east.kinds = {}
	east.points[0].y = 5
	turn.points[0].y = 3.75
	data = verify(roads,{"east":true,"turn":true},"dependent movement")
	check("W>S" in data.routes,"ramp follows host")
	roads.erase(south)
	data = verify(roads,{"south":true},"missing destination")
	check(not "W>S" in data.routes,"route removed")
	roads.append(south)
	verify(roads,{"south":true},"restore destination")
	# A new earlier host can change the join exemption between two untouched
	# roads. Detaching it must also restore the prior branch/host pairing.
	turn.role = "ramp"
	turn.from = "W"
	turn.to = "S"
	verify(roads,{"turn":true},"template movement")
	var twin := east.duplicate(true)
	twin.id = "twin"
	roads.insert(0,twin)
	verify(roads,{"twin":true},"switch host")
	roads.erase(twin)
	verify(roads,{"twin":true},"switch host back")


func messages() -> void:
	var original := Lang.code
	Lang.code = "zh"
	var book := Book.new()
	book.data = Book.fresh("cross")
	var network := Network.new()
	var a := {"id":"","t":0.0,"lane":0,"x":-30.0,"y":0.0,"z":0.0}
	var b := {"id":"","t":0.0,"lane":0,"x":30.0,"y":0.0,"z":0.0}
	var id := book.add_link({"a":a,"b":b,"bend":0.0,"lift":0.0,"lanes":2})
	book.edit(id).kinds = {"1":"closed","2":"shoulder"}
	network.apply(book)
	var initial := verify(book.roads,{},"Chinese network",true)
	check(initial.issues.any(func(i):return "自绘道路" in i.text and "无可通行车道" in i.text),"Chinese blockage")
	for code in ["en","zh"]:
		Lang.code = code
		network.relabel(book)
		var data := verify(book.roads,{},"network labels "+code)
		check(audit.stats.checked==0 and audit.stats.reused_hits>0,"preserve spatial contact cache")
		if code=="en":
			check(data.issues.any(func(i):return "Custom road" in i.text and "No lanes open" in i.text),"English blockage")
			check(data.issues.any(func(i):return "Overlaps" in i.text and "Mainline" in i.text),"English host name")
		else:
			check(data==initial,"round trip recovers original messages and positions")
	Lang.code = original


func generated() -> void:
	for kind in ["clover","stack","trumpet","turbine","cross"]:
		var roads := Layout.generate(kind,{"angle":75,"rotation":26,"lanes":4,"scale":0.85})
		verify(roads,{},kind,true)
		var changes := {}
		for index in [0,roads.size()-1]:
			var r: Dictionary = roads[index]
			var points: PackedVector3Array = r.points.duplicate()
			for i in points.size():
				points[i].y = 0
			r.points = points
			Section.apply(r,{"taper":{"start":5,"end":90,"fade":10,"lanes":6}})
			changes[r.id] = true
			verify(roads,changes,kind+" widen and lower")
		var gone: Dictionary = roads.pop_front()
		verify(roads,{gone.id:true},kind+" missing mainline")


func mixed() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 416379
	var roads := []
	for i in 18:
		roads.append(road("R"+str(i),[Vector3(-40,i%6,0),Vector3(40,i%6,0)]))
	verify(roads,{},"initial stack",true)
	for step in 60:
		var changed := {}
		for k in 1+step%3:
			var index := rng.randi_range(0,roads.size()-1)
			var r: Dictionary = roads[index]
			var points := PackedVector3Array()
			for i in 4:
				points.append(Vector3(rng.randi_range(-80,80),rng.randi_range(-1,12),rng.randi_range(-80,80)))
			r.points = points
			r.lanes = rng.randi_range(1,6)
			changed[r.id] = true
		verify(roads,changed,"mixed %d"%step)


func sparse() -> void:
	var roads := []
	for i in 144:
		var pts := []
		for j in 101:
			pts.append(Vector3((i%3)*350+j*3,0,floori(i/3.0)*24))
		var r := road("C"+str(i),pts)
		r.lanes = 2
		roads.append(r)
	verify(roads,{},"sparse baseline",true)
	var full := audit.stats
	roads[73].points[50].y += 1.0
	verify(roads,{"C73":true},"sparse local")
	var local := audit.stats
	check(local.rebuilt==1 and local.checked<=3,"sparse neighbourhood")
	check(local.segments < full.segments/10 and local.candidates < full.candidates/10,"sparse pruning")
	print("sparse full ",full," local ",local)


func _initialize() -> void:
	movement()
	routes()
	messages()
	generated()
	mixed()
	sparse()
	print("inspect_local_test comparisons=",comparisons," passed=",passed," failed=",failed)
	quit(int(failed>0))
