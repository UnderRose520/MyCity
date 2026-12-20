extends RefCounted
## A detached copy of the mutable buckets for one added link. Existing spans,
## batches, materials and unchanged mesh nodes are borrowed read-only.
const Roads = preload("res://view/roads.gd")
const Book = preload("res://core/blueprint.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Delta = preload("res://core/network_delta.gd")
const Check = preload("res://core/ramp_supports.gd")
const BOOK := ["data","past","future","roads","by_id"]
const DELTA := ["_kind","_params","_edits","_specs","_parents","_base_ids","_committed","full","revision","reason"]
const INDEX := ["_roads","_fork_ends","_indexed_keys","_spans","_grid","_large","_rejected","revision","stats"]
# Include the mutable per-road scratch map in the detached view, even though
# a stable live frame should leave it empty. Never alias builder buckets.
const VIEW := ["_source","_fork_ends","_occupied","_probes","_parts","_blocks","_nodes","_grid","_building","_support_parts","_support_keys",
	"_support_changed","support_revision","_support_ready","_support_terrain","_terrain_source","_height_revision",
	"stats","_draft","_selection"]
const MATERIALS := ["_concrete_mat","_paving_mat","_paint_mat","_ao_mat","_overlay_mat"]
var book := Book.new()
var delta := Delta.new()
var view := Roads.new()
var audit: Audit
var _old := []
var _new := []
var _meshes := {}
var _old_order := []
var _backup := {}
var installed := false


static func _fork(src, dst, fields: Array, buckets := []) -> void:
	for field in fields:
		var value = src.get(field)
		if value is Dictionary or value is Array:
			value = value.duplicate()
			if field in buckets:
				for k in value:
					value[k] = value[k].duplicate()
		dst.set(field,value)


func prepare(live, network: Delta, renderer: Roads, index: Audit) -> void:
	book.data = live.data.duplicate(true)
	book.past = live.past.duplicate()
	book.future = live.future.duplicate()
	book.roads = live.roads.duplicate()
	book.by_id = live.by_id.duplicate()
	_fork(network,delta,DELTA)
	delta._owner = book
	audit = index.reader()
	# Fork maps contain nested buckets in both owners. Keep the probe's
	# terrain and the reader's per-query support memo out of the exchange.
	_fork(index,audit,INDEX,["_grid","_fork_ends"])
	audit.revision += 1
	_fork(renderer,view,VIEW,["_grid","_blocks","_nodes","_fork_ends","_building"])
	view._selection = null
	view._draft = null
	_fork(renderer,view,MATERIALS)
	view.terrain = Check.Snapshot.probe(renderer.terrain)
	# The probe has a separate cache and represents the same height source.
	view._support_terrain = view.terrain
	view._height_revision = Check.Snapshot.terrain_version(view.terrain)
	audit._terrain = view.terrain
	audit._terrain_version = view._height_revision


func build(road: Dictionary, renderer: Roads, slice) -> bool:
	await view.update_local_sliced(book.roads,{road.id:true},slice)
	if slice.cancelled or not view.supports_current():
		return false
	await audit.add_sliced(road,true,view.terrain,slice)
	if slice.cancelled or not audit._rejected.is_empty():
		return false
	_old_order = renderer.get_children()
	# Keep references to resources, not copies of the vertex buffers. A
	# controller rebuild can delete even unchanged nodes during post.
	for key in renderer._nodes:
		var group := {}
		for i in renderer._nodes[key]:
			var node = renderer._nodes[key][i]
			group[i] = [node.mesh,node.name,node.cast_shadow]
		_backup[key] = group
	_new = view.get_children()
	for key in renderer._nodes:
		for i in renderer._nodes[key]:
			var prior = renderer._nodes[key][i]
			if prior!=view._nodes.get(key,{}).get(i):
				_old.append(prior)
	for overlay in [renderer._selection,renderer._draft]:
		if is_instance_valid(overlay):
			_old.append(overlay)
	# Record exact Godot surface channels of each changed mesh, including
	# normals, indices, colors and UVs. Keep the real resource for publication.
	for node in _new:
		if slice.due("readback",1800):
			await slice.resume
			if slice.cancelled:
				return false
		if not _valid_mesh(node,view):
			return false
		_meshes[node] = [node.mesh,node.mesh.surface_get_arrays(0),node.name,node.mesh.surface_get_material(0)]
	return _new.size()>0


static func _valid_mesh(node, owner_view) -> bool:
	return is_instance_valid(node) and node.get_parent()==owner_view and not node.is_queued_for_deletion() \
			and node.mesh!=null and node.mesh.get_surface_count()==1 and node.mesh.surface_get_array_len(0)>0


func matches(renderer: Roads, slice) -> bool:
	for node in _new:
		if slice.due("readback",1800):
			await slice.resume
			if slice.cancelled:
				return false
		var expected: Array = _meshes[node]
		if not _valid_mesh(node,renderer) or node.mesh!=expected[0] or node.name!=expected[2] \
				or node.mesh.surface_get_material(0)!=expected[3] or node.mesh.surface_get_arrays(0)!=expected[1]:
			return false
	return true


static func _swap(a, b, fields: Array) -> void:
	for field in fields:
		var tmp = a.get(field)
		a.set(field,b.get(field))
		b.set(field,tmp)


func _exchange(live, network: Delta, renderer: Roads, index: Audit) -> void:
	_swap(live,book,BOOK)
	_swap(network,delta,DELTA)
	_swap(renderer,view,VIEW)
	_swap(index,audit,INDEX)


func install(live, network: Delta, renderer: Roads, index: Audit) -> bool:
	if renderer.get_children()!=_old_order or view.get_children()!=_new:
		return false
	for node in _old+_new:
		if not is_instance_valid(node) or node.is_queued_for_deletion():
			return false
	# Do not reparent with keep_global_transform on detached nodes.
	for node in _old:
		renderer.remove_child(node)
	for node in _new:
		view.remove_child(node)
		renderer.add_child(node)
	view._support_terrain = renderer.terrain
	view._height_revision = Check.Snapshot.terrain_version(renderer.terrain)
	_exchange(live,network,renderer,index)
	installed = true
	return renderer.supports_current() and nodes_current(renderer)


func nodes_current(renderer: Roads) -> bool:
	for node in _new:
		if not _valid_mesh(node,renderer) or node.mesh!=_meshes[node][0] or node.name!=_meshes[node][2]:
			return false
	return true


func materials_current() -> bool:
	for node in _new:
		if node.mesh.surface_get_material(0)!=_meshes[node][3]:
			return false
	return true


func rollback(live, network: Delta, renderer: Roads, index: Audit, replaced: bool) -> void:
	if not installed:
		return
	if replaced:
		# Drop only transaction-owned nodes. Keep any borrowed live node that
		# survived the invalidation so a failed post audit has no renderer churn.
		for node in _new:
			if is_instance_valid(node) and node.get_parent()==renderer:
				renderer.remove_child(node)
				node.free()
		for key in _backup:
			for i in _backup[key]:
				var node = view._nodes.get(key,{}).get(i)
				if not is_instance_valid(node):
					node = MeshInstance3D.new()
					var saved: Array = _backup[key][i]
					node.mesh = saved[0]
					node.name = saved[1]
					node.cast_shadow = saved[2]
					view._nodes[key][i] = node
				if is_instance_valid(node) and node.get_parent()!=renderer:
					if node.get_parent() is Node:
						node.get_parent().remove_child(node)
					renderer.add_child(node)
		for node in [view._draft,view._selection]:
			if is_instance_valid(node) and node.get_parent()!=renderer:
				if node.get_parent() is Node:
					node.get_parent().remove_child(node)
				renderer.add_child(node)
		for i in _old_order.size():
			var node = _old_order[i]
			if is_instance_valid(node) and node.get_parent()==renderer:
				renderer.move_child(node,i)
		_exchange(live,network,renderer,index)
	elif is_instance_valid(renderer):
		for node in _new:
			if is_instance_valid(node) and node.get_parent()==renderer:
				renderer.remove_child(node)
				view.add_child(node)
		for node in _old:
			renderer.add_child(node)
		for i in _old_order.size():
			var node = _old_order[i]
			if is_instance_valid(node) and node.get_parent()==renderer:
				renderer.move_child(node,i)
		_exchange(live,network,renderer,index)
	else:
		_swap(live,book,BOOK)
		_swap(network,delta,DELTA)
		_swap(index,audit,INDEX)
		_dispose_old()
	installed = false


func _dispose_old() -> void:
	for node in _old:
		if is_instance_valid(node) and node.get_parent()==null:
			node.free()


func dispose() -> void:
	if installed:
		_dispose_old()
	if is_instance_valid(view):
		view.free()
