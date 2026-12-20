extends RefCounted
## Single-road query. A preview shadows any committed road with the same ID.
## Always pass a support snapshot for the actual proposed network, including
## the candidate. Omitted or partial snapshots can never produce a pass.
const Siblings = preload("res://core/sibling_mouth.gd")
const Geo = preload("res://core/clearance_geometry.gd")
const Overlap = preload("res://core/clearance_overlap.gd")
const Lane = preload("res://core/custom_lane.gd")
const Supports = preload("res://core/support_snapshot.gd")
const CELL := 24.0
const MAX_CELLS := 1024
const JOIN_RUN := 180.0
const JOIN_HEIGHT := 1.10
const DEFAULT_CLEAR := 5.0 # Editor preview target, configurable by caller.

var stats := {}
var revision := 0
var _roads := {}
var _indexed_keys := {}
var _spans := {}
var _grid := {}
var _large := []
var _terrain
var _terrain_version := 0
var _rejected := {}
# Per-request, private to reader(). One entry per host support ID. A new
# snapshot is still collected and validated for every candidate.
var _host_parts := {}
var _host_hits := {}
var _fork_ends := {}


## Independent of spatial buckets and prior calls. Brute-force reference
## checks the same candidate against every span, not unrelated road pairs.
static func analyze(candidate: Dictionary, roads: Array, supports = null,
		required := DEFAULT_CLEAR, terrain = null) -> Dictionary:
	var audit = new()
	audit._fork_ends = Geo.Boundary.ends(roads)
	audit._terrain = terrain
	audit._terrain_version = Supports.terrain_version(terrain)
	var probe = Supports.probe(terrain) if supports is Supports and not supports.preview_id.is_empty() else terrain
	for road in roads:
		audit._add(road,false,probe)
	return audit._query(candidate,supports,required,false)


func rebuild(roads: Array, terrain = null) -> void:
	revision += 1
	_host_parts.clear()
	_host_hits.clear()
	_fork_ends = Geo.Boundary.ends(roads)
	_roads.clear()
	_indexed_keys.clear()
	_spans.clear()
	_grid.clear()
	_large.clear()
	_rejected.clear()
	_terrain = terrain
	_terrain_version = Supports.terrain_version(terrain)
	for road in roads:
		_add(road,true,terrain)


## Match P1B: replacement/deletion detected by identity, in-place or terrain
## edits must list every affected road. A snapshot is never cached here.
func update_local(roads: Array, dirty: Dictionary) -> Array:
	revision += 1
	_host_parts.clear()
	_host_hits.clear()
	if _terrain_version != Supports.terrain_version(_terrain) and dirty.is_empty():
		# No affected area was supplied. Rebuild before trusting a new terrain.
		rebuild(roads,_terrain)
		var refreshed := _roads.keys()
		refreshed.sort()
		return refreshed
	if not dirty.is_empty() or _roads.is_empty():
		_terrain_version = Supports.terrain_version(_terrain)
	var current := {}
	var ends := Geo.Boundary.ends(roads)
	dirty = dirty.duplicate()
	for parent in _fork_ends:
		if not ends.has(parent): dirty[parent] = true
	for parent in ends:
		if not _fork_ends.has(parent): dirty[parent] = true
	_fork_ends = ends
	var duplicate := {}
	for road in roads:
		var key: String = road.get("id","")
		if current.has(key):
			duplicate[key] = true
		else:
			current[key] = road
	var changes := []
	for id in _roads.keys():
		if not current.has(id) or dirty.has(id) or not is_same(current[id],_roads[id]) \
				or (_rejected.get(id) == "duplicate_id" and not duplicate.has(id)):
			for part: Geo.Part in _spans.get(id,[]):
				var keys := _cells(part.bounds)
				if keys.is_empty():
					_large.erase(part)
				for key in keys:
					_grid[key].erase(part)
					if _grid[key].is_empty():
						_grid.erase(key)
			_roads.erase(id)
			_indexed_keys.erase(id)
			_spans.erase(id)
			_rejected.erase(id)
			changes.append(id)
	for id in current:
		if not _roads.has(id):
			_add(current[id],true,_terrain)
			if not changes.has(id):
				changes.append(id)
		if duplicate.has(id):
			_rejected[id] = "duplicate_id"
	changes.sort()
	return changes


