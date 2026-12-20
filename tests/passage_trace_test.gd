extends SceneTree
## Small constructed geometry fixtures, never a device or interaction replay.
const Trace = preload("res://core/passage_trace.gd")
const Book = preload("res://core/blueprint.gd")
const Passage = preload("res://core/custom_passage.gd")
const Ports = preload("res://core/custom_ports.gd")
const Renderer = preload("res://view/roads.gd")
const Cars = preload("res://view/cars.gd")

var passed := 0
var failed := 0
var evidence := {"scope":"synthetic lane logic only","failures":{},"prior_passes":{}}


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)


func free_end(p: Vector3) -> Dictionary:
	return {"id":"","lane":0,"t":0.0,"x":p.x,"y":p.y,"z":p.z}


func pin(id: String,t: float,lane: int) -> Dictionary:
	return {"id":id,"lane":lane,"t":t,"x":0,"y":0,"z":0}


func link(b,a: Dictionary,z: Dictionary,n := 1,bend := 0.0,lift := 0.0) -> String:
	return b.add_link({"a":a,"b":z,"lanes":n,"bend":bend,"lift":lift})


func pair(b,axis: Vector3,center: Vector3,n := 2) -> void:
	var side := axis.normalized().cross(Vector3.UP)*7
	for signum in [1,-1]:
		link(b,free_end(center+(side-axis)*signum),free_end(center+(side+axis)*signum),n)


func bare(yaw: float,skew: float,scale: float,height: float,serial: int):
	var b := Book.new()
	b.data = Book.fresh("empty")
	b.data.serial = serial
	var origin := Vector3(36,3,-54)
	for i in 2:
		var axis := Vector3.RIGHT.rotated(Vector3.UP,yaw+i*skew)*175*scale
		pair(b,axis,origin+Vector3.UP*height*i)
	b.generate()
	return b


func turns(b) -> void:
	for i in 4:
		for j in 4:
			if (i>>1) != (j>>1):
				link(b,pin(b.roads[i].id,0.2137,2),pin(b.roads[j].id,0.7629,1),1,0,2)
	b.generate()


func key(b,i: int,j: int) -> String:
	return "p-"+b.roads[i].id+">p-"+b.roads[j].id


func verify(b,config := {}) -> Trace:
	var t := Trace.new()
	t.bind(b.by_id,Passage.analyze(b.roads,config),config)
	return t


func four() -> void:
	var empty := Trace.new()
	empty.bind({},Passage.analyze([]))
	check(empty.audit_four().code == "insufficient_ports" and not empty.audit_four().complete,"reject 0/0")
	for args in [[0,PI/2,1,9,17],[1.13,1.24,0.81,11,250],[-2.6,1.88,1.31,0,4]]:
		var b = bare.callv(args)
		var before := verify(b).audit_four()
		check(not before.complete and before.verified == 4 and before.counts.straight == 4,"four through only")
		turns(b)
		var t := verify(b)
		var item := t.trace(key(b,0,3))
		check(item.ok and item.turn == "left","turn witness "+str(item.error))
		check(t.stats.queries == 1 and t.stats.segments == 3,"single query")
		var stats := t.stats.duplicate()
		var frames := []
		for k in 11:
			var frame := Trace.at(item,item.length*k/10.0)
			frames.append(frame)
			check(not frame.is_empty() and is_equal_approx(frame.dir.length(),1) and frame.dir.is_equal_approx(-frame.basis.z),"unit heading")
		check(t.stats == stats,"sampling does not trace again")
		var audit := t.audit_four()
		check(audit.complete and audit.verified == 12 and audit.counts == {"straight":4,"left":4,"right":4,"unknown":0},"twelve "+str(audit.counts))
		print("fixture ",args," through=",before.verified," audit=",audit.code," counts=",audit.counts)
		for route in audit.traces:
			var path: Dictionary = audit.traces[route]
			check(path.ok,route+" "+str(path.error))
			if not path.ok:
				continue
			check(Trace.at(path,-1).pos.distance_to(path.segments[0].points[0]) < 0.0001 and Trace.at(path,path.length+1).pos.distance_to(path.segments[-1].points[-1]) < 0.0001,"clamp endpoints")
			for joint in path.joints:
				var at := Trace.at(path,joint.at_m)
				check(joint.gap <= Trace.JOIN_EPS and joint.dot >= Trace.MIN_DOT and at.id == joint.next_id and at.lane == joint.next_lane and at.pos == joint.next_pos,"outgoing seam "+route)
		if args[4] == 250:
			evidence.four = {"before":before,"audit":audit,"roads":b.by_id,"frames":frames,"selected":item.key,"on_demand":stats}


