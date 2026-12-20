extends Node3D
## 路网表现：分块网格、脏块重建、幽灵预览、悬停高亮。见 docs/road/01“失效传播”、03 §3.4。

const Tuning = preload("res://road/core/tuning.gd")
const Mesher = preload("res://road/view/mesher.gd")
const Batch = preload("res://road/view/batch.gd")
const Mat = preload("res://road/view/materials.gd")

var net
## 实体缓存：key 为 Vector2i(类型, id)，类型 0 = 节点，1 = 路段。值为 [chunk: Vector2i, lit: Batch, mark: Batch]。
var _entities: Dictionary = {}
var _seg_boxes: Dictionary = {}   # sid -> Rect2（用于删除下层道路后刷新上层桥墩）
var _chunks: Dictionary = {}      # Vector2i -> {keys: Dictionary, mesh: MeshInstance3D}
var _ghost := MeshInstance3D.new()
var _highlight := MeshInstance3D.new()
var stats := {"rebuilt_chunks": 0, "rebuilt_entities": 0, "last_ms": 0.0}


func _ready() -> void:
	_ghost.name = "Ghost"
	_ghost.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_ghost)
	_highlight.name = "Highlight"
	_highlight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_highlight)


func bind(network) -> void:
	if net != null and net.changed.is_connected(_on_changed):
		net.changed.disconnect(_on_changed)
	net = network
	net.changed.connect(_on_changed)
	rebuild_all()


func rebuild_all() -> void:
	for key in _chunks:
		_chunks[key].mesh.queue_free()
	_chunks.clear()
	_entities.clear()
	_seg_boxes.clear()
	_on_changed(PackedInt32Array(net.nodes.keys()), PackedInt32Array(net.segments.keys()))


func _chunk_of(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / Tuning.CHUNK_SIZE), floori(p.z / Tuning.CHUNK_SIZE))


func _on_changed(dn: PackedInt32Array, ds: PackedInt32Array) -> void:
	var t0 := Time.get_ticks_usec()
	var dirty := {}
	var extra_n := {}
	var extra_s := {}
	for nid in dn:
		extra_n[nid] = true
	var check_piers: bool = ds.size() < 64 and not net.segments.is_empty()
	for sid in ds:
		extra_s[sid] = true
		if check_piers:
			var has_box := false
			var raw_box := Rect2()
			if net.segments.has(sid):
				raw_box = net.lut(sid).aabb()
				has_box = true
			elif _seg_boxes.has(sid):
				raw_box = _seg_boxes[sid]
				has_box = true
			if has_box:
				var box: Rect2 = raw_box.grow(Tuning.PORTAL_MAX_HALF)
				for on in net.nodes_in(box):
					if Mesher.node_height(net, on) >= Tuning.PILLAR_MIN:
						extra_n[on] = true
				for os in net.segments_in(box):
					if os != sid and Mesher.segment_elevated(net, os):
						extra_s[os] = true
	for nid in extra_n:
		_update_entity(Vector2i(0, nid), dirty)
	for sid in extra_s:
		_update_entity(Vector2i(1, sid), dirty)
	for chunk in dirty:
		_rebuild_chunk(chunk)
	stats.rebuilt_chunks = dirty.size()
	stats.rebuilt_entities = extra_n.size() + extra_s.size()
	stats.last_ms = (Time.get_ticks_usec() - t0) / 1000.0


func _update_entity(key: Vector2i, dirty: Dictionary) -> void:
	var old = _entities.get(key)
	if old != null:
		dirty[old[0]] = true
		_chunks[old[0]].keys.erase(key)
		_entities.erase(key)
	var exists: bool = net.nodes.has(key.y) if key.x == 0 else net.segments.has(key.y)
	if not exists:
		if key.x == 1:
			_seg_boxes.erase(key.y)
		return
	var lit := Batch.new()
	var mark := Batch.new()
	var center: Vector3
	if key.x == 0:
		Mesher.build_node(net, key.y, lit, mark)
		center = net.nodes[key.y].pos
	else:
		Mesher.build_segment(net, key.y, lit, mark)
		var lut = net.lut(key.y)
		_seg_boxes[key.y] = lut.aabb()
		center = lut.at_t(0.5)
	var chunk := _chunk_of(center)
	_entities[key] = [chunk, lit, mark]
	if not _chunks.has(chunk):
		var mi := MeshInstance3D.new()
		mi.name = "Chunk_%d_%d" % [chunk.x, chunk.y]
		add_child(mi)
		_chunks[chunk] = {"keys": {}, "mesh": mi}
	_chunks[chunk].keys[key] = true
	dirty[chunk] = true


func _rebuild_chunk(chunk: Vector2i) -> void:
	if not _chunks.has(chunk):
		return
	var entry: Dictionary = _chunks[chunk]
	if entry.keys.is_empty():
		entry.mesh.queue_free()
		_chunks.erase(chunk)
		return
	var lit := Batch.new()
	var mark := Batch.new()
	for key in entry.keys:
		var e: Array = _entities[key]
		lit.append(e[1])
		mark.append(e[2])
	entry.mesh.mesh = _to_mesh(lit, mark, null)


static func _to_mesh(lit: Batch, mark: Batch, override_mat: Material) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	if not lit.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, lit.to_arrays())
		mesh.surface_set_material(mesh.get_surface_count() - 1, override_mat if override_mat else Mat.lit())
	if not mark.is_empty():
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mark.to_arrays())
		mesh.surface_set_material(mesh.get_surface_count() - 1, override_mat if override_mat else Mat.mark())
	return mesh


## 为当前（通常是试算中的）路网状态中的实体生成覆盖网格。不含标线，单色半透明。
func _overlay(target: MeshInstance3D, nodes_ids: PackedInt32Array, seg_ids: PackedInt32Array, tint: Color, lift: float) -> void:
	var lit := Batch.new()
	var scratch := Batch.new()
	for nid in nodes_ids:
		if net.nodes.has(nid):
			Mesher.build_node(net, nid, lit, scratch)
	for sid in seg_ids:
		if net.segments.has(sid):
			Mesher.build_segment(net, sid, lit, scratch, false)
	if lit.is_empty():
		target.mesh = null
		return
	target.mesh = _to_mesh(lit, Batch.new(), Mat.ghost(tint))
	target.position = Vector3(0, lift, 0)


func show_ghost(nodes_ids: PackedInt32Array, seg_ids: PackedInt32Array, valid: bool) -> void:
	_overlay(_ghost, nodes_ids, seg_ids, Mat.GHOST_OK if valid else Mat.GHOST_BAD, 0.06)


func clear_ghost() -> void:
	_ghost.mesh = null


func show_highlight(nodes_ids: PackedInt32Array, seg_ids: PackedInt32Array, tint: Color) -> void:
	_overlay(_highlight, nodes_ids, seg_ids, tint, 0.08)


func clear_highlight() -> void:
	_highlight.mesh = null


func chunk_count() -> int:
	return _chunks.size()


func entity_count() -> int:
	return _entities.size()
