extends Node3D
## World-space carriageways. All permanent geometry is ordinary, exportable mesh data.

const Section := preload("res://core/section.gd")
const Supports := preload("res://core/support_snapshot.gd")
const ClearanceGeometry := preload("res://core/clearance_geometry.gd")
const Mouth := preload("res://core/ramp_mouth.gd")
const Tail := preload("res://core/tail_seam.gd")
const LANE := 3.6
const BUS := Color("823d3c")
const CONE := Color("ff5629")
const BARRICADE := Color("553939")
const CELL := 12.0
const BLOCK := Vector2(256.0, 96.0)
const LABELS := ["Superstructure", "Carriageways", "RoadPaint", "Contact"]
const ALL_FINISHES := 0b1111
const UP := Vector3.UP
const PAINT := Color("f5f2df")
const YELLOW := Color("ffbd49")
const CONCRETE := Color("c2c5bf")
const COPING := Color("dde0d9")
const CURB_END := Color("b9bcb6")
const RAIL_END := Color("728590")
const WEB := Color("8c9e9e")
const STEEL := Color("798c97")
const POST := Color("566977")
const ROAD := Color("414b55")
const BORDER := Color("38414b")
const GLASS := Color("fff1bf")
const SKY := Color("21f3ff")
const DRAW := Color("67ffba")

# Store all quads with the same winding. Appending adjacent road pieces then
# requires no per-index rebasing, and the shared index pattern grows only once.
class Batch:
	static var pattern := PackedInt32Array()
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()

	func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, color: Color, hint: Vector3) -> void:
		var n := (d - a).cross(b - a)
		if n.dot(hint) < 0:
			n = -n
		else:
			var swap := d
			d = b
			b = swap
		vertices.append(a)
		vertices.append(b)
		vertices.append(c)
		vertices.append(d)
		n = n.normalized() if n.length_squared() > 0.0000001 else hint.normalized()
		for _k in 4:
			normals.append(n)
			colors.append(color)

	func append(piece: Batch) -> void:
		vertices.append_array(piece.vertices)
		normals.append_array(piece.normals)
		colors.append_array(piece.colors)

	func matches(piece: Batch) -> bool:
		return vertices == piece.vertices and normals == piece.normals and colors == piece.colors

	func build(mat: StandardMaterial3D, grain := false) -> ArrayMesh:
		var count := vertices.size() * 3 / 2
		for i in range(pattern.size() / 6 * 4, vertices.size(), 4):
			pattern.append_array(PackedInt32Array([i, i+2, i+1, i, i+3, i+2]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_NORMAL] = normals
		arrays[Mesh.ARRAY_COLOR] = colors
		arrays[Mesh.ARRAY_INDEX] = pattern.slice(0, count)
		if grain:
			var uv := PackedVector2Array()
			for p in vertices:
				uv.append(Vector2(p.x, p.z) * 0.13)
			arrays[Mesh.ARRAY_TEX_UV] = uv
		var result := ArrayMesh.new()
		result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		result.surface_set_material(0, mat)
		return result

class Segment:
	var owner_id: String
	var mouth: Dictionary
	var span: int
	var a: Vector3
	var delta: Vector3
	var inv_length_sq: float
	var half_width: float
	var width_change: float

	func _init(id: String, p: Vector3, q: Vector3, half: float, end_half: float) -> void:
		owner_id = id
		a = p
		delta = q - p
		half_width = half
		width_change = end_half-half
		inv_length_sq = 1.0 / maxf(0.000001, delta.x * delta.x + delta.z * delta.z)

var terrain: RefCounted
var stats := {}
var _grid := {} # fine cell -> nearby segments
# Per-owner transcripts are replaced, never mutated after a successful build.
# Like _parts, the detached transaction can borrow their contents read-only.
class Probes:
	# Linked indices avoid a separate Array of boxed Variants for every
	# point. Keep bounds as float64: a rounded height can flip a hit.
	var heads := {}
	var previous := PackedInt32Array()
	var positions := PackedVector3Array()
	var bounds := PackedFloat64Array()
	var hits := PackedByteArray()
	var kinds: Dictionary

	func add(key: Vector2i, p: Vector3, low: float, high: float, radius: float, hit: bool) -> void:
		previous.append(heads.get(key,-1))
		heads[key] = positions.size()
		positions.append(p)
		bounds.append(low)
		bounds.append(high)
		bounds.append(radius)
		hits.append(int(hit))


var _probes := {}
var _recording: Probes
var _occupied := {} # road id -> fine cells
var _parts := {} # road id -> block -> four batches
var _blocks := {} # block -> road id -> same four batches
var _nodes := {} # block -> up to four ordinary, exportable MeshInstance3Ds
var _building := {}
var _source := {}
var _fork_ends := {}
var support_revision := 0
var _support_ready := false
var _support_keys := {}
var _support_parts := {}
var _support_changed := []
var _support_terrain
var _height_revision := 0
var _terrain_source := Callable()
var _selection: MeshInstance3D
var _draft: MeshInstance3D
var _solid: Batch
var _surface: Batch
var _lines: Batch
var _contact: Batch
var _concrete_mat: StandardMaterial3D
var _paving_mat: StandardMaterial3D
var _paint_mat: StandardMaterial3D
var _ao_mat: StandardMaterial3D
var _overlay_mat: StandardMaterial3D

func _finish(label: String, opacity := false, unlit := false) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = label
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 0.89
	if opacity:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if unlit:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return mat

func _materials() -> void:
	if _concrete_mat:
		return
	_concrete_mat = _finish("Viaduct")
	_paving_mat = _finish("Asphalt")
	_paint_mat = _finish("Lane markings")
	_ao_mat = _finish("Contact", true, true)
	_overlay_mat = _finish("Editor", true, true)
	_overlay_mat.render_priority = 10
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.38
	noise.fractal_octaves = 2
	var im := noise.get_seamless_image(128, 128)
	im.convert(Image.FORMAT_RGB8)
	im.adjust_bcs(1.0, 0.10, 1.0)
	im.adjust_bcs(1.84, 1.0, 1.0)
	im.generate_mipmaps()
	_paving_mat.albedo_texture = ImageTexture.create_from_image(im)

func _emit(label: String, batch: Batch, mat: StandardMaterial3D, shadow := false, grain := false) -> MeshInstance3D:
	if batch.vertices.is_empty():
		return null
	var mesh_node := MeshInstance3D.new()
	mesh_node.name = label
	mesh_node.mesh = batch.build(mat, grain)
	mesh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED if shadow else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mesh_node)
	return mesh_node

func rebuild(roads: Array) -> void:
	_support_ready = false
	_support_keys.clear()
	_support_parts.clear()
	for node in get_children():
		node.free()
	_draft = null
	_selection = null
	_grid.clear()
	_occupied.clear()
	_probes.clear()
	_parts.clear()
	_blocks.clear()
	_nodes.clear()
	_source.clear()
	var dirty := {}
	for rd in roads:
		dirty[rd.id] = true
	update_local(roads, dirty)

# All support, rail, lamp and gore probes lie inside their own road's padded
# index cells. Revisit neighbours at both the old and new location. Only
# centreline data influences another road, so propagation stops at one hop.
func update_local(roads: Array, dirty: Dictionary) -> void:
	update_local_sliced.call(roads,dirty,null)


