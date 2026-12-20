extends Node3D
## Illustrative traffic along the carriageways and their incoming/outgoing slip roads.

const Section := preload("res://core/section.gd")
const COLORS := ["f6f2e8", "ff7154", "69add9", "1c344b", "f6ad2c", "cbd1d6", "4bbeb5", "e7ebf5"]
const GLASS := Color("263944")
const RUBBER := Color("192128")

class Path:
	var points: PackedVector3Array
	var lengths := PackedFloat32Array([0])
	var length := 0.0

	func _init(pts: PackedVector3Array) -> void:
		points = pts
		for i in range(1, pts.size()):
			length += pts[i-1].distance_to(pts[i])
			lengths.append(length)

	func at(dist: float, shift: float) -> Transform3D:
		var i := clampi(lengths.bsearch(dist), 1, points.size()-1)
		var t := (dist-lengths[i-1])/maxf(0.0001,lengths[i]-lengths[i-1])
		var a := (points[i]-points[maxi(0,i-2)]).normalized()
		var b := (points[mini(points.size()-1,i+1)]-points[i-1]).normalized()
		var f := a.lerp(b,t).normalized()
		if f.length_squared() < 0.1 or absf(f.y)>0.999:
			f = Vector3.FORWARD
		var rot := Basis.looking_at(f,Vector3.UP)
		return Transform3D(rot,points[i-1].lerp(points[i],t) + rot.x*shift + Vector3.UP*0.055)

class Car:
	var route: Path
	var distance: float
	var speed: float
	var length: float
	var pose: Transform3D
	var side: float
	var paint: int
	var model := -1
	var slot: int
	var pending_removal := false
	var phase: int
	var elapsed := 0.0

var _cars := {} # model -> dense array, aligned with the MultiMesh instance slots
var _batches := {}
var _instances := {}
var _models := {}
var _by_road := {} # road id -> lane (1-based) -> cars in stable spawn order
var _ports := {}
var _cells := {}
var _writes := {}
var _frame := 0
var _serial := 0
var stats: Dictionary = {}

func rebuild(roads: Array) -> void:
	for old in _instances.values():
		old.free()
	_instances.clear()
	_batches.clear()
	_cars.clear()
	_by_road.clear()
	_ports.clear()
	_cells.clear()
	_frame = 0
	_serial = 0
	var dirty := {}
	for road in roads:
		dirty[road.id] = true
	_update(roads,dirty,true)

# The editor supplies the changed roads, deletions and dependent geometry.
# Preset slip roads additionally use portions of the adjoining outer lanes.
func update_local(roads: Array, dirty: Dictionary) -> void:
	_update(roads,dirty.duplicate(),false)

func _update(roads: Array, dirty: Dictionary, full: bool) -> void:
	var by_id := {}
	var from := {}
	var to := {}
	for road in roads:
		by_id[road.id] = road
	for id in dirty:
		if _ports.has(id):
			from[_ports[id][0]] = true
			to[_ports[id][1]] = true
			_ports.erase(id)
		var road: Dictionary = by_id.get(id,{})
		if road.get("role","")=="main":
			_ports[id] = [road.get("from",""),road.get("to","")]
			from[_ports[id][0]] = true
			to[_ports[id][1]] = true
	from.erase("")
	to.erase("")
	if not full:
		for road in roads:
			if road.role in ["loop","ramp"] and (from.has(road.get("from","")) or to.has(road.get("to",""))):
				dirty[road.id] = true
			if dirty.has(road.get("source","")) or dirty.has(road.get("target","")):
				dirty[road.id] = true
	stats = {"mode":"full" if full else "local","dirty_roads":dirty.size(),"rebuilt_roads":0,
		"removed_roads":0,"untouched_cars":0,"reused_cars":0,"added_cars":0,"removed_cars":0,
		"cars":0,"near":0,"far":0,"offscreen":0,"updated":0,"skipped":0,"instance_writes":0}
	for cars in _cars.values():
		stats.untouched_cars += cars.size()
	# Remove only the dirty cars from collision queries. Keep their render slots
	# until we know which lanes still exist and which models have changed.
	for id in dirty:
		for lane in _by_road.get(id,{}).values():
			stats.untouched_cars -= lane.size()
			stats.removed_cars += lane.size()
			for car in lane:
				_remove_cell(car)
				car.pending_removal = true
	for id in dirty:
		var previous: Dictionary = _by_road.get(id,{})
		var lanes := {}
		if by_id.has(id):
			_build_road(by_id[id],roads,by_id,previous,lanes)
			_by_road[id] = lanes
			stats.rebuilt_roads += 1
		elif _by_road.erase(id):
			stats.removed_roads += 1
		for lane in previous.values():
			for car: Car in lane:
				if car.pending_removal:
					_unbind(car)
	stats.removed_cars -= stats.reused_cars
	stats.cars = stats.untouched_cars + stats.reused_cars + stats.added_cars
	_flush()

