extends SceneTree
## Run with isolated APPDATA. With a renderer also validate the MultiMesh
## transforms read back from the engine, including swap-deleted slots.
const Traffic = preload("res://view/cars.gd")
const Book = preload("res://core/blueprint.gd")
const DT := 1.0/60.0
var traffic := Traffic.new()
var cam := Camera3D.new()
var failures := 0
var passed := 0
var rendered := DisplayServer.get_name()!="headless"

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failures += 1
		if failures<10:
			push_error(label)

func _line(i: int) -> Dictionary:
	var x := ((i%3)-1)*350.0
	var z := (floorf(i/3.0)-23.5)*24.0
	var points := PackedVector3Array()
	for j in 101:
		points.append(Vector3(x-150.0+j*3.0,0,z))
	return {"id":"C%d"%(i+1),"role":"custom","lanes":2,"points":points}

func _audit(expected: int) -> void:
	var slots := {}
	var cells := {}
	var lanes := {}
	var actual := 0
	var good := true
	var synced := true
	for key in traffic._cars:
		var cars: Array = traffic._cars[key]
		var mm: MultiMesh = traffic._batches[key]
		good = good and cars.size()==mm.instance_count
		actual += mm.instance_count
		for i in cars.size():
			var c = cars[i]
			good = good and c.slot==i and c.model==key and not c.pending_removal
			good = good and c.distance>=0.0 and c.distance<c.route.length and c.pose.is_finite()
			good = good and c.pose.is_equal_approx(c.route.at(c.distance,c.side))
			slots[c] = true
			if rendered:
				synced = synced and mm.get_instance_transform(i).is_equal_approx(c.pose)
	for id in traffic._by_road:
		for group in traffic._by_road[id].values():
			for c in group:
				good = good and not lanes.has(c)
				lanes[c] = true
	for cell in traffic._cells:
		for c in traffic._cells[cell]:
			var p: Vector3 = c.pose.origin/Traffic.CELL
			good = good and not cells.has(c) and cell==Vector2i(floori(p.x),floori(p.z))
			cells[c] = true
	check(slots==cells and slots==lanes,"Road, collision index and render slots agree")
	check(good and slots.size()==actual,"No stale slots, duplicate cars or invalid poses")
	check(traffic._cars.size()==traffic.get_child_count(),"No orphan batches")
	check(actual==traffic.stats.cars and (expected<0 or actual==expected),"Count %s expected %s"%[actual,expected])
	if rendered:
		check(synced,"GPU instance poses after update")

func _snapshot(ids: Array) -> Dictionary:
	var out := {}
	for id in ids:
		for lane in traffic._by_road[id]:
			for c in traffic._by_road[id][lane]:
				out[c] = [id,lane,c.route,c.speed,c.distance,c.pose,c.elapsed,c.model]
	return out

func _same(snapshot: Dictionary) -> bool:
	for c in snapshot:
		var before: Array = snapshot[c]
		if not traffic._by_road.get(before[0],{}).get(before[1],[]).has(c):
			return false
		if before!=[before[0],before[1],c.route,c.speed,c.distance,c.pose,c.elapsed,c.model]:
			return false
	return true