func reject(item: Dictionary,code: String,label: String,located := true) -> void:
	check(not item.ok and item.error.get("code") == code,label+" expected "+code+" found "+str(item.error))
	check(Trace.at(item,0.0).is_empty(),label+" no playback")
	if located:
		check(item.error.has("id") and item.error.has("pos") and item.error.has("t"),label+" located")
	evidence.failures[label] = item.error.duplicate(true)


func stale(b,report: Dictionary,k: String,config := {}) -> Dictionary:
	var t := Trace.new()
	t.bind(b.by_id,report,config)
	return t.trace(k)


func prior_gap(b,k: String,code: String,label: String,witness: Dictionary) -> Dictionary:
	var report := Passage.analyze(b.roads)
	var t := Trace.new()
	t.bind(b.by_id,witness)
	var result := t.trace(k)
	check(not report.paths.has(k) and report.failures[k].code == code,label+" rejected by passage")
	reject(result,code,label)
	check(result.joints.size() == witness.paths[k].size()-1,label+" all measured joints")
	check(absf(report.failures[k].gap-result.error.gap) < 0.00001,label+" identical measured gap")
	evidence.prior_passes[label] = {"report":report,"roads":b.by_id.duplicate(true),"trace":result}
	print("passage rejects ",label," ",k," ",code," gap=",result.error.gap)
	return result


