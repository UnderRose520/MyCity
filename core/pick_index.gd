extends RefCounted
## Conservative broad phase for the orthographic road picker. The narrow
## phase keeps ownership of exact lane distances, cycling and tie breaking.

const CELL := 48.0
const CHUNK := 6
const MAX_SCAN := 4096

var _roads: Array = []
var _cells: Dictionary = {}
var _entries: Dictionary = {}
var _ranges: Dictionary = {}
var stats: Dictionary = {}
var _low: float
var _high: float
var _shoulder: float
var _fallback: bool


func build(roads:Array) -> void:
	_cells.clear()
	_entries.clear()
	_update(roads,{},true)


## Stable road IDs own index entries. Reordering changes the sort key without
## invalidating geometry. In-place changes must be included in dirty.
func update_local(roads:Array, dirty:Dictionary) -> void:
	_update(roads,dirty,false)


func _update(roads:Array, dirty:Dictionary, full:bool) -> void:
	_roads = roads.duplicate()
	_ranges.clear()
	stats = {"full":full,"roads":roads.size(),"rebuilt":0,"removed":0,"cells":0,
		"chunks":0,"segments":0,"candidates":0,"scan_segments":0,"fallback":false}
	_low = INF
	_high = -INF
	_shoulder = 0.0
	_fallback = false
	var surviving := {}
	for road in roads:
		surviving[road.id] = road
	for id in _entries.keys():
		var old:Dictionary = _entries[id]
		if not dirty.has(id) and is_same(old.road,surviving.get(id)):
			continue
		for key in old.keys_used:
			_cells[key].erase(id)
			if _cells[key].is_empty():
				_cells.erase(key)
		_entries.erase(id)
		if not surviving.has(id):
			stats.removed += 1
	for index in roads.size():
		var road:Dictionary = roads[index]
		if not _entries.has(road.id):
			_entries[road.id] = _insert(road)
			stats.rebuilt += 1
		var item:Dictionary = _entries[road.id]
		item.index = index
		_low = minf(_low,item.low)
		_high = maxf(_high,item.high)
		_shoulder = maxf(_shoulder,item.shoulder)
		_fallback = _fallback or item.oversize
		stats.segments += maxi(0,road.points.size()-1)
		stats.chunks += item.boxes.size()
	stats.cells = _cells.size()
	stats.fallback = _fallback


func _insert(road:Dictionary) -> Dictionary:
	var pts:PackedVector3Array = road.points
	# Include the widest part of a taper on the driver's right.
	var count:float = road.lanes
	for value in road.get("widths",[]):
		count = maxf(count,value)
	var item := {"road":road,"index":0,"keys_used":[],"boxes":[],"oversize":false,
		"low":INF,"high":-INF,"shoulder":1.0+(count+0.001-road.lanes*0.5)*3.6}
	# Adjacent chunks share the boundary sample so every segment is covered.
	for first in range(0,pts.size()-1,CHUNK):
		var lo := pts[first]
		var hi := lo
		for i in range(first+1,mini(pts.size(),first+CHUNK+1)):
			lo = lo.min(pts[i])
			hi = hi.max(pts[i])
		item.low = minf(item.low,lo.y)
		item.high = maxf(item.high,hi.y)
		var a := _cell(lo)
		var b := _cell(hi)
		if (b.x-a.x+1)*(b.y-a.y+1)>MAX_SCAN:
			item.oversize = true
			break
		var chunk:int = item.boxes.size()
		item.boxes.append(Rect2(lo.x,lo.z,hi.x-lo.x,hi.z-lo.z))
		for x in range(a.x,b.x+1):
			for z in range(a.y,b.y+1):
				var key := Vector2i(x,z)
				if not _cells.has(key):
					_cells[key] = {}
				var bucket:Dictionary = _cells[key]
				if not bucket.has(road.id):
					item.keys_used.append(key)
					bucket[road.id] = []
				bucket[road.id].append(chunk)
	return item


static func _cell(p:Vector3) -> Vector2i:
	return Vector2i(floori(p.x/CELL),floori(p.z/CELL))