func _build_road(road: Dictionary, roads: Array, by_id: Dictionary, previous: Dictionary, lanes: Dictionary) -> void:
	if road.points.size()<2:
		return
	var access := _access(road,by_id)
	if access=="closed":
		return
	var path := _through_path(road,roads)
	if path.size()<2:
		return
	var max_lanes := int(road.lanes)
	for n in road.get("widths",PackedFloat32Array()):
		max_lanes = maxi(max_lanes,floori(n))
	var rand := RandomNumberGenerator.new()
	rand.seed = hash(road.id)
	var main: bool = road.role=="main"
	var common: Path
	for lane in range(1,max_lanes+1):
		if not Section.drivable(road,lane):
			continue
		var bus_only := access=="bus" or Section.kind(road,lane)=="bus"
		var line := _lane_path(road,path,lane)
		var route: Path
		if line==path:
			if common==null:
				common = Path.new(path)
			route = common
		else:
			route = Path.new(line)
		if route.length<15.0:
			continue
		var speed := (22.8-(lane-1)*1.9 if main else 10.4) + rand.randf_range(-1.3,1.4)
		var count := maxi(1,roundi(route.length/(142.0 if main else 212.0)))
		var spacing := route.length/count
		var start := rand.randf_range(0.14,0.86)
		var old: Array = previous.get(lane,[])
		lanes[lane] = []
		for i in count:
			var distance := spacing*(i+start+rand.randf_range(-0.12,0.12))
			var paint := rand.randi_range(0,7 if main and lane>1 and rand.randf()<0.55 else 5)
			var car: Car
			if i<old.size():
				car = old[i]
				distance = car.distance*(route.length/car.route.length)
			else:
				car = Car.new()
				car.paint = paint
				car.speed = speed
			var model := 6 if bus_only else car.paint
			car.length = 10.6 if model==6 else (8.6 if model==7 else 4.5)
			car.route = route
			car.side = (lane-(road.lanes+1)*0.5)*3.6
			car.distance = distance
			car.pose = route.at(distance,car.side)
			if _gap(car,car.pose,_cells,true)<(0.0 if i<old.size() else 1.5):
				continue
			if i<old.size():
				car.pending_removal = false
				stats.reused_cars += 1
			else:
				car.phase = _serial
				_serial += 1
				stats.added_cars += 1
			if car.model!=model:
				if car.model>=0:
					_unbind(car)
				car.model = model
				if not _cars.has(model):
					_cars[model] = []
				car.slot = _cars[model].size()
				_cars[model].append(car)
			_insert_car(_cells,car)
			lanes[lane].append(car)
			_mark(car)

func _mark(car: Car) -> void:
	if not _writes.has(car.model):
		_writes[car.model] = {}
	_writes[car.model][car.slot] = true

func _unbind(car: Car) -> void:
	var cars: Array = _cars[car.model]
	var last: Car = cars.pop_back()
	if last!=car:
		cars[car.slot] = last
		last.slot = car.slot
	_mark(car)
	car.model = -1