# Only suspend on the detached transaction view. Live updates stay synchronous.
func update_local_sliced(roads: Array, dirty: Dictionary, slice) -> void:
	# The renderer and the support records share exactly the same dirty set.
	# Detect a missing dirty flag before recording an inconsistent snapshot.
	dirty = dirty.duplicate()
	var seen := {}
	_fork_ends.clear()
	var mouth_hosts := {}
	var related := {}
	var can_reuse := _support_ready and (terrain == null or terrain is Supports.Terrain) \
			and _height_revision == Supports.terrain_version(terrain)
	var valid := true
	var terrain_changed: bool = terrain != _support_terrain or (terrain is Supports.Terrain and terrain.source != _terrain_source)
	if dirty.is_empty() and _height_revision != Supports.terrain_version(terrain):
		terrain_changed = true
	for rd in roads:
		# These relationships read more than Boolean occupancy. Both ends
		# must rebuild on attachment and separation (old side has no trace).
		for cut in rd.get("mouths",[]):
			mouth_hosts[cut.host] = true
			related[cut.host] = true
			related[rd.id] = true
		if rd.has("tail_v") or rd.has("fork_side"):
			related[rd.get("source","")] = true
			related[rd.id] = true
		if rd.has("fork_side"):
			_fork_ends.get_or_add(rd.source,{})[rd.id] = true
		if seen.has(rd.id) or rd.points.size() < 2:
			valid = false
		seen[rd.id] = true
		if terrain_changed or not _support_parts.has(rd.id) or _support_keys.get(rd.id) != Supports.key(rd):
			dirty[rd.id] = true
		elif not dirty.has(rd.id):
			# Preserve identity tracking when an equal copy replaces a road.
			_source[rd.id] = rd
	for id in _source:
		if not seen.has(id):
			dirty[id] = true
	if not dirty.is_empty() or not _support_ready or not valid:
		support_revision += 1
	_support_ready = false
	_support_terrain = terrain
	_height_revision = Supports.terrain_version(terrain)
	if terrain is Supports.Terrain:
		_terrain_source = terrain.source
	_materials()
	# The controller restores selection from the committed data after an edit.
	if is_instance_valid(_draft):
		_draft.free()
		_draft = null
	if is_instance_valid(_selection):
		_selection.free()
		_selection = null
	stats = {"blocks_rebuilt":0, "blocks_total":_blocks.size(), "blocks_removed":0,
		"roads_rebuilt":0, "roads_total":_source.size(), "meshes_rebuilt":0,
		"probes_replayed":0, "neighbors_reused":0}
	if dirty.is_empty():
		if roads.is_empty():
			_support_changed = []
		_support_ready = valid
		return
	var cells := {}
	for id in dirty:
		cells.merge(_occupied.get(id, {}))
		_occupied.erase(id)
		_probes.erase(id)
		_source.erase(id)
		_support_parts.erase(id)
		_support_keys.erase(id)
	for key in cells:
		var kept := []
		for seg: Segment in _grid[key]:
			if not dirty.has(seg.owner_id):
				kept.append(seg)
		if kept.is_empty():
			_grid.erase(key)
		else:
			_grid[key] = kept
	for rd in roads:
		if dirty.has(rd.id) and rd.points.size() >= 2:
			_source[rd.id] = rd
			_index(rd)
			cells.merge(_occupied[rd.id])
	var affected := dirty.duplicate()
	if not _parts.is_empty():
		for key in cells:
			for seg: Segment in _grid.get(key, []):
				affected[seg.owner_id] = true
	var changed := {}
	# Keep the public support/preview and envelope invalidation contract.
	_support_changed = affected.keys()
	for id in affected:
		_building = {}
		if _source.has(id):
			var rd: Dictionary = _source[id]
			# Other roles can also choose the nearest mainline in _nose.
			var simple: bool = rd.role in ["main","custom"] and not related.has(id)
			if simple and can_reuse and valid and _probes.has(id):
				if await _unchanged(rd,_probes[id],cells,slice):
					stats.neighbors_reused += 1
					continue
				if slice!=null and slice.cancelled:
					return
			_probes.erase(id)
			if simple:
				_recording = Probes.new()
				_recording.kinds = rd.get("kinds",{}).duplicate()
			_support_parts[id] = await _build_carriageway(rd,false,slice,mouth_hosts.has(id))
			if slice!=null and slice.cancelled:
				_recording = null
				return
			if _recording != null:
				_probes[id] = _recording
				_recording = null
			_support_keys[id] = Supports.capture(_source[id])
			stats.roads_rebuilt += 1
		_replace_parts(id, changed)
	for key in changed:
		await _upload(key,changed[key],slice)
		if slice!=null and slice.cancelled:
			return
	stats.blocks_rebuilt = changed.size()
	stats.blocks_total = _blocks.size()
	stats.roads_total = _source.size()
	_building = {}
	_solid = null
	_surface = null
	_lines = null
	_contact = null
	_support_ready = valid


func supports_current(owners = null) -> bool:
	if not _support_ready or terrain != _support_terrain or _support_parts.size() != _source.size():
		return false
	if _height_revision != Supports.terrain_version(terrain):
		return false
	for id in (_source if owners==null else owners):
		if not _source.has(id) or not _support_parts.has(id) or _support_keys.get(id) != Supports.key(_source[id]):
			return false
	return true


func support_snapshot() -> Supports:
	return Supports.new(self,support_revision,_support_keys,_support_parts,_support_changed)


## Construct only the replacement's index and changed buckets. A detached
## node runs the same carriageway loop without calling any mesh writers.
func preview_supports(draft: Dictionary) -> Supports:
	return preview_supports_sliced.call(draft,null)


# For an appended connector the deck and all candidate supports are inside
# its padded grid cells. Re-spaced neighbor piers can move along their owner:
# include every road sharing any of those cells as a second-ring obstacle.
func link_supports(draft:Dictionary, owners:Dictionary) -> Supports:
	return preview_supports_sliced.call(draft,null,owners)

func preview_supports_sliced(draft: Dictionary, slice, owners = null) -> Supports:
	var id: String = draft.get("id","")
	if not supports_current(owners):
		return Supports.new(self,support_revision,{},{},[],id,"stale_supports")
	if id.is_empty() or not draft.get("points") is PackedVector3Array or draft.points.size() < 2 \
			or not draft.get("lanes") is int or draft.lanes < 1 or draft.lanes > 6 or not draft.has("role"):
		return Supports.new(self,support_revision,{},{},[],id,"invalid_candidate")
	var widths = draft.get("widths",PackedFloat32Array())
	if not widths is PackedFloat32Array or (not widths.is_empty() and widths.size() != draft.points.size()):
		return Supports.new(self,support_revision,{},{},[],id,"invalid_candidate")
	for width in widths:
		if not is_finite(width) or width < 1.0 or width > 6.0:
			return Supports.new(self,support_revision,{},{},[],id,"invalid_candidate")
	for point: Vector3 in draft.points:
		if not point.is_finite():
			return Supports.new(self,support_revision,{},{},[],id,"invalid_candidate")
	var scratch = get_script().new()
	if slice!=null:
		slice.scratch = scratch
	scratch.terrain = Supports.probe(terrain)
	if terrain != null and scratch.terrain == null:
		scratch.free()
		return Supports.new(self,support_revision,{},{},[],id,"unknown_terrain")
	scratch._index(draft)
	var overlay: Dictionary = scratch._grid
	scratch._grid = {}
	var cells: Dictionary = _occupied.get(id,{}).duplicate()
	cells.merge(scratch._occupied[id])
	var affected := {id:true}
	for cell in cells:
		var bucket: Array = overlay.get(cell,[])
		for seg: Segment in _grid.get(cell,[]):
			if seg.owner_id != id:
				bucket.append(seg)
				affected[seg.owner_id] = true
		scratch._grid[cell] = bucket
	# Borrow unchanged buckets read-only for each affected road.
	for owner in affected:
		if owner != id:
			for cell in _occupied[owner]:
				if not cells.has(cell):
					scratch._grid[cell] = _grid[cell]
	var records := {}
	var keys := {}
	if owners==null:
		records=_support_parts.duplicate()
		keys=_support_keys.duplicate()
	else:
		for cell in scratch._grid:
			for seg: Segment in scratch._grid[cell]:
				if seg.owner_id!=id:owners[seg.owner_id]=true
		for side in ["source","target"]:
			var endpoint=draft.get(side,"")
			if not _source.has(endpoint):continue
			owners[endpoint]=true
			var parent=endpoint if not _source[endpoint].has("fork_side") else _source[endpoint].source
			if _fork_ends.has(parent):
				owners[parent]=true
				owners.merge(_fork_ends[parent])
		if not supports_current(owners):
			scratch.free()
			return Supports.new(self,support_revision,{},{},[],id,"stale_supports")
		for owner in owners:
			records[owner]=_support_parts[owner]
			keys[owner]=_support_keys[owner]
	keys[id] = Supports.capture(draft)
	for owner in affected:
		records[owner] = await scratch._build_carriageway(draft if owner == id else _source[owner],true,slice)
		if slice!=null and slice.cancelled:
			scratch.free()
			return null
	scratch.free()
	return Supports.new(self,support_revision,keys,records,affected.keys(),id,"",owners)