func check(candidate: Dictionary, supports = null, required := DEFAULT_CLEAR) -> Dictionary:
	return _query(candidate,supports,required,true)


## Also audit supports on re-planned neighbors against third-party roads.
## The neighborhood belongs to the latest edit, not the entire project.
func check_affected(candidate: Dictionary, snapshot: Supports, required := DEFAULT_CLEAR,
		indexed := true) -> Dictionary:
	return _query(candidate,snapshot,required,indexed,true)


# A suspended audit owns its stats, borrowing the committed read-only index.
# The driver checks revision before every resumption.
func reader():
	var copy = new()
	copy.revision = revision
	copy._roads = _roads
	copy._fork_ends = _fork_ends
	copy._indexed_keys = _indexed_keys
	copy._spans = _spans
	copy._grid = _grid
	copy._large = _large
	copy._terrain = _terrain
	copy._terrain_version = _terrain_version
	copy._rejected = _rejected
	return copy


func check_affected_sliced(candidate: Dictionary, snapshot: Supports, required: float, slice) -> Dictionary:
	return await _query_sliced(candidate,snapshot,required,true,true,slice)


static func _valid(road: Dictionary) -> bool:
	if not road.get("id") is String or road.id.is_empty() or not road.get("points") is PackedVector3Array:
		return false
	if road.points.size() < 2 or not road.get("lanes") is int or road.lanes not in range(1,7):
		return false
	var widths = road.get("widths",PackedFloat32Array())
	if not widths is PackedFloat32Array or (not widths.is_empty() and widths.size() != road.points.size()):
		return false
	for w in widths:
		if not is_finite(w) or w < 1 or w > 6:
			return false
	for p: Vector3 in road.points:
		if not p.is_finite():
			return false
	return true


static func _cells(rect: Rect2) -> Array:
	var keys := []
	var first := Vector2i((rect.position/CELL).floor())
	var last := Vector2i((rect.end/CELL).floor())
	if (last.x-first.x+1)*(last.y-first.y+1) > MAX_CELLS:
		return keys
	for x in range(first.x,last.x+1):
		for y in range(first.y,last.y+1):
			keys.append(Vector2i(x,y))
	return keys


func _add(road: Dictionary, index: bool, ground) -> void:
	add_sliced.call(road,index,ground,null)


func add_sliced(road: Dictionary, index: bool, ground, slice) -> void:
	var id: String = road.get("id","")
	if _roads.has(id):
		_rejected[id] = "duplicate_id"
		return
	_roads[id] = road
	if not _valid(road):
		_rejected[id] = "invalid_road"
		return
	_indexed_keys[id] = Supports.capture(road)
	var spans := await Geo.deck_sliced(road,ground,slice,_fork_ends.has(id))
	if slice!=null and slice.cancelled:
		return
	_spans[id] = spans
	if spans.size() != road.points.size()-1:
		_rejected[id] = "degenerate_span"
	for part in spans:
		if part.folded:
			_rejected[id] = "folded_span"
		if not index:
			continue
		var keys := _cells(part.bounds)
		if keys.is_empty():
			_large.append(part)
		for key in keys:
			_grid.get_or_add(key,[]).append(part)


func _near(part: Geo.Part, indexed: bool) -> Array:
	var keys := _cells(part.bounds) if indexed else []
	if keys.is_empty():
		var all := []
		for spans in _spans.values():
			all.append_array(spans)
		return all
	var unique := {}
	for key in keys:
		for item in _grid.get(key,[]):
			unique[item] = true
	for item in _large:
		unique[item] = true
	return unique.keys()


# Same boundaries (including touching edges) as _pair. Keep overlarge
# supports in a fallback list and consider every body for overlarge queries.
func _near_bodies(part: Geo.Part, bodies: Array, grid: Dictionary, large: Array, sliced: bool) -> Array:
	if not sliced:
		return bodies
	var keys := _cells(part.bounds)
	if keys.is_empty():
		return bodies
	var found := {}
	for cell in keys:
		var bucket: Array = grid.get(cell,[])
		stats.bounds_tests += bucket.size()
		for body: Geo.Part in bucket:
			if part.bounds.intersects(body.bounds,true):
				found[body] = true
	for body in large:
		found[body] = true
	return found.keys()