func joint_cases() -> void:
	var b = bare(0.0,PI/2,1,10,50)
	turns(b)
	var k := key(b,0,3)
	var report := Passage.analyze(b.roads)
	var path: Array = report.paths[k]
	var r: Dictionary = b.by_id[path[1].id]
	var original: Dictionary = r.duplicate(true)
	var t := Trace.new()
	r.lanes = 2
	var even := prior_gap(b,k,"lateral_gap","two_lane_point",report)
	check(absf(absf(even.error.lateral)-1.8) < 0.01,"even-lane gap")
	t.bind(b.by_id,Passage.analyze(b.roads))
	var audit := t.audit_four()
	check(not audit.complete and audit.verified == 11,"no 12/12 from summary")
	r.lanes = 1
	r.points[-1].y += 0.3
	var height := prior_gap(b,k,"level_gap","height_30cm",report)
	check(absf(height.error.vertical+0.3) < 0.0001,"signed vertical")
	r.points = original.points.duplicate()
	r.points[0].x += 0.24
	var ahead := prior_gap(b,k,"joint_gap","along_24cm",report)
	check(absf(ahead.error.longitudinal-0.24) < 0.0001,"signed longitudinal")
	r.points = original.points.duplicate()
	r.points[-1].y += 3.0
	reject(stale(b,report,k),"wrong_level","overpass")
	r.points = original.points.duplicate()
	r.erase("target")
	reject(stale(b,report,k),"unbound_joint","touch_only")
	reject(verify(b).trace(k),"indirect","detached_with_detour")
	var isolated = bare(0,PI/2,1,8,60)
	var stub := link(isolated,pin(isolated.roads[0].id,0.25,2),free_end(Vector3(40,3,-30)))
	isolated.generate()
	var dead := verify(isolated).trace(key(isolated,0,3))
	reject(dead,"disconnected","dead_end")
	check(dead.error.id == stub and dead.error.t == 1.0,"dead end at stub tip")
	r.target = original.target
	r.target_lane = 2
	reject(stale(b,report,k),"wrong_lane","wrong_host_lane")
	r.target_lane = 1
	r.source_t = -0.1
	reject(stale(b,report,k),"bad_station","bad_anchor")
	r.source_t = original.source_t
	r.kinds = {"1":"shoulder"}
	reject(stale(b,report,k),"shoulder","shoulder")
	r.kinds = {"1":"bus"}
	reject(stale(b,report,k,{"vehicle":"car"}),"bus_only","car_denied")
	check(stale(b,report,k,{"vehicle":"bus"}).ok,"bus allowed")
	r.kinds = {}
	reject(stale(b,report,k,{"blocked":[r.id]}),"road_closed","blocked")
	r.closed = true
	reject(stale(b,report,k),"road_closed","road_closed")
	r.erase("closed")
	for code in ["station_mismatch","lane_mismatch","upstream","wrong_entry","wrong_exit","repeated_road","zero_run","invalid_step","missing_road","no_path"]:
		var forged := report.duplicate(true)
		var steps: Array = forged.paths[k]
		match code:
			"station_mismatch": steps[0].to_t -= 0.013
			"lane_mismatch": steps[0].lane = 1
			"upstream":
				steps[1].from_t = 1.0
				steps[1].to_t = 0.0
			"wrong_entry": steps[0].from_t = 0.12
			"wrong_exit": steps[-1].to_t = 0.91
			"repeated_road": steps.insert(1,steps[0].duplicate())
			"zero_run": steps[0].to_t = 0.0
			"invalid_step": steps[0].from_t = NAN
			"missing_road": steps[1].id = "deleted"
			"no_path": steps.clear()
		reject(stale(b,forged,k),code,code,code not in ["invalid_step","missing_road","no_path"])
	var changed := report.duplicate(true)
	changed.ports[0].id = "renamed"
	reject(stale(b,changed,k),"stale_ports","stale_ports",false)
	changed = report.duplicate(true)
	changed.problems = [null]
	reject(stale(b,changed,k),"invalid_report","invalid_report",false)
	changed = report.duplicate(true)
	changed.problems = [{"code":"missing_host"}]
	t.bind(b.by_id,changed)
	check(t.audit_four().code == "network_problems","unresolved network issue")
	changed = report.duplicate(true)
	changed.complete = false
	changed.required = 0
	changed.reachable = 0
	t.bind(b.by_id,changed)
	check(t.audit_four().complete,"recheck all real paths despite false summary")
	changed.paths.erase(k)
	changed.complete = true
	changed.reachable = 12
	changed.required = 12
	t.bind(b.by_id,changed)
	check(not t.audit_four().complete,"reject inflated summary")
	reject(stale(b,report,k,{"vehicle":"invalid"}),"invalid_config","invalid_config",false)
	reject(stale(b,report,"unknown"),"unknown_direction","unknown_direction",false)
	check(verify(b).audit_four().complete,"restored after all defects")


