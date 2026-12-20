extends RefCounted
## Height samples are exact world XZ positions, grouped for local invalidation.
## Empty source is the editor's zero-height plane. The field mesh retains its
## small visual offset below grade, independent of queried terrain heights.
const BLOCK := 144.0
const MAX_BLOCKS := 512
const MAX_SAMPLES := 4096
var _blocks := {}
## Geometry consumers can reject a snapshot between a height invalidation
## and the next local rebuild. Cache hits/eviction do not change the revision.
var height_revision := 0
var source := Callable():
	set(value):
		source = value
		height_revision += 1
		_blocks.clear()
var hits := 0
var misses := 0

static func block_at(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / BLOCK), floori(p.y / BLOCK))

func height_at(p: Vector2) -> float:
	if source.is_null() or not source.is_valid():
		return 0.0
	var key := block_at(p)
	# Bound storage even during long editing sessions on changing terrain.
	if not _blocks.has(key) and _blocks.size() >= MAX_BLOCKS:
		_blocks.erase(_blocks.keys()[0])
	var samples: Dictionary = _blocks.get_or_add(key, {})
	if samples.has(p):
		hits += 1
		return samples[p]
	var h := float(source.call(p))
	if not is_finite(h):
		h = 0.0
	if samples.size() >= MAX_SAMPLES:
		samples.clear()
	samples[p] = h
	misses += 1
	return h

func invalidate(rect: Rect2) -> void:
	height_revision += 1
	var area := rect.abs()
	var lo := block_at(area.position)
	var hi := block_at(area.end)
	# Iterate cached keys so a world-sized invalidation is still bounded.
	for key: Vector2i in _blocks.keys():
		if key.x >= lo.x and key.x <= hi.x and key.y >= lo.y and key.y <= hi.y:
			_blocks.erase(key)