## Point indices are inclusive. Runs are sorted and contiguous chunks are
## coalesced, so a strict distance tie still selects the earliest segment.
func ranges(id:String) -> Array:
	return _ranges.get(id,[])


func _all() -> Array:
	for road in _roads:
		var end:int = road.points.size()-1
		_ranges[road.id] = [Vector2i(0,end)] if end>0 else []
	stats.fallback = true
	stats.candidates = _roads.size()
	stats.scan_segments = stats.segments
	return _roads


## Terrain callers provide the already padded XZ rectangle. This query does
## not alter the last screen-space candidate ranges.
func ids_in_rect(rect:Rect2) -> Dictionary:
	return _query(rect.abs(),false)


func _query(rect:Rect2, collect_chunks:bool) -> Dictionary:
	var a := Vector2i((rect.position/CELL).floor())
	var b := Vector2i((rect.end/CELL).floor())
	var hits := {}
	if _fallback or (b.x-a.x+1)*(b.y-a.y+1)>MAX_SCAN:
		if collect_chunks:
			stats.fallback = true
		else:
			for road in _roads:
				hits[road.id] = true
		return hits
	for x in range(a.x,b.x+1):
		for z in range(a.y,b.y+1):
			var key := Vector2i(x,z)
			if not _cells.has(key):
				continue
			var bucket:Dictionary = _cells[key]
			for id in bucket:
				if not collect_chunks and hits.has(id):
					continue
				var entry:Dictionary = _entries[id]
				for chunk in bucket[id]:
					if not rect.intersects(entry.boxes[chunk],true):
						continue
					if not collect_chunks:
						hits[id] = true
						break
					if not hits.has(entry.index):
						hits[entry.index] = {}
					hits[entry.index][chunk] = true
	return hits


func candidates(site,pos:Vector2,tolerance_px:float) -> Array:
	_ranges.clear()
	stats.candidates = 0
	stats.scan_segments = 0
	stats.fallback = false
	if _fallback or _roads.size()<=4:
		return _all()
	if _cells.is_empty():
		return []
	var cam:Camera3D = site.cam
	if cam.projection!=Camera3D.PROJECTION_ORTHOGONAL:
		return _all()
	var direction := cam.project_ray_normal(pos)
	if absf(direction.y)<0.001:
		return _all()
	var origin := cam.project_ray_origin(pos)
	var p := origin + direction*((_low-origin.y)/direction.y)
	var q := origin + direction*((_high-origin.y)/direction.y)
	var size := cam.get_viewport().get_visible_rect().size
	var pixels := size.y if cam.keep_aspect==Camera3D.KEEP_HEIGHT else size.x
	if pixels<=0 or size.y<=0 or site.span<=0:
		return _all()
	# A screen-space pick disk maps to an ellipse on each horizontal plane.
	# Its largest radius is enlarged by 1/|ray.y|, including the lane width.
	# The picker computes its own width in pixels from site.span.
	var radius:float = (maxf(0,tolerance_px)+_shoulder*size.y/site.span)*cam.size/pixels
	var pad := Vector3.ONE*(radius/absf(direction.y)+0.05)
	var lo := p.min(q)-pad
	var hi := p.max(q)+pad
	var hits := _query(Rect2(lo.x,lo.z,hi.x-lo.x,hi.z-lo.z),true)
	if stats.fallback:
		return _all()
	var order := hits.keys()
	order.sort()
	var result := []
	for index in order:
		var road:Dictionary = _roads[index]
		var chunks:Array = hits[index].keys()
		chunks.sort()
		var runs:Array[Vector2i] = []
		for chunk:int in chunks:
			var first := chunk*CHUNK
			var last := mini(first+CHUNK,road.points.size()-1)
			if not runs.is_empty() and runs[-1].y==first:
				runs[-1].y = last
			else:
				runs.append(Vector2i(first,last))
			stats.scan_segments += last-first
		_ranges[road.id] = runs
		result.append(road)
	stats.candidates = result.size()
	return result