func cuts() -> void:
	var b = bare(-0.84,1.36,1,8,101)
	turns(b)
	var k := key(b,0,3)
	var through := key(b,0,1)
	var initial := verify(b).trace(k)
	var branch: String = initial.segments[1].id
	var tail := Book.Nodes.split(b,branch,0.4731)
	b.generate()
	var split := verify(b).trace(k)
	check(not tail.is_empty() and split.ok and split.segments.size() == 4 and split.segments[2].id == tail,"fractional split")
	check(absf(split.length-initial.length) < 0.001,"no changed metres on split")
	var new_tail := Book.Nodes.split(b,b.roads[0].id,0.1243)
	b.generate()
	var after := verify(b)
	var moved := after.trace(k)
	check(moved.ok and moved.segments[1].id == new_tail and moved.segments.size() == 5,"split before exit")
	var max_shift := 0.0
	for i in 25:
		var d: float = initial.length*i/24.0
		max_shift = maxf(max_shift,Trace.at(initial,d).pos.distance_to(Trace.at(moved,d).pos))
	check(max_shift < 0.001,"same path after two splits "+str(max_shift))
	var auto := Passage.analyze(b.roads)
	for n in [1,2]:
		var config := Ports.settings(auto)
		for port in config.ports:
			if port.entry == b.roads[0].id: port.entry_lane = n
			if port.exit == new_tail: port.exit_lane = n
		var exact := verify(b,config).trace(through)
		check(exact.ok and exact.joints[0].lane == n and exact.joints[0].next_lane == n,"group mapping lane "+str(n))
	var jump := auto.duplicate(true)
	jump.paths[through][1].lane = 2
	reject(stale(b,jump,through),"lane_mismatch","jump_at_cut")
	evidence.cuts = {"before":initial,"after":moved,"max_shift":max_shift}
	print("split ramp + mainline, 25 matched stations, max shift m=",max_shift)


func history() -> void:
	var b = bare(0.51,PI/2,1.0,9,132)
	turns(b)
	var k := key(b,0,3)
	var old := Passage.analyze(b.roads)
	var before := verify(b).trace(k)
	var id: String = before.segments[1].id
	b.checkpoint()
	b.edit(id).kinds = {"1":"closed"}
	b.generate()
	var denied := verify(b).trace(k)
	reject(denied,"lane_closed","closed_new_report")
	var blocked := stale(b,old,k)
	reject(blocked,"lane_closed","closed_stale_report")
	check(blocked.joints.size() == 2 and blocked.restrictions.size() == 1,"closed lane geometry preserved")
	evidence.closed_trace = blocked
	check(b.undo(),"undo")
	b.generate()
	var after := verify(b).trace(k)
	check(before == after,"undo restored exact trace")
	check(b.undo(true),"redo")
	b.generate()
	check(verify(b).trace(k) == denied,"redo restored exact failure")
	check(b.undo(),"undo again")
	b.generate()
	var restored := Book.new()
	check(restored.load_json(JSON.stringify(b.data,"",true,true)),"reload blueprint")
	restored.generate()
	var replay := verify(restored).trace(k)
	check(replay == before,"exact trace after JSON reload")
	check(verify(restored).audit_four() == verify(b).audit_four(),"exact matrix after reload")
	evidence.history = {"before":before,"closed":denied,"undo":after,"reload":replay}
	print("undo, redo and JSON reload matched=",replay == before)


