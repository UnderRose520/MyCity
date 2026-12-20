extends Node3D

const Terrain := preload("res://core/terrain_cache.gd")
const Section := preload("res://core/section.gd")
const CELL := 9.0
const TREE_COLORS := ["365a47","476d4b","567c4b","6a8a52","42694f","76924c","33584a"]
var terrain: RefCounted
var stats := {}
var _footprints := {} # road id -> occupied cells and nearby visible blocks
var _occupied := {} # number of overlapping road exclusion zones per cell
var _active := {} # number of roads near each visible forest block
var _trees := {} # block -> [crowns, trunks]
var _count := 0
var _crown := SphereMesh.new()
var _trunk := BoxMesh.new()
var _foliage := StandardMaterial3D.new()
var cam := Camera3D.new()
var focus := Vector3.ZERO
var yaw := deg_to_rad(26)
var pitch := deg_to_rad(54)
var span := 460.0
var field := MeshInstance3D.new()
var grove := Node3D.new()
var sun := DirectionalLight3D.new()
var landscape := true
var perspective := false
## Empty on desktop. Mobile supplies the unobstructed map in viewport coordinates.
var mobile_rect := Rect2()

func _target(res: Vector2) -> Vector2:
	return mobile_rect.get_center() if mobile_rect.has_area() else res*0.5 + Vector2(112,-9)

func zoom_limit() -> float:
	return 7200.0 if mobile_rect.has_area() else 2450.0

func _ready() -> void:
	add_child(cam)
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.near = 0.3
	cam.far = 7500
	cam.current = true
	var env = Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("a8c9d1")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("cfe3ff")
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we = WorldEnvironment.new()
	we.environment = env
	add_child(we)
	sun.light_color = Color("fff2db")
	sun.light_energy = 1.06
	sun.rotation_degrees = Vector3(-41,-38,0)
	sun.shadow_enabled = true
	sun.shadow_bias = 0.125
	sun.shadow_normal_bias = 1.8
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	add_child(sun)
	field.mesh = PlaneMesh.new()
	field.mesh.size = Vector2(36000,36000)
	field.position.y = -0.16
	field.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat = ShaderMaterial.new()
	mat.shader = preload("res://view/ground.gdshader")
	field.material_override = mat
	add_child(field)
	_crown.radial_segments = 7
	_crown.rings = 3
	_crown.radius = 1
	_crown.height = 2
	_foliage.vertex_color_use_as_albedo = true
	_foliage.roughness = 1
	_foliage.diffuse_mode = BaseMaterial3D.DIFFUSE_LAMBERT
	add_child(grove)
	update_camera()

func update_camera() -> void:
	var res = get_viewport().get_visible_rect().size
	var dist := span * 1.25 + 100.0
	if perspective:
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 44.0
		dist = maxf(24.0, (span * 0.5) / tan(deg_to_rad(cam.fov * 0.5)))
	else:
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = span
	cam.far = maxf(7500.0, dist + span * 2.5)
	cam.position = focus + Vector3(sin(yaw)*cos(pitch),sin(pitch),cos(yaw)*cos(pitch))*dist
	cam.look_at(focus,Vector3.UP)
	var offset: Vector2 = _target(res) - res*0.5
	cam.position += (-cam.global_basis.x * offset.x + cam.global_basis.y * offset.y)*span/maxf(1.0,res.y)
	sun.directional_shadow_max_distance = dist+span*1.35
	field.material_override.set_shader_parameter("grid_scale", 10.0 if span < 200 else 50.0)


func toggle_perspective() -> void:
	perspective = not perspective
	if perspective and pitch > deg_to_rad(82.0):
		pitch = deg_to_rad(46.0)
	update_camera()

func ground_at(screen:Vector2,y:float=0.0) -> Vector3:
	var start = cam.project_ray_origin(screen)
	var ray = cam.project_ray_normal(screen)
	return start + ray*((y-start.y)/ray.y)

func zoom(factor:float, pixel:Vector2) -> void:
	var before = ground_at(pixel)
	span = clampf(span*factor,24,zoom_limit())
	update_camera()
	focus += before - ground_at(pixel)
	update_camera()