func _query(candidate: Dictionary, supports, required: float, indexed: bool, neighbors := false) -> Dictionary:
	return _query_sliced.call(candidate,supports,required,indexed,neighbors,null)


# Only the appended road and newly created/repositioned solids can introduce
# a collision. Retain the full check_affected contract for edits and audits.
func check_link(candidate: Dictionary, snapshot: Supports) -> Dictionary:
	return _query_sliced.call(candidate,snapshot,DEFAULT_CLEAR,true,true,null,true)


func _query_sliced(candidate: Dictionary, supports, required: float, indexed: bool, neighbors: bool, slice, link := false) -> Dictionary:
	var begin := Time.get_ticks_usec()
	stats = {"indexed":indexed,"scanned":0,"narrow":0,"exempt":0,"elapsed_us":0}
	if slice!=null or link:
		stats.reused = 0
		stats.bounds_tests = 0
	var id: String = candidate.get("id","")
	var result := {"id":id,"required":required,"verified":false,"clear":false,
		"supports_verified":false,"unchecked":[],"issues":[],"minimum":null}
	var affected := {}
	var moved := {}
	if link:
		for owner in supports.affected:affected[owner]=true
	for key in _rejected:
		if link and not affected.has(key) and _rejected[key]!="duplicate_id":continue
		if key != id or _rejected[key] == "duplicate_id":
			result.unchecked.append({"id":key,"code":_rejected[key]})
	if not _valid(candidate) or not is_finite(required) or required <= 0:
		result.unchecked.append({"id":id,"code":"invalid_candidate"})
		return result
	var ground = _terrain
	var related := {}
	var from_renderer := false
	if supports is Supports:
		var problem: String = supports.validate(candidate,_roads,_indexed_keys,_terrain,_terrain_version)
		if not supports.preview_id.is_empty():
			ground = Supports.probe(_terrain)
		if problem.is_empty():
			from_renderer = true
			if link:moved=supports.changed_solids()
			if neighbors:
				for owner in supports.affected:
					if owner != id:
						related[owner] = true
			supports = {"complete":true,"items":supports.items}
		else:
			result.unchecked.append({"id":id,"code":problem})
			supports = null
	result.unchecked.append_array(Geo.Boundary.query_issues(_fork_ends,_roads,candidate))
	var spans := await Geo.deck_sliced(candidate,ground,slice,_fork_ends.has(id))
	if slice!=null and slice.cancelled:
		return {}
	if spans.size() != candidate.points.size()-1:
		result.unchecked.append({"id":id,"code":"degenerate_span"})
	var bodies := await _supports(supports,result,spans,from_renderer,slice)
	if slice!=null and slice.cancelled:
		return {}
	var grid := {}
	var large := []
	if slice!=null or link:
		for body in bodies:
			if slice!=null and slice.due("buckets"):
				await slice.resume
				if slice.cancelled:
					return {}
			var keys := _cells(body.bounds)
			if keys.is_empty():
				large.append(body)
			for cell in keys:
				grid.get_or_add(cell,[]).append(body)
	var joints := {}
	var hits := []
	var earlier := {}
	var long_spans := []
	for i in spans.size():
		if slice!=null and slice.due("candidate"):
			await slice.resume
			if slice.cancelled:
				return {}
		var part: Geo.Part = spans[i]
		if part.folded:
			result.unchecked.append({"id":id,"code":"folded_span","span":part.index})
		for other: Geo.Part in _near(part,indexed):
			if other.owner == id:
				continue
			if slice!=null:
				stats.bounds_tests += 1
			if slice!=null and not part.bounds.intersects(other.bounds,true):
				continue
			if slice!=null and slice.due("roads"):
				await slice.resume
				if slice.cancelled:
					return {}
			_pair(part,other,hits,joints,result)
		var cells := _cells(part.bounds) if indexed else []
		if cells.is_empty():
			for j in range(0,i-1):
				if slice!=null and slice.due("self"):
					await slice.resume
					if slice.cancelled:
						return {}
				_pair(part,spans[j],hits,joints,result)
			long_spans.append(i)
		else:
			var nearby := {}
			for cell in cells:
				var bucket: Array = earlier.get_or_add(cell,[])
				for j in bucket:
					nearby[j] = true
				bucket.append(i)
			for j in long_spans:
				nearby[j] = true
			for j in nearby:
				if j < i-1:
					if slice!=null:
						stats.bounds_tests += 1
						if not part.bounds.intersects(spans[j].bounds,true):
							continue
					if slice!=null and slice.due("self"):
						await slice.resume
						if slice.cancelled:
							return {}
					_pair(part,spans[j],hits,joints,result)
		for body: Geo.Part in _near_bodies(part,bodies,grid,large,slice!=null or link):
			if slice!=null and slice.due("crossing"):
				await slice.resume
				if slice.cancelled:
					return {}
			if body.owner != id or not _mount(body,part,spans):
				_pair(part,body,hits,joints,result)
	for body: Geo.Part in bodies:
		if slice!=null and slice.due("neighbors"):
			await slice.resume
			if slice.cancelled:
				return {}
		if link and body.owner != id and not moved.has(body.uid):continue
		if body.owner != id and not related.has(body.owner):
			continue
		for other: Geo.Part in _near(body,indexed):
			if other.owner == id:
				continue # handled above, including the candidate's own supports
			if slice!=null:
				stats.bounds_tests += 1
			if slice!=null and not body.bounds.intersects(other.bounds,true):
				continue
			if slice!=null and slice.due("host"):
				await slice.resume
				if slice.cancelled:
					return {}
			if other.owner != body.owner or not _mount(body,other,_spans[other.owner]):
				# Both the host span and the exact support must be unchanged.
				var memo = _host_hits.get(body.uid) if slice!=null and body.owner!=id else null
				_pair(body,other,hits,joints,result,memo)
		for other: Geo.Part in _near_bodies(body,bodies,grid,large,slice!=null or link):
			if other.owner == body.owner and other.mount == body.mount:
				continue
			if other.owner == id or (moved.has(other.uid) if link else related.has(other.owner)):
				if body.uid >= other.uid:
					continue
			if slice!=null and slice.due("piers"):
				await slice.resume
				if slice.cancelled:
					return {}
			_pair(body,other,hits,joints,result)
	for host in joints:
		await _join(candidate,_roads[host],joints[host],false,slice)
		if slice!=null and slice.cancelled:
			return {}
		await _join(_roads[host],candidate,joints[host],true,slice)
		if slice!=null and slice.cancelled:
			return {}
	for hit in hits:
		if slice!=null and slice.due("report"):
			await slice.resume
			if slice.cancelled:
				return {}
		if hit.get("exempt",false):
			stats.exempt += 1
			continue
		_record(hit,result)
	result.issues.sort_custom(_before)
	result.unchecked.sort_custom(func(a,b): return [a.id,a.code,a.get("span",-1)] < [b.id,b.code,b.get("span",-1)])
	result.verified = result.unchecked.is_empty()
	result.clear = result.verified and result.issues.is_empty()
	if slice!=null:
		stats.bounds_tests += stats.scanned
		# Release the last references to thousands of Face objects in chunks.
		hits.clear()
		joints.clear()
		grid.clear()
		large.clear()
		for parts in [spans,bodies]:
			while not parts.is_empty():
				if slice.due("cleanup"):
					await slice.resume
					if slice.cancelled:
						return {}
				parts.pop_back()
	# Sliced wall time includes frames spent suspended. Call times are
	# measured separately by the main-thread caller.
	stats.elapsed_us = Time.get_ticks_usec()-begin
	return result


