extends RefCounted
## Vertical solids in metres. The two faces of each rendered quad share
## diagonal a-c even when Batch.quad reverses its winding.
const Section = preload("res://core/section.gd")
const Boundary = preload("res://core/fork_boundary.gd")
const EPS := 0.0001
const LANE := 3.6
const BEAM := 1.10
const INSET := 1.05
const EDGE := 0.42


class Face:
	var outline := PackedVector2Array()
	var bounds: Rect2
	var origin: Vector3
	var slope: Vector2

	func _init(a: Vector3, b: Vector3, c: Vector3, cap := false) -> void:
		origin = a
		var p := Vector2(a.x,a.z)
		var q := Vector2(b.x,b.z)
		bounds = Rect2(p,Vector2.ZERO).expand(q)
		if cap:
			# The vertical road end plate extends across the entire width.
			# Its bottom edge has constant elevation and zero plan area.
			outline = PackedVector2Array([p,q])
			return
		var r := Vector2(c.x,c.z)
		var u := q-p
		var v := r-p
		var det := u.cross(v)
		if absf(det) <= 0.000001:
			return
		bounds = bounds.expand(r)
		outline = PackedVector2Array([p,q,r] if det > 0 else [p,r,q])
		slope = Vector2((b.y-a.y)*v.y-(c.y-a.y)*u.y,
			(c.y-a.y)*u.x-(b.y-a.y)*v.x)/det

	func height(p: Vector2) -> float:
		return origin.y+slope.dot(p-Vector2(origin.x,origin.z))


class Part:
	var owner: String
	var index: int
	var kind := "road"
	var uid := ""
	var mount := -1
	var envelope := false
	var top: Array[Face] = []
	var bottom: Array[Face] = []
	var bounds: Rect2
	var a: Vector3
	var b: Vector3
	var station := 0.0
	var length := 0.0
	var folded := false
	var cross_start: Face
	var cross_end: Face
	var road := {}

	func _init(id: String, span: int, p: Vector3, q: Vector3, start: float) -> void:
		owner = id
		index = span
		a = p
		b = q
		station = start
		length = p.distance_to(q)

	func at(p: Vector3) -> float:
		var d := Vector2(b.x-a.x,b.z-a.z)
		var delta := Vector2(p.x-a.x,p.z-a.z)
		return station+length*clampf(d.dot(delta)/maxf(d.length_squared(),0.000001),0,1)


