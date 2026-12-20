extends RefCounted
## Lane-centre projection against the committed clearance index. Positive
## angles rotate +X toward +Z, matching RoadPath turns. Distances in metres.
const Audit = preload("res://core/ramp_clearance.gd")
const Lane = preload("res://core/custom_lane.gd")
const Book = preload("res://core/blueprint.gd")
const Section = preload("res://core/section.gd")
const FLOAT32_EPS := 1.1920928955078125e-7
const SNAP := 7.0
const MAX_DY := 14.0
const MAX_ANGLE := 32.0


static func flat(v: Vector3) -> Vector2:
	return Vector2(v.x,v.z)


static func transform_point(p: Vector3, pivot: Vector3, angle: float, shift: Vector3) -> Vector3:
	var q := (flat(p)-flat(pivot)).rotated(angle)+flat(pivot)+flat(shift)
	return Vector3(q.x,p.y+shift.y,q.y)


## Mirror a 3D point horizontally across a line passing through pivot with unit direction axis.
static func mirror_point(p: Vector3, pivot: Vector3, axis: Vector2) -> Vector3:
	var u := axis.normalized()
	if u.length() < 0.001:
		u = Vector2.RIGHT
	var v := flat(p) - flat(pivot)
	var refl := 2.0 * u * v.dot(u) - v
	var q := flat(pivot) + refl
	return Vector3(q.x, p.y, q.y)


static func mirror_tangent(t: Vector3, axis: Vector2) -> Vector3:
	var u := axis.normalized()
	if u.length() < 0.001:
		u = Vector2.RIGHT
	var v := flat(t)
	var refl := 2.0 * u * v.dot(u) - v
	return Vector3(refl.x, t.y, refl.y)


static func _near(audit: Audit, p: Vector3, radius: float) -> Array:
	var unique := {}
	var rect := Rect2(flat(p),Vector2.ZERO).grow(radius)
	for cell in Audit._cells(rect):
		for part in audit._grid.get(cell,[]):
			if part.bounds.intersects(rect,true):
				unique[part] = true
	for part in audit._large:
		if part.bounds.intersects(rect,true):
			unique[part] = true
	return unique.keys()


static func _station(road: Dictionary, i: int, lane: int, desired: Vector2) -> float:
	var n: int = road.points.size()-1
	var lo := float(i)/n
	var hi := float(i+1)/n
	var a := flat(Book.frame(road,lo,lane).p)
	var b := flat(Book.frame(road,hi,lane).p)
	var axis := b-a
	var u := clampf((desired-a).dot(axis)/maxf(axis.length_squared(),0.000001),0,1)
	# The anchor is evaluated on Blueprint's sample fraction, not station/length.
	var t := lerpf(lo,hi,u)
	for j in 2:
		var q := flat(Book.frame(road,t,lane).p)
		u = clampf(u+(desired-q).dot(axis)/maxf(axis.length_squared(),0.000001),0,1)
		t = lerpf(lo,hi,u)
	return t


static func _order(a: Dictionary,b: Dictionary) -> bool:
	return [a.score,a.id,a.lane,a.t]<[b.score,b.id,b.lane,b.t]


static func allowed(host: Lane, lane: int, t: float, lanes: int, first: bool, cfg: Dictionary) -> Dictionary:
	if (first and t<0.000001) or (not first and t>0.999999):
		return host.failure("no_approach",lane,t)
	if lanes>1 and (lane!=0 or host.road.lanes!=lanes or host.count(t)!=lanes):
		return host.failure("lane_count",lane,t)
	for j in ([lane] if lanes==1 else range(1,lanes+1)):
		var issue := host.obstruction(j,t,t,cfg.vehicle,cfg.blocked)
		if not issue.is_empty():
			return issue
	return {}


