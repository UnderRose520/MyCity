extends SceneTree
## Small topology fixtures only. These crossings deliberately make no claim
## about clearance, feasible construction, gestures or simulated vehicles.
const Book = preload("res://core/blueprint.gd")
const Inspect = preload("res://core/inspect.gd")
const Passage = preload("res://core/custom_passage.gd")
const Ports = preload("res://core/custom_ports.gd")
const Delta = preload("res://core/network_delta.gd")

var passed := 0
var failed := 0
var compared := 0


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)


func free_point(p: Vector3) -> Dictionary:
	return {"id":"","t":0.0,"lane":0,"x":p.x,"y":p.y,"z":p.z}


func anchor(id: String, t: float, lane: int) -> Dictionary:
	return {"id":id,"t":t,"lane":lane,"x":0.0,"y":0.0,"z":0.0}


func add(b, a: Dictionary, z: Dictionary, n := 1) -> String:
	return b.add_link({"a":a,"b":z,"lanes":n,"bend":0.0,"lift":0.0})


func bare(y := 8.0, scale := 1.0, yaw := 0.0):
	var b := Book.new()
	b.data = Book.fresh("empty")
	b.data.serial = 37
	var rot := Basis(Vector3.UP,yaw)
	var offset := Vector3(320,4,-79)
	for turn in 2:
		var h: float = y if turn else 0.0
		var a := rot*Vector3(-150,h,6)*scale+offset
		var z := rot*Vector3(150,h,6)*scale+offset
		var id := add(b,free_point(a),free_point(z),2)
		b.generate()
		b.add_link(b.parallel_spec(b.by_id[id],-12.0*scale,true))
		rot = Basis(Vector3.UP,1.31)*rot
	b.generate()
	return b


func turns(b) -> void:
	# Each member of either pair can join either member of the other.
	# Derive expectations independently from the fixture's construction.
	for i in 4:
		for j in 4:
			if (i>>1) != (j>>1):
				add(b,anchor(b.roads[i].id,0.22,2),anchor(b.roads[j].id,0.78,1))
	b.generate()


func key(a: String, z: String) -> String:
	return "p-"+a+">p-"+z


func assert_code(report: Dictionary, route: String, code: String) -> void:
	var actual: Dictionary = report.failures.get(route,{})
	check(not report.paths.has(route) and actual.get("code") == code,
		route+" expected "+code+" got "+str(actual))
	check(actual.has("id") and actual.has("pos") and actual.has("t"),route+" located")


func basics() -> void:
	var empty := Inspect.analyze([])
	check(not empty.complete and empty.required == 0 and empty.problems[0].code == "insufficient_ports","no vacuous pass")
	for params in [[8,1.0,0.0],[0,0.72,2.53],[10,1.6,-1.15]]:
		var b = bare(params[0],params[1],params[2])
		var data := Inspect.analyze(b.roads)
		var straight := []
		for i in 4:
			straight.append(key(b.roads[i].id,b.roads[i^1].id))
		straight.sort()
		check(data.routes == straight and data.required == 12 and data.reachable == 4,"only four through "+str(data.routes))
		check(data.ports.size() == 4 and data.failures.size() == 8 and not data.complete,"four ports eight missing")
		if params[0] == 0:
			check(not data.issues.is_empty(),"at grade still has geometric warnings")
		if params[1] == 1.0:
			print("bare ports=",data.ports," routes=",data.routes," ",data.reachable,"/",data.required)
		turns(b)
		data = Inspect.analyze(b.roads)
		check(data.complete and data.reachable == 12 and data.required == 12,"all turns "+str(data.failures))
		for i in 4:
			for j in 4:
				if i == j:
					continue
				var src: String = b.roads[i].id
				var dst: String = b.roads[j^1].id
				var code := key(src,b.roads[j].id)
				var path: Array = data.paths.get(code,[])
				if (i^1) == j:
					check(path.size() == 1 and path[0].id == src and data.route_ids[code] == src,"straight witness")
					continue
				check(path.size() == 3 and path[0].id == src and path[2].id == dst,code+" endpoints")
				if path.size() != 3:
					continue
				var ramp: Dictionary = b.by_id[path[1].id]
				check(ramp.source == src and ramp.target == dst and data.route_ids[code] == ramp.id,code+" real ramp")
				check(path[0].lane == 2 and path[1].lane == 1 and path[2].lane == 1,code+" lane witness")
				check(path[0].to_t == 0.22 and path[2].from_t == 0.78 and path.all(func(s): return s.from_t < s.to_t),code+" stations")
		if params[1] == 1.0:
			print("connected ",data.reachable,"/",data.required," paths=",data.paths)
		var reversed: Array = b.roads.duplicate()
		reversed.reverse()
		check(Passage.analyze(reversed) == Passage.analyze(b.roads),"independent of array order")