# MultiMesh clears its transform buffer on resize. Refill only those models
# whose counts changed. In fixed-size batches write just the modified slots.
func _flush() -> void:
	for key in _writes:
		var cars: Array = _cars[key]
		if cars.is_empty():
			if _instances.has(key):
				_instances[key].free()
				_instances.erase(key)
				_batches.erase(key)
			_cars.erase(key)
			continue
		if not _batches.has(key):
			var batch := MultiMesh.new()
			batch.transform_format = MultiMesh.TRANSFORM_3D
			if not _models.has(key):
				_models[key] = _model(key)
			batch.mesh = _models[key]
			_batches[key] = batch
			var instance := MultiMeshInstance3D.new()
			instance.multimesh = batch
			_instances[key] = instance
			add_child(instance)
		var mm: MultiMesh = _batches[key]
		if mm.instance_count!=cars.size():
			mm.instance_count = cars.size()
			for i in cars.size():
				mm.set_instance_transform(i,cars[i].pose)
			stats.instance_writes += cars.size()
		else:
			for slot in _writes[key]:
				if slot<cars.size():
					mm.set_instance_transform(slot,cars[slot].pose)
					stats.instance_writes += 1
	_writes.clear()

func _access(road: Dictionary, by_id: Dictionary) -> String:
	var result := "normal"
	for side in ["source","target"]:
		var lane: int = road.get(side+"_lane",0)
		if lane<=0:
			continue
		var parent: Dictionary = by_id.get(road.get(side,""),{})
		if parent.is_empty() or parent.points.size()<2 or not Section.drivable(parent,lane):
			return "closed"
		var idx: float = float(road.get(side+"_t",0.0))*(parent.points.size()-1)
		var extent := lerpf(Section.count_at(parent,floori(idx)),Section.count_at(parent,ceili(idx)),fposmod(idx,1.0))
		if extent<lane-0.001:
			return "closed"
		if Section.kind(parent,lane)=="bus":
			result = "bus"
	return result

# A local auxiliary lane may only exist between two tapers. Keep the longest
# full-width run so a car cannot traverse the point where its lane disappears.
func _lane_path(road: Dictionary, path: PackedVector3Array, lane: int) -> PackedVector3Array:
	if road.get("widths",PackedFloat32Array()).is_empty():
		return path
	var best := PackedVector3Array()
	var pts: PackedVector3Array = road.points
	var first := 0
	for j in range(pts.size()+1):
		if j==pts.size() or Section.count_at(road,j)<lane-0.001:
			if j-first>best.size():
				best = pts.slice(first,j)
			first = j+1
	if best.size()==pts.size() and lane<=road.lanes:
		return path
	return best

# Use the main road's outermost lane before and after a preset slip road.
# Keep isolated / disconnected roads separate when the user edits an endpoint.
func _through_path(road: Dictionary, roads: Array) -> PackedVector3Array:
	var path: PackedVector3Array = road.points
	if road.role not in ["ramp","loop"] or road.lanes!=1:
		return path
	for depart in [true,false]:
		var port := "from" if depart else "to"
		if road.get(port,"")=="":
			continue
		var aim: Vector3 = path[0] if depart else path[-1]
		for main in roads:
			if main.role!="main" or main.get(port,"")!=road[port] or main.points.size()<2:
				continue
			var lane := PackedVector3Array()
			var pts: PackedVector3Array = main.points
			var index := -1
			var best := 4.0
			for j in pts.size():
				var heading := pts[mini(j+1,pts.size()-1)] - pts[maxi(j-1,0)]
				var side := heading.cross(Vector3.UP).normalized()
				var p: Vector3 = pts[j]+side*(main.lanes-1)*1.8
				lane.append(p)
				var d := p.distance_squared_to(aim)
				if d<best:
					index = j
					best = d
			if index<0:
				continue
			var lane_no: int = main.lanes
			if not Section.drivable(main,lane_no):
				return PackedVector3Array()
			if Section.kind(main,lane_no)=="bus" and Section.kind(road,1)!="bus":
				return PackedVector3Array()
			for j in (range(0,index+1) if depart else range(index,pts.size())):
				if Section.count_at(main,j)<lane_no-0.001:
					return PackedVector3Array()
			if depart:
				path = lane.slice(0,index) + path
			else:
				path = path + lane.slice(index+1)
			break
	return path