func _index(rd: Dictionary) -> void:
	var p: PackedVector3Array = rd.points
	var base := _width(rd)
	var rights := _frames(p)
	var half := _half(rd,0)
	var a := p[0]+rights[0]*(half-base)
	var cells := {}
	for i in range(1, p.size()):
		var end_half := _half(rd,i)
		var b := p[i]+rights[i]*(end_half-base)
		var seg := Segment.new(rd.id, a, b, half, end_half)
		seg.mouth = Mouth.section(rd,i-1)
		seg.span = i-1
		var margin := Vector3.ONE * (maxf(half,end_half) + 3.0)
		var lo := _cell(a.min(b) - margin)
		var hi := _cell(a.max(b) + margin)
		for x in range(lo.x, hi.x+1):
			for z in range(lo.y, hi.y+1):
				var key := Vector2i(x, z)
				cells[key] = true
				_grid.get_or_add(key, []).append(seg)
		half = end_half
		a = b
	_occupied[rd.id] = cells

# Keep the station and support-spacing state continuous across block edges.
# Each whole span belongs to its midpoint's block, including decorations.
func _use_block(center: Vector3) -> void:
	var key := Vector2i((Vector2(center.x, center.z) / BLOCK + Vector2(0.5, 0.5)).floor())
	if not _building.has(key):
		_building[key] = [Batch.new(), Batch.new(), Batch.new(), Batch.new()]
	var piece: Array = _building[key]
	_solid = piece[0]
	_surface = piece[1]
	_lines = piece[2]
	_contact = piece[3]

func _replace_parts(id: String, changed: Dictionary) -> void:
	var old: Dictionary = _parts.get(id, {})
	for key in old:
		if not _building.has(key):
			_blocks[key].erase(id)
			changed[key] = ALL_FINISHES
	for key in _building:
		var mask := 0
		for i in LABELS.size():
			if not old.has(key) or not _building[key][i].matches(old[key][i]):
				mask |= 1 << i
		if mask:
			changed[key] = changed.get(key, 0) | mask
			_blocks.get_or_add(key, {})[id] = _building[key]
		else:
			_building[key] = old[key]
	if _building.is_empty():
		_parts.erase(id)
	else:
		_parts[id] = _building

func _upload(key: Vector2i, mask: int, slice) -> void:
	var members: Dictionary = _blocks[key]
	var ids := members.keys()
	ids.sort()
	var nodes: Dictionary = _nodes.get_or_add(key, {})
	var mats := [_concrete_mat, _paving_mat, _paint_mat, _ao_mat]
	var suffix := "" if key == Vector2i.ZERO else "_%d_%d" % [key.x, key.y]
	for i in LABELS.size():
		if not (mask & (1 << i)):
			continue
		if slice!=null and slice.due("upload",2300):
			await slice.resume
			if slice.cancelled:
				return
		var batch := Batch.new()
		for id in ids:
			batch.append(members[id][i])
		if nodes.has(i):
			# A staging view borrows the live nodes until atomic replacement.
			if slice==null:
				nodes[i].free()
			nodes.erase(i)
		if not batch.vertices.is_empty():
			nodes[i] = _emit(LABELS[i] + suffix, batch, mats[i], i < 2, i == 1)
			stats.meshes_rebuilt += 1
	if members.is_empty():
		stats.blocks_removed += 1
		_blocks.erase(key)
		_nodes.erase(key)

func highlight(id: String) -> void:
	if is_instance_valid(_selection):
		_selection.free()
	_selection = _overlay(_source.get(id, {}), SKY, "Highlight")

func preview(road: Dictionary, blocked := false) -> void:
	if is_instance_valid(_draft):
		_draft.free()
	_draft = _overlay(road, Color("ff795d") if blocked else DRAW, "Draft")

func preview_network(roads:Array) -> void:
	preview({})
	_materials()
	var batch=Batch.new()
	for rd in roads:
		var pts:PackedVector3Array=rd.points
		var rights=_frames(pts)
		var half := _width(rd)
		for i in range(1,pts.size()):
			var a := pts[i-1]+UP*0.18
			var b := pts[i]+UP*0.18
			batch.quad(a-rights[i-1]*half,a+rights[i-1]*(_half(rd,i-1)*2-half),
				b+rights[i]*(_half(rd,i)*2-half),b-rights[i]*half,Color(DRAW,0.62),UP)
	_draft=_emit("Preview",batch,_overlay_mat)

func _overlay(rd: Dictionary, tint: Color, label: String) -> MeshInstance3D:
	if not rd.has("points") or rd.points.size() < 2:
		return null
	_materials()
	var p: PackedVector3Array = rd.points
	var rights := _frames(p)
	var h := _width(rd)
	var fill := Color(tint, 0.30 if label == "Highlight" else 0.52)
	var batch := Batch.new()
	var station := 0.0
	var next_arrow := 6.0
	for i in range(1, p.size()):
		var a := p[i-1] + UP * 0.15
		var b := p[i] + UP * 0.15
		var r := rights[i-1]
		var s := rights[i]
		var w0 := _half(rd,i-1)
		var w1 := _half(rd,i)
		var x := a + r*(w0*2.0-h)
		var y := b + s*(w1*2.0-h)
		var cut := Mouth.section(rd,i-1)
		if cut.is_empty():
			batch.quad(a-r*h,x,y,b-s*h,fill,UP)
			_strip(batch, a, b, r, s, -h-0.35, -h+0.28, tint)
			_strip(batch, x, y, r, s, -0.28, 0.35, tint)
		else:
			for face in _pieces(PackedVector3Array([a-r*h,x,y,b-s*h]),cut):
				batch.quad(face[0],face[1],face[2],face[3],fill,UP)
			if cut.side<0: _strip(batch,a,b,r,s,-h-0.35,-h+0.28,tint)
			else: _strip(batch,x,y,r,s,-0.28,0.35,tint)
		station += a.distance_to(b)
		if station >= next_arrow:
			_arrow(batch, a+r*(w0-h) + UP * 0.13, (b-a).normalized(), r, Color.WHITE)
			next_arrow = station + 24.0
	return _emit(label, batch, _overlay_mat)

func _width(rd: Dictionary) -> float:
	return 1.0 + LANE * 0.5 * maxi(1, rd.get("lanes", 1))

func _half(rd: Dictionary, i: int) -> float:
	return 1.0 + LANE*0.5*Section.count_at(rd,i)

func _cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x / CELL), floori(p.z / CELL))

func _ground(p: Vector3) -> float:
	return terrain.height_at(Vector2(p.x, p.z)) if terrain else 0.0

# Re-run the actual probes in old OR new dirty cells, at the original
# ground/deck heights. The first changed decision invalidates the entire
# road: support spacing, lamp retries, arrows and posts are stateful.
func _unchanged(rd: Dictionary, trace: Probes, cells: Dictionary, slice) -> bool:
	if trace.kinds != rd.get("kinds",{}):
		return false
	var empty := {}
	for key in trace.heads:
		if not cells.has(key):
			continue
		var bucket: Array = _grid.get(key,[])
		var i: int = trace.heads[key]
		while i >= 0:
			if slice!=null and slice.due("supports"):
				await slice.resume
				if slice.cancelled:
					return false
			stats.probes_replayed += 1
			var at := 3 * i
			var hit := _occluded(bucket,trace.positions[i],rd.id,trace.bounds[at],
					trace.bounds[at+1],trace.bounds[at+2],empty,empty,empty)
			if hit != bool(trace.hits[i]):
				return false
			i = trace.previous[i]
	return true


# The same index cuts openings in barriers and rejects obstructed piers and lights.
func _blocked(pos: Vector3, id: String, low: float, high: float, radius: float, skip := {}, local := {}, cut := {}) -> bool:
	var key := _cell(pos)
	var hit := _occluded(_grid.get(key,[]),pos,id,low,high,radius,skip,local,cut)
	if _recording != null:
		if skip.is_empty() and local.is_empty() and cut.is_empty():
			_recording.add(key,pos,low,high,radius,hit)
		else:
			_recording = null
	return hit