func manual() -> void:
	var b = bare()
	turns(b)
	var original := Passage.analyze(b.roads)
	var config := Ports.settings(original)
	config.ports[0].id = "海湾"
	config.ports[0].entry_lane = 1
	config.ports[1].exit_lane = 1
	b.checkpoint()
	b.data.passage = config
	var r := Passage.analyze(b.roads,config)
	check(r.mode == "manual" and r.reachable == 10,"pin incoming lane")
	assert_code(r,"海湾>p-C40","lane_mismatch")
	check(r.paths["海湾>p-C38"][0].lane == 1,"pinned lane witness")
	var restored := Book.new()
	var json := JSON.stringify(b.data,"",true,true)
	var saved := FileAccess.open("user://p1e-plan.json",FileAccess.WRITE)
	saved.store_string(json)
	saved.close()
	check(restored.load_json(FileAccess.get_file_as_string("user://p1e-plan.json")),"format 1 reload")
	restored.generate()
	check(Passage.analyze(restored.roads,restored.data.passage) == r,"exact passage after reload")
	check(b.undo() and not b.data.has("passage"),"undo configuration")
	check(b.undo(true) and b.data.passage == config,"redo configuration")
	var auto = bare()
	var pinned := Ports.settings(Passage.analyze(auto.roads))
	var twin: Dictionary = auto.roads[1].duplicate(true)
	twin.id = "alternate"
	auto.roads.append(twin)
	var unsure := Passage.analyze(auto.roads)
	check(not unsure.complete and unsure.problems.any(func(p):return p.code == "ambiguous_port"),"no arbitrary tie")
	check(Passage.analyze(auto.roads,pinned).reachable == 4,"manual correction ignores stub")
	pinned.ports[0].entry = "gone"
	var missing := Passage.analyze(auto.roads,pinned)
	check(not missing.complete and missing.required == 12 and missing.failures["p-C37>p-C38"].code == "missing_port_road","stale config cannot shrink denominator")
	for bad in [null,{"ports":123},{"version":2},{"ports":[{}]},{"ports":[config.ports[0],config.ports[0]]},
			{"ports":[{"id":"a>b","entry":"A","exit":"B"}]},{"ports":[{"id":"a","entry":"A","exit":"B","entry_lane":1.2}]}]:
		var invalid := Passage.analyze(b.roads,bad)
		check(not invalid.complete and invalid.problems[0].code == "invalid_config","invalid port list")


func refresh(audit, roads: Array, dirty: Dictionary, label: String, config = {}) -> Dictionary:
	var local: Dictionary = audit.update_local(roads,dirty,config)
	var ref := Inspect.analyze(roads,config)
	compared += 1
	check(local == ref,"local vs full "+label)
	return local