func collector() -> void:
	var b = bare(0,PI/2,1,10,70)
	var cfg := Ports.settings(Passage.analyze(b.roads))
	var k := key(b,0,3)
	var mid := link(b,free_end(Vector3(-38,7,-49)),free_end(Vector3(52,7,-49)),2)
	b.edit(mid).taper = {"start":5,"end":95,"lanes":3,"fade":12}
	link(b,pin(b.roads[0].id,0.135,2),pin(mid,0.263,3))
	link(b,pin(mid,0.723,3),pin(b.roads[2].id,0.89,1))
	b.generate()
	var report := Passage.analyze(b.roads,cfg)
	var path := stale(b,report,k,cfg)
	check(path.ok and path.segments.size() == 5,"via internal collector "+str(path.error))
	if not path.ok:
		return
	var part: Dictionary = path.segments[2]
	check(part.id == mid and part.lane == 3 and absf(part.offset-5.4) < 0.001,"lane 3 fixed left edge")
	check(Trace.at(path,part.start_m).count == 3 and part.counts.size() == part.points.size(),"sampled width")
	check(absf(part.points[0].z+43.6) < 0.0001 and part.from_t == 0.263 and part.to_t == 0.723,"widened lane exact")
	evidence.taper = {"trace":path,"road":b.by_id[mid].duplicate(true)}
	cfg.mainlines = [mid]
	reject(stale(b,report,k,cfg),"indirect","borrow_third_trunk")
	reject(verify(b,cfg).trace(k),"indirect","third_trunk_fresh")
	var opposite := link(b,free_end(Vector3(52,7,-61)),free_end(Vector3(-38,7,-61)),2)
	b.generate()
	var m: Dictionary = b.by_id[mid]
	var widths: PackedFloat32Array = m.widths.duplicate()
	m.widths.fill(3.0) # both legs can independently reach the new ports
	var six := Passage.analyze(b.roads)
	check(six.ports.size() == 6 and six.paths.has("p-"+b.roads[0].id+">p-"+opposite) and six.paths.has("p-"+mid+">p-"+b.roads[3].id),"real paired mainline")
	six.paths[k] = report.paths[k] # both joins and lane intervals valid, but this is a detour
	reject(stale(b,six,k),"indirect","third_trunk_auto")
	check(verify(b).audit_four().code == "expected_four_ports","reject six-port matrix")
	cfg.erase("mainlines")
	m.widths = widths.duplicate()
	var i := widths.size() >> 1
	m.widths[i] = 2.25
	var failure := stale(b,report,k,cfg)
	reject(failure,"lane_ends","narrow_inside")
	check(failure.error.id == mid and is_equal_approx(failure.error.t,float(i)/(widths.size()-1)),"first missing sample")
	m.widths = widths.duplicate()
	m.widths[floori((widths.size()-1)*part.from_t)] = 2.0
	reject(stale(b,report,k,cfg),"missing_lane","partial_at_join")
	m.widths = widths.duplicate()
	m.widths[ceili((widths.size()-1)*part.to_t)] = 2.0
	reject(stale(b,report,k,cfg),"lane_ends","partial_at_exit")
	m.widths = widths.duplicate()
	check(stale(b,report,k,cfg) == path,"width restored")
	b.edit(mid).taper = {"start":30,"end":70,"lanes":1,"fade":7}
	b.generate()
	var route := key(b,0,1)
	var one := Ports.settings(Passage.analyze(b.roads))
	var straight: String = "p-"+mid+">p-"+opposite
	var entry: Dictionary = one.ports.filter(func(p):return p.entry == mid)[0]
	entry.entry_lane = 1
	check(verify(b,one).trace(straight).ok,"left lane survives narrowing")
	entry.entry_lane = 2
	reject(verify(b,one).trace(straight),"lane_ends","section_narrowing")
	check(verify(b,cfg).trace(route).ok,"unchanged neighbouring through")