func _supports(snapshot, result: Dictionary, spans: Array[Geo.Part], from_renderer: bool, slice) -> Array[Geo.Part]:
	var bodies: Array[Geo.Part] = []
	var seen := {}
	var complete: bool = snapshot is Dictionary and snapshot.get("complete") == true and snapshot.get("items") is Array
	if snapshot is Dictionary and snapshot.get("items") is Array:
		# Legacy callers can still supply explicit external solids. Only
		# synthetic fixtures should assert an empty scene without a renderer.
		if snapshot.items.is_empty() and not from_renderer and snapshot.get("fixture_empty") != true:
			complete = false
			result.unchecked.append({"id":result.id,"code":"unconfirmed_empty"})
		for spec in snapshot.items:
			if slice!=null and slice.due("solids"):
				await slice.resume
				if slice.cancelled:
					return bodies
			var body: Geo.Part
			if slice!=null and from_renderer and spec is Dictionary and spec.get("owner")!=result.id:
				var uid: String = spec.get("id","")
				if _host_parts.has(uid) and _host_parts[uid][0]==spec:
					body = _host_parts[uid][1]
				else:
					body = Geo.support(spec)
					if body!=null:
						_host_parts[uid] = [spec,body]
						_host_hits[uid] = {}
			else:
				body = Geo.support(spec)
			if body == null or seen.has(body.uid):
				result.unchecked.append({"id":result.id,"code":"invalid_support"})
				complete = false
				continue
			seen[body.uid] = true
			bodies.append(body)
			if body.owner == result.id and (body.mount < 0 or body.mount >= spans.size() \
					or not spans[body.mount].bounds.intersects(body.bounds,true)):
				result.unchecked.append({"id":body.uid,"code":"unknown_mount"})
				complete = false
			if body.envelope:
				result.unchecked.append({"id":body.uid,"code":"bounds_only"})
				complete = false
	if not complete:
		result.unchecked.append({"id":result.id,"code":"supports_unverified"})
	result.supports_verified = complete
	return bodies