func incremental() -> void:
	var b = bare()
	var audit := Inspect.new()
	var delta := Delta.new()
	var initial := delta.apply(b)
	var report := refresh(audit,b.roads,initial,"cold")
	check(report.reachable == 4,"cold report")
	var id := add(b,anchor("C37",0.22,2),anchor("C39",0.78,1))
	var code := key("C37","C40")
	var dirty := delta.apply(b)
	report = refresh(audit,b.roads,dirty,"added")
	check(report.reachable == 5 and report.paths[code][1].id == id,"one branch")
	check(audit.stats.rebuilt == 1 and audit.stats.passage.searched == ["p-C37"] and not audit.stats.passage.paired,"only upstream entry searched")
	print("add ",audit.stats.passage)
	var saved := report.duplicate(true)
	report.paths[code].clear()
	report.ports.clear()
	report = refresh(audit,b.roads,{},"reader mutation")
	check(report == saved and audit.stats.passage.reused.size() == 4 and audit.stats.rebuilt == 0,"cache not leaked")
	b.checkpoint()
	b.edit(id).kinds = {"1":"closed"}
	dirty = delta.apply(b)
	report = refresh(audit,b.roads,dirty,"closed")
	assert_code(report,code,"lane_closed")
	check(report.reachable == 4 and audit.stats.passage.reused.size() == 3,"closed spur isolated")
	print("closed ",report.failures[code]," ",audit.stats.passage)
	check(b.undo(),"undo closure")
	dirty = delta.apply(b)
	check(refresh(audit,b.roads,dirty,"restored") == saved,"identical after undo")
	b.by_id.C37.kinds = {"2":"shoulder"}
	report = refresh(audit,b.roads,{"C37":true},"host in place")
	assert_code(report,code,"shoulder")
	check(audit.stats.passage.rebound == [[id,"source"]],"unchanged ramp reacts to host")
	b.by_id.C37.kinds = {}
	refresh(audit,b.roads,{"C37":true},"reopened")
	b.by_id[id].kinds = {"1":"bus"}
	report = refresh(audit,b.roads,{id:true},"bus")
	check(report.reachable == 5,"bus can pass")
	assert_code(refresh(audit,b.roads,{},"car",{"vehicle":"car"}),code,"bus_only")
	check(refresh(audit,b.roads,{},"bus again",{"vehicle":"bus"}).reachable == 5,"bus mode")
	assert_code(refresh(audit,b.roads,{},"ban",{"blocked":[id]}),code,"road_closed")
	var saved_target: String = b.by_id[id].target
	b.by_id[id].target = ""
	var stub := refresh(audit,b.roads,{id:true},"unbound end")
	assert_code(stub,code,"disconnected")
	check(stub.failures[code].id == id and stub.failures[code].t == 1.0,"broken end located")
	b.by_id[id].target = "absent"
	assert_code(refresh(audit,b.roads,{id:true},"lost destination"),code,"missing_host")
	b.by_id[id].target = saved_target
	check(refresh(audit,b.roads,{id:true},"reconnect").reachable == 5,"reconnected")
	b.remove(id)
	dirty = delta.apply(b)
	report = refresh(audit,b.roads,dirty,"delete")
	assert_code(report,code,"disconnected")
	check(report.reachable == 4 and audit.stats.rebuilt == 0,"no geometry rebuild on delete")