func compare_curve() -> void:
	var b = bare(0.31,PI/2,1.0,8,80)
	var host: Dictionary = b.roads[0]
	var k := key(b,0,1)
	# Nonuniform 3D stations, and a noticeable tangent change in a 3-lane bend.
	host.points = PackedVector3Array([Vector3(-120,1,-9),Vector3(-93,1,-8),Vector3(-87,2,-6),
		Vector3(-73,6,3),Vector3(-51,8,25),Vector3(16,7,43),Vector3(97,0,44)])
	host.lanes = 3
	var cfg := Ports.settings(Passage.analyze(bare(0.31,PI/2,1,8,80).roads))
	cfg.ports[0].entry_lane = 3
	var item := verify(b,cfg).trace(k)
	check(item.ok,"3D curve "+str(item.error))
	if not item.ok:
		return
	var part: Dictionary = item.segments[0]
	var view := Renderer.new()
	var rights := view._frames(host.points)
	var car := Cars.Path.new(host.points)
	var measured := []
	var mesh_error := 0.0
	var car_error := 0.0
	var anchor_error := 0.0
	var length := 0.0
	var horizontal := 0.0
	var last := Vector3.ZERO
	for i in host.points.size():
		var vertex: Vector3 = host.points[i]+rights[i]*(1.0-view._width(host)+2.5*Renderer.LANE)
		if i > 0:
			length += vertex.distance_to(last)
			horizontal += Vector2(vertex.x-last.x,vertex.z-last.z).length()
		last = vertex
		var pos: Vector3 = Trace.at(item,length).pos
		var pose := car.at(car.lengths[i],3.6).origin-Vector3.UP*0.055
		var anchor: Vector3 = Book.frame(host,float(i)/(host.points.size()-1),3).p
		mesh_error = maxf(mesh_error,pos.distance_to(vertex))
		car_error = maxf(car_error,pos.distance_to(pose))
		anchor_error = maxf(anchor_error,pos.distance_to(anchor))
		measured.append({"sample":i,"trace":pos,"lane":vertex,"car":pose,"frame":anchor})
	view.free()
	check(mesh_error < 0.00005 and car_error < 0.00005 and anchor_error < 0.00005,"lane centre agreement")
	check(absf(length-item.length) < 0.0001 and length > horizontal+0.1,"real 3D arc length")
	var probe: float = part.meters[2]+0.42*(part.meters[3]-part.meters[2])
	var frame := Trace.at(item,probe)
	check(absf(frame.t-2.42/6.0) < 0.00001 and absf(frame.t-probe/length)>0.1,"sample fraction differs from metres")
	check(frame.pos.distance_to(measured[2].lane.lerp(measured[3].lane,0.42)) < 0.00002,"noninteger section")
	check(frame.dir.distance_to((measured[3].lane-measured[2].lane).normalized()) < 0.00001 and frame.dir.y > 0.0,"positive 3D grade")
	check(Trace.at(item,NAN).is_empty(),"nonfinite distance")
	evidence.offsets = {"trace":item,"rows":measured,"host":host.duplicate(true),"probe":frame,
		"mesh_error":mesh_error,"car_error":car_error,"frame_delta":anchor_error,"horizontal":horizontal}
	print("curve comparison 7 samples max m, road=",mesh_error," car=",car_error," blueprint=",anchor_error," 3D=",length," XZ=",horizontal)
	# End the branch at another real road and use Blueprint.frame for its start.
	var a := Book.frame(host,2.42/6.0,3)
	var dst: Dictionary = b.roads[2]
	var z := Book.frame(dst,0.88,1)
	var line := Book.Layout.connect_points(a.p,z.p,a.d,z.d,0,0)
	var ramp := {"id":"bend","role":"custom","lanes":1,"points":line,
		"source":host.id,"source_t":2.42/6.0,"source_lane":3,"target":dst.id,"target_t":0.88,"target_lane":1}
	b.add_road(ramp)
	var old := Passage.analyze(b.roads,cfg)
	var bend := stale(b,old,key(b,0,3),cfg)
	check(old.paths.has(bend.key) and bend.ok and not bend.joints.is_empty(),"curved anchor accepted "+str(bend.error))
	if bend.joints.is_empty():
		return
	var j: Dictionary = bend.joints[0]
	check(j.pos.distance_to(frame.pos) < 0.00002 and j.anchor == a.p and j.anchor_delta.length() < 0.00002,"curve anchor measured separately")
	check(j.code.is_empty() and j.gap < 0.00002,"curve joint fixed without snapping")
	evidence.prior_passes.curved = {"report":old,"roads":b.by_id.duplicate(true),"trace":bend,"config":cfg}
	print("curve anchor gap m=",j.gap," code=",j.code)