# Ignore only the support's own immediate seating patch. A returning
# carriageway of the same owner may strike its column below.
static func _mount(body: Geo.Part, part: Geo.Part, spans: Array[Geo.Part]) -> bool:
	if body.mount < 0 or body.mount >= spans.size() or not body.bounds.intersects(part.bounds,true):
		return false
	# Do not let a bad owner label hide a column protruding through the road.
	if body.top[0].origin.y > minf(part.a.y,part.b.y)+Overlap.TOL:
		return false
	for i in range(mini(body.mount,part.index),maxi(body.mount,part.index)+1):
		if i >= spans.size() or not body.bounds.intersects(spans[i].bounds,true):
			return false
		if i > mini(body.mount,part.index) and not Overlap.crosses(spans[i].cross_start,body):
			return false
	return true


func _pair(a: Geo.Part, b: Geo.Part, hits: Array, joints: Dictionary, result: Dictionary, memo = null) -> void:
	stats.scanned += 1
	if not a.bounds.intersects(b.bounds,true):
		return
	stats.narrow += 1
	if a.kind=="road" and b.kind=="road" and a.owner!=b.owner and Geo.Boundary.touches(a.road,a.index,b.road,b.index):
		return
	if a.kind=="road" and b.kind=="road" and a.owner!=b.owner:
		var host_id:=Siblings.host_at(a.road,a.index)
		if _roads.has(host_id) and Siblings.separated(a.road,a.index,b.road,b.index,_roads[host_id]): return
	elif a.kind=="road" and b.kind=="cap" and b.owner!=result.id:
		if Siblings.outside_cap(a.road,a.index,b,_roads.get(b.owner,{})): return
	elif b.kind=="road" and a.kind=="cap" and a.owner!=result.id:
		if Siblings.outside_cap(b.road,b.index,a,_roads.get(a.owner,{})): return
	var hit: Dictionary
	if memo!=null and memo.has(b):
		hit = memo[b].duplicate()
		stats.reused += 1
	else:
		hit = Overlap.measure(a,b)
		if memo!=null:
			memo[b] = hit.duplicate()
	if hit.is_empty():
		return
	if hit.has("invalid"):
		result.unchecked.append({"id":a.owner,"code":"numeric_overlap","span":a.index})
		return
	if a.kind == "road" and b.kind == "road" and a.owner != b.owner:
		joints.get_or_add(b.owner,{})[Vector2i(a.index,b.index)] = hit
	hit.a = a
	hit.b = b
	hits.append(hit)