func _tiers() -> void:
	var roads := []
	for i in 144:
		roads.append(_line(i))
	traffic.rebuild(roads)
	_audit(288)
	var start := _snapshot(traffic._by_road.keys())
	for size in [1700.0,120.0,1700.0]:
		cam.size = size
		var steps := 0
		for i in 60:
			traffic._process(DT)
			steps += traffic.stats.updated
			check(traffic.stats.updated+traffic.stats.skipped==288,"No traffic dropped")
		if size>1000:
			check(traffic.stats.far==288 and steps==144*60,"Distant cars alternate")
		else:
			check(traffic.stats.near>0 and traffic.stats.offscreen>200 and steps<144*60,"Offscreen stagger")
		print("span=",size," updates/60=",steps," ",traffic.stats)
		_audit(288)
	var moving := 0
	for c in start:
		var d: float = fposmod(c.distance-start[c][4],c.route.length)+c.elapsed*c.speed
		if is_equal_approx(d,3.0*c.speed):
			moving += 1
	check(moving==288,"All 288 cars advance at native speed after 180 frames")
	cam.size = 120.0
	var anchor = start.keys()[0]
	cam.position = anchor.pose.origin + Vector3.UP*1800
	traffic._process(DT)
	check(anchor.elapsed==0 and traffic.stats.near>0,"Zoom catches up the newly visible car")
	for i in 6:
		var d: float = anchor.distance
		traffic._process(DT)
		check(is_equal_approx(fposmod(anchor.distance-d,anchor.route.length),anchor.speed*DT),"Close-up every frame")
	var untouched := _snapshot(traffic._by_road.keys().slice(1))
	var batches: Dictionary = traffic._batches.duplicate()
	var d: float = anchor.distance/anchor.route.length
	roads[0].points = Book.deform(roads[0].points,{"lift":7.0,"bend":5.0})
	traffic.update_local(roads,{"C1":true})
	print("one road ",traffic.stats)
	check(traffic.stats.untouched_cars==286 and traffic.stats.reused_cars==2,"Limited rebuild")
	check(traffic.stats.instance_writes==2 and traffic._batches==batches,"Only two instance writes")
	check(traffic._by_road.C1[1][0]==anchor and is_equal_approx(d,anchor.distance/anchor.route.length),"Preserve phase")
	check(_same(untouched),"Untouched routes and cars reused")
	_audit(288)
	traffic.update_local(roads,{})
	check(traffic.stats.instance_writes==0 and traffic.stats.rebuilt_roads==0,"No work for empty changes")
	traffic.visible = false
	var stationary := _snapshot(traffic._by_road.keys())
	traffic._process(0.1)
	check(_same(stationary),"Traffic toggle pauses movement")
	roads[0].kinds = {"1":"bus","2":"closed"}
	traffic.update_local(roads,{"C1":true})
	check(traffic._by_road.C1[1][0]==anchor and anchor.model==6,"New bus keeps progress")
	_audit(287)
	traffic.visible = true
	roads[0].kinds = {}
	traffic.update_local(roads,{"C1":true})
	check(anchor.model==anchor.paint and _same(untouched),"Lane restoration preserves unrelated cars")
	_audit(288)
	roads.append(_line(144))
	traffic.update_local(roads,{"C145":true})
	check(traffic.stats.added_cars==2 and _same(untouched),"Add one road")
	_audit(290)
	roads.pop_back()
	roads.pop_front()
	traffic.update_local(roads,{"C145":true,"C1":true})
	check(traffic.stats.removed_cars==4 and traffic.stats.removed_roads==2 and _same(untouched),"Delete two roads")
	_audit(286)
	cam.position = Vector3.UP*1800
	cam.size = 1700.0
	for i in 160:
		var road: Dictionary = roads[(i*17)%roads.size()]
		road.lanes = (i%6)+1
		road.kinds = {"1":"bus"} if i%3==0 else {"2":"shoulder"}
		traffic.update_local(roads,{road.id:true})
		traffic._process(0.09)
		if i%8==0:
			_audit(-1)
	_audit(-1)
	var dirty := {}
	for road in roads:
		dirty[road.id] = true
	traffic.update_local([],dirty)
	_audit(0)

func _dependencies() -> void:
	var parent := _line(12)
	var child := _line(15)
	child.source = parent.id
	child.source_lane = 2
	child.source_t = 0.5
	var other := _line(19)
	var roads := [parent,child,other]
	traffic.rebuild(roads)
	var unrelated := _snapshot([other.id])
	_audit(6)
	parent.kinds = {"2":"bus"}
	var dirty := {parent.id:true}
	traffic.update_local(roads,dirty)
	check(dirty.size()==1 and traffic.stats.rebuilt_roads==2,"Access dependencies, no caller mutation")
	check(traffic._by_road[child.id][1][0].model==6 and traffic._by_road[child.id][2][0].model==6,"Bus feeder")
	_audit(6)
	parent.kinds = {"2":"closed"}
	traffic.update_local(roads,dirty)
	check(traffic._by_road[child.id].is_empty(),"Closed feeder")
	_audit(3)
	traffic.update_local([other,child],dirty)
	check(traffic._by_road[child.id].is_empty() and _same(unrelated),"Removed feeder")
	_audit(2)
	var book := Book.new()
	book.generate()
	traffic.rebuild(book.roads)
	for i in 90:
		traffic._process(DT)
	unrelated = _snapshot(["E_W","N_S","S_N"])
	book.edit("W_E").kinds = {"3":"closed"}
	book.generate()
	traffic.update_local(book.roads,{"W_E":true})
	for id in ["W_S","W_N","N_E","S_E"]:
		check(traffic._by_road[id].is_empty(),"No ramp cars touching closed outer lane "+id)
	check(traffic.stats.rebuilt_roads==5 and _same(unrelated),"Main affects its own four ramps")
	_audit(-1)
	book.data.edits.clear()
	book.generate()
	traffic.update_local(book.roads,{"W_E":true})
	check(not traffic._by_road.W_S.is_empty() and _same(unrelated),"Reopened ramp")
	_audit(-1)
	traffic.rebuild([])
	_audit(0)

func _run() -> void:
	root.add_child(cam)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.position = Vector3.UP*1800
	cam.rotation_degrees = Vector3(-90,0,0)
	cam.far = 5000
	cam.current = true
	root.add_child(traffic)
	traffic.set_process(false)
	await process_frame
	_tiers()
	_dependencies()
	print("traffic_local_test rendered=",rendered," passed=",passed," failures=",failures)
	quit(mini(1,failures))