func direction_cases() -> void:
	for angle in [0,14,29,36,63,90,128,154,180,-176,-111,-75,-27]:
		var a := Vector3.RIGHT.rotated(Vector3.UP,1.214)
		var d := a.rotated(Vector3.UP,-deg_to_rad(angle))
		var info := Trace.classify(a+Vector3.UP*0.3,d)
		var expected := "unknown"
		if abs(angle) <= 14:
			expected = "straight"
		elif abs(angle) >= 63 and abs(angle) <= 128:
			expected = "right" if angle > 0 else "left"
		check(info.turn == expected,"classification "+str(angle))
	check(Trace.classify(Vector3.UP,Vector3.RIGHT).turn == "unknown","undefined projection")
	for angle in [20,40,140]:
		check(Trace.classify(Vector3.RIGHT,Vector3.RIGHT.rotated(Vector3.UP,deg_to_rad(angle))).turn != "unknown","classification boundary")
	var skew = bare(0,deg_to_rad(31),1,10,200)
	turns(skew)
	var audit := verify(skew).audit_four()
	check(audit.verified == 12 and audit.counts.unknown == 8 and not audit.complete and audit.code == "turn_distribution","ambiguous directions "+str(audit.counts))
	evidence.ambiguous = {"counts":audit.counts,"verified":audit.verified,"code":audit.code}
	var b = bare(0,PI/2,1,8,320)
	turns(b)
	var k := key(b,0,3)
	var old := Passage.analyze(b.roads)
	var r: Dictionary = b.by_id[old.paths[k][1].id]
	var original: PackedVector3Array = r.points.duplicate()
	r.points.reverse()
	reject(stale(b,old,k),"wrong_level","backwards_ramp_with_height")
	r.points = original.duplicate()
	r.points = PackedVector3Array([r.points[0],r.points[0]-Vector3.RIGHT*4.0])
	reject(stale(b,old,k),"wrong_direction","wrong_direction_at_joint")
	r.points = original.duplicate()
	r.points[1] = 2.0*r.points[0]-r.points[1]
	reject(verify(b).trace(k),"wrong_direction","backwards_binding")
	reject(stale(b,old,k),"heading_reversal","reversed_first_edge")
	r.points = original.duplicate()
	r.points[3] = r.points[2]
	reject(stale(b,old,k),"zero_run","duplicate_edge")
	r.points = original.duplicate()
	r.points[1] = r.points[0]+Vector3.UP
	reject(stale(b,old,k),"undefined_heading","vertical_edge")
	r.points = original.duplicate()
	r.points[3] = Vector3.INF
	reject(stale(b,old,k),"invalid_road","nan_geometry",false)
	r.points = original.duplicate()
	r.widths = PackedFloat32Array([1,1])
	reject(stale(b,old,k),"invalid_road","bad_width_size",false)
	r.erase("widths")
	var damaged: Dictionary = b.roads[0]
	# Inner lane folds at a sharp bend, before the centreline turns back.
	damaged.points = PackedVector3Array([Vector3.ZERO,Vector3(0.1,0,0),Vector3(0.2,0,-0.1),Vector3(0.4,0,-1)])
	reject(stale(b,old,key(b,0,1),Ports.settings(old)),"reversed_offset","folded_lane")


func serializable(value):
	match typeof(value):
		TYPE_VECTOR2: return [value.x,value.y]
		TYPE_VECTOR3: return [value.x,value.y,value.z]
		TYPE_BASIS: return [serializable(value.x),serializable(value.y),serializable(value.z)]
		TYPE_DICTIONARY:
			var result := {}
			for k in value:
				result[str(k)] = serializable(value[k])
			return result
		TYPE_ARRAY,TYPE_PACKED_VECTOR3_ARRAY,TYPE_PACKED_FLOAT64_ARRAY,TYPE_PACKED_FLOAT32_ARRAY:
			var rows := []
			for row in value:
				rows.append(serializable(row))
			return rows
		_: return value


func save_evidence() -> void:
	var dir := ProjectSettings.globalize_path("res://.local/qa/p1f/tests")
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		check(false,"use an isolated test profile")
		return
	DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(dir.path_join("trace.json"),FileAccess.WRITE)
	if file == null:
		check(false,"cannot write trace.json")
		return
	file.store_string(JSON.stringify(serializable(evidence),"",true,true))
	file.close()
	print("evidence trace.json, failures=",evidence.failures.size()," original passes=",evidence.prior_passes.size())