# Only a connected sequence of near-level shared patches can extend the
# exemption from the declared anchor. Advance along the branch only across
# a shared cross-section. A seam touches both host spans at the station.
static func _join(branch: Dictionary, host: Dictionary, pairs: Dictionary, reverse: bool, slice) -> void:
	for side: String in ["source","target"]:
		if branch.get(side,"") != host.id:
			continue
		if side=="source" and branch.has("fork_side"):
			continue # Only the shared end face is a valid split-tail joint.
		var binding := Lane.new(branch).binding(side,{host.id:Lane.new(host)})
		if not binding.error.is_empty():
			continue
		var pos: float = float(binding.at)*(host.points.size()-1)
		var at := floori(pos)
		var count := lerpf(Geo.Section.count_at(host,at),Geo.Section.count_at(host,ceili(pos)),pos-at)
		if not binding.pairs.any(func(pair):return pair[0] <= count+Lane.EPS):
			continue
		var start := side == "source"
		var step := 1 if start else -1
		var i: int = 0 if start else branch.points.size()-2
		var j := mini(floori(binding.at*(host.points.size()-1)),host.points.size()-2)
		var end: int = branch.points.size()-1 if start else 0
		for cut in branch.get("mouths",[]):
			if cut.start==start and cut.host==host.id: end=cut.last
		var first := Vector2i(j,i) if reverse else Vector2i(i,j)
		var queue := [first]
		var seen := {}
		var origin := -1.0
		while not queue.is_empty():
			if slice!=null and slice.due("joins"):
				await slice.resume
				if slice.cancelled:
					return
			var key: Vector2i = queue.pop_back()
			if seen.has(key) or not pairs.has(key):
				continue
			seen[key] = true
			var span: int = key.y if reverse else key.x
			if (start and span>=end) or (not start and span<end): continue
			var hit: Dictionary = pairs[key]
			var a: Geo.Part = hit.b if reverse else hit.a
			var b: Geo.Part = hit.a if reverse else hit.b
			if origin < 0:
				origin = a.station if start else a.station+a.length
			if maxf(absf(a.station-origin),absf(a.station+a.length-origin)) > JOIN_RUN:
				continue
			var u := Vector2(a.b.x-a.a.x,a.b.z-a.a.z).normalized()
			var v := Vector2(b.b.x-b.a.x,b.b.z-b.a.z).normalized()
			if u.dot(v) < 0.15 or not Overlap.same_level(a,b,JOIN_HEIGHT):
				continue
			hit.exempt = true
			var along := Vector2i(0,1) if reverse else Vector2i(1,0)
			var across := Vector2i(1,0) if reverse else Vector2i(0,1)
			if Overlap.crosses(a.cross_end if start else a.cross_start,b):
				queue.append(key+along*step)
			if Overlap.crosses(b.cross_start,a):
				queue.append(key-across)
			if Overlap.crosses(b.cross_end,a):
				queue.append(key+across)


static func _before(a: Dictionary, b: Dictionary) -> bool:
	return [a.id,a.station,a.other,a.other_station,a.support,a.other_support,a.span,a.other_span,a.code] < \
		[b.id,b.station,b.other,b.other_station,b.support,b.other_support,b.span,b.other_span,b.code]


static func _record(hit: Dictionary, result: Dictionary) -> void:
	var a: Geo.Part = hit.a
	var b: Geo.Part = hit.b
	var upper: Geo.Part = hit.upper
	var lower: Geo.Part = hit.lower
	var bound := a.envelope or b.envelope
	var road_below := lower.kind == "road"
	if not hit.contact and not road_below:
		return
	var limit: float = result.required if road_below else 0.0
	var support := a if a.kind != "road" else b
	var item := {"id":a.owner,"other":b.owner,"span":a.index,"other_span":b.index,
		"station":a.at(hit.pos),"other_station":b.at(hit.pos),"pos":hit.pos,
		"upper":upper.owner,"lower":lower.owner,"upper_kind":upper.kind,"lower_kind":lower.kind,
		"support":support.uid,"other_support":b.uid if a.kind != "road" else "",
		"gap":hit.gap,"margin":hit.gap-limit,
		"required":limit,"bottom_y":hit.bottom_y,"road_y":hit.road_y,
		"surface_gap":hit.surface_gap if a.kind == "road" and b.kind == "road" else null,
		"code":"intersection" if hit.contact else ("clearance" if hit.gap < limit-Overlap.TOL else "clear"),
		"action":"调整支撑位置或跨径" if not support.uid.is_empty() else "调整线形或增大上下层高差"}
	if item.code == "clear":
		item.action = ""
	elif bound:
		item.code = "bounds_overlap" if hit.contact else "bounds_clearance"
		item.action = "复核支撑实体尺寸和位置"
	if road_below and not bound and (result.minimum == null or item.gap < result.minimum.gap \
			or (item.gap == result.minimum.gap and _before(item,result.minimum))):
		result.minimum = item.duplicate()
	if hit.contact or hit.gap < limit-Overlap.TOL:
		result.issues.append(item)
