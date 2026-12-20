extends RefCounted
## Read-only witness verification. Bind once per committed road/report revision,
## trace one requested movement, then sample the independent trace by metres.
const Book = preload("res://core/blueprint.gd")
const Section = preload("res://core/section.gd")
const Lane = preload("res://core/custom_lane.gd")
const Ports = preload("res://core/custom_ports.gd")

const Center = preload("res://core/lane_center.gd")
const JOIN_EPS := Center.JOIN_EPS
const T_EPS := Center.INDEX_EPS
const MIN_RUN := 0.00001
const MIN_DOT := Center.MIN_DOT
const STRAIGHT_DEG := 20.0
const TURN_MIN := 40.0
const TURN_MAX := 140.0

var _roads := {}
var _report := {}
var _ports := {}
var _network := {}
var _blocked := {}
var _vehicle := "any"
var _error := ""
var stats := {}
var binding_revision := 0


func bind(by_id: Dictionary, report: Dictionary, config = {}, resolved := {}) -> void:
	binding_revision+=1
	var prior := _network
	_roads = by_id
	_report = report
	_ports = {}
	_network = {}
	_blocked = {}
	_error = ""
	stats = {"queries":0,"segments":0,"samples":0}
	if not Ports.valid(config):
		_error = "invalid_config"
		return
	for id in by_id:
		var road = by_id[id]
		if not Ports.valid_id(id) or not road is Dictionary or road.get("id") != id or road.get("role","custom") != "custom" \
				or not road.get("source","") is String or not road.get("target","") is String \
				or not road.get("points") is PackedVector3Array or road.points.size() < 2:
			_error = "invalid_road"
			return
	_network = Ports.resolve(by_id,config,prior) if resolved.is_empty() else resolved
	if _network.ports.size() < 2:
		_error = "insufficient_ports"
		return
	if _network.ports != report.get("ports") or not report.get("paths") is Dictionary:
		_error = "stale_ports"
		return
	if not report.get("problems",[]) is Array:
		_error = "invalid_report"
		return
	for problem in report.get("problems",[]):
		if not problem is Dictionary:
			_error = "invalid_report"
			return
	for p in _network.ports:
		_ports[p.id] = p
	_vehicle = config.get("vehicle","any")
	for id in config.get("blocked",[]):
		_blocked[id] = true


## Explicit batch action only. Recompute all 12 distinct ordered pairs,
## and require one of each movement at every entrance.
func audit_four() -> Dictionary:
	var audit := {"complete":false,"required":12,"verified":0,"traces":{},
		"counts":{"straight":0,"left":0,"right":0,"unknown":0},"entries":{},
		"problems":[],"code":_error}
	if not _error.is_empty():
		return audit
	if _ports.size() != 4:
		audit.code = "expected_four_ports"
		return audit
	audit.problems = _network.problems.duplicate(true)
	for problem in _report.get("problems",[]):
		if problem not in audit.problems:
			audit.problems.append(problem.duplicate(true))
	for a in _ports:
		var row := {"straight":[],"left":[],"right":[],"unknown":[],"failed":[]}
		audit.entries[a] = row
		for b in _ports:
			if a == b:
				continue
			var key: String = a+">"+b
			var item := trace(key)
			audit.traces[key] = item
			if not item.ok:
				row.failed.append(key)
				continue
			audit.verified += 1
			audit.counts[item.turn] += 1
			row[item.turn].append(key)
		if row.straight.size() != 1 or row.left.size() != 1 or row.right.size() != 1:
			audit.code = "turn_distribution"
	if audit.verified < audit.required:
		audit.code = "incomplete_paths"
	elif not audit.problems.is_empty():
		audit.code = "network_problems"
	audit.complete = audit.code.is_empty()
	return audit


static func _fail(result: Dictionary, code: String, details := {}) -> Dictionary:
	result.error = details.duplicate(true)
	result.error.code = code
	return result


static func _fraction(v) -> bool:
	return (v is int or v is float) and is_finite(v) and v >= 0.0 and v <= 1.0


static func _valid_step(step) -> bool:
	if not step is Dictionary or not step.get("id") is String or not _fraction(step.get("from_t")) \
			or not _fraction(step.get("to_t")):
		return false
	var lane = step.get("lane")
	return (lane is int or lane is float) and lane >= 1 and lane <= 6 and lane == int(lane)


static func _location(s: Dictionary, t: float, p: Vector3) -> Dictionary:
	return {"id":s.id,"lane":s.lane,"t":t,"pos":p}


