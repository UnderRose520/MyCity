extends RefCounted
## Clip projected triangle pairs and evaluate the two affine heights on
## every intersection vertex. Includes line and point contact.
const Geo = preload("res://core/clearance_geometry.gd")
const TOL := 0.001


static func _clip(subject: PackedVector2Array, clip: PackedVector2Array) -> PackedVector2Array:
	var polygon := subject
	for i in 3:
		if polygon.is_empty():
			break
		var output := PackedVector2Array()
		var base := clip[i-1]
		var axis := clip[i]-base
		var previous := polygon[-1]
		var last := axis.cross(previous-base)
		for current in polygon:
			var d := axis.cross(current-base)
			if (last < 0) != (d < 0):
				output.append(previous.lerp(current,last/(last-d)))
			if d >= 0:
				output.append(current)
			previous = current
			last = d
		polygon = output
	return polygon


static func _gap(bottoms: Array[Geo.Face], tops: Array[Geo.Face]) -> Dictionary:
	var result := {"gap":INF,"max_gap":-INF}
	for bottom in bottoms:
		for top in tops:
			if not bottom.bounds.intersects(top.bounds,true):
				continue
			var polygon := _clip(bottom.outline,top.outline)
			for p in polygon:
				var y := top.height(p)
				var gap := bottom.height(p)-y
				result.max_gap = maxf(result.max_gap,gap)
				if gap < result.gap:
					result.gap = gap
					result.pos = Vector3(p.x,y,p.y)
	return result


static func _height(faces: Array[Geo.Face], point: Vector3, ceiling: bool) -> float:
	var value := INF if ceiling else -INF
	var p := Vector2(point.x,point.z)
	for face in faces:
		if not face.bounds.grow(TOL).has_point(p):
			continue
		var inside := true
		for i in face.outline.size():
			var edge := face.outline[i]-face.outline[i-1]
			if edge.cross(p-face.outline[i-1]) < -TOL*edge.length():
				inside = false
				break
		if inside:
			value = minf(value,face.height(p)) if ceiling else maxf(value,face.height(p))
	return value


# When the vertical ordering changes, the minimum of one directed gap may
# be on the wrong side of the crossing. Return a witness *inside* the overlap.
static func _contact(upper: Geo.Part, lower: Geo.Part, a: Vector3, b: Vector3) -> Vector3:
	for i in 26:
		var p := a if i == 0 else a.lerp(b,0.5)
		var floor_y := maxf(_height(upper.bottom,p,true),_height(lower.bottom,p,true))
		var top_y := minf(_height(upper.top,p,false),_height(lower.top,p,false))
		if floor_y <= top_y+TOL:
			return Vector3(p.x,top_y,p.z)
		if _height(upper.top,p,false) < _height(lower.bottom,p,true):
			a = p
		else:
			b = p
	return Vector3(INF,INF,INF)


## The positive directed separation identifies the upper solid, regardless
## of road order. Both directed minima non-positive imply contact for a
## connected overlap of two continuous vertical solids.
static func measure(a: Geo.Part, b: Geo.Part) -> Dictionary:
	if not a.bounds.intersects(b.bounds,true):
		return {}
	var above := _gap(a.bottom,b.top)
	var below := _gap(b.bottom,a.top)
	if above.gap == INF or below.gap == INF:
		return {}
	var first: bool = above.gap >= below.gap
	var upper := a if first else b
	var lower := b if first else a
	var best := above if first else below
	var other := below if first else above
	var pos: Vector3 = best.pos
	var contact: bool = best.gap <= TOL
	if contact:
		pos = _contact(upper,lower,pos,other.pos)
		if not pos.is_finite():
			return {"invalid":true}
	var up := _height(upper.top,pos,false)
	var down := _height(lower.top,pos,false)
	var bottom := _height(upper.bottom,pos,true)
	if not is_finite(up) or not is_finite(down) or not is_finite(bottom):
		return {"invalid":true}
	var gap := bottom-down
	return {"upper":upper,"lower":lower,"pos":pos,"gap":gap,
		"surface_gap":absf(up-down),"contact":contact,"bottom_y":bottom,"road_y":down}


## Test the entire shared patch before exempting it. A host at a different
## height farther across a curved strip is a collision, even near an anchor.
static func same_level(a: Geo.Part, b: Geo.Part, limit: float) -> bool:
	var g := _gap(a.top,b.top)
	return g.gap >= -limit and g.max_gap <= limit and g.gap != INF


static func crosses(edge: Geo.Face, other: Geo.Part) -> bool:
	for face in other.top:
		if not _clip(edge.outline,face.outline).is_empty():
			return true
	return false