# Move the anchor just past the obstructing edge, without re-centring the map.
func reveal(p:Vector3) -> void:
	if not mobile_rect.has_area():
		return
	var pixel := cam.unproject_position(p)
	if mobile_rect.grow(-15.0).has_point(pixel):
		return
	var margin := (mobile_rect.size*0.10).min(Vector2(36,36))
	var goal := pixel.clamp(mobile_rect.position+margin,mobile_rect.end-margin)
	focus += ground_at(pixel,p.y) - ground_at(goal,p.y)
	update_camera()

func fit(roads:Array,look_pitch:float=deg_to_rad(54),look_yaw:float=deg_to_rad(27)) -> void:
	focus=Vector3.ZERO
	span=365.0
	pitch=look_pitch
	yaw=look_yaw
	if not roads.is_empty():
		var bounds = AABB(roads[0].points[0],Vector3.ZERO)
		for r in roads:
			for p in r.points: bounds = bounds.expand(p)
		focus = bounds.get_center()
		focus.y=0
		var widest = maxf(bounds.size.x,bounds.size.z)
		span = clampf(widest * 0.98,60,2450)
		# Fit the actual projected extremities, including skewed or single-road views.
		update_camera()
		var limits = Rect2(cam.unproject_position(roads[0].points[0]),Vector2.ZERO)
		for r in roads:
			for p in r.points: limits=limits.expand(cam.unproject_position(p))
		var res = get_viewport().get_visible_rect().size
		var target = _target(res)
		var frame: Vector2 = mobile_rect.size*0.8 if mobile_rect.has_area() else res-Vector2(475,257)
		focus+=ground_at(limits.get_center())-ground_at(target)
		span=clampf(span*maxf(limits.size.x/maxf(1,frame.x),limits.size.y/maxf(1,frame.y)),60,zoom_limit())
	update_camera()

func toggle_land() -> void:
	landscape = not landscape
	grove.visible=landscape
	field.material_override.set_shader_parameter("natural",landscape)

func populate(roads: Array) -> void:
	for old in grove.get_children():
		old.free()
	_footprints.clear()
	_occupied.clear()
	_active.clear()
	_trees.clear()
	_count = 0
	var dirty := {}
	for road in roads:
		dirty[road.id] = true
	update_local(roads, dirty)

# Reference counts distinguish a road leaving a cell from the last road
# leaving it. Apply all removals and additions together to avoid unnecessary
# work for overlapping roads, height edits, and moves inside the same cell.
func update_local(roads: Array, dirty: Dictionary) -> void:
	var cells := {}
	var blocks := {}
	for id in dirty:
		if _footprints.has(id):
			_delta(_footprints[id], -1, cells, blocks)
			_footprints.erase(id)
	for rd in roads:
		if dirty.has(rd.id) and rd.points.size() >= 2:
			var footprint := _footprint(rd)
			_footprints[rd.id] = footprint
			_delta(footprint, 1, cells, blocks)
	var changed := _adjust(_active, blocks)
	for cell: Vector2i in _adjust(_occupied, cells):
		var key := Terrain.block_at(Vector2(cell)*CELL)
		if _active.has(key):
			changed[key] = true
	_refresh(changed)

# The controller invalidates the shared height cache before this call.
func invalidate_terrain(rect: Rect2) -> void:
	var area := rect.abs()
	var lo := Terrain.block_at(area.position)
	var hi := Terrain.block_at(area.end)
	var changed := {}
	for key: Vector2i in _active:
		if key.x >= lo.x and key.x <= hi.x and key.y >= lo.y and key.y <= hi.y:
			changed[key] = true
	_refresh(changed)

func _delta(footprint: Dictionary, amount: int, cells: Dictionary, blocks: Dictionary) -> void:
	for cell in footprint.cells:
		cells[cell] = cells.get(cell,0) + amount
	for key in footprint.blocks:
		blocks[key] = blocks.get(key,0) + amount

func _adjust(counts: Dictionary, changes: Dictionary) -> Dictionary:
	var changed := {}
	for key in changes:
		var before: int = counts.get(key,0)
		var after: int = before + changes[key]
		if after > 0:
			counts[key] = after
		else:
			counts.erase(key)
		if (before == 0) != (after == 0):
			changed[key] = true
	return changed