func check_incremental() -> void:
	var b = bare(0.2,1.43,0.91,9,400)
	turns(b)
	var k := key(b,0,3)
	var inspector := preload("res://core/inspect.gd").new()
	var t := Trace.new()
	var id: String = b.roads[4].id
	var rows := []
	var frozen := {}
	for state in ["open","closed","reopened"]:
		b.by_id[id].kinds = {"1":"closed"} if state == "closed" else {}
		var report := inspector.update_local(b.roads,{id:true})
		t.bind(b.by_id,report)
		var selected := t.trace(k)
		var full := verify(b)
		check(selected == full.trace(k) and selected.ok == (state != "closed"),"incremental witness "+state)
		check(t.stats.queries == 1 and t.stats.segments == (0 if state == "closed" else 3),"on demand "+state)
		check(t.audit_four() == full.audit_four(),"incremental matrix "+state)
		if state == "open":
			frozen = selected
		else:
			check(Trace.at(frozen,13.0).id == b.roads[0].id and frozen.ok,"independent snapshot")
			check(inspector.stats.passage.searched.size() == 1,"one changed entrance")
		rows.append({"state":state,"ok":selected.ok,"searched":inspector.stats.passage.searched})
	evidence.incremental = rows
	print("incremental vs full ",rows)


func fork_case() -> void:
	var b := Book.new()
	b.data = Book.fresh("empty")
	var id := link(b,free_end(Vector3.ZERO),free_end(Vector3.RIGHT*180),4)
	b.generate()
	b.split_tail(id,2)
	var right: String = b.data.extra[-1].id
	var back := link(b,free_end(Vector3(295,0,35)),free_end(Vector3(0,0,35)))
	b.generate()
	var config := {"ports":[{"id":"A","entry":id,"exit":back,"entry_lane":4},
		{"id":"B","entry":back,"exit":right,"exit_lane":2}]}
	var old := Passage.analyze(b.roads,config)
	var item := stale(b,old,"A>B",config)
	check(not old.complete and not old.paths.has("A>B") and item.error.lane == 2 and item.error.host_lane == 4,"reject offset group pair 4 to 2")
	reject(item,"lateral_gap","offset_fork")
	check(absf(item.error.joint.lateral-1.0) < 0.001,"split_tail shoulder mismatch")
	evidence.prior_passes.fork = {"config":config.duplicate(true),"report":old,"trace":item,"roads":b.by_id.duplicate(true)}
	print("split_tail 4 to 2 gap m=",item.error.gap)
	# Move the branch centre onto the exact 3/4 group centre. Each pair
	# must still be explicitly allowed, including the 3 -> 1 mapping.
	var r: Dictionary = b.by_id[right]
	r.points = PackedVector3Array([Vector3(180,0,3.6),Vector3(260,0,3.6)])
	for lane in [3,4]:
		config.ports[0].entry_lane = lane
		config.ports[1].exit_lane = lane-2
		var aligned := verify(b,config).trace("A>B")
		check(aligned.ok and aligned.joints[0].lane == lane and aligned.joints[0].next_lane == lane-2,"offset group matches")
		config.ports[1].exit_lane = 1 if lane == 4 else 2
		reject(verify(b,config).trace("A>B"),"lane_mismatch","bad_group_"+str(lane))
	var cfg := Ports.settings(old)
	cfg.ports[0].entry_lane = 3
	var skipped := Passage.analyze(b.roads,Ports.settings(old))
	skipped.ports = cfg.ports
	skipped.paths["A>B"][0].lane = 3
	reject(stale(b,skipped,"A>B",cfg),"lane_mismatch","forged_group")


func _initialize() -> void:
	four()
	joint_cases()
	cuts()
	history()
	collector()
	compare_curve()
	direction_cases()
	check_incremental()
	fork_case()
	if "--evidence" in OS.get_cmdline_user_args() and failed == 0:
		save_evidence()
	print("passage_trace_test passed=",passed," failed=",failed)
	quit(1 if failed else 0)