const CELL := 24.0

func _insert_car(index: Dictionary, car: Car) -> void:
	var p := car.pose.origin
	var cell := Vector2i(floori(p.x/CELL),floori(p.z/CELL))
	if not index.has(cell):
		index[cell] = []
	index[cell].append(car)

func _gap(car: Car, pose: Transform3D, index: Dictionary, entering: bool) -> float:
	var p := pose.origin
	var cell := Vector2i(floori(p.x/CELL),floori(p.z/CELL))
	var result := CELL
	for dx in range(-1,2):
		for dz in range(-1,2):
			var key := cell + Vector2i(dx,dz)
			if not index.has(key):
				continue
			for front: Car in index[key]:
				if front==car or pose.basis.z.dot(front.pose.basis.z)<0.70:
					continue
				var local := pose.basis.transposed() * (front.pose.origin-p)
				if absf(local.x)>2.1 or absf(local.y)>2.1 or (local.z>=0 and not entering):
					continue
				result = minf(result,absf(local.z) - (car.length + front.length) * 0.5)
	return result

# Populate and maintain the same spatial index between frames and edits.
# Positions in cells always match the transforms currently shown on screen.
func _remove_cell(car: Car) -> void:
	var pos := car.pose.origin
	var key := Vector2i(floori(pos.x/CELL),floori(pos.z/CELL))
	_cells[key].erase(car)
	if _cells[key].is_empty():
		_cells.erase(key)

func _advance(car: Car) -> void:
	var gap := _gap(car,car.pose,_cells,false)
	var d := car.distance + car.elapsed * clampf((gap-2.8)*1.55,0,car.speed)
	car.elapsed = 0.0
	var wrapped := d>=car.route.length
	if wrapped:
		d = fposmod(d,car.route.length)
	var next := car.route.at(d,car.side)
	if wrapped and _gap(car,next,_cells,true)<=5.0:
		return
	var p := car.pose.origin
	var q := next.origin
	var moved := floori(p.x/CELL)!=floori(q.x/CELL) or floori(p.z/CELL)!=floori(q.z/CELL)
	if moved:
		_remove_cell(car)
	car.distance = d
	car.pose = next
	if moved:
		_insert_car(_cells,car)

# Only stagger expensive path, spacing and MultiMesh operations. A car keeps
# all elapsed simulation time until its next tick, even across camera changes.
func _process(delta: float) -> void:
	if not visible or _cars.is_empty():
		return
	_frame += 1
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var ortho := cam!=null and cam.projection==Camera3D.PROJECTION_ORTHOGONAL
	var view := Transform3D.IDENTITY
	var half_size := Vector2.ZERO
	var far_view := false
	if ortho:
		var viewport := get_viewport().get_visible_rect().size
		var pixels := viewport.y if cam.keep_aspect==Camera3D.KEEP_HEIGHT else viewport.x
		var metres_per_pixel := cam.size/maxf(pixels,1)
		# Include a border wider than half a bus plus its travel between ticks.
		half_size = viewport*metres_per_pixel*0.5 + Vector2(12.0,12.0)
		view = cam.global_transform.affine_inverse()*global_transform
		far_view = metres_per_pixel>=0.9
	var dt := minf(delta,0.1)
	var near := 0
	var far := 0
	var offscreen := 0
	var updated := 0
	for key in _cars:
		var mm: MultiMesh = _batches[key]
		for car: Car in _cars[key]:
			car.elapsed += dt
			var stride := 1
			if ortho:
				var p := view*car.pose.origin
				if absf(p.x)>half_size.x or absf(p.y)>half_size.y:
					offscreen += 1
					stride = 6
				elif far_view:
					far += 1
					stride = 2
			if stride==1:
				near += 1
			elif car.elapsed<0.1 and (_frame+car.phase)%stride!=0:
				continue
			_advance(car)
			mm.set_instance_transform(car.slot,car.pose)
			updated += 1
	stats.near = near
	stats.far = far
	stats.offscreen = offscreen
	stats.updated = updated
	stats.skipped = near+far+offscreen-updated