func _occluded(bucket: Array, pos: Vector3, id: String, low: float, high: float, radius: float,
		skip: Dictionary, local: Dictionary, cut: Dictionary) -> bool:
	var filtered := not (skip.is_empty() and local.is_empty() and cut.is_empty())
	for s: Segment in bucket:
		if s.owner_id == id:
			continue
		if filtered:
			if local.has(s): continue
			if cut.get("curved",false) and s.owner_id==cut.host and cut.spans.has(s.span):
				continue
			if not cut.is_empty() and not cut.get("curved",false) and s.owner_id==cut.host and absf((s.a-cut.edge).dot(cut.normal)+s.half_width)<0.001 and absf(s.delta.dot(cut.normal))<0.001 and absf(s.a.y-cut.edge.y)<0.001:
				continue
			# A rail can continue across the shared section. A later crossing
			# of the same roads must still cut the rail.
			if skip.has(s.owner_id) and pos.distance_squared_to(skip[s.owner_id])<18.0*18.0:
				continue
		var diff := pos - s.a
		var t := clampf((diff.x*s.delta.x + diff.z*s.delta.z) * s.inv_length_sq, 0.0, 1.0)
		var d := diff - s.delta*t
		if d.y > -high and d.y < -low:
			var limit := s.half_width + s.width_change*t + radius
			if d.x*d.x + d.z*d.z < limit * limit:
				return true
	return false

# The first free inner edge can still be inside the decoration radius of
# the host. Only discard a broad-phase hit if the entire edge is beyond
# this physical host section, moving away from the nose in local station.
func _outside_nose(rd: Dictionary, span: int, side: int, x: Vector3, y: Vector3) -> Dictionary:
	for cut in rd.get("mouths",[]):
		if cut.get("cap",false) or side!=-cut.side: continue
		if span!=(cut.last if cut.start else cut.last-1): continue
		var a := x if cut.start else y
		var b := y if cut.start else x
		if (a-cut.edge).dot(cut.forward)<cut.close or (b-a).dot(cut.forward)<=0: continue
		var host: Dictionary=_source.get(cut.host,{})
		if host.is_empty() or host.has("fork_side") or not host.get("widths",[]).is_empty(): continue
		var local := {}
		var lateral: float = _width(host)*cut.side
		for seg: Segment in _grid.get(_cell((x+y)*0.5),[]):
			if seg.owner_id!=cut.host: continue
			var u := Mouth.Center.vertex(host.points,seg.span,lateral)
			var v := Mouth.Center.vertex(host.points,seg.span+1,lateral)
			if not u.is_finite() or not v.is_finite(): continue
			var outward := (v-u).cross(UP)*float(cut.side)
			if outward.dot(cut.normal)<=0 or (v-u).dot(cut.forward)*(1 if cut.start else -1)<=0: continue
			if (a-u).dot(outward)>0 and (b-a).dot(outward)>0:
				local[seg]=true
		return local
	return {}


func _edge_blocked(x: Vector3,y: Vector3,rd: Dictionary,span: int,side: int,skip: Dictionary,cap: Dictionary,at_end: bool) -> bool:
	var pos := (x+y)*0.5
	var id: String=rd.id
	var adjacent:=Tail.edge_neighbors(_source,_grid.get(_cell(pos),[]),id,pos) if at_end and cap.is_empty() else {}
	if not _blocked(pos,id,-1.10,1.10,0.25,skip,adjacent,cap): return false
	if not rd.has("mouths") or not cap.is_empty(): return true
	var outside := _outside_nose(rd,span,side,x,y)
	return outside.is_empty() or _blocked(pos,id,-1.10,1.10,0.25,skip,outside)


func _frames(points: PackedVector3Array) -> PackedVector3Array:
	var result := PackedVector3Array()
	var previous := Vector3.RIGHT
	for i in points.size():
		var dir := points[mini(i+1, points.size()-1)] - points[maxi(0, i-1)]
		var right := dir.cross(UP)
		if right.length_squared() > 0.000001:
			previous = right.normalized()
		result.append(previous)
	return result

func _strip(batch: Batch, a: Vector3, b: Vector3, r: Vector3, s: Vector3, left: float, right: float, ink: Color) -> void:
	batch.quad(a + r * left, a + r * right, b + s * right, b + s * left, ink, UP)

func _carriageway(rd: Dictionary, collect_only := false) -> Dictionary:
	return _build_carriageway.call(rd,collect_only,null)


# The renderer and the support snapshot use the same clipped faces.
func _pieces(q: PackedVector3Array, cut: Dictionary, inset := 0.0) -> Array:
	if cut.is_empty(): return [q]
	if cut.get("curved",false): return Mouth.EdgePath.pieces(q,cut,inset>0)
	var ring := Mouth.clip(q,cut,inset)
	var result := []
	if ring.size()==4: return [ring]
	for k in range(1,ring.size()-1):
		result.append(PackedVector3Array([ring[0],ring[k],ring[k+1],ring[k+1]]))
	return result


# A cut is associated with individual branch segments in the existing grid.
# Keep the host rail on the common straight leg. Split it at the actual
# outside/inside shoulder intersections, even between mesh stations.
func _host_edge(x: Vector3,y: Vector3,r: Vector3,s: Vector3,id: String,ink: Color,post: bool,skip: Dictionary,span: int) -> bool:
	var pos := (x+y)*0.5
	var windows := []
	var noses := []
	var local := {}
	var adjacent := {}
	for seg: Segment in _grid.get(_cell(pos),[]):
		var cut := seg.mouth
		if cut.is_empty() or cut.host!=id: continue
		if cut.get("curved",false):
			if r.dot(cut.normal)<=0 or not cut.spans.has(span): continue
		else:
			if r.dot(cut.normal)<0.99999: continue
			if absf((pos-cut.edge).dot(cut.normal))>0.001 or absf(pos.y+0.045-cut.edge.y)>0.001: continue
		local[seg]=true
		# The first separated segment can still trip the old 25 cm
		# midpoint test. Only this endpoint neighbour shares the nose.
		if adjacent.has(seg.owner_id): continue
		adjacent[seg.owner_id]=cut.last if cut.start else cut.last-1
		var da: float = (x-cut.edge).dot(cut.forward)
		var db: float = (y-cut.edge).dot(cut.forward)
		if absf(db-da)<0.00001: continue
		var a := clampf(inverse_lerp(da,db,cut.open),0,1)
		var b := clampf(inverse_lerp(da,db,cut.close),0,1)
		# Store the cut in the same precision as the interval endpoints.
		if not cut.get("cap",false) and minf(da,db)<=cut.close and cut.close<=maxf(da,db):
			noses.append(Vector2(b,signf(db-da)))
		if a!=b: windows.append(Vector2(minf(a,b),maxf(a,b)))
	if local.is_empty(): return false
	for other: Segment in _grid.get(_cell(pos),[]):
		if adjacent.get(other.owner_id,-1)==other.span: local[other]=true
	if _blocked(pos,id,-1.10,1.10,0.25,skip,local): return false
	windows.sort()
	var first := 0.0
	windows.append(Vector2.ONE)
	for interval: Vector2 in windows:
		if interval.x>first:
			var at_start := false
			for nose: Vector2 in noses:
				if nose.x==(first if nose.y>0 else interval.x):
					_edge_end(x.lerp(y,nose.x),r.lerp(s,nose.x),(x-y)*nose.y)
					at_start=at_start or nose.y>0
			_edge(x.lerp(y,first),x.lerp(y,interval.x),r.lerp(s,first),r.lerp(s,interval.x),ink,post,-1,{},at_start)
		first=maxf(first,interval.y)
	return true


func _edge_end(p: Vector3, n: Vector3, facing: Vector3) -> void:
	# End faces stay inside the two existing profiles. No rail across the gore.
	_solid.quad(p,p-n*0.30,p-n*0.30+UP*0.26,p+UP*0.26,CURB_END,facing)
	_solid.quad(p-n*0.08+UP*0.52,p-n*0.22+UP*0.52,p-n*0.22+UP*0.80,p-n*0.08+UP*0.80,RAIL_END,facing)


