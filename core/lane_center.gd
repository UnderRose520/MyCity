extends RefCounted
## Logical deck heights. Cross sections use the same stencil as Roads._frames.
## Analytic tangents belong to the alignment and never rotate a lane vertex.
const WIDTH := 3.6
const JOIN_EPS := 0.005
const MIN_DOT := 0.15
const INDEX_EPS := 0.0000001


static func offset(road: Dictionary, lane: int) -> float:
	return 0.0 if lane == 0 else (lane-(road.lanes+1.0)*0.5)*WIDTH


static func vertex(points: PackedVector3Array, i: int, shift: float) -> Vector3:
	var axis := points[mini(i+1,points.size()-1)]-points[maxi(i-1,0)]
	var right := axis.cross(Vector3.UP)
	if right.length_squared() <= 0.000001:
		return Vector3.INF
	return points[i]+right.normalized()*shift


static func position(road: Dictionary, t: float, lane: int) -> Vector3:
	var pts: PackedVector3Array = road.points
	var u := clampf(t,0,1)*(pts.size()-1)
	var i := mini(floori(u),pts.size()-2)
	if lane == 0:
		return pts[i].lerp(pts[i+1],u-i)
	var shift := offset(road,lane)
	var p := vertex(pts,i,shift)
	var q := vertex(pts,i+1,shift)
	if not p.is_finite() or not q.is_finite():
		return Vector3.INF
	return p.lerp(q,u-i)


# Direction of the incoming or outgoing *physical* lane edge at this t.
# At an exact knot the two sides can disagree. Never borrow the other side.
static func edge(road: Dictionary, t: float, lane: int, incoming: bool) -> Vector3:
	var pts: PackedVector3Array = road.points
	var u := t*(pts.size()-1)
	var i := ceili(u-INDEX_EPS)-1 if incoming else floori(u+INDEX_EPS)+1
	if i < 0 or i >= pts.size():
		return Vector3.ZERO
	var p := position(road,t,lane)
	var q := vertex(pts,i,offset(road,lane))
	if not p.is_finite() or not q.is_finite():
		return Vector3.ZERO
	return (p-q if incoming else q-p).normalized()


static func pair(host: Dictionary, at: float, h: int, branch: Dictionary, b: int, start: bool) -> Dictionary:
	var tip := 0.0 if start else 1.0
	var hp := position(host,at,h)
	var bp := position(branch,tip,b)
	var hd := edge(host,at,h,start)
	var bd := edge(branch,tip,b,not start)
	if not hp.is_finite() or not bp.is_finite():
		return {"code":"undefined_heading"}
	return measure(hp,bp,hd,bd) if start else measure(bp,hp,bd,hd)


static func measure(p: Vector3, q: Vector3, before: Vector3, after: Vector3) -> Dictionary:
	var a := Vector2(before.x,before.z).normalized()
	var b := Vector2(after.x,after.z).normalized()
	var diff := q-p
	var plane := Vector2(diff.x,diff.z)
	var result := {"pos":p,"next_pos":q,"in_dir":before,"out_dir":after,
		"lateral":a.cross(plane),"longitudinal":a.dot(plane),"vertical":diff.y,
		"gap":diff.length(),"dot":a.dot(b),"angle_deg":rad_to_deg(atan2(a.cross(b),a.dot(b))),"code":""}
	if not p.is_finite() or not q.is_finite() or not a.is_finite() or not b.is_finite() \
			or a.is_zero_approx() or b.is_zero_approx():
		result.code = "undefined_heading"
	elif result.dot < MIN_DOT:
		result.code = "wrong_direction"
	elif absf(result.vertical) > JOIN_EPS:
		result.code = "level_gap"
	elif absf(result.lateral) > JOIN_EPS:
		result.code = "lateral_gap"
	elif result.gap > JOIN_EPS:
		result.code = "joint_gap"
	return result
