extends RefCounted
## World-space freehand stroke to editable interpolation knots.
## Preserve endpoints and vertical changes, discard stationary touch jitter.

const Path = preload("res://core/road_path.gd")
const MAX_INPUT := 4096


static func simplify(raw: PackedVector3Array, tolerance := 1.25) -> Dictionary:
	if not Path.number(tolerance,0.05,100.0):
		return Path.error("invalid")
	if raw.size() > MAX_INPUT:
		return Path.error("limit")
	var pts := PackedVector3Array()
	for i in raw.size():
		var p := raw[i]
		if not p.is_finite() or p.y < 0.0 or p.abs()[p.abs().max_axis_index()] > 20000.0:
			return Path.error("invalid",i)
		if not pts.is_empty():
			var step := p-pts[-1]
			if Vector2(step.x,step.z).length() < Path.MIN_SPAN:
				if i == raw.size()-1 and pts.size() > 1:
					pts[-1] = p
				continue
		pts.append(p)
	if pts.size() < 2:
		return Path.error("short")
	# A single low-pass pass before iterative Ramer-Douglas-Peucker.
	var filtered := pts.duplicate()
	for i in range(1,pts.size()-1):
		var avg := pts[i-1].lerp(pts[i+1],0.5)
		filtered[i] += ((avg-pts[i])*0.5).limit_length(0.35*tolerance)
	var keep := {0:true, pts.size()-1:true}
	var stack := [Vector2i(0,pts.size()-1)]
	while not stack.is_empty():
		var interval: Vector2i = stack.pop_back()
		var a := filtered[interval.x]
		var ab := filtered[interval.y]-a
		var furthest := -1
		var maximum := tolerance*tolerance
		for i in range(interval.x+1,interval.y):
			var ap := filtered[i]-a
			var f := clampf(ap.dot(ab)/maxf(ab.length_squared(),0.000001),0.0,1.0)
			var dist := (ap-ab*f).length_squared()
			if dist > maximum:
				maximum = dist
				furthest = i
		if furthest >= 0:
			keep[furthest] = true
			if keep.size() > Path.MAX_KNOTS:
				return Path.error("limit")
			stack.append(Vector2i(interval.x,furthest))
			stack.append(Vector2i(furthest,interval.y))
	var points := PackedVector3Array()
	for i in filtered.size():
		if i in keep:
			points.append(filtered[i])
	return {"ok":true, "points":points}
