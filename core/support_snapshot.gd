extends RefCounted
## In-memory evidence for one renderer revision. Freeze the packed arrays
## explicitly: a dictionary may expose mutable shared buffers.
const Terrain = preload("res://core/terrain_cache.gd")

var _renderer: WeakRef
var _version: int
var _geometry: Dictionary
var _records: Dictionary
var _failure: String
var _terrain
var _height_revision: int
var _candidate: String
var _affected: Array
var _owners
var affected: Array:
	get: return _affected.duplicate()
var revision: int:
	get: return _version
var preview_id: String:
	get: return _candidate
var complete: bool:
	get: return reason().is_empty()
var items: Array:
	get: return _flatten("items")
var beams: Array:
	get: return _flatten("beams")


static func key(road: Dictionary) -> Array:
	return [road.get("role",""),road.get("lanes",0),road.get("points",PackedVector3Array()),
		road.get("widths",PackedFloat32Array()),road.get("id",""),
		road.get("fork_side",0),road.get("fork_seam",PackedVector3Array()),
		road.get("source","") if road.has("fork_side") else "",
		road.get("fork_first",0),road.get("source_t") if road.has("fork_side") else null,
		road.get("source_lane") if road.has("fork_side") else null,road.get("mouths",[])]


static func capture(road: Dictionary) -> Array:
	var info := key(road)
	info[2] = info[2].duplicate()
	info[3] = info[3].duplicate()
	info[6] = info[6].duplicate()
	info[-1] = info[-1].duplicate(true)
	return info


static func probe(terrain):
	if terrain == null:
		return null
	if terrain is Terrain:
		var copy := Terrain.new()
		copy.source = terrain.source
		return copy
	return null


static func terrain_version(terrain) -> int:
	return terrain.height_revision if terrain is Terrain else 0


func _init(view, version: int, geometry: Dictionary, records: Dictionary,
		changed: Array, candidate := "", failure := "", owners = null) -> void:
	_owners=owners.duplicate() if owners!=null else null
	_renderer = weakref(view)
	_version = version
	_geometry = geometry.duplicate()
	_records = records.duplicate()
	_candidate = candidate
	_failure = failure
	_terrain = view.terrain
	_height_revision = terrain_version(_terrain)
	_affected = changed.duplicate()
	_affected.sort()


func _flatten(field: String) -> Array:
	var ids := _records.keys()
	ids.sort()
	var result := []
	for id in ids:
		result.append_array(_records[id][field])
	var copy := result.duplicate(true)
	if field == "beams":
		for beam in copy:
			beam.bottom = beam.bottom.duplicate()
	return copy


# Adding a road can move supports well beyond the new road's own outline.
# Compare actual solid records, including mounts, not just their owner IDs.
func changed_solids() -> Dictionary:
	var view = _renderer.get_ref()
	var changed := {}
	for owner in _affected:
		if owner==_candidate:continue
		var old := {}
		for item in view._support_parts[owner]["items"]:
			old[item.id]=item
		for item in _records[owner]["items"]:
			if item!=old.get(item.id,{}):changed[item.id]=true
	return changed


func reason() -> String:
	if not _failure.is_empty():
		return _failure
	var view = _renderer.get_ref()
	if view == null or view.support_revision != _version:
		return "stale_supports"
	if view.terrain != _terrain or terrain_version(_terrain) != _height_revision:
		return "stale_terrain"
	if _terrain is Terrain and not _terrain.source.is_null() and not _terrain.source.is_valid():
		return "stale_terrain"
	if not view.supports_current(_owners):
		return "stale_supports"
	if _records.size() != _geometry.size():
		return "missing_supports"
	return ""


## Compare against geometry actually indexed by RampClearance, including a
## substituted draft. An old commit cannot stand in for a changed candidate.
func validate(candidate: Dictionary, roads: Dictionary, indexed_keys: Dictionary,
		terrain, indexed_terrain: int) -> String:
	var error := reason()
	if not error.is_empty():
		return error
	if terrain != _terrain or indexed_terrain != _height_revision:
		return "terrain_mismatch"
	var id: String = candidate.id
	if not _candidate.is_empty() and _candidate != id:
		return "candidate_mismatch"
	if _geometry.get(id) != key(candidate):
		return "candidate_mismatch"
	if _geometry.size() != roads.size()+int(not roads.has(id)):
		return "network_mismatch"
	for owner in roads:
		if owner == id:
			continue
		if not _geometry.has(owner) or _geometry[owner] != indexed_keys.get(owner) \
				or _geometry[owner] != key(roads[owner]):
			return "network_mismatch"
	return ""
