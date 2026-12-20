extends SceneTree

const Index = preload("res://core/pick_index.gd")
const Layout = preload("res://core/layout.gd")
const Site = preload("res://view/site.gd")
const Section = preload("res://core/section.gd")
const Book = preload("res://core/blueprint.gd")

var index := Index.new()
var site := Site.new()
var passed := 0
var failed := 0
var comparisons := 0


func _initialize() -> void:
	call_deferred("_test")


func check(ok:bool, label:String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		if failed<=3:
			push_error(label)


# Replay the exact road projection and lane tie breaks. Scan every original
# segment as the reference, including segments of roads outside the grid hit.
func pick(roads:Array, pos:Vector2, capture:float, clipped:bool, select:bool) -> Array:
	var options := []
	var cam := site.cam
	var px := root.get_visible_rect().size.y/site.span
	for road in roads:
		var pts:PackedVector3Array = road.points
		var best := INF
		var best_t := 0.0
		var spans := index.ranges(road.id) if clipped else [Vector2i(0,pts.size()-1)]
		for interval:Vector2i in spans:
			var a := cam.unproject_position(pts[interval.x])
			for i in range(interval.x+1,interval.y+1):
				var b := cam.unproject_position(pts[i])
				var edge := b-a
				var f := clampf((pos-a).dot(edge)/maxf(edge.length_squared(),0.0001),0,1)
				var delta := pos.distance_squared_to(a+edge*f)
				if delta<best:
					best = delta
					best_t = (i-1+f)/(pts.size()-1)
				a = b
		var count := floori(Section.count_at(road,roundi(best_t*(pts.size()-1)))+0.001)
		var reach := maxf(road.lanes*1.8,(count-road.lanes*0.5)*3.6)
		if sqrt(best)>capture+(reach+1.0)*px:
			continue
		var chosen := []
		for lane in range(1,count+1):
			if not select and not Section.drivable(road,lane):
				continue
			var p:Vector3 = Book.frame(road,best_t,lane).p
			var d := pos.distance_to(cam.unproject_position(p))
			if d<=capture or (not select and sqrt(best)<reach*px+9):
				chosen.append({"id":road.id,"p":p,"lane":lane,"t":best_t,"dist":d})
		chosen.sort_custom(func(x,y):return x.dist<y.dist)
		if not chosen.is_empty():
			options.append(chosen[0])
			if not select:
				options.append_array(chosen.slice(1))
	options.sort_custom(func(x,y):return x.dist<y.dist)
	return options


func compare(roads:Array, pos:Vector2, capture:float, select:bool) -> void:
	var result := index.candidates(site,pos,capture)
	var actual := pick(result,pos,capture,true,select)
	var expected := pick(roads,pos,capture,false,select)
	check(actual==expected,"ordered lane picks at "+str([pos,site.pitch,site.yaw,site.span,select]))
	comparisons += 1


func edits() -> void:
	site.cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	site.span = 160.0
	site.pitch = deg_to_rad(89.9)
	site.yaw = 0
	site.update_camera()
	var roads := []
	for i in 144:
		var points := PackedVector3Array()
		for j in 101:
			points.append(Vector3((i%3-1)*350+j*3-150,0,(floori(i/3.0)-24)*24))
		roads.append({"id":"R"+str(i),"lanes":2,"points":points})
	index.build(roads)
	var center := site.cam.unproject_position(Vector3.ZERO)
	var square := Rect2(-2,-2,4,4)
	compare(roads,center,24,true)
	check(index.stats.scan_segments<40,"small projected range")
	print("sparse pick ",index.stats)
	check(index.ids_in_rect(square)=={"R73":true},"terrain lookup")
	check(not index.ranges("R73").is_empty(),"terrain query preserves ranges")
	var moved:Dictionary = roads[73]
	for i in moved.points.size():
		moved.points[i] += Vector3(0,90,960)
	index.update_local(roads,{"R73":true})
	check(index.stats.rebuilt==1 and index.ranges("R73").is_empty(),"fresh entries and ranges")
	check(index.ids_in_rect(square).is_empty(),"old cells released")
	check(index.ids_in_rect(Rect2(0,960,0,0))=={"R73":true},"zero-width boundary")
	check(index.ids_in_rect(Rect2(151,962,-1,-2))=={"R73":true},"negative rect touches endpoint")
	compare(roads,center,10,false)
	compare(roads,site.cam.unproject_position(moved.points[50]),24,true)
	var copy:Dictionary = moved.duplicate(true)
	copy.id = "copy"
	roads.push_front(copy)
	roads.reverse()
	index.update_local(roads,{"copy":true})
	check(index.stats.rebuilt==1,"insertion and reorder")
	compare(roads,site.cam.unproject_position(moved.points[25]),24,false)
	roads.erase(moved)
	index.update_local(roads,{"R73":true})
	check(index.stats.removed==1 and index.stats.rebuilt==0,"eviction")
	check(index.ids_in_rect(Rect2(-4,958,8,4))=={"copy":true},"evicted road absent")
	var winding := PackedVector3Array()
	for i in 101:
		winding.append(Vector3(0,12,absf(sin(i*PI/50.0))*200.0))
	roads[0] = {"id":roads[0].id,"lanes":3,"points":winding,"kinds":{"2":"closed"}}
	index.update_local(roads,{})
	check(index.stats.rebuilt==1,"identity replacement")
	compare(roads,center,24,false)
	check(index.ranges(roads[0].id).size()==3,"three distinct runs on doubled-back road")
	var huge := {"id":"huge","lanes":2,"points":PackedVector3Array([
		Vector3(-30000,1,-30000),Vector3(30000,1,30000)])}
	roads.append(huge)
	index.update_local(roads,{"huge":true})
	compare(roads,center,24,true)
	check(index.stats.fallback and index.ranges("huge")==[Vector2i(0,1)],"safe oversize fallback")
	roads.pop_back()
	index.update_local(roads,{"huge":true})
	compare(roads,center,24,true)
	check(not index.stats.fallback,"fallback ends after removal")
	var rebuilt := Index.new()
	rebuilt.build(roads)
	check(index.stats.cells==rebuilt.stats.cells and index.stats.chunks==rebuilt.stats.chunks,"index size parity")
	check(index.ids_in_rect(Rect2(-2e4,-2e4,4e4,4e4)).size()==roads.size(),"huge terrain query")
	index.update_local([],{})
	check(index.stats.cells==0 and index.ids_in_rect(square).is_empty(),"clear all locally")


func _test() -> void:
	root.add_child(site)
	await process_frame
	var network := Layout.generate("turbine",{"rotation":37,"angle":112})
	for i in 30:
		var points := PackedVector3Array()
		for j in 31:
			points.append(Vector3(i*120.0-1800,24.0*(i%3),j*24-360))
		var road := {"id":"P"+str(i), "lanes":1, "points":points}
		if i%3==0:
			Section.apply(road,{"taper":{"start":12,"end":87,"fade":20,"lanes":6}})
		network.append(road)
	network.append({"id":"bridge","lanes":3,"points":PackedVector3Array([
		Vector3(-600,70,-500),Vector3(500,6,510)])})
	index.build(network)
	var rng := RandomNumberGenerator.new()
	rng.seed = 290007
	for angle in [89.9,53,18]:
		for yaw in [0,40,148]:
			site.pitch = deg_to_rad(angle)
			site.yaw = deg_to_rad(yaw)
			for span in [100,835,2180]:
				site.span = span
				site.update_camera()
				var px := root.get_visible_rect().size.y/site.span
				var tol := clampf(px*1.9,10,30)
				for road in network:
					var pts:PackedVector3Array = road.points
					var i := rng.randi_range(0,pts.size()-2)
					var p := pts[i].lerp(pts[i+1],rng.randf())
					var count := Section.count_at(road,i)
					var reach := maxf(road.lanes*1.8,(count-road.lanes*0.5)*3.6)
					# A point on the edge of the old finder's screen-space
					# envelope must still reach the narrow phase.
					var offset := Vector2.from_angle(rng.randf()*TAU)*(tol+px*(reach+1.0))
					var pos := site.cam.unproject_position(p)+offset
					var result := index.candidates(site,pos,tol)
					check(road in result,"Missed "+str(road.id)+" @ "+str([angle,yaw,span]))
					var spans := index.ranges(road.id)
					var valid := true
					var found := false
					var end := -1
					for run:Vector2i in spans:
						valid = valid and run.x>end and run.x<run.y and run.y<pts.size()
						found = found or (i>=run.x and i<run.y)
						end = run.y
					check(valid and found,"clipped source segment "+road.id)
					var prev := -1
					var ordered := true
					for item in result:
						var current := network.find(item)
						ordered = ordered and current>prev
						prev = current
					check(ordered,"Dedup and order")
					if prev>=0 and network.find(road)%8==0:
						compare(network,pos,tol,i%2==0)
						compare(network,site.cam.unproject_position(p),24,i%2!=0)
	site.pitch = deg_to_rad(89.9)
	site.span = 220.0
	site.update_camera()
	var pos := site.cam.unproject_position(Vector3.ZERO)
	var reduced := index.candidates(site,pos,18)
	check(reduced.size()<network.size()/2,"Candidate pruning")
	print("At centre ",reduced.size(),"/",network.size()," roads retained")
	var tiny := network.slice(0,3)
	index.build(tiny)
	check(index.candidates(site,pos,10)==tiny,"Small-network fallback")
	compare(tiny,pos,10,true)
	index.build([])
	check(index.candidates(site,pos,10).is_empty(),"Clear index")
	index.build(network)
	site.cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	check(index.candidates(site,pos,18)==network,"Perspective fallback")
	compare(network,pos,18,false)
	edits()
	print("pick_index_test comparisons=",comparisons," passed=",passed," failed=",failed)
	quit(0 if failed==0 else 1)