# Reconstruct the very same interpolated host section as _host_edge, including
# the span immediately before a knot. Only visit the local segment bucket.
func _rim(cut: Dictionary, p: Vector3, station: float) -> Dictionary:
	var host: Dictionary=_source.get(cut.host,{})
	if host.is_empty() or host.has("fork_side"): return {}
	var pts: PackedVector3Array=host.points
	var best := 0.001
	var hit := {}
	for seg: Segment in _grid.get(_cell(p),[]):
		if seg.owner_id!=cut.host: continue
		var i := seg.span
		if cut.get("curved",false) and not cut.spans.has(i): continue
		var r := (pts[i+1]-pts[maxi(0,i-1)]).cross(UP).normalized()*float(cut.side)
		var s := (pts[mini(i+2,pts.size()-1)]-pts[i]).cross(UP).normalized()*float(cut.side)
		var a := pts[i]-UP*0.045+r*_width(host)
		var b := pts[i+1]-UP*0.045+s*_width(host)
		var u := Mouth.EdgePath.station(cut,a)
		var v := Mouth.EdgePath.station(cut,b)
		if absf(v-u)<0.00001 or station<minf(u,v) or station>maxf(u,v): continue
		var t := inverse_lerp(u,v,station)
		var edge := a.lerp(b,t)
		var distance := edge.distance_to(p)
		if distance<best:
			best=distance
			hit={"axis":r.lerp(s,t),"point":edge}
	return hit


# Intersect offset lines in plan. Limit the miter to the available shared
# run and the width of the opening, even for almost parallel approaches.
func _gore(cut: Dictionary,p: Vector3,h: Vector3,r: Vector3,id: String) -> void:
	var bisector := -(h.normalized()+r.normalized()).normalized()
	var sine := -bisector.dot(h)
	if sine<=0.00001 or bisector.dot(cut.forward)>=0: return
	var reach := minf(2.0*Mouth.HALF,(cut.close-cut.open)*0.5)
	var axis := bisector*minf(1.0/sine,reach/1.12)
	if axis.length()<1.12: return
	var tip := p+axis*1.12
	if cut.get("curved",false):
		tip.y=Mouth.EdgePath.at(cut,tip).y-0.045
	if _blocked(tip,id,-1.10,1.10,0.25,{}, {},cut): return
	axis=(tip-p)/1.12
	for n: Vector3 in [h,r]:
		var a := p+UP*0.018
		var b := p+UP*0.045
		_lines.quad(a,a-n*0.93,a+axis*0.93,a+axis*0.93,BORDER,UP)
		_lines.quad(b-n*1.12,b-n*0.85,b+axis*0.85,b+axis*1.12,PAINT,UP)


func _mouth_edges(cut: Dictionary, a: Vector3, b: Vector3, r: Vector3, s: Vector3, id: String, high: bool) -> void:
	for edge_side in [1,-1]:
		var sign_x: int = cut.side*edge_side
		var x := a+r*sign_x*Mouth.HALF
		var y := b+s*sign_x*Mouth.HALF
		var limit: float = cut.open if edge_side==1 else cut.close
		if cut.get("cap",false): limit=cut.exit[0 if edge_side==1 else 1]
		var lo: float = (x-cut.edge).dot(cut.forward)-limit
		var hi: float = (y-cut.edge).dot(cut.forward)-limit
		if high and edge_side<0 and minf(lo,hi)<0 and not cut.get("cap",false):
			# The narrower soffit separates before the asphalt does.
			# Clip the web against the host's inclined side at each depth.
			var t := clampf(-lo/(hi-lo),0,1)
			var u := x.lerp(y,t)
			var v := u-r.lerp(s,t)*sign_x*1.05
			var l := PackedVector3Array([x-UP*0.42,x-r*sign_x*1.05-UP*1.1,v-UP*1.1,u-UP*0.42])
			if hi<lo:
				l=PackedVector3Array([u-UP*0.42,v-UP*1.1,y-s*sign_x*1.05-UP*1.1,y-UP*0.42])
			var ring := Mouth.clip(l,cut,0.0,true)
			for k in range(1,ring.size()-1):
				_solid.quad(ring[0],ring[k],ring[k+1],ring[k+1],WEB,r*sign_x)
			# Between the two soffits the host also needs a sloping face.
			# Its upper edge is the exact intersection with the ramp web.
			for k in ring.size():
				var m := ring[k-1]
				var n := ring[k]
				if absf(Mouth.depth(m,cut,0,true))>0.0001 or absf(Mouth.depth(n,cut,0,true))>0.0001: continue
				var base: Vector3 = cut.edge-UP*1.145-cut.normal*1.05
				var m0: Vector3 = base+cut.forward*(m-base).dot(cut.forward)
				var n0: Vector3 = base+cut.forward*(n-base).dot(cut.forward)
				if cut.get("curved",false):
					m0=Mouth.EdgePath.at(cut,m,true)-UP*1.145
					n0=Mouth.EdgePath.at(cut,n,true)-UP*1.145
				_solid.quad(m,m0,n0,n,WEB,cut.normal)
		if maxf(lo,hi)<0.00001: continue
		var begin := -lo/(hi-lo) if lo<0 else 0.0
		var finish := -lo/(hi-lo) if hi<0 else 1.0
		var start := x.lerp(y,begin)
		var end := x.lerp(y,finish)
		var normal := r.lerp(s,begin)*sign_x
		var next := r.lerp(s,finish)*sign_x
		if cut.get("curved",false):
			if cut.cap:
				var end_axis: Vector3=cut.face.cross(UP)*sign_x*(1 if cut.start else -1)
				if lo<=0: normal=end_axis
				if hi<=0: next=end_axis
			if lo<=0: start.y=(cut.line[-1].y if cut.cap else Mouth.EdgePath.at(cut,start).y)-0.045
			if hi<=0: end.y=(cut.line[-1].y if cut.cap else Mouth.EdgePath.at(cut,end).y)-0.045
		if not _blocked((start+end)*0.5,id,-1.10,1.10,0.25,{}, {},cut):
			var web_r := normal
			var web_s := next
			var nose_post := false
			if not cut.get("cap",false) and minf(lo,hi)<=0.00001:
				var front := lo<hi
				var p := start if front else end
				var hit := _rim(cut,p,limit)
				if not hit.is_empty():
					if edge_side>0:
						if front:
							normal=hit.axis
							start=hit.point
						else:
							next=hit.axis
							end=hit.point
					else:
						var axis := normal if front else next
						nose_post=front
						_edge_end(p,axis,start-end if front else end-start)
						_gore(cut,p,hit.axis,axis,id)
			_edge(start,end,normal,next,PAINT,true,-1,cut if edge_side<0 else {},nose_post,web_r,web_s)
		elif high:
			_web(start,end,normal,next)


