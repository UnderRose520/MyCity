extends SceneTree
const Site := preload("res://view/site.gd")
const Terrain := preload("res://core/terrain_cache.gd")
const Section := preload("res://core/section.gd")
const Layout := preload("res://core/layout.gd")
var failures := 0
var comparisons := 0
var site := RecordedSite.new()
var reference := RecordedSite.new()
var terrain := Terrain.new()
var level := 2.5
var samples := 0

# The headless dummy renderer returns identity for MultiMesh transform
# readback. Capture the exact arguments sent to the production upload path.
class RecordedSite extends Site:
	func _batch(label: String, mesh: Mesh, items: Array) -> MultiMeshInstance3D:
		var instance := super._batch(label,mesh,items)
		instance.set_meta("inputs",items)
		return instance

func _initialize() -> void:
	call_deferred("_run")

func check(result: bool, label: String) -> void:
	if not result:
		failures += 1
		if failures < 10:
			push_error(label)

func _height(p: Vector2) -> float:
	samples += 1
	return level + p.x*0.01 if absf(p.x) < Terrain.BLOCK and absf(p.y) < Terrain.BLOCK else 0.0

func _test_cache() -> void:
	var a := Vector2(-0.2,-0.2)
	var b := Vector2(0.2,0.2)
	var c := Vector2(Terrain.BLOCK*2,0.2)
	check(terrain.height_at(a) == 0.0 and terrain.misses == 0, "flat fast path")
	terrain.source = _height
	var left := terrain.height_at(a)
	var right := terrain.height_at(b)
	check(left != right and samples == 2, "separate exact queries")
	check(terrain.height_at(b) == right and terrain.hits == 1 and samples == 2, "repeat cached")
	terrain.height_at(c)
	level = -2.0
	terrain.invalidate(Rect2(-0.3,-0.3,0.6,0.6))
	check(terrain.height_at(a) != left and terrain.height_at(b) != right, "invalidate across zero")
	terrain.height_at(c)
	check(samples == 5, "other cached block retained")
	terrain.source = Callable()
	check(terrain.height_at(b) == 0.0, "flat again")
	level = 1.5
	terrain.source = _height
	check(terrain.height_at(b) > 1.5, "source switch clears stale samples")

func _compare(roads: Array, label: String) -> void:
	reference.terrain = Terrain.new()
	reference.terrain.source = _height
	reference.populate(roads)
	check(site.stats.trees_total == reference.stats.trees_total, label + " tree count")
	check(site._active == reference._active and site._occupied == reference._occupied, label + " occupancy")
	check(site.grove.get_child_count() == reference.grove.get_child_count(), label + " batches")
	for expected in reference.grove.get_children():
		var actual := site.grove.get_node_or_null(NodePath(expected.name)) as MultiMeshInstance3D
		check(actual != null, label + " missing batch")
		if actual == null:
			continue
		var mm := actual.multimesh
		check(mm.instance_count == expected.multimesh.instance_count, label + " instance count")
		var inputs: Array = actual.get_meta("inputs")
		check(inputs == expected.get_meta("inputs"), label + " tree transforms and colors")
		for j in mm.instance_count:
			var item: Transform3D = inputs[j][0]
			if actual.name.begins_with("Trunk"):
				var pos := Vector2(item.origin.x,item.origin.z)
				var ground := item.origin.y - item.basis.y.y*0.25/0.62
				check(absf(ground - _height(pos)) < 0.001, label + " tree height")
				check(not site._occupied.has(Vector2i((pos/Site.CELL).floor())), label + " road exclusion")
			comparisons += 1

func _apply(roads: Array, dirty: Dictionary, label: String) -> void:
	var before := roads.duplicate(true)
	site.update_local(roads,dirty)
	_compare(roads,label)
	check(before == roads, label + " preserves inputs")

func _road(id: String, x: float, z: float) -> Dictionary:
	var points := PackedVector3Array()
	for i in 101:
		points.append(Vector3(x-150+i*3,0,z))
	return {"id":id,"points":points,"lanes":2}

func _run() -> void:
	_test_cache()
	root.add_child(site)
	root.add_child(reference)
	site.terrain = terrain
	var near := _road("near",0,0)
	var far := _road("far",1200,100)
	var roads := [near,far]
	site.populate(roads)
	_compare(roads,"initial")
	check(site.stats.trees_total > 100, "non-empty vegetation")
	var remote := site.grove.get_node("Trunk_8_0").get_instance_id()
	_apply(roads,{},"no changes")
	check(site.stats.blocks_rebuilt == 0, "clean update skipped")
	roads.append(_road("copy",0,0))
	_apply(roads,{"copy":true},"overlap")
	check(site.stats.blocks_rebuilt == 0, "shared exclusion is stable")
	roads.remove_at(0)
	_apply(roads,{"near":true},"remove first overlapping road")
	check(site.stats.blocks_rebuilt == 0, "overlap preserved")
	Section.apply(roads[1],{"taper":{"start":10,"end":90,"lanes":5,"fade":24}})
	_apply(roads,{"copy":true},"widen")
	check(site.stats.blocks_rebuilt > 0 and site.stats.blocks_rebuilt < site.stats.blocks_total, "width changed locally")
	level = 5.0
	var area := Rect2(-143,-143,286,286)
	terrain.invalidate(area)
	site.invalidate_terrain(area)
	_compare(roads,"ground change")
	check(site.stats.blocks_rebuilt == 4, "ground invalidated four blocks")
	roads[1] = _road("copy",-360,200)
	_apply(roads,{"copy":true},"move past block edges")
	check(site.stats.blocks_removed > 0, "old forest removed")
	check(site.grove.get_node("Trunk_8_0").get_instance_id() == remote, "far grove retained")
	_apply([],{"far":true,"copy":true},"remove all")
	check(site.stats.blocks_total == 0 and site.grove.get_child_count() == 0, "empty scene")
	site.terrain = null
	site.populate(Layout.generate("clover",{}))
	print("site_local_test clover ", site.stats)
	roads.clear()
	for i in 144:
		roads.append(_road(str(i),(i%3-1)*350.0,(floorf(i/3.0)-23.5)*24.0))
	var t := Time.get_ticks_usec()
	site.populate(roads)
	var full := (Time.get_ticks_usec()-t)*0.001
	roads[73].points[50].z += 4
	t = Time.get_ticks_usec()
	site.update_local(roads,{"73":true})
	var local := (Time.get_ticks_usec()-t)*0.001
	print("site_local_test 144 roads full_ms=",full," local_ms=",local," ",site.stats)
	print("site_local_test comparisons=",comparisons," failures=",failures)
	quit(mini(1,failures))