func trace(key: String) -> Dictionary:
	return trace_sliced.call(key,null)


func trace_sliced(key: String,slice) -> Dictionary:
	stats.queries += 1
	var result := {"key":key,"ok":false,"error":{},"turn":"unknown","turn_code":"unverified","angle_deg":null,
		"segments":[],"joints":[],"restrictions":[],"ends":PackedFloat64Array(),"length":0.0}
	if not _error.is_empty():
		return _fail(result,_error)
	var pair := key.split(">")
	if pair.size() != 2 or pair[0] == pair[1] or not _ports.has(pair[0]) or not _ports.has(pair[1]):
		return _fail(result,"unknown_direction")
	var start: Dictionary = _ports[pair[0]]
	var end: Dictionary = _ports[pair[1]]
	for p in [start,end]:
		if _network.invalid.has(p.id):
			return _fail(result,"wrong_pair",_network.invalid[p.id])
		for road_id in [p.entry,p.exit]:
			if not _roads.has(road_id):
				return _fail(result,"missing_port_road",{"id":road_id})
	if not _report.paths.has(key):
		var prior = _report.get("failures",{})
		if prior is Dictionary and prior.get(key) is Dictionary and prior[key].get("code") is String:
			result.from_report = true
			return _fail(result,prior[key].code,prior[key])
		return _fail(result,"no_path")
	var path = _report.paths[key]
	if not path is Array or path.is_empty():
		return _fail(result,"no_path")
	var seen := {}
	var lanes := {}
	for i in path.size():
		if slice!=null and slice.due("binding",0):
			await slice.resume
			if slice.cancelled: return {}
		var step = path[i]
		if not _valid_step(step):
			return _fail(result,"invalid_step",{"step":i})
		if not _roads.has(step.id):
			return _fail(result,"missing_road",{"id":step.id,"step":i})
		var road: Dictionary = _roads[step.id]
		if not _usable(road):
			return _fail(result,"invalid_road",{"id":step.id,"step":i})
		var here := _lane_location(road,step,step.from_t)
		if seen.has(step.id):
			return _fail(result,"repeated_road",here)
		seen[step.id] = true
		if step.from_t >= step.to_t:
			return _fail(result,"upstream" if step.from_t > step.to_t else "zero_run",here)
		if i == 0 and (start.entry != step.id or step.from_t != 0.0 \
				or (start.entry_lane != 0 and start.entry_lane != step.lane)):
			return _fail(result,"wrong_entry",here)
		if i == path.size()-1 and (end.exit != step.id or step.to_t != 1.0 \
				or (end.exit_lane != 0 and end.exit_lane != step.lane)):
			return _fail(result,"wrong_exit",_lane_location(road,step,step.to_t))
		var lane := Lane.new(road)
		lanes[step.id] = lane
		var reason := lane.obstruction(step.lane,step.from_t,step.to_t,_vehicle,_blocked)
		if not reason.is_empty():
			reason.anchor = reason.pos
			reason.pos = _lane_location(road,step,reason.t).pos
			if result.error.is_empty():
				result.error = reason
			# Restrictions do not erase a physical lane. Keep existing
			# geometry for diagnosis, but never invent a missing lane.
			if reason.code in ["zero_length","missing_lane","lane_ends"]:
				return result
			result.restrictions.append(reason.duplicate(true))
		var part: Dictionary=await _segment_sliced(road,step,result.length,slice)
		if slice!=null and slice.cancelled: return {}
		if part.has("error"):
			return _fail(result,part.error.code,part.error)
		result.segments.append(part)
		result.length = part.end_m
		result.ends.append(result.length)
		if i > 0:
			var joint := _joint(result.segments[i-1],part,lanes)
			result.joints.append(joint)
			if not joint.code.is_empty() and result.error.is_empty():
				result.error = joint.duplicate(true)
	var indirect := _indirect(path)
	if not indirect.is_empty():
		return _fail(result,"indirect",indirect)
	if not result.error.is_empty():
		return result
	var first: PackedVector3Array = result.segments.front().points
	var last: PackedVector3Array = result.segments.back().points
	var turn := classify(first[1]-first[0],last[-1]-last[-2])
	result.merge(turn,true)
	result.ok = true
	return result