# Build one indexed mesh for each model, reused across every instance and edit.
func _model(key: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var paint := Color(COLORS[key])
	var bus := key == 6
	var truck := key == 7
	var width := 2.40 if bus or truck else 1.85
	var length := 10.6 if bus else (8.6 if truck else 4.50)
	var end := length*0.5
	var body := Color("2b7eaa") if truck else paint
	_part(st,RUBBER, Vector3(0,0.34,0), Vector3(width-0.10,0.29,length-0.1))
	_part(st,body, Vector3(0,0.73,0), Vector3(width,0.58,length), 0.92)
	if bus:
		_part(st,paint, Vector3(0,1.12,0), Vector3(width,0.30,length))
		_part(st,GLASS,Vector3(0,1.91,0), Vector3(width-0.08,1.32,length-0.11),0.98)
		for i in range(-3,4):
			_part(st,paint, Vector3(0,1.85,i*1.49), Vector3(width-0.055,1.38,0.085))
		_part(st,paint,Vector3(0,2.69,0),Vector3(width,0.26,length))
		_part(st,Color("e1ebea"),Vector3(0,2.91,1.1), Vector3(1.82,0.20,3.45))
	elif truck:
		_part(st,paint, Vector3(0,2.01,1.28),Vector3(width,2.35,length-2.55))
		_part(st,body, Vector3(0,1.2,-end+1.18),Vector3(width,0.62,2.25))
		_part(st,GLASS,Vector3(0,1.97,-end+1.18),Vector3(width-0.1,1.03,2.22),0.89,0.11)
		_part(st,body, Vector3(0,2.57,-end+1.29),Vector3(width,0.28,2.09))
	else:
		_part(st,GLASS,Vector3(0,1.22,0.16),Vector3(1.72,0.54,3.1),0.72,0.10)
		_part(st,paint,Vector3(0,1.52,0.26),Vector3(1.3,0.12,2.24),0.95)
	for side in [-1.0,1.0]:
		var x: float = side * width * 0.31
		_part(st,Color("fff6c2"),Vector3(x,0.77,-end),Vector3(0.45,0.18,0.10))
		_part(st,Color("f13b21"),Vector3(x,0.77,end),Vector3(0.45,0.18,0.10))
		for z in [-end*0.64,end*0.64]:
			_part(st,RUBBER,Vector3(side*(width*0.5-0.10),0.31,z),Vector3(0.25,0.62,0.69),0.86)
	st.generate_normals()
	st.index()
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.48
	st.set_material(mat)
	return st.commit()

func _part(st: SurfaceTool, col: Color, c: Vector3, size: Vector3, top := 1.0, sweep := 0.0) -> void:
	var points := PackedVector3Array()
	for y in [-1,1]:
		var scale_top := top if y==1 else 1.0
		for a in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
			points.append(c + size*Vector3(a.x*scale_top,y,a.y*scale_top)*0.5 + Vector3.BACK*(sweep if y==1 else 0.0))
	st.set_color(col)
	for face in [[0,3,2,1],[4,5,6,7],[0,1,5,4],[1,2,6,5],[2,3,7,6],[3,0,4,7]]:
		st.set_smooth_group(-1)
		for n in [0,1,2,0,2,3]:
			st.add_vertex(points[face[n]])