static func _item(road: Dictionary, lane: int, t: float, span: int, p: Vector3,
		tangent: Vector3, old_hosts: Array, radius: float) -> Dictionary:
	var a := Book.frame(road,t,lane)
	# A sub-ULP residual before a mesh knot can yield an axis-aligned
	# one-float edge when the physical tangent is measured. Resolve this
	# in the guide, before the user picks it, never at commit.
	var count: int = road.points.size()-1
	var knot := roundf(t*count)/count
	var precision := minf(0.0001,maxf(absf(a.p.x),absf(a.p.z))*FLOAT32_EPS)
	if lane>0 and t!=knot and knot>0.0 and knot<1.0:
		var at := Book.frame(road,knot,lane)
		if a.p.distance_to(at.p)<=precision and flat(p-at.p).length()<=radius:
			a=at
			t=knot
	var distance := flat(p-a.p).length()
	if distance>radius:
		return {}
	var delta: float = a.p.y-p.y
	var angle := rad_to_deg(flat(tangent).angle_to(flat(a.d)))
	return {"id":road.id,"lane":lane,"t":t,"pos":a.p,"direction":a.d,
		"offset":a.p-p,"distance":distance,"dy":delta,"degrees":angle,
		"kind":Section.kind(road,lane),"old_host":road.id in old_hosts,
		"score":distance+absf(delta)*0.7+absf(angle)*0.08,"span":span}


static func search(audit: Audit, original: String, p: Vector3, tangent: Vector3, old_hosts: Array,
		cfg: Dictionary, radius: float, hosts: Dictionary, lanes: int, first: bool) -> Dictionary:
	var candidates := []
	var rejected := []
	var groups := {}
	var spans := _near(audit,p,radius+2.0)
	for part in spans:
		if part.owner==original:
			continue
		var road: Dictionary = audit._roads[part.owner]
		if not hosts.has(road.id):
			hosts[road.id] = Lane.new(road)
		var host: Lane = hosts[road.id]
		for lane in (range(1,host.max_count+1) if lanes==1 else [0]):
			var t := _station(road,part.index,lane,flat(p))
			var item := _item(road,lane,t,part.index,p,tangent,old_hosts,radius)
			if item.is_empty(): continue
			var path := str(road.id)+"/"+str(lane)
			groups.get_or_add(path,[]).append(item)
	# Keep local minima along each lane. A returning branch of the same
	# road can offer two different levels. Never collapse these by owner.
	for group in groups.values():
		group.sort_custom(func(a,b):return a.span<b.span)
		for i in group.size():
			var q: Dictionary = group[i]
			if i>0 and group[i-1].span==q.span-1 and group[i-1].distance<=q.distance:
				continue
			if i+1<group.size() and group[i+1].span==q.span+1 and group[i+1].distance<q.distance:
				continue
			var host: Lane = hosts[q.id]
			var failure := allowed(host,q.lane,q.t,lanes,first,cfg)
			q.pairs = [[q.lane,1]] if lanes==1 else []
			if lanes>1:
				for j in range(1,lanes+1):
					q.pairs.append([j,j])
			var reason: String = failure.get("code","")
			if reason.is_empty() and flat(q.direction).length()<0.01:
				reason = "direction"
			if reason.is_empty() and absf(q.degrees)>MAX_ANGLE:
				reason = "reverse" if absf(q.degrees)>90 else "direction"
			if reason.is_empty() and absf(q.dy)>MAX_DY:
				reason = "wrong_level"
			if reason.is_empty():
				candidates.append(q)
			else:
				q.reason = reason
				q.failure = failure
				rejected.append(q)
	candidates.sort_custom(_order)
	rejected.sort_custom(_order)
	var reason := ""
	if candidates.is_empty():
		reason = "no_lane" if rejected.is_empty() else rejected[0].reason
	else:
		var best: Dictionary = candidates[0]
		if absf(best.dy)>0.01:
			reason = "height"
		elif best.old_host:
			reason = "old_host"
		elif best.distance>1.0 or absf(best.degrees)>4.0:
			reason = "offset"
		for other in candidates.slice(1):
			if absf(other.pos.y-best.pos.y)>0.7:
				reason = "levels"
				break
			if other.score-best.score<0.8:
				reason = "ambiguous"
		if reason.is_empty() and rejected.any(func(q):return q.distance<=best.distance+0.1):
			reason = "near_invalid"
	# A side mouth and an end-to-end connection have different topology.
	# Preserve every existing index and auto pick. Offer the physical end
	# only as a manual alternative, using its own position and tangent.
	if lanes==1:
		var offered := {}
		for q in candidates:
			if q.t==(1.0 if first else 0.0): offered[[q.id,q.lane]]=true
		for q in candidates.duplicate():
			var host: Lane = hosts[q.id]
			var road: Dictionary = host.road
			var end := 1.0 if first else 0.0
			var key := [q.id,q.lane]
			if road.role!="custom" or offered.has(key): continue
			offered[key]=true
			var item := _item(road,q.lane,end,road.points.size()-2 if first else 0,p,tangent,old_hosts,radius)
			if item.is_empty() or flat(item.direction).length()<0.01 \
					or absf(item.degrees)>MAX_ANGLE or absf(item.dy)>MAX_DY:
				continue
			if not allowed(host,q.lane,end,lanes,first,cfg).is_empty(): continue
			item.pairs=[[q.lane,1]]
			item.endpoint=true
			item.verified=false
			item.selectable=false
			item.zh="改接道路端点，重新核验"
			item.en="Use the road end and recheck"
			candidates.append(item)
	var cross_level := false
	if reason == "height" and not candidates.is_empty():
		var best_c: Dictionary = candidates[0]
		var same_end_old: bool = (old_hosts.size() >= 2 and best_c.id == (old_hosts[0] if first else old_hosts[1]))
		var same_spot_other := candidates.slice(1).any(func(o): return o.distance <= best_c.distance + 1.0 and absf(o.pos.y - best_c.pos.y) > 0.7)
		var near_rej := rejected.any(func(q): return q.distance <= best_c.distance + 0.1)
		if best_c.distance <= 3.5 and absf(best_c.degrees) <= 8.0 and not same_end_old and not same_spot_other and not near_rej:
			cross_level = true
	return {"desired":p,"tangent":tangent,"candidates":candidates,"rejected":rejected,
		"reason":reason,"auto":0 if reason.is_empty() else -1,"cross_level":cross_level,"spans":spans.size()}