static func _usable(road: Dictionary) -> bool:
	if not road.get("lanes") is int or road.lanes < 1 or road.lanes > 6 or not road.get("kinds",{}) is Dictionary:
		return false
	for kind in road.get("kinds",{}).values():
		if not kind is String or not Section.KINDS.has(kind):
			return false
	var w = road.get("widths",PackedFloat32Array())
	if not w is PackedFloat32Array or (not w.is_empty() and w.size() != road.points.size()):
		return false
	for n in w:
		if not is_finite(n) or n < 1.0 or n > 6.0:
			return false
	for point: Vector3 in road.points:
		if not point.is_finite():
			return false
	return true


# The only mainline pieces allowed are a contiguous departure prefix and
# arrival suffix, including explicit cuts. No interior side trip via a trunk.
func _indirect(path: Array) -> Dictionary:
	var head := 0
	var tail := path.size()-1
	while head < tail and _seam(path[head],path[head+1]):
		head += 1
	while tail > head and _seam(path[tail-1],path[tail]):
		tail -= 1
	# Leaving the destination's cut chain and rejoining it downstream
	# cannot bypass a closure on the through movement.
	if tail > head:
		var member: String = path[tail].id
		while _network.previous.has(member):
			member = _network.previous[member]
			if member == path[head].id:
				return _lane_location(_roads[member],path[head],path[head].to_t)
	for i in range(head+1,tail):
		var s: Dictionary = path[i]
		if _network.main.has(s.id):
			return _lane_location(_roads[s.id],s,s.from_t)
	return {}


func _seam(a: Dictionary, b: Dictionary) -> bool:
	return a.to_t == 1.0 and b.from_t == 0.0 and _network.seams.get(a.id) == b.id


static func _lane_location(road: Dictionary, step: Dictionary, t: float) -> Dictionary:
	var p := Center.position(road,t,step.lane)
	return _location(step,t,p if p.is_finite() else Center.position(road,t,0))


func _segment(road: Dictionary, step: Dictionary, base: float) -> Dictionary:
	return _segment_sliced.call(road,step,base,null)


func _segment_sliced(road: Dictionary, step: Dictionary, base: float,slice) -> Dictionary:
	stats.segments += 1
	var points: PackedVector3Array = road.points
	var last := points.size()-1
	var shift := Center.offset(road,step.lane)
	var path := PackedVector3Array()
	var times := PackedFloat64Array()
	var counts := PackedFloat64Array()
	var meters := PackedFloat64Array()
	var length := 0.0
	var first: float = step.from_t*last
	var final: float = step.to_t*last
	var samples := PackedFloat64Array([first])
	for i in range(floori(first)+1,ceili(final)):
		if i-first > T_EPS and final-i > T_EPS:
			samples.append(i)
	samples.append(final)
	var prior := Vector3.ZERO
	var previous_dir := Vector3.ZERO
	for u in samples:
		if slice!=null and path.size()%16==0 and slice.due("sample",0):
			await slice.resume
			if slice.cancelled: return {}
		var i := mini(floori(u),last-1)
		var p := Center.vertex(points,i,shift)
		var q := Center.vertex(points,i+1,shift)
		var t := u/last
		if not p.is_finite() or not q.is_finite():
			var err := _location(step,t,points[i])
			err.code = "undefined_heading"
			return {"error":err}
		var pos := p.lerp(q,u-i)
		var axis := points[i].lerp(points[i+1],u-i)
		if not path.is_empty():
			var delta := pos-path[-1]
			var center := axis-prior
			var forward := _flat(delta)
			var code := ""
			if not delta.is_finite() or not is_finite(delta.length()):
				code = "invalid_road"
			elif delta.length() < MIN_RUN or forward.is_zero_approx() or _flat(center).is_zero_approx():
				code = "zero_run"
			elif absf(delta.normalized().y) >= 0.999999:
				code = "undefined_heading"
			elif forward.dot(_flat(center)) <= 0.0:
				code = "reversed_offset"
			elif not previous_dir.is_zero_approx() and forward.dot(_flat(previous_dir)) <= 0.0:
				code = "heading_reversal"
			if not code.is_empty():
				var err := _location(step,t,pos)
				err.code = code
				return {"error":err}
			length += delta.length()
			previous_dir = delta
		path.append(pos)
		times.append(t)
		var count := lerpf(Section.count_at(road,i),Section.count_at(road,i+1),u-i)
		if count+Lane.EPS < step.lane:
			var err := _location(step,t,pos)
			err.code = "missing_lane" if path.size() == 1 else "lane_ends"
			return {"error":err}
		counts.append(count)
		meters.append(length)
		prior = axis
	stats.samples += path.size()
	return {"id":step.id,"lane":int(step.lane),"from_t":step.from_t,"to_t":step.to_t,
		"offset":shift,"points":path,"t":times,"counts":counts,"meters":meters,"length":length,
		"start_m":base,"end_m":base+length}


