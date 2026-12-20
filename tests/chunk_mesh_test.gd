extends SceneTree
## Compare the actual mesh arrays uploaded to Godot after each edit against
## a fresh build, including the contact shadows, normals, paint and indices.
const Roads := preload("res://view/roads.gd")
const Section := preload("res://core/section.gd")
const Layout := preload("res://core/layout.gd")
var view := Roads.new()
var reference := Roads.new()
var failures := 0
var comparisons := 0

class Terrain:
	var level := 2.0

	func height_at(p: Vector2) -> float:
		return level if absf(p.x) < 90 and absf(p.y) < 90 else 0.0

func _initialize() -> void:
	call_deferred("_run")

func check(result: bool, label: String) -> void:
	if not result:
		failures += 1
		push_error(label)

func _road(id: String, a: Vector3, b: Vector3, role := "main") -> Dictionary:
	var points := PackedVector3Array()
	var n := ceili(a.distance_to(b) / 3.0)
	for i in n + 1:
		points.append(a.lerp(b, float(i)/n))
	return {"id":id, "points":points, "lanes":2, "role":role}

func _apply(roads: Array, dirty: Dictionary, label: String) -> void:
	var before := roads.duplicate(true)
	var requested := dirty.duplicate()
	view.update_local(roads, dirty)
	reference.terrain = view.terrain
	reference.rebuild(roads)
	check(roads == before and dirty == requested, label + " did not mutate inputs")
	check(view.stats.blocks_total == reference.stats.blocks_total, label + " block count")
	check(view.get_child_count() == reference.get_child_count(), label + " mesh count")
	for node in reference.get_children():
		var other := view.get_node_or_null(NodePath(node.name)) as MeshInstance3D
		check(other != null, label + " missing " + str(node.name))
		if other == null:
			continue
		var arrays: Array = node.mesh.surface_get_arrays(0)
		check(arrays == other.mesh.surface_get_arrays(0), label + " arrays " + str(node.name))
		check(node.cast_shadow == other.cast_shadow, label + " shadow setting")
		check(other.mesh.get_aabb().is_finite(), label + " finite bounds")
		check(other.mesh.surface_get_material(0) != null, label + " material")
		comparisons += 1

func _glb() -> void:
	var doc := GLTFDocument.new()
	var glb := GLTFState.new()
	check(doc.append_from_scene(view, glb) == OK, "GLB encode")
	var data := doc.generate_buffer(glb)
	var decoded := GLTFState.new()
	check(doc.append_from_buffer(data, "", decoded) == OK, "GLB decode")
	check(decoded.get_meshes().size() == view.get_child_count(), "each chunk exported once")

func _has_pier(x: float, ground: float) -> bool:
	var vertices: PackedVector3Array = view.get_node("Superstructure").mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for v in vertices:
		if absf(v.x-x) < 1.2 and absf(v.z) < 2.0 and absf(v.y-ground+0.18) < 0.001:
			return true
	return false