func _footprint(rd: Dictionary) -> Dictionary:
	var cells := {}
	var blocks := {}
	var corridor := {}
	var points: PackedVector3Array = rd.points
	var a := Vector2(points[0].x, points[0].z)
	var previous := Section.count_at(rd,0)
	for i in range(1,points.size()):
		var b := Vector2(points[i].x, points[i].z)
		var current := Section.count_at(rd,i)
		# The left edge stays fixed when widening, so account for the full
		# extra lane width on the other side of the reference centreline.
		var clearance: float = rd.lanes*1.8 + maxf(0.0,maxf(current,previous)-rd.lanes)*3.6 + 5.0
		var radius := ceili(clearance / CELL)
		var steps := maxi(1,ceili(a.distance_to(b)/(CELL*0.5)))
		for j in steps+1:
			var p := a.lerp(b, float(j)/steps)
			var cell := Vector2i((p/CELL).floor())
			corridor[cell] = maxi(radius,corridor.get(cell,0))
		previous = current
		a = b
	var centres := {}
	for cell: Vector2i in corridor:
		var radius: int = corridor[cell]
		for x in range(-radius,radius+1):
			for z in range(-radius,radius+1):
				cells[cell+Vector2i(x,z)] = true
		centres[Terrain.block_at(Vector2(cell)*CELL)] = true
	# Only the road corridor and a one-block border receive vegetation.
	for key: Vector2i in centres:
		for x in range(-1,2):
			for z in range(-1,2):
				blocks[key+Vector2i(x,z)] = true
	return {"cells":cells, "blocks":blocks}

func _refresh(changed: Dictionary) -> void:
	var removed := 0
	for key in changed:
		if _trees.has(key):
			_count -= _trees[key][0].multimesh.instance_count
			for old in _trees[key]:
				old.free()
			_trees.erase(key)
		if _active.has(key):
			_plant(key)
		else:
			removed += 1
	stats = {"blocks_rebuilt":changed.size(), "blocks_total":_active.size(),
		"blocks_removed":removed, "trees_total":_count, "roads_total":_footprints.size()}

func _plant(key: Vector2i) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 14026 ^ hash(key)
	var leaves := []
	var stems := []
	var origin := Vector2(key) * Terrain.BLOCK
	var groups := rng.randi_range(2,3)
	for cluster in groups:
		var px := rng.randf_range(0.0,Terrain.BLOCK)
		var pz := rng.randf_range(0.0,Terrain.BLOCK)
		var density := rng.randi_range(4,22)
		for i in density:
			# Always draw the same random sequence, even for excluded trees.
			var x := fposmod(rng.randfn(px,15.0),Terrain.BLOCK)
			var z := fposmod(rng.randfn(pz,12.0),Terrain.BLOCK)
			var h := rng.randf_range(3.5,8.4)
			var radius := h*rng.randf_range(0.22,0.44)
			var turn := rng.randf()*PI
			var color := Color(TREE_COLORS[rng.randi()%TREE_COLORS.size()])
			var pos := origin + Vector2(x,z)
			if _occupied.has(Vector2i((pos/CELL).floor())):
				continue
			var ground: float = terrain.height_at(pos) if terrain else 0.0
			var v := Vector3(pos.x,ground,pos.y)
			var b := Basis(Vector3.UP,turn)
			leaves.append([Transform3D(b.scaled(Vector3(radius,h*0.4,radius)),v+Vector3.UP*h*0.66),color])
			stems.append([Transform3D(Basis.from_scale(Vector3(h*0.047,h*0.62,h*0.047)),v+Vector3.UP*h*0.25),Color("625144")])
	if leaves.is_empty():
		return
	_count += leaves.size()
	var suffix := "_%d_%d" % [key.x,key.y]
	_trees[key] = [_batch("Crown"+suffix,_crown,leaves), _batch("Trunk"+suffix,_trunk,stems)]

func _batch(label: String, mesh: Mesh, items: Array) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = mesh
	mm.instance_count = items.size()
	for i in items.size():
		mm.set_instance_transform(i,items[i][0])
		mm.set_instance_color(i,items[i][1])
	var instance := MultiMeshInstance3D.new()
	instance.name = label
	instance.multimesh = mm
	instance.material_override = _foliage
	grove.add_child(instance)
	return instance