static func duplicate_issue(id: String, points: PackedVector3Array) -> Dictionary:
	return {"ok":false,"code":"duplicate","id":id,"pos":points[0],"end_pos":points[-1],
		"hint":"复制件与已有道路重合，请移开。","zh":"复制件与已有道路重合，请移开。",
		"en":"The copy overlaps an existing road. Move the copy."}


static func same_road(audit: Audit, points: PackedVector3Array) -> String:
	var seen := {}
	for part in _near(audit,points[0],0.2):
		if seen.has(part.owner):
			continue
		seen[part.owner] = true
		var other: PackedVector3Array = audit._roads[part.owner].points
		for reverse in [false,true]:
			if points[0].distance_to(other[-1 if reverse else 0])>0.05 or points[-1].distance_to(other[0 if reverse else -1])>0.05:
				continue
			var equal := true
			for i in points.size():
				var t := float(i)/(points.size()-1)
				var u := (1.0-t if reverse else t)*(other.size()-1)
				var j := mini(floori(u),other.size()-2)
				if points[i].distance_to(other[j].lerp(other[j+1],u-j))>0.05:
					equal = false
					break
			if equal:
				return part.owner
	return ""

## Catch a coincident portion of one host even with different sample counts.
## Advance in travel order. Abort at the first point that leaves the lane.
static func on_lane(points: PackedVector3Array, host: Dictionary, a: Dictionary, b: Dictionary) -> bool:
	if a.t>=b.t:
		return false
	var n: int = host.points.size()-1
	var i := mini(floori(a.t*n),n-1)
	var last := mini(floori(b.t*n),n-1)
	for p in points:
		while true:
			var t := _station(host,i,a.lane,flat(p))
			if p.distance_to(Book.frame(host,t,a.lane).p)<=0.05:
				break
			if i>=last or t*n<i+0.99999:
				return false
			i += 1
	return true