static func _flat(v: Vector3) -> Vector2:
	return Vector2(v.x,v.z).normalized()


static func classify(entry: Vector3, exit: Vector3) -> Dictionary:
	var a := _flat(entry)
	var b := _flat(exit)
	var info := {"turn":"unknown","turn_code":"undefined_heading","angle_deg":null,"entry_dir":a,"exit_dir":b}
	if not a.is_finite() or not b.is_finite() or a.is_zero_approx() or b.is_zero_approx():
		return info
	var angle := rad_to_deg(atan2(a.cross(b),a.dot(b)))
	info.angle_deg = angle
	info.turn_code = ""
	# Round off angle noise from single-precision directions at thresholds.
	var magnitude := snappedf(absf(angle),0.0001)
	if magnitude <= STRAIGHT_DEG:
		info.turn = "straight"
	elif magnitude >= TURN_MIN and magnitude <= TURN_MAX:
		info.turn = "right" if angle > 0 else "left"
	else:
		info.turn_code = "near_return" if magnitude > TURN_MAX else "ambiguous_turn"
	return info


func _joint(a: Dictionary, b: Dictionary, lanes: Dictionary) -> Dictionary:
	var back: Vector3 = a.points[-1]
	var front: Vector3 = b.points[0]
	var joint := Center.measure(back,front,(back-a.points[-2]).normalized(),(b.points[1]-front).normalized())
	var physical: String = joint.code
	joint.code = ""
	joint.merge({"id":a.id,"lane":a.lane,"t":a.to_t,"next_id":b.id,
		"next_lane":b.lane,"next_t":b.from_t,"at_m":a.end_m})
	var start: bool = _roads[b.id].get("source") == a.id and b.from_t == 0.0
	var finish: bool = _roads[a.id].get("target") == b.id and a.to_t == 1.0
	if not start and not finish:
		joint.code = "unbound_joint"
		return joint
	for source in [true,false]:
		if (source and not start) or (not source and not finish):
			continue
		var branch: Dictionary = b if source else a
		var host: Dictionary = a if source else b
		var side := "source" if source else "target"
		var at: float = a.to_t if source else b.from_t
		var link: Dictionary = lanes[branch.id].binding(side,lanes)
		var anchor: Vector3 = Book.frame(_roads[host.id],at,host.lane).p
		joint.anchor = anchor
		joint.anchor_delta = anchor-(back if source else front)
		joint.host = host.id
		joint.side = side
		var err: Dictionary = link.error
		for issue in link.rejected:
			if issue.host_lane==host.lane and issue.lane==branch.lane:
				err = issue
				break
		if not err.is_empty():
			joint.code = err.code
			joint.binding_error = err.duplicate(true)
		elif absf(at-link.at) > T_EPS:
			joint.code = "station_mismatch"
			joint.expected_t = link.at
		elif not link.pairs.has([host.lane,branch.lane]):
			joint.code = "lane_mismatch"
			joint.allowed_pairs = link.pairs.duplicate(true)
		if not joint.code.is_empty():
			return joint
	joint.code = physical
	return joint


## Positive distances advance along the lane's *3D* polyline. At a seam,
## choose the outgoing segment. No edge is inserted across separate roads.
static func at(data: Dictionary, distance: float) -> Dictionary:
	if not data.get("ok",false) or not is_finite(distance):
		return {}
	var s := clampf(distance,0.0,data.length)
	var ends: PackedFloat64Array = data.ends
	var index := mini(ends.bsearch(s,false),ends.size()-1)
	var part: Dictionary = data.segments[index]
	var d := clampf(s-part.start_m,0.0,part.length)
	var stations: PackedFloat64Array = part.meters
	var i := clampi(stations.bsearch(d,false),1,stations.size()-1)
	var f := (d-stations[i-1])/(stations[i]-stations[i-1])
	var p: Vector3 = part.points[i-1]
	var q: Vector3 = part.points[i]
	var dir := (q-p).normalized()
	return {"id":part.id,"lane":part.lane,"segment":index,"meters":s,"local_m":d,
		"count":lerpf(part.counts[i-1],part.counts[i],f),
		"t":lerpf(part.t[i-1],part.t[i],f),"pos":p.lerp(q,f),"dir":dir,
		"basis":Basis.looking_at(dir,Vector3.UP)}