func _build_carriageway(rd: Dictionary, collect_only: bool, slice, hosts_mouth := true) -> Dictionary:
	var records := {"items":[],"beams":[]}
	var p: PackedVector3Array = rd.points
	var rights := _frames(p)
	var h := _width(rd)
	var id: String = rd.id
	var trunk: bool = rd.role == "main"
	var kinds := PackedStringArray()
	for lane in range(1,7):
		kinds.append(Section.kind(rd,lane))
	var marked: bool = not rd.get("kinds",{}).is_empty()
	# Layer small offsets keep coplanar join patches deterministic in an orthographic view.
	var bias := 0.0 if trunk else (-0.024 if rd.role == "ramp" else -0.045)
	var station := 0.0
	var next_pier := 13.0
	var next_lamp := 18.0
	var next_arrow := 22.0
	var last_right := false
	var last_left := false
	var last_join := -30.0
	var side_sign: int = rd.get("fork_side",0)
	var seam: PackedVector3Array = rd.get("fork_seam",PackedVector3Array())
	var returns := {} if collect_only else _rail_returns(rd)
	var ends := {}
	for child in _fork_ends.get(id,{}):
		ends[child] = p[-1]
	var parent := {}
	if side_sign:
		parent[rd.source] = p[0]
	for i in range(1, p.size()):
		if slice!=null and slice.due("supports"):
			await slice.resume
			if slice.cancelled:
				return {}
		var a := p[i-1] + UP * bias
		var b := p[i] + UP * bias
		var len := a.distance_to(b)
		if len < 0.0001:
			continue
		var f := (b-a) / len
		var r := rights[i-1]
		var s := rights[i]
		var n0 := Section.count_at(rd,i-1)
		var n1 := Section.count_at(rd,i)
		var h0 := 1.0+LANE*0.5*n0
		var h1 := 1.0+LANE*0.5*n1
		var left_a := a-r*h
		var left_b := b-s*h
		var right_a := a+r*(2.0*h0-h)
		var right_b := b+s*(2.0*h1-h)
		# Inside shoulders share the exact same edge until both have room.
		# Never move the lane origin used by paint, arrows or the drive path.
		var paint_a := left_a+r
		var paint_b := left_b+s
		var inner_left := side_sign>0 and i<seam.size()
		var inner_right := side_sign<0 and i<seam.size()
		var opening := side_sign!=0 and i==seam.size()
		var left_axis := rights[0] if opening and side_sign>0 else r
		var right_axis := rights[0] if opening and side_sign<0 else r
		if side_sign and i<=seam.size():
			if side_sign>0:
				left_a = seam[i-1]+UP*bias
				if inner_left: left_b = seam[i]+UP*bias
			else:
				right_a = seam[i-1]+UP*bias
				if inner_right: right_b = seam[i]+UP*bias
		var center := (left_a+left_b+right_a+right_b)*0.25
		var cut := Mouth.section(rd,i-1)
		var lateral := (r+s) * 0.5
		var ground := _ground(center)
		if not collect_only:
			_use_block(center)
			var strips := [PackedVector3Array([left_a,right_a,right_b,left_b])]
			if cut.get("curved",false):
				# Preserve the drive line as a mesh edge across a sloping fan.
				strips=[PackedVector3Array([left_a,a,b,left_b]),PackedVector3Array([a,right_a,right_b,b])]
			for strip in strips:
				for face in _pieces(strip,cut):
					_surface.quad(face[0],face[1],face[2],face[3],ROAD,UP)
		# Continuous deck soffit plus a darker, recessed trapezoidal beam.
		if maxf(a.y, b.y) - ground > 0.10:
			var corners := PackedVector3Array([left_a+r*1.05-UP*1.10,right_a-r*1.05-UP*1.10,
				right_b-s*1.05-UP*1.10,left_b+s*1.05-UP*1.10])
			if side_sign>0 and i<=seam.size():
				corners[0] = left_a-UP*1.10
			if inner_left:
				corners[3] = left_b-UP*1.10
			if side_sign<0 and i<=seam.size():
				corners[1] = right_a-UP*1.10
			if inner_right:
				corners[2] = right_b-UP*1.10
			for face in _pieces(corners,cut,1.05):
				records.beams.append({"owner":id,"span":i-1,"station":station,"bottom":face})
				if not collect_only:
					_solid.quad(face[0],face[1],face[2],face[3],WEB,-UP)
		var parts := []
		if station >= next_pier and center.y-ground > 1.60:
			parts = _pier_parts(center,lateral,id,(h0+h1)*0.5,ground,i-1,station+len*0.5)
			if not parts.is_empty():
				next_pier = station+(28.0 if trunk else 23.0)
		if collect_only:
			records.items.append_array(parts)
			station += len
			continue
		if not cut.is_empty():
			_mouth_edges(cut,a,b,r,s,id,center.y-ground>0.1)
			last_join = station
			last_left = cut.side>0
			last_right = cut.side<0
			if not parts.is_empty():
				_emit_pier(parts,(h0+h1)*0.5)
				records.items.append_array(parts)
			station += len
			continue
		var skip := parent if side_sign and i<=seam.size() else ends
		var cap: Dictionary = Mouth.EdgePath.cap_at(rd,center) if rd.has("mouths") else {}
		var check_end:bool=rd.role=="custom" and (i==1 or i==p.size()-1)
		var left := inner_left or _edge_blocked(left_a,left_b,rd,i-1,-1,skip,cap,check_end)
		var right := inner_right or _edge_blocked(right_a,right_b,rd,i-1,1,skip,cap,check_end)
		if inner_left or inner_right:
			var u := rights[0]*side_sign
			var x := seam[i-1]+UP*bias
			var y := seam[i]+UP*bias
			var ca := clampf((p[i-1]-p[0]).dot(u),0.0,1.0)
			var cb := clampf((p[i]-p[0]).dot(u),0.0,1.0)
			# Taper from half a stripe to the ordinary shoulder profile.
			# Keep the same end section on both sides of the transition.
			if i<=2: cb = 0.0
			if i<=3: ca = 0.0
			if i==seam.size()-1: cb = 1.0
			if cb>0.0:
				# Start at the wide edge so the first triangular strip has
				# a defined normal, even where its two rear vertices coincide.
				_lines.quad(y+UP*0.018,y+UP*0.018+u*(cb*0.93),x+UP*0.018+u*(ca*0.93),x+UP*0.018,BORDER,UP)
			x += UP*0.045
			y += UP*0.045
			_lines.quad(x+u*(ca*0.85),x+u*(0.13+ca*0.99),y+u*(0.13+cb*0.99),y+u*(cb*0.85),PAINT,UP)
		var fixed_l := hosts_mouth and not inner_left and _host_edge(left_a,left_b,-left_axis,-s,id,YELLOW if trunk else PAINT,not last_left,skip,i-1)
		var fixed_r := hosts_mouth and not inner_right and _host_edge(right_a,right_b,right_axis,s,id,PAINT,not last_right,skip,i-1)
		if not left and not fixed_l:
			_edge(left_a,left_b,-left_axis,-s,YELLOW if trunk else PAINT,not last_left,i-seam.size() if side_sign>0 else -1,returns.get(i,{}))
		if not right and not fixed_r:
			_edge(right_a,right_b,right_axis,s,PAINT,not last_right,i-seam.size() if side_sign<0 else -1,returns.get(-i,{}))
		if left or right:
			last_join = station
			if center.y - ground > 0.1:
				if left and not inner_left and not fixed_l:
					_web(left_a,left_b,-left_axis,-s,opening and side_sign>0)
				if right and not inner_right and not fixed_r:
					_web(right_a,right_b,right_axis,s,opening and side_sign<0)
		if i>1 and not trunk and rd.role!="custom":
			if left != last_left:
				_nose(a+r*(h0-h),h0,id,-r, f if left else -f)
			if right != last_right:
				_nose(a+r*(h0-h),h0,id,r, f if right else -f)
		last_left = left
		last_right = right
		if marked:
			_special(paint_a,paint_b,r,s,kinds,n0,n1,station,len)
		# A fixed phase in metres preserves the dash pattern across sampling changes.
		var offset := -fmod(station, 10.0)
		while offset < len:
			var t0 := maxf(0.0, offset) / len
			var t1 := minf(len, offset + 4.6) / len
			if t1 > t0:
				for j in range(1, ceili(maxf(n0,n1))):
					if kinds[j-1]!="normal" or kinds[j]!="normal":
						continue
					var x := 1.0-h+j*LANE
					_divider(a,b,r,s,n0,n1,j,x,t0,t1,PAINT)
			offset += 10.0
		if station >= next_arrow and station-last_join > 9.0 and i+2 < p.size():
			for j in floori(minf(n0,n1)):
				if kinds[j]=="normal":
					_arrow(_lines,(a+b)*0.5+lateral*(1.0-h+(j+0.5)*LANE)+UP*0.07,f,lateral,PAINT)
			next_arrow = station + (118.0 if trunk else 84.0)
		if not parts.is_empty():
			_emit_pier(parts,(h0+h1)*0.5)
			records.items.append_array(parts)
		if station >= next_lamp and not left and (trunk or not right):
			var side := -lateral if trunk else lateral
			var foot := center + side*((h0+h1)*0.5 - 0.22)
			if not _blocked(foot, id, -0.5, 11.0, 2.5):
				_light(foot, side, f, trunk)
				next_lamp = station + (56.0 if trunk else 72.0)
		station += len
	if collect_only:
		return records
	# Caps face out of open road ends, and keep the viaduct solid in ground views.
	for i in [0, p.size()-1]:
		if not Mouth.section(rd,0 if i==0 else i-1).is_empty(): continue
		if (i==0 and side_sign) or (i>0 and not ends.is_empty()):
			continue
		var actual := _half(rd,i)
		var top := p[i] + UP * bias + rights[i]*(actual-h)
		_use_block(top)
		var right := rights[i] * actual
		var normal := (p[i]-p[1 if i==0 else i-1]).normalized()
		_solid.quad(top-right, top+right, top+right-UP*1.10, top-right-UP*1.10, CONCRETE, normal)
	return records