static func _quad(faces: Array[Face], a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for tri: Face in [Face.new(a,b,c), Face.new(a,c,d)]:
		if not tri.outline.is_empty():
			faces.append(tri)


static func _bounds(part: Part) -> void:
	part.bounds = part.top[0].bounds
	for face: Face in part.top+part.bottom:
		part.bounds = part.bounds.merge(face.bounds)


static func _ground(terrain, p: Vector3) -> float:
	return terrain.height_at(Vector2(p.x,p.z)) if terrain != null else 0.0


# Mirror view/roads.gd _frames, _carriageway, _edge, _web and end plates.
# Bodies do not include paint, barriers, lamps or other street furniture.
static func deck(road: Dictionary, terrain = null, fork_end := false) -> Array[Part]:
	# No suspension when the slice controller is null.
	return deck_sliced.call(road,terrain,null,fork_end)


static func deck_sliced(road: Dictionary, terrain, slice, fork_end := false) -> Array[Part]:
	var result: Array[Part] = []
	var points: PackedVector3Array = road.points
	var bias := 0.0 if road.get("role") == "main" else (-0.024 if road.get("role") == "ramp" else -0.045)
	var half: float = 1.0+LANE*0.5*road.lanes
	var station := 0.0
	var side := Vector3.RIGHT
	var start: Vector3
	var left: Vector3
	var right: Vector3
	var fork: int = road.get("fork_side",0)
	var seam = road.get("fork_seam")
	var shared: int = seam.size() if fork and seam is PackedVector3Array else 0
	for i in points.size():
		if slice!=null and slice.due("deck"):
			await slice.resume
			if slice.cancelled:
				return result
		var dir := points[mini(i+1,points.size()-1)]-points[maxi(i-1,0)]
		var next := dir.cross(Vector3.UP)
		if next.length_squared() <= 0.000001:
			next = side
		else:
			next = next.normalized()
		var end := points[i]+Vector3.UP*bias
		var l := end-next*half
		var r := end+next*(2.0*(1.0+LANE*0.5*Section.count_at(road,i))-half)
		if fork:
			l = Boundary.edge(road,i,-1,l,bias)
			r = Boundary.edge(road,i,1,r,bias)
		if i and start.distance_to(end) >= EPS:
			var span := Part.new(road.id,i-1,start,end,station)
			span.road = road
			span.cross_start = Face.new(left,right,left,true)
			span.cross_end = Face.new(l,r,l,true)
			_quad(span.top,left,right,r,l)
			span.folded = span.top.size() < 2 or (right-left).cross(r-left).y*(r-left).cross(l-left).y <= 0
			var center := (left+l+right+r)*0.25
			if maxf(start.y,end.y)-_ground(terrain,center) > 0.1:
				var la := left+side*INSET-Vector3.UP*BEAM
				var ra := right-side*INSET-Vector3.UP*BEAM
				var lb := l+next*INSET-Vector3.UP*BEAM
				var rb := r-next*INSET-Vector3.UP*BEAM
				if fork>0 and i<=shared:
					la = left-Vector3.UP*BEAM
					if i<shared: lb = l-Vector3.UP*BEAM
				if fork<0 and i<=shared:
					ra = right-Vector3.UP*BEAM
					if i<shared: rb = r-Vector3.UP*BEAM
				_quad(span.bottom,la,ra,rb,lb)
				if not (fork>0 and i<shared):
					_quad(span.bottom,left-Vector3.UP*EDGE,la,lb,l-Vector3.UP*EDGE)
				if not (fork<0 and i<shared):
					_quad(span.bottom,right-Vector3.UP*EDGE,ra,rb,r-Vector3.UP*EDGE)
			else:
				# No rendered soffit at grade. The shallow slab is the editor
				# envelope down to the lowest exposed edge of the fascia.
				var drop := Vector3.UP*EDGE
				_quad(span.bottom,left-drop,right-drop,r-drop,l-drop)
			if i == 1 and not fork:
				span.bottom.append(Face.new(left-Vector3.UP*BEAM,right-Vector3.UP*BEAM,left,true))
			if i == points.size()-1 and not fork_end:
				span.bottom.append(Face.new(l-Vector3.UP*BEAM,r-Vector3.UP*BEAM,l,true))
			if not span.top.is_empty():
				_bounds(span)
			result.append(span)
			station += span.length
		left = l
		right = r
		start = end
		side = next
	return result


# Supply the two horizontal rectangles of a vertical frustum in the same
# corner order. Sizes are half extents along right and right.cross(UP).
static func _support(id: String, owner: String, kind: String, mount: int, station: float,
		base: Vector3, cap: Vector3, right: Vector3, foot: Vector2, head: Vector2) -> Dictionary:
	return {"id":id,"owner":owner,"kind":kind,"mount":mount,"station":station,
		"base":base,"cap":cap,"right":right,"foot":foot,"head":head,"envelope":false}


## Call only after Roads._pier(...) returns true. Preserve the original
## averaged lateral vector (on a bend it is shorter than a unit vector).
static func pier(owner: String, span: int, c: Vector3, right: Vector3, h: float,
		ground: float, station: float) -> Array:
	var half := minf(1.7,h*0.30)
	var base := Vector3(c.x,ground-0.18,c.z)
	var cap := c-Vector3.UP*1.07
	var shoulder := cap-Vector3.UP*minf(1.45,(c.y-ground)*0.29)
	var foot := Vector2(half+0.42,1.10)
	var neck := Vector2(half*0.94,0.71)
	var prefix := owner+"@"+str(span)
	return [
		_support(prefix+"/foot",owner,"foot",span,station,base,base+Vector3.UP*0.36,right,foot,foot),
		_support(prefix+"/column",owner,"column",span,station,base,shoulder,right,Vector2(half,0.75),neck),
		_support(prefix+"/cap",owner,"cap",span,station,shoulder,cap,right,neck,Vector2(h*0.72,0.96))
	]


## A supplied AABB is a conservative bound unless explicitly certified as
## an occupied rectangular solid. Mount is the owner's zero-based span.
static func box(id: String, owner: String, kind: String, bounds: AABB,
		mount := -1, station := -1.0, solid := false) -> Dictionary:
	var half := bounds.size*0.5
	var center := bounds.get_center()
	var size := Vector2(half.x,half.z)
	var record := _support(id,owner,kind,mount,station,center-Vector3.UP*half.y,
		center+Vector3.UP*half.y,Vector3.RIGHT,size,size)
	record.envelope = not solid
	return record


static func support(spec) -> Part:
	if not spec is Dictionary or not spec.get("id") is String or spec.id.is_empty() \
			or not spec.get("owner") is String or spec.owner.is_empty() or not spec.get("kind") is String \
			or spec.kind in ["","road"] or not spec.get("mount",-1) is int \
			or not spec.get("envelope",false) is bool:
		return null
	for key in ["base","cap","right"]:
		if not spec.get(key) is Vector3 or not spec[key].is_finite():
			return null
	for key in ["foot","head"]:
		if not spec.get(key) is Vector2 or not spec[key].is_finite() or minf(spec[key].x,spec[key].y) <= EPS:
			return null
	var meter = spec.get("station",-1.0)
	if not (meter is int or meter is float) or not is_finite(meter):
		return null
	var side: Vector3 = spec.right
	var a: Vector3 = spec.base
	var b: Vector3 = spec.cap
	var foot: Vector2 = spec.foot
	var head: Vector2 = spec.head
	if absf(side.y) > EPS or side.length_squared() < EPS or b.y-a.y <= EPS \
			or a.x != b.x or a.z != b.z or (head.x-foot.x)*(head.y-foot.y) < 0.0:
		return null
	var part := Part.new(spec.owner,spec.get("mount",-1),a,a,meter)
	part.uid = spec.id
	part.kind = spec.kind
	part.mount = part.index
	part.envelope = spec.get("envelope",false)
	var along := side.cross(Vector3.UP)
	var low := PackedVector3Array()
	var high := PackedVector3Array()
	for corner: Vector2 in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
		low.append(a+side*foot.x*corner.x+along*foot.y*corner.y)
		high.append(b+side*head.x*corner.x+along*head.y*corner.y)
	_quad(part.top,high[0],high[1],high[2],high[3])
	_quad(part.bottom,low[0],low[1],low[2],low[3])
	var sides := part.bottom if head.x+head.y > foot.x+foot.y else part.top
	if head != foot:
		for i in 4:
			_quad(sides,low[i-1],low[i],high[i],high[i-1])
	if part.top.is_empty() or part.bottom.is_empty():
		return null
	_bounds(part)
	return part