func damaged() -> void:
	var b = bare()
	turns(b)
	var audit := Inspect.new()
	var saved := audit.rebuild(b.roads)
	var r: Dictionary = b.by_id.C41
	var original := r.duplicate(true)
	var code := key("C37","C40")
	for damage: String in ["wrong_level","wrong_direction","wrong_station","wrong_lane","bad_station",
			"bad_lane","backwards_merge","detached","missing_host","lane_closed","shoulder"]:
		match damage:
			"wrong_level":
				r.points[-1].y += 4
			"wrong_direction":
				r.points[1] = 2*r.points[0]-r.points[1]
			"wrong_station":
				r.target_t -= 0.2
			"wrong_lane":
				r.target_lane = 2
			"bad_station":
				r.source_t = -0.3
			"bad_lane":
				r.source_lane = 7
			"backwards_merge":
				r.points[-2] = 2*r.points[-1]-r.points[-2]
			"detached":
				r.erase("target") # exactly coincident but no anchor
			"missing_host":
				r.target = "missing"
			_:
				r.kinds = {"1":"closed" if damage == "lane_closed" else damage}
		var now := refresh(audit,b.roads,{"C41":true},damage)
		check(now.required == 12 and now.reachable == 11 and not now.complete,damage+" only one turn lost")
		check(audit.stats.passage.searched == ["p-C37"],damage+" one origin on 12-way network")
		if damage == "missing_host" or damage == "detached":
			check(not now.paths.has(code),damage+" not via detour")
			if damage == "missing_host":
				check(now.problems.any(func(p): return p.code == "missing_host" and p.host == "missing"),"orphan located")
		else:
			assert_code(now,code,"wrong_direction" if damage == "backwards_merge" else damage)
		if damage == "wrong_level":
			print("full junction fault ",now.failures[code]," ",audit.stats.passage)
		r.clear()
		r.merge(original.duplicate(true))
		check(refresh(audit,b.roads,{"C41":true},damage+" undone") == saved,damage+" exact recovery")
	var clone: Dictionary = original.duplicate(true)
	clone.points[-1].y += 3
	b.roads[4] = clone
	assert_code(refresh(audit,b.roads,{},"replacement"),code,"wrong_level")
	b.roads[4] = r
	check(refresh(audit,b.roads,{},"identity restored") == saved,"identity-only change")
	var pinned := Ports.settings(saved)
	pinned.ports[3].exit_lane = 2
	assert_code(refresh(audit,b.roads,{},"pinned exit",pinned),code,"lane_mismatch")
	check(audit.stats.rebuilt == 0,"port change leaves strips untouched")
	pinned.ports[3].exit_lane = 1
	check(refresh(audit,b.roads,{},"same config edited",pinned).reachable == 12,"pinned exit repaired")
	var invalid := refresh(audit,b.roads,{},"malformed config",{"version":99})
	check(not invalid.complete and invalid.problems[0].code == "invalid_config","bad config fails closed")
	check(refresh(audit,[],{},"removed while invalid").ports.is_empty(),"cache reset after invalid config")
	check(refresh(audit,b.roads,{},"valid again") == saved,"recovery after invalid config")
	var reload := Book.new()
	check(reload.load_json(JSON.stringify(b.data,"",true,true)),"auto config reload")
	reload.generate()
	check(Passage.analyze(reload.roads) == Passage.analyze(b.roads),"all twelve witnesses reload")
	var reordered: Array = b.roads.duplicate()
	reordered.reverse()
	check(refresh(audit,reordered,{},"order fallback",pinned).mode == "manual" and audit.stats.full,"keep config on reorder")
	check(refresh(audit,Book.Layout.generate("cross",{}),{},"switch to template").routes == ["E>W","N>S","S>N","W>E"],"restore preset ports")
	check(refresh(audit,b.roads,{},"back to custom") == saved,"restore automatic ports")


func road(id: String, a: Vector3, z: Vector3, lanes := 1) -> Dictionary:
	return {"id":id,"role":"custom","lanes":lanes,"points":PackedVector3Array([a,z])}


func ramp(id: String, src: Dictionary, a: float, al: int, dst: Dictionary, z: float, zl: int) -> Dictionary:
	var start := Book.frame(src,a,al)
	var finish := Book.frame(dst,z,zl)
	var r := road(id,start.p,finish.p)
	r.points = PackedVector3Array([start.p,start.p+start.d*3,finish.p-finish.d*3,finish.p])
	r.merge({"source":src.id,"source_t":a,"source_lane":al,"target":dst.id,"target_t":z,"target_lane":zl})
	return r