# Clip an interior line to the interval where there is pavement on both sides.
func _divider(a: Vector3, b: Vector3, r: Vector3, s: Vector3, n0: float, n1: float,
		lane: int, x: float, t0: float, t1: float, paint: Color) -> void:
	var minimum := lane + 0.10
	if maxf(n0,n1)<minimum:
		return
	if n0<minimum:
		t0 = maxf(t0,(minimum-n0)/(n1-n0))
	if n1<minimum:
		t1 = minf(t1,(minimum-n0)/(n1-n0))
	if t1>t0:
		_strip(_lines,a.lerp(b,t0)+UP*0.055,a.lerp(b,t1)+UP*0.055,
			r.lerp(s,t0),r.lerp(s,t1),x-0.115,x+0.115,paint)

func _special(a: Vector3, b: Vector3, r: Vector3, s: Vector3, kinds: PackedStringArray,
		n0: float, n1: float, station: float, length_m: float) -> void:
	# On a short, steep taper several lane boundaries may occur in a single
	# centreline span. Split this paint span at each complete lane boundary.
	var cut := floorf(minf(n0,n1)+0.00001)+1.0
	if cut < maxf(n0,n1)-0.00001:
		var fraction := (cut-n0)/(n1-n0)
		var point := a.lerp(b,fraction)
		var axis := r.lerp(s,fraction)
		_special(a,point,r,axis,kinds,n0,cut,station,length_m*fraction)
		_special(point,b,axis,s,kinds,cut,n1,station+length_m*fraction,length_m*(1.0-fraction))
		return
	for j in ceili(maxf(n0,n1)):
		var kind := kinds[j]
		var edge := j*LANE
		if j>0 and (kind!="normal" or kinds[j-1]!="normal"):
			var color := YELLOW if kind=="shoulder" or kinds[j-1]=="shoulder" else PAINT
			_divider(a,b,r,s,n0,n1,j,edge,0.0,1.0,color)
		if kind=="normal":
			continue
		var w0 := clampf(n0-j,0.0,1.0)*LANE
		var w1 := clampf(n1-j,0.0,1.0)*LANE
		var color := BUS if kind=="bus" else (BARRICADE if kind=="closed" else BORDER)
		var u := a + r*edge + UP*0.026
		var v := b + s*edge + UP*0.026
		if w0>0.001:
			_lines.quad(u,u+r*w0,v+s*w1,v,color,UP)
		else:
			_lines.quad(v,v+s*w1,u+r*w0,u,color,UP)
		var interval := 4.8 if kind=="shoulder" else (12.0 if kind=="closed" else 38.0)
		var pos := fposmod(interval*0.35 - station,interval)
		while pos<length_m:
			var t := pos/length_m
			var width := lerpf(w0,w1,t)
			var across := r.lerp(s,t).normalized()
			var forward := (b-a).normalized()
			var center := u.lerp(v,t)+across*(width*0.5)+UP*0.058
			var slope := absf(n1-n0)*LANE / maxf(length_m,0.00001)
			if kind=="shoulder" and width>0.90 and slope<0.25:
				var d := across*(width*0.37)+forward*0.93
				var step := forward*0.37
				_lines.quad(center-d,center+d,center+d+step,center-d+step,YELLOW,UP)
			elif kind=="closed" and width>3.2 and slope<0.35:
				for sign_x in [-1,1]:
					var d: Vector3 = across*(0.97*sign_x)+forward*1.62
					var step := across*0.35
					_lines.quad(center-d,center+d,center+d+step,center-d+step,PAINT,UP)
				var foot := center - across*1.27 - UP*0.07
				_frustum(foot,foot+UP*0.09,across,0.26,0.26,0.26,0.26,POST)
				_frustum(foot+UP*0.09,foot+UP*0.44,across,0.21,0.21,0.13,0.13,CONE)
				_frustum(foot+UP*0.44,foot+UP*0.64,across,0.13,0.13,0.09,0.09,PAINT)
				_frustum(foot+UP*0.64,foot+UP*0.88,across,0.09,0.09,0.036,0.036,CONE)
			elif kind=="bus" and width>3.4 and slope<0.20:
				_bus_mark(center,forward,across)
			pos += interval

# Stencil lettering is mesh geometry, so it remains legible in the exported GLB.
func _bus_mark(c: Vector3, f: Vector3, r: Vector3) -> void:
	const STENCIL := ["11001010111","10101010100","11001010111","10101010001","11001110111"]
	for row in STENCIL.size():
		for col in STENCIL[row].length():
			if STENCIL[row][col]=="1":
				var origin: Vector3 = c+r*((col-5)*0.23)+f*((2-row)*0.57)
				_strip(_lines,origin-f*0.286,origin+f*0.286,r,r,-0.116,0.116,PAINT)

# Taper the painted gore between the shoulder stripes, in the joining direction.
func _nose(at: Vector3, h: float, id: String, side: Vector3, back: Vector3) -> void:
	var best := INF
	var best_id := ""
	var near := at
	var width := 0.0
	var tangent := Vector3.FORWARD
	for seg: Segment in _grid.get(_cell(at+side*h), []):
		if seg.owner_id==id or _source[seg.owner_id].role!="main":
			continue
		var t := clampf((at-seg.a).dot(seg.delta)*seg.inv_length_sq,0,1)
		var foot := seg.a + seg.delta*t
		var dist := at.distance_to(foot)
		# Reinsertion changes grid order. Break exact ties by stable road ID.
		if (dist < best or (dist == best and seg.owner_id < best_id)) and (foot-at).dot(side)>0.0 and absf(at.y-foot.y)<0.5:
			best = dist
			best_id = seg.owner_id
			near = foot
			width = seg.half_width+t*seg.width_change
			tangent = seg.delta.normalized()
	if absf(best-width-h)>1.65 or absf(tangent.dot(back))<0.63:
		return
	var branch := at + side*(h-1.0)
	var main := near + (at-near).normalized()*(width-1.0)
	var forward := (back + tangent*signf(back.dot(tangent))).normalized()
	var nose := (branch+main)*0.5 + forward*clampf(2.1/maxf(absf(side.dot(tangent)),0.10),2.85,12.0)
	var y := maxf(at.y,near.y)+0.083
	branch.y = y
	main.y = y
	nose.y = y
	var along := (main-branch).normalized()
	_lines.quad(nose,branch-along*0.12,branch+along*0.12,nose+along*0.18,PAINT,UP)
	_lines.quad(nose,main+along*0.12,main-along*0.12,nose-along*0.18,PAINT,UP)
	for k in range(1,4):
		var alpha := k*0.22
		var l := branch.lerp(nose,alpha)
		var r := main.lerp(nose,alpha)
		var peak := (l+r)*0.5+forward*0.51
		_lines.quad(l,peak,peak+forward*0.24,l+forward*0.24,PAINT,UP)
		_lines.quad(r,peak,peak+forward*0.24,r+forward*0.24,PAINT,UP)

# Continue the lower beam below the break in the rail, including elevated gores.
func _web(x: Vector3, y: Vector3, r: Vector3, s: Vector3, opening := false) -> void:
	_solid.quad(x, x-UP*0.42,y-UP*0.42,y, CONCRETE, r)
	_solid.quad(x-UP*0.42, x-r*(0.0 if opening else 1.05)-UP*1.1, y-s*1.05-UP*1.1, y-UP*0.42, WEB, r)

# A terminating neighbour can still carry a car up to the end plane.
# Keep the inner barrier on the shoulder, then taper back to its old edge.
func _rail_returns(rd: Dictionary) -> Dictionary:
	var spans := {}
	for cut in rd.get("mouths",[]):
		if not cut.get("cap",false): continue
		var step := 1 if cut.start else -1
		var index: int=cut.last
		# Stop at the first separated section. A loop returning near the
		# same end plane must not inherit this taper.
		while index+step>=0 and index+step<rd.points.size():
			var axis: Vector3=rd.points[index+step]-rd.points[index]
			if axis.dot(cut.face)<=0: break
			if (rd.points[index]-cut.line[-1]).dot(cut.face)>=8.0+Mouth.HALF: break
			spans[maxi(index,index+step)*cut.side]=cut
			index+=step
	return spans


