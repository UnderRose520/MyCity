extends RefCounted
## One immutable, sampled carriageway. Coordinates t are sample fractions,
## exactly as in Blueprint.frame(), not fractions of arc length.
const Section = preload("res://core/section.gd")
const Center = preload("res://core/lane_center.gd")
const WIDTH := Center.WIDTH
const EPS := 0.001

var road: Dictionary
var points: PackedVector3Array
var last: int
var max_count: int
var gaps := {}
var degenerate := false


func _init(r: Dictionary) -> void:
	road = r
	points = r.points
	last = points.size()-1
	max_count = int(r.lanes)
	var widths: PackedFloat32Array = r.get("widths",PackedFloat32Array())
	if not widths.is_empty():
		for w in widths:
			max_count = maxi(max_count,floori(w+EPS))
	# Only tapers require an interval table. On a uniform road a lane is
	# either available throughout or absent. Record first missing samples.
	for lane in range(1,max_count+1):
		var bad := PackedInt32Array()
		for i in widths.size():
			if widths[i] < lane-EPS:
				bad.append(i)
		gaps[lane] = bad
	var length := 0.0
	for i in last:
		var d := points[i+1]-points[i]
		length += Vector2(d.x,d.z).length()
	degenerate = length < 0.01


func point(t: float) -> Vector3:
	var u := t*last
	var i := mini(floori(u),last-1)
	return points[i].lerp(points[i+1],u-i)


func count(t: float) -> int:
	var u := t*last
	var i := mini(floori(u),last-1)
	return floori(lerpf(Section.count_at(road,i),Section.count_at(road,i+1),u-i)+EPS)


func failure(code: String, lane: int, t: float) -> Dictionary:
	var pos := Center.position(road,t,lane)
	if not pos.is_finite():
		pos = point(t)
	return {"code":code,"id":road.id,"lane":lane,"t":t,"pos":pos}


func obstruction(lane: int, a: float, b: float, vehicle: String, blocked: Dictionary) -> Dictionary:
	if b < a:
		return failure("upstream",lane,b)
	if degenerate:
		return failure("zero_length",lane,a)
	if blocked.has(road.id) or road.get("closed",false):
		return failure("road_closed",lane,a)
	if lane > count(a):
		return failure("missing_lane",lane,a)
	var kind := Section.kind(road,lane)
	if not Section.drivable(road,lane):
		return failure("shoulder" if kind == "shoulder" else "lane_closed",lane,a)
	if kind == "bus" and vehicle == "car":
		return failure("bus_only",lane,a)
	var bad: PackedInt32Array = gaps[lane]
	if not bad.is_empty():
		var index := bad.bsearch(ceili(a*last))
		if index < bad.size() and bad[index] <= b*last:
			return failure("lane_ends",lane,float(bad[index])/last)
	if count(b) < lane:
		return failure("lane_ends",lane,b)
	return {}


# Validate the declared host, not whichever strip happens to be closest.
# Lane zero declares a group. Point anchors retain their declared mapping.
# Each candidate still has to coincide with the actual lane at both ends.
func binding(side: String, hosts: Dictionary) -> Dictionary:
	var id: String = road[side]
	var start := side == "source"
	var end := 0 if start else last
	var t: float = 0.0 if start else 1.0
	var result := {"host":id, "side":side, "at":0.0, "pairs":[], "rejected":[], "error":{}}
	var error := failure("missing_host",0,t)
	error.host = id
	error.side = side
	result.error = error
	if not hosts.has(id) or id == road.id:
		return result
	var host = hosts[id]
	var fraction = road.get(side+"_t")
	var lane = road.get(side+"_lane",0)
	if not (fraction is int or fraction is float) or not is_finite(fraction) or fraction < 0 or fraction > 1:
		error.code = "bad_station"
		return result
	result.at = float(fraction)
	error.host_t = result.at
	if not (lane is int or lane is float) or not is_finite(lane) or lane < 0 or lane > 6 or lane != int(lane):
		error.code = "bad_lane"
		return result
	lane = int(lane)
	error.host_lane = lane
	var first: int = lane
	var first_branch := ceili(road.lanes*0.5)
	var n := 1
	if lane == 0:
		# Project the actual first lane onto the host section. A taper
		# changes the number of lanes on the right, never the left edge.
		var base := Center.position(host.road,result.at,1)
		var axis := Center.position(host.road,result.at,2)-base
		var delta := Center.position(road,t,1)-base
		if not axis.is_finite() or not delta.is_finite() or axis.length_squared() < 0.000001:
			error.code = "undefined_heading"
			return result
		first = 1+roundi(delta.dot(axis)/axis.length_squared())
		first_branch = 1
		n = count(t)
	for j in n:
		var h := first+j
		var b := first_branch+j
		if h < 1 or h > 6:
			continue
		var joint := Center.pair(host.road,result.at,h,road,b,start)
		if joint.code.is_empty():
			result.pairs.append([h,b])
			continue
		var issue := error.duplicate()
		issue.lane = b
		issue.host_lane = h
		issue.code = joint.code
		issue.host_pos = host.point(result.at)
		if joint.has("gap"):
			issue.pos = joint.next_pos if start else joint.pos
			issue.host_pos = joint.pos if start else joint.next_pos
			var hd: Vector3 = joint.in_dir if start else joint.out_dir
			issue.joint = joint
			issue.gap = joint.gap
			# Preserve the old diagnostics for gross errors. These thresholds
			# classify a rejection and never grant passage.
			if absf(joint.vertical) > 0.7:
				issue.code = "wrong_level"
			elif joint.code != "wrong_direction" and joint.code != "undefined_heading":
				var shift: Vector3 = points[end]-issue.host_pos
				var ref := Vector2(hd.x,hd.z).normalized()
				var flat := Vector2(shift.x,shift.z)
				if absf(ref.dot(flat)) > 1.1 and lane > 0:
					issue.code = "wrong_station"
				elif absf(ref.cross(flat)) > 1.0 and lane > 0:
					issue.code = "wrong_lane"
		result.rejected.append(issue)
	if not result.pairs.is_empty():
		result.error = {}
	elif not result.rejected.is_empty():
		result.error = result.rejected[0]
	else:
		error.code = "missing_lane"
	return result