func sequence() -> void:
	var b = bare()
	var mid := road("collector",Vector3(280,7,-55),Vector3(400,7,-55),2)
	var feed := ramp("in",b.roads[0],0.2,1,mid,0.6,2)
	var out := ramp("out",mid,0.35,2,b.roads[2],0.8,1)
	var roads: Array = b.roads+[mid,feed,out]
	var code := key("C37","C40")
	var config := Ports.settings(Passage.analyze(b.roads))
	var audit := Inspect.new()
	assert_code(refresh(audit,roads,{},"earlier split",config),code,"upstream")
	roads[6] = ramp("out",mid,0.8,1,b.roads[2],0.8,1)
	assert_code(refresh(audit,roads,{},"no lane teleport",config),code,"lane_mismatch")
	roads[6] = ramp("out",mid,0.8,2,b.roads[2],0.8,1)
	var ok := refresh(audit,roads,{},"downstream",config)
	var path: Array = ok.paths[code]
	check(path.size() == 5 and path[2] == {"id":"collector","lane":2,"from_t":0.6,"to_t":0.8},"ordered movement")
	config.mainlines = [mid.id]
	assert_code(refresh(audit,roads,{},"third mainline",config),code,"indirect")
	config.erase("mainlines")
	mid.points = PackedVector3Array([mid.points[0],mid.points[0].lerp(mid.points[1],0.7),mid.points[1]])
	mid.widths = PackedFloat32Array([2,2,2])
	roads[5] = ramp("in",b.roads[0],0.2,1,mid,0.2,2)
	roads[6] = ramp("out",mid,0.8,2,b.roads[2],0.8,1)
	check(refresh(audit,roads,{"collector":true},"uniform",config).paths.has(code),"sample-index t")
	mid.widths[1] = 1.2
	assert_code(refresh(audit,roads,{"collector":true},"taper",config),code,"missing_lane")
	mid.points = PackedVector3Array([mid.points[0],mid.points[0].lerp(mid.points[2],0.25),
		mid.points[1],mid.points[0].lerp(mid.points[2],0.9),mid.points[2]])
	mid.widths = PackedFloat32Array([2,2,1,2,2])
	roads[5] = ramp("in",b.roads[0],0.2,1,mid,0.2,2)
	roads[6] = ramp("out",mid,0.8,2,b.roads[2],0.8,1)
	var pinch := refresh(audit,roads,{"collector":true},"pinch between anchors",config)
	assert_code(pinch,code,"lane_ends")
	check(pinch.failures[code].t == 0.5,"pinch location")
	mid.widths = PackedFloat32Array([2,2,2,2,1])
	roads[6] = ramp("out",mid,0.7,2,b.roads[2],0.8,1)
	check(refresh(audit,roads,{"collector":true},"pinch after exit",config).paths.has(code),"exit before narrowing")
	# A genuine third paired mainline must be detected without metadata.
	mid.widths = PackedFloat32Array([2,2,2,2,2])
	var opposite := road("opposite",mid.points[-1]+Vector3.BACK*10,mid.points[0]+Vector3.BACK*10)
	roads.append(opposite)
	var detour := refresh(audit,roads,{"collector":true},"six entries")
	check(detour.ports.size() == 6 and detour.required == 30,"six ports detected")
	assert_code(detour,code,"indirect")
	check(detour.paths.has(key("C37","opposite")) and detour.paths.has(key("collector","C40")),"both legs separately valid")
	roads.pop_back()
	assert_code(refresh(audit,roads,{},"unpaired ambiguous main"),code,"indirect")
	check(refresh(audit,roads,{},"collector restored",config).paths.has(code),"collector explicitly internal")


func cuts() -> void:
	var b = bare()
	turns(b)
	var code := key("C37","C40")
	var tail := Book.Nodes.split(b,"C41",0.51)
	b.generate()
	var split := Passage.analyze(b.roads)
	check(not tail.is_empty() and split.complete and split.paths[code].size() == 4,"ramp cut preserves path")
	b.edit(tail).kinds = {"1":"closed"}
	b.generate()
	assert_code(Passage.analyze(b.roads),code,"lane_closed")
	var road_tail := Book.Nodes.split(b,"C37",0.38)
	# Blueprint disallows a cut when another road is still parallel-bound.
	check(road_tail.is_empty(),"parallel cut protected")
	var simple := Book.new()
	simple.data = Book.fresh("empty")
	add(simple,free_point(Vector3.ZERO),free_point(Vector3.RIGHT*180),2)
	add(simple,free_point(Vector3(180,0,12)),free_point(Vector3(0,0,12)),2)
	simple.generate()
	road_tail = Book.Nodes.split(simple,"C1",0.39)
	simple.generate()
	var run := Passage.analyze(simple.roads)
	check(run.complete and run.required == 2 and run.paths[key("C1","C2")][1].id == road_tail,"split mainline paired")
	simple.edit("C1").kinds = {"2":"closed"}
	simple.edit(road_tail).kinds = {"1":"closed"}
	simple.generate()
	check(Passage.analyze(simple.roads).reachable == 1,"no changing lanes across cut")