func _inset(cut: Dictionary,point: Vector3) -> float:
	if not cut.get("cap",false): return 0.0
	var host: Dictionary=_source.get(cut.host,{})
	if host.get("lanes",0)<2: return 0.0
	var run: float=(point-cut.line[-1]).dot(cut.face)
	# A 10.7 m bus extends 5.35 m beyond its centre.
	return 0.80*(1.0-smoothstep(5.5,8.0,run))


func _edge(x: Vector3, y: Vector3, r: Vector3, s: Vector3, stripe: Color, need_post: bool, after_split := -1, cut := {}, nose_post := false, web_r := Vector3.ZERO, web_s := Vector3.ZERO) -> void:
	var out := (r+s)*0.5
	var gx := _ground(x)
	var gy := _ground(y)
	_strip(_lines,x+UP*0.018,y+UP*0.018,r,s,-0.93,0.0,BORDER)
	var outer_x := x
	var outer_y := y
	if cut.get("cap",false):
		x-=r*_inset(cut,x)
		y-=s*_inset(cut,y)
	if x!=outer_x or y!=outer_y:
		_solid.quad(outer_x,outer_x-UP*0.42,outer_y-UP*0.42,outer_y,CONCRETE,out)
	# Keep the paint inside the curb, including during the taper.
	var px := outer_x-r*maxf(0,x.distance_to(outer_x)-0.50)
	var py := outer_y-s*maxf(0,y.distance_to(outer_y)-0.50)
	_strip(_lines,px+UP*0.045,py+UP*0.045,r,s,-1.12,-0.85,stripe)
	# Continue the original deck web at its original station.
	var rail_x := x
	var rail_y := y
	_solid.quad(x+UP*0.26, x-UP*0.26, y-UP*0.26, y+UP*0.26, CONCRETE, out)
	_solid.quad(x-UP*0.26, x-UP*0.42, y-UP*0.42, y-UP*0.26, STEEL, out)
	_solid.quad(x-r*0.30, x-r*0.30+UP*0.26, y-s*0.30+UP*0.26, y-s*0.30, CONCRETE, -out)
	_strip(_solid, x+UP*0.26, y+UP*0.26, r, s, -0.30, 0.0, COPING)
	x=outer_x
	y=outer_y
	if maxf(x.y-gx,y.y-gy) > 0.10:
		if web_r==Vector3.ZERO: web_r=r
		if web_s==Vector3.ZERO: web_s=s
		_solid.quad(x-UP*0.42, x-web_r*(0.0 if after_split==0 else 1.05)-UP*1.1, y-web_s*1.05-UP*1.1, y-UP*0.42, WEB, out)
	x=rail_x
	y=rail_y
	# A narrow cap and both faces keep the crash rail legible from both sides.
	_solid.quad(x-r*0.22+UP*0.52, x-r*0.22+UP*0.80, y-s*0.22+UP*0.80, y-s*0.22+UP*0.52, STEEL, -out)
	_solid.quad(x-r*0.08+UP*0.52, x-r*0.08+UP*0.80, y-s*0.08+UP*0.80, y-s*0.08+UP*0.52, STEEL, out)
	_strip(_solid, x+UP*0.80, y+UP*0.80, r, s, -0.22, -0.08, COPING)
	if need_post:
		var k := x - r*0.15
		var v := UP.cross(r)*0.068
		# A centered post would project 68 mm past a capped rail. Keep the
		# entire foot on this curb, even if only a short sliver survived.
		if nose_post:
			var run := y-s*0.15-k
			v=run.normalized()*minf(0.068,run.length()*0.5)
			k+=v
		_solid.quad(k-v+UP*0.26, k+v+UP*0.26, k+v+UP*0.56, k-v+UP*0.56, POST, -r)
		_solid.quad(k-v+UP*0.26, k+v+UP*0.26, k+v+UP*0.56, k-v+UP*0.56, POST, r)
	x=outer_x
	y=outer_y
	if minf(x.y-gx,y.y-gy) < 2.5:
		x.y = gx - 0.115
		y.y = gy - 0.115
		if after_split in [0,1]:
			var u := 0.0 if after_split==0 else 0.4
			_contact.quad(x-r*0.06,x+r*u,y+s*(0.4 if after_split==0 else 0.52),y-s*0.06,Color(0.05,0.12,0.13,0.21),UP)
		else:
			_strip(_contact, x, y, r, s, -0.06, 0.52, Color(0.05, 0.12, 0.13, 0.21))

func _arrow(batch: Batch, c: Vector3, f: Vector3, r: Vector3, color: Color) -> void:
	var tail := c - f*2.65
	var neck := c + f*0.82
	var tip := c + f*2.78
	batch.quad(tail-r*0.15, tail+r*0.15, neck+r*0.15, neck-r*0.15, color, UP)
	for side in [-1.0,1.0]:
		batch.quad(tip, neck+r*(0.82*side)-f*0.40, neck+r*(0.15*side), neck, color, UP)

func _frustum(bottom: Vector3, top: Vector3, r: Vector3, x1: float, z1: float, x2: float, z2: float, tint: Color) -> void:
	var f := r.cross(UP)
	var a := bottom-r*x1-f*z1
	var b := bottom+r*x1-f*z1
	var c := bottom+r*x1+f*z1
	var d := bottom-r*x1+f*z1
	var e := top-r*x2-f*z2
	var g := top+r*x2-f*z2
	var h := top+r*x2+f*z2
	var j := top-r*x2+f*z2
	_solid.quad(a,b,g,e,tint,-f)
	_solid.quad(b,c,h,g,tint,r)
	_solid.quad(c,d,j,h,tint,f)
	_solid.quad(d,a,e,j,tint,-r)
	_solid.quad(e,g,h,j,tint,UP)

func _pier_parts(c: Vector3, right: Vector3, id: String, h: float, ground: float,
		span: int, station: float) -> Array:
	var half := minf(1.7, h*0.30)
	if _blocked(c, id, ground-c.y-0.3, 0.1, half+0.85):
		return []
	return ClearanceGeometry.pier(id,span,c,right,h,ground,station)


func _pier(c: Vector3, right: Vector3, id: String, h: float, ground: float) -> bool:
	var parts := _pier_parts(c,right,id,h,ground,-1,-1)
	if parts.is_empty():
		return false
	_emit_pier(parts,h)
	return true


func _emit_pier(parts: Array, h: float) -> void:
	for part in parts:
		_frustum(part.base,part.cap,part.right,part.foot.x,part.foot.y,part.head.x,part.head.y,
			WEB if part.kind == "foot" else CONCRETE)
	var base: Vector3 = parts[0].base
	var right: Vector3 = parts[0].right
	var half := minf(1.7,h*0.30)
	_strip(_contact, base-right.cross(UP)*1.65+UP*0.08, base+right.cross(UP)*1.65+UP*0.08, right, right, -half-1.0, half+1.0, Color(0.03,0.10,0.11,0.21))

func _light(foot: Vector3, out: Vector3, f: Vector3, trunk: bool) -> void:
	var peak := foot + UP*(7.4 if trunk else 5.6)
	var head := peak - out*1.90 + UP*0.60
	_frustum(foot,foot+UP*1.10,out,0.17,0.17,0.14,0.14,POST)
	_frustum(foot+UP*1.10,peak,out,0.11,0.11,0.068,0.068,STEEL)
	_solid.quad(peak-UP*0.08,peak+UP*0.09,head+UP*0.07,head-UP*0.06,STEEL,f)
	_solid.quad(peak-UP*0.08,peak+UP*0.09,head+UP*0.07,head-UP*0.06,STEEL,-f)
	_frustum(head-UP*0.08,head+UP*0.10,out,0.42,0.17,0.37,0.13,POST)
	_solid.quad(head-out*0.42-f*0.17-UP*0.08,head-out*0.42+f*0.17-UP*0.08,head+out*0.42+f*0.17-UP*0.08,head+out*0.42-f*0.17-UP*0.08,GLASS,-UP)