func _run() -> void:
	root.add_child(view)
	root.add_child(reference)
	var high := _road("upper", Vector3(-90,9,0), Vector3(90,9,0))
	var far := _road("far", Vector3(920,0,-600), Vector3(1160,0,-600))
	var roads := [far, high]
	view.rebuild(roads)
	var remote := view.get_node("Carriageways_4_-6") as MeshInstance3D
	var remote_id := remote.get_instance_id()
	var remote_mesh := remote.mesh.get_instance_id()
	# 3 m samples, first support at station 16.5 m.
	check(_has_pier(-73.5,0), "unobstructed first support")
	_apply(roads, {}, "no changes")
	check(view.stats.roads_rebuilt == 0 and view.stats.blocks_rebuilt == 0, "no work when clean")
	view.highlight("upper")
	view.preview(high)
	_apply(roads, {"upper":true}, "no geometry changes")
	check(not view.has_node("Draft") and not view.has_node("Highlight"), "old edit overlays cleared")
	check(view.stats.blocks_rebuilt == 0, "identical geometry is retained")
	var lower := _road("lower", Vector3(-73.5,0,-200), Vector3(-73.5,0,200))
	roads.append(lower)
	_apply(roads, {"lower":true}, "insert crossing")
	check(view.stats.roads_rebuilt == 2, "lower road invalidates bridge above")
	check(not _has_pier(-73.5,0), "support moved off lower road")
	var old_blocks: int = view.stats.blocks_total
	lower = _road("lower", Vector3(400,0,-175), Vector3(400,0,175))
	roads[2] = lower
	_apply(roads, {"lower":true}, "move across multiple chunks")
	check(_has_pier(-73.5,0), "support restored on old crossing")
	check(view.stats.blocks_removed > 0 and view.stats.blocks_total == old_blocks+1, "obsolete chunks released")
	roads[2] = _road("lower", Vector3(-73.5,0,-150), Vector3(-73.5,0,150))
	_apply(roads, {"lower":true}, "move under bridge")
	check(not _has_pier(-73.5,0), "support relocated at new crossing")
	roads.pop_back()
	_apply(roads, {"lower":true}, "remove crossing")
	check(_has_pier(-73.5,0), "support restored after removal")
	var ground := Terrain.new()
	view.terrain = ground
	_apply(roads, {"upper":true}, "terrain changed")
	check(_has_pier(-73.5,ground.level), "base follows positive terrain")
	ground.level = -2.5
	_apply(roads, {"upper":true}, "terrain lowered")
	check(_has_pier(-73.5,ground.level), "base follows lowered terrain")
	var ramp := _road("ramp", Vector3(-32,9,0), Vector3(330,9,65), "ramp")
	roads.insert(0,ramp)
	_apply(roads, {"ramp":true}, "insert diverging ramp")
	Section.apply(high, {"taper":{"start":10.0,"end":93.0,"lanes":5,"fade":35.0},
		"kinds":{"2":"bus","3":"closed","4":"shoulder"}})
	_apply(roads, {"upper":true}, "variable section beside ramp")
	check(remote.get_instance_id() == remote_id and remote.mesh.get_instance_id() == remote_mesh,
		"remote node and mesh identities stable")
	_glb()
	_apply([], {"far":true,"ramp":true,"upper":true}, "remove all roads")
	check(view.get_child_count() == 0 and view.stats.blocks_total == 0, "empty scene")
	_templates()
	_benchmark()
	print("chunk_mesh_test comparisons=", comparisons, " failures=", failures)
	quit(mini(1, failures))

func _templates() -> void:
	view.terrain = null
	for kind in ["clover","stack","turbine","trumpet"]:
		var roads := Layout.generate(kind, {"angle":75, "rotation":26, "scale":0.85, "lanes":4})
		view.rebuild(roads)
		var changed := {}
		for i in [0,roads.size()-1]:
			var rd: Dictionary = roads[i]
			rd.points[rd.points.size()/2] += Vector3(0.5,1.5,2.0)
			changed[rd.id] = true
		roads.reverse()
		_apply(roads, changed, kind + " simultaneous edits and reorder")

func _benchmark() -> void:
	view.terrain = null
	var roads := []
	for i in 144:
		var x := (i%3-1)*350.0
		var z := (floorf(i/3.0)-23.5)*24.0
		roads.append(_road(str(i),Vector3(x-150,0,z),Vector3(x+150,0,z),"custom"))
	var t := Time.get_ticks_usec()
	view.rebuild(roads)
	var full := (Time.get_ticks_usec()-t)*0.001
	var upstream := view.get_node("RoadPaint_-1_0").get_instance_id()
	var downstream := view.get_node("RoadPaint_1_0").get_instance_id()
	var paving := view.get_node("Carriageways_1_0").get_instance_id()
	roads[73].points[50].z += 4.0
	t = Time.get_ticks_usec()
	view.update_local(roads, {"73":true})
	var local := (Time.get_ticks_usec()-t)*0.001
	print("chunk_mesh_test 144 roads full_ms=", full, " local_ms=", local, " ", view.stats)
	check(view.stats.roads_rebuilt == 1 and view.stats.blocks_rebuilt == 2,
		"edit affects only the central block and downstream dash pattern")
	check(view.get_node("RoadPaint_-1_0").get_instance_id() == upstream, "upstream paint unchanged")
	check(view.get_node("Carriageways_1_0").get_instance_id() == paving, "downstream paving unchanged")
	check(view.get_node("RoadPaint_1_0").get_instance_id() != downstream, "longer path shifts downstream dashes")