func fork_and_endpoints() -> void:
	var b := Book.new()
	b.data = Book.fresh("empty")
	var id := add(b,free_point(Vector3.ZERO),free_point(Vector3.RIGHT*180),4)
	b.generate()
	b.split_tail(id,2)
	b.generate()
	# The two branches end at independent exits. Supply the missing inbound
	# partner explicitly rather than letting the fork invent a new port.
	var back := road("back",Vector3(295,0,35),Vector3(0,0,35))
	var roads: Array = b.roads+[back]
	var cfg := {"ports":[{"id":"A","entry":id,"exit":"back","entry_lane":4},
			{"id":"B","entry":"back","exit":"C3","exit_lane":2}]}
	var rejected := Passage.analyze(roads,cfg)
	assert_code(rejected,"A>B","lateral_gap")
	check(absf(rejected.failures["A>B"].gap-1.000053)<0.0001,"actual fork shoulder gap")
	# Retain the mapping, pin and closure checks on a truly aligned group.
	for i in [1,2]:
		var first := Vector3(180,0,-3.6 if i==1 else 3.6)
		roads[i].points = PackedVector3Array([first,first+Vector3.RIGHT*100])
	var req := Passage.analyze(roads,cfg)
	check(req.complete and req.paths["A>B"][1].lane == 2,"right fork maps outer lane")
	cfg.ports[0].entry_lane = 2
	assert_code(Passage.analyze(roads,cfg),"A>B","lane_mismatch")
	cfg.ports[0].entry_lane = 3
	cfg.ports[1].exit_lane = 1
	check(Passage.analyze(roads,cfg).complete,"right fork maps inner lane")
	cfg.ports[1].exit_lane = 2
	assert_code(Passage.analyze(roads,cfg),"A>B","lane_mismatch")
	cfg.ports[0].entry_lane = 4
	cfg.ports[1].exit_lane = 2
	var copy := Ports.settings(req,{"vehicle":"car","blocked":["C3"]})
	assert_code(Passage.analyze(roads,copy),"A>B","road_closed")
	# Reverse declaration: approach.target references the beginning of the
	# next segment. No source-side declaration on that next segment.
	var left := road("head",Vector3.ZERO,Vector3.RIGHT*80)
	var right := road("tail",Vector3.RIGHT*80,Vector3.RIGHT*160)
	left.merge({"target":"tail","target_t":0.0,"target_lane":1})
	var reverse := road("return",Vector3(160,0,10),Vector3(0,0,10))
	var legs := [left,right,reverse]
	var run := Passage.analyze(legs)
	check(run.complete and run.paths[key("head","return")].size() == 2,"target-side continuation")
	var manual_ports := Ports.settings(run)
	left.points[0] = left.points[1]
	var zero := Passage.analyze(legs,manual_ports)
	check(not zero.complete and zero.reachable == 1,"zero length does not carry traffic")
	var stranded := Passage.analyze([right])
	check(not stranded.complete and stranded.required == 0,"standalone road needs pairing")


func _initialize() -> void:
	basics()
	manual()
	incremental()
	damaged()
	sequence()
	cuts()
	fork_and_endpoints()
	print("custom_passage_test comparisons=",compared," passed=",passed," failed=",failed)
	quit(int(failed > 0))
