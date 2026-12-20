extends RefCounted
## One transient gesture buffer per editor. Only commit() touches the document.
## The caller owns picking, camera gestures and the rebuild after commit/undo.
const Path = preload("res://core/road_path.gd")
const Center = preload("res://core/lane_center.gd")
const Section = preload("res://core/section.gd")
const Blueprint = preload("res://core/blueprint.gd")
const Mouth = preload("res://core/ramp_mouth.gd")

var knots := []
var lanes := 1
var grade_limit := 0.0
var selected := -1
var _start := {}
var _finish := {}
var _original := {}
var mouth_v := 0
var _gesture := {}


static func _knot(p: Vector3) -> Dictionary:
	return {"x":p.x, "y":p.y, "z":p.z}


static func _end(k: Dictionary, anchor: Dictionary) -> Dictionary:
	var pick := {"x":k.x, "y":k.y, "z":k.z, "id":anchor.get("id",""),
			"lane":int(anchor.get("lane",0)), "t":anchor.get("t",0.0)}
	if anchor.has("lane_frame"):
		pick.lane_frame = anchor.lane_frame
	if anchor.has("tail_v"): pick.tail_v=anchor.tail_v
	return pick


static func _ref(s: Dictionary) -> Dictionary:
	if s.get("id","") == "":
		return {}
	var pick := {"id":s.id, "t":s.t, "lane":s.lane}
	if s.has("lane_frame"):
		pick.lane_frame = s.lane_frame
	if s.has("tail_v"): pick.tail_v=s.tail_v
	return pick


func _state() -> Dictionary:
	return {"ok":true, "index":selected, "count":knots.size()}


func _bound(i: int) -> bool:
	return (i == 0 and not _start.is_empty()) or (i == knots.size()-1 and not _finish.is_empty())


static func _valid_point(p: Vector3) -> bool:
	return p.is_finite() and p.y >= 0.0 and p.abs()[p.abs().max_axis_index()] <= 20000.0


func add_point(p: Vector3, via := "smooth", sway := 10.0) -> Dictionary:
	if knots.size() >= Path.MAX_KNOTS:
		return Path.error("limit")
	if not _valid_point(p):
		return Path.error("invalid")
	if not _finish.is_empty():
		return Path.error("fixed",knots.size()-1)
	var k := _knot(p)
	if not knots.is_empty():
		if via not in ["line","smooth","s"] or (via == "s" and not Path.number(absf(sway),0.1,5000)):
			return Path.error("invalid")
		if not knots[-1].has("run") and knots[-1].get("via") != "arc" and Vector2(p.x-knots[-1].x,p.z-knots[-1].z).length() < Path.MIN_SPAN:
			return Path.error("short",knots.size()-1)
		k.via = via
		if via == "s":
			k.sway = sway
	knots.append(k)
	selected = knots.size()-1
	return _state()


## Project the next straight along an existing travel tangent. No angle
## precision is required from the pointer, including on a long arc exit.
func extend_line(distance: float, height := -1.0, book = null) -> Dictionary:
	if not is_finite(distance) or distance < Path.MIN_SPAN:
		return Path.error("short")
	if knots.is_empty():
		return Path.error("incomplete")
	var p: Vector3
	var dir: Vector3
	if knots.size() == 1:
		var k: Dictionary = knots[0]
		if not _start.is_empty():
			if book == null or not book.by_id.has(_start.id):
				return Path.error("anchor")
			var f: Dictionary = book.anchor(book.saved_pick(_start))
			p = f.p
			dir = f.d
		elif k.has("hx"):
			p = Vector3(k.x,k.y,k.z)
			dir = Vector3(k.hx,0,k.hz)
		else:
			return Path.error("heading")
	else:
		var r := preview(book)
		if not r.ok:
			return r
		p = r.points[-1]
		dir = r.tangents[-1]
	dir.y = 0
	distance = Path.stable_parameter(distance)
	p += dir.normalized()*distance
	if height != -1.0:
		p.y = height
	var added := add_point(p,"line")
	if added.ok:
		knots[-1].run = distance
	return added


func set_run(i: int, distance: float) -> Dictionary:
	if i < 1 or i >= knots.size() or not knots[i].has("run"):
		return Path.error("fixed",i)
	if not Path.number(distance,Path.MIN_SPAN,60000):
		return Path.error("short",i)
	knots[i].run = Path.stable_parameter(distance)
	selected = i
	return _state()


## Change the incoming segment at i without deleting any following knots.
func set_span(i: int, via: String, sway := 10.0) -> Dictionary:
	if i < 1 or i >= knots.size() or via not in ["line","smooth","s"]:
		return Path.error("invalid",i)
	if knots[i].via == "arc" or knots[i].has("run") or (via != "line" and (knots[i].has("round") or knots[i-1].has("round"))):
		return Path.error("fixed",i)
	if via == "s" and not Path.number(absf(sway),0.1,5000):
		return Path.error("invalid",i)
	knots[i].via = via
	knots[i].erase("sway")
	if via == "s":
		knots[i].sway = sway
	selected = i
	return _state()


func add_arc(radius: float, turn: float, height := -1.0) -> Dictionary:
	if knots.is_empty():
		return Path.error("incomplete")
	if not _finish.is_empty():
		return Path.error("fixed",knots.size()-1)
	if knots.size() >= Path.MAX_KNOTS:
		return Path.error("limit")
	if not _arc_ok(radius,turn):
		return Path.error("radius")
	if height != -1.0 and not Path.number(height,0,20000):
		return Path.error("invalid")
	# XZ are derived every solve. Only elevation and arc parameters are inputs.
	knots.append({"x":0.0, "y":knots[-1].y if height == -1.0 else height, "z":0.0,
			"via":"arc","radius":Path.stable_parameter(radius),"turn":Path.stable_parameter(turn)})
	selected = knots.size()-1
	return _state()


static func _arc_ok(radius: float, turn: float) -> bool:
	return Path.number(radius,1,5000) and Path.number(absf(turn),1,359)


func set_arc(i: int, radius: float, turn: float) -> Dictionary:
	if i < 1 or i >= knots.size() or knots[i].via != "arc":
		return Path.error("invalid",i)
	if not _arc_ok(radius,turn):
		return Path.error("radius",i)
	knots[i].radius = Path.stable_parameter(radius)
	knots[i].turn = Path.stable_parameter(turn)
	selected = i
	return _state()


func set_round(i: int, radius: float) -> Dictionary:
	if i < 1 or i+1 >= knots.size() or knots[i].via != "line" or knots[i+1].via != "line":
		return Path.error("corner",i)
	if radius == 0.0:
		knots[i].erase("round")
	elif Path.number(radius,1,5000):
		knots[i].round = Path.stable_parameter(radius)
	else:
		return Path.error("radius",i)
	selected = i
	return _state()


func undo_point() -> Dictionary:
	if knots.is_empty():
		return Path.error("incomplete")
	knots.pop_back()
	selected = knots.size()-1
	_finish = {}
	if knots.is_empty():
		_start = {}
	else:
		knots[-1].erase("round")
	return _state()


func move_point(i: int, p: Vector3) -> Dictionary:
	if i < 0 or i >= knots.size() or not _valid_point(p):
		return Path.error("invalid",i)
	if _bound(i) or knots[i].get("via") == "arc":
		return Path.error("fixed",i)
	knots[i].erase("run")
	knots[i].merge(_knot(p), true)
	selected = i
	return _state()


## Handle is a relative XZ vector pointing in driving direction. Zero resets.
func set_handle(i: int, arm: Vector2) -> Dictionary:
	if i < 0 or i >= knots.size() or not arm.is_finite():
		return Path.error("invalid",i)
	if _bound(i) or knots[i].get("via") == "arc":
		return Path.error("fixed",i)
	if arm.is_zero_approx():
		knots[i].erase("hx")
		knots[i].erase("hz")
	elif arm.length() < 0.05 or maxf(absf(arm.x),absf(arm.y)) > 10000.0:
		return Path.error("handle",i)
	else:
		knots[i].hx = arm.x
		knots[i].hz = arm.y
	selected = i
	return _state()


func set_height(i: int, height: float, grade = null) -> Dictionary:
	if i < 0 or i >= knots.size() or not Path.number(height,0,20000):
		return Path.error("invalid",i)
	if _bound(i):
		return Path.error("fixed",i)
	if grade == null:
		knots[i].erase("grade")
	elif Path.number(grade,-100,100):
		knots[i].grade = grade
	else:
		return Path.error("invalid",i)
	knots[i].y = height
	selected = i
	return _state()


## Supply the editor pick {id,t,lane}, or {} to release. The road frame
## supplies endpoint elevation, signed grade and horizontal direction.
func bind_end(book, at_start: bool, pick: Dictionary) -> Dictionary:
	var i := 0 if at_start else knots.size()-1
	if knots.is_empty() or (not at_start and i < 1):
		return Path.error("incomplete")
	if not pick.get("id","") is String or not Path.number(pick.get("t",0),0,1) or not Path.number(pick.get("lane",0),0,6):
		return Path.error("anchor",i)
	if pick.get("id","") != "":
		if book == null or book.by_id.get(pick.id,{}).get("points",[]).size()<2 or not pick.has("t") or not pick.has("lane") or int(pick.lane) != pick.lane:
			return Path.error("anchor",i)
		if pick.id == _original.get("id",""):
			return Path.error("anchor",i)
		if pick.has("tail_v"):
			if not at_start or pick.tail_v!=1 or pick.lane!=0 or pick.t!=1:return Path.error("anchor",i)
			var start:=Path.Tail.available(book,pick.id,_original.get("id",""))
			if not start.ok:return start
			if lanes!=start.lanes:return Path.error("tail_width",i)
		pick = pick.duplicate()
		if pick.lane > 0:
			pick.t = Path.stable_station(float(pick.t))
			pick.lane_frame = 1
		var p: Vector3 = book.anchor(pick).p
		knots[i].merge(_knot(p),true)
		for key in ["hx","hz","grade","run"]:
			knots[i].erase(key)
	if at_start:
		_start = _ref(pick)
	else:
		_finish = _ref(pick)
	selected = i
	return _state()


## Start a cancellable point, radius, or handle drag. Move events only
## replace the active value. Ending a gesture does not create history.
func begin_drag() -> void:
	_gesture = {"knots":knots.duplicate(true), "a":_start, "b":_finish,
			"selected":selected, "lanes":lanes, "grade_limit":grade_limit}


func end_drag(accept := true) -> void:
	if not accept and not _gesture.is_empty():
		knots = _gesture.knots
		_start = _gesture.a
		_finish = _gesture.b
		selected = _gesture.selected
		lanes = _gesture.lanes
		grade_limit = _gesture.grade_limit
	_gesture = {}


func _spec() -> Dictionary:
	var spec := {"id":_original.get("id","draft"), "lanes":lanes, "bend":0.0, "lift":0.0,
			"a":_end(knots[0],_start), "b":_end(knots[-1],_finish),
			"path":{"v":1,"knots":knots.duplicate(true),"grade_limit":grade_limit}}
	if mouth_v in [1,2]: spec.mouth_v = mouth_v
	return spec


# index belongs to the gesture. A failed solve may have emitted only a prefix
# of the alignment. Never use its last sample as the destination.
func _endpoint_failure(result: Dictionary, spec: Dictionary, side: String, book,
		code: String, kind: String, zh: String, en: String, cause := {}) -> Dictionary:
	var start := side=="a"
	var index := 0 if start else knots.size()-1
	var pick: Dictionary = spec[side]
	var point := Vector3(pick.x,pick.y,pick.z)
	var source := "draft_control"
	var sample := -1
	var samples: PackedVector3Array = result.get("points",PackedVector3Array())
	if kind=="lane_binding_invalid":
		# A removed lane has no current center. Keep the last actual pick.
		source = "stored_pick"
	elif result.ok and samples.size()>=2:
		sample = 0 if start else samples.size()-1
		point = samples[sample]
		source = "sampled_endpoint"
	elif book!=null and book.by_id.get(pick.id,{}).get("points",[]).size()>=2:
		point = book.anchor(book.saved_pick(pick)).p
		source = "host_anchor"
	var anchor_pos := point
	var joint: Dictionary = cause.get("joint",{})
	if joint.get("pos") is Vector3 and joint.pos.is_finite():
		point = joint.pos
		sample = joint.get("span",-1)
		source = "joint"
	zh = ("起点" if start else "终点")+" · "+zh
	en = ("Start" if start else "End")+" · "+en
	var original: String = cause.get("code",result.get("code",""))
	if original.is_empty(): original = code
	var detail := {"code":code,"original_code":original,"original_hint":cause.get("hint",result.get("hint","")),
		"failure_kind":kind,"side":side,"host":pick.id,"lane":pick.lane,"t":pick.t,
		"pos":point,"anchor_pos":anchor_pos,"position_source":source,"control_index":index,
		"sample_index":sample,"zh":zh,"en":en}
	if not joint.is_empty():
		result.joint = joint
		detail.joint = joint
	result.merge({"ok":false,"verified":false,"code":code,"original_code":original,"original_hint":detail.original_hint,
		"failure_kind":kind,"side":side,"index":index,"control_index":index,"selected":selected,
		"host":pick.id,"host_lane":pick.lane,"host_t":pick.t,"pos":point,"anchor_pos":anchor_pos,
		"sample_index":sample,"position_source":source,"hint":zh,"en":en,
		"trim_failure":code,"trim_hint":zh,"trim_detail":detail},true)
	result.erase("mouths")
	return result


# A single bound stroke may still grow. Keep samples and controls available
# for extend_line/add_stroke, but propagate the same failure on confirmation.
func _pending_mouth(result: Dictionary, rejected: Dictionary) -> void:
	for key in ["side","host","host_lane","host_t","pos","anchor_pos","sample_index",
			"control_index","position_source","original_code","original_hint","failure_kind",
			"trim_detail","trim_failure","trim_hint","en","joint"]:
		if rejected.has(key): result[key] = rejected[key]
	result.verified = false
	result.hint = result.trim_hint


# The first solve already sampled this draft with these fresh lane bindings.
# Apply the cut to isolated writable arrays so a rejected cut leaves the
# original samples available to the correctable draft.
static func _solve_trimmed_samples(result: Dictionary, spec: Dictionary, book) -> Dictionary:
	var solved: Dictionary = result.duplicate()
	solved.erase("selected")
	solved.points = result.points.duplicate()
	solved.grades = result.grades.duplicate()
	solved.tangents = result.tangents.duplicate()
	var cut_spec: Dictionary = spec.duplicate(true)
	cut_spec.a = Blueprint.saved_pick(cut_spec.a)
	cut_spec.b = Blueprint.saved_pick(cut_spec.b)
	Mouth.solve(solved,cut_spec,book.by_id)
	return solved


static func _terminal_continuation(side: String, pick: Dictionary) -> bool:
	return pick.t==(1.0 if side=="a" else 0.0)


func preview(book = null) -> Dictionary:
	if knots.size() < 2:
		var pending := Path.error("incomplete",selected)
		pending.controls = knots.duplicate(true)
		return pending
	if lanes < 1 or lanes > 6:
		return Path.error("invalid")
	var spec := _spec()
	var manual := _original.is_empty() and mouth_v==0 and lanes==1
	var paired: bool = not spec.a.id.is_empty() and not spec.b.id.is_empty()
	# Blueprint.frame needs at least one physical span. Check before solving.
	for side in ["a","b"]:
		var pick: Dictionary = spec[side]
		if pick.id.is_empty(): continue
		if book==null or book.by_id.get(pick.id,{}).get("points",[]).size()<2:
			return _endpoint_failure(Path.error("anchor"),spec,side,book,"anchor",
				"missing_book" if book==null else "stale_binding",
				"无法核验绑定，请刷新地图并重选该端车道。","Refresh the map and reselect this lane.")
	var result: Dictionary = book.solve_saved(spec) if book != null else Path.solve(spec)
	result.selected = selected
	var trim_sides: Array[String] = []
	if manual:
		for side in ["a","b"]:
			var pick: Dictionary = spec[side]
			if pick.id.is_empty(): continue
			var host: Dictionary = book.by_id[pick.id]
			var passage: Dictionary = book.data.get("passage",{})
			var blocked: bool = host.get("closed",false) or pick.id in passage.get("blocked",[])
			if pick.lane>0:
				blocked = blocked or not Section.drivable(host,pick.lane) or (
					Section.kind(host,pick.lane)=="bus" and passage.get("vehicle")=="car")
			if blocked:
				return _endpoint_failure(result,spec,side,book,"target_closed","lane_closed",
					"道路已封闭或车道禁行，请改选开放车道。","Road or lane closed. Select an open lane.")
	if "anchor" in result.get("warnings",[]) and (manual or result.ok):
		if manual:
			var side := "a" if result.anchor_index==0 else "b"
			return _endpoint_failure(result,spec,side,book,"anchor","lane_binding_invalid",
				"此处车道不可用，请沿道路重选有效车道。","Select an available lane along this road.")
		result.merge(Path.error("anchor",result.anchor_index),true)
		return result
	if not result.ok:
		var index: int = result.get("index",-1)
		if not manual or index not in [0,knots.size()-1]: return result
		var side := "a" if index==0 else "b"
		if spec[side].id.is_empty(): return result
		var code: String = result.code
		if code=="join":
			return _endpoint_failure(result,spec,side,book,code,"endpoint_geometry_mismatch",
				"位置或切向不符，请调整曲线或重选接点。","Position or tangent mismatch. Adjust the curve or reselect the endpoint.")
		var advice := {"short":"Move the adjacent points farther apart.","reverse":"Move the control point to avoid doubling back.",
			"handle":"Shorten or turn the handle.","anchor":"Reselect an available lane.",
			"limit":"Split the long stroke.","fixed":"Release the fixed constraint first.",
			"heading":"Set a starting direction.","corner":"Reduce the corner radius or extend the straight.",
			"tail_end":"Leave the new end free or start a separate road.","tail_used":"Continue at the next open end.",
			"tail_width":"Keep the lane count and width at the road end."}
		return _endpoint_failure(result,spec,side,book,code,"path_error",result.hint,
			advice.get(code,"Adjust the control point and retry (%s)."%code))
	# Only new manual strokes opt into v2. Each through binding needs either
	# a travel-facing continuation or a complete opening on a custom host.
	if manual:
		for side in ["a","b"]:
			var pick: Dictionary = spec[side]
			if pick.id.is_empty(): continue
			var host: Dictionary = book.by_id[pick.id]
			if _terminal_continuation(side,pick): continue
			if pick.t==0.0 or pick.t==1.0:
				return _endpoint_failure(result,spec,side,book,"undefined_heading","no_driving_span",
					"缺少驶入路段，请沿行驶方向向前重选起点。" if side=="a" else "缺少驶出路段，请逆行驶方向后移终点。",
					"No incoming span. Move the start downstream." if side=="a" else "No outgoing span. Move the end upstream.")
			if host.role!="custom": continue
			if pick.get("lane_frame",0)==1 and int(pick.lane) in [1,host.lanes] and not host.has("fork_side"):
				trim_sides.append(side)
			else:
				var rejected := _endpoint_failure(result.duplicate(),spec,side,book,"mouth_host","unsupported_mouth_lane",
					"此处无法裁口，请改选普通道路的开放外侧道。","Select an open outer lane on an ordinary road.")
				if paired: return rejected
				_pending_mouth(result,rejected)
	if not trim_sides.is_empty():
		var trimmed := spec.duplicate(true)
		trimmed.mouth_v = 2
		var solved: Dictionary = _solve_trimmed_samples(result,trimmed,book)
		var missing := ""
		for side in trim_sides:
			if not solved.get("mouths",[]).any(func(c):return c.host==spec[side].id and c.start==(side=="a")):
				missing = side
				break
		if solved.ok and missing.is_empty():
			spec = trimmed
			result = solved
			result.selected = selected
		else:
			var side: String = solved.get("side",missing if not missing.is_empty() else trim_sides[0])
			var code: String = solved.get("code","")
			if code.is_empty(): code = "mouth_endpoint"
			var advice := {"mouth_grade":"Reduce the rise or extend the transition.",
				"mouth_level":"Reduce the height difference at this opening.",
				"mouth_inside":"Approach from outside the lane.","mouth_width":"Move away from the taper.",
				"mouth_fold":"Move the joint along the lane to avoid a fold.",
				"mouth_end":"Slide the joint along the lane to reduce the skew.",
				"mouth_host":"Select a longer, even outer lane.","mouth_run":"Extend the transition or change the curve."}
			var zh: String = solved.get("hint","")
			if zh.is_empty(): zh = "请移动接点或加长过渡段。"
			var en: String = advice.get(code,"Move the endpoint along the lane and retry.")
			if paired:
				# Keep the untrimmed samples for correction, never a partial cut.
				return _endpoint_failure(result,spec,side,book,code,"mouth_trim_failed",zh,en,solved)
			_pending_mouth(result,_endpoint_failure(result.duplicate(),spec,side,book,code,
					"mouth_trim_failed",zh,en,solved))
	# New point bindings only. Keep historical unversioned geometry editable.
	for side in ["a","b"]:
		var pick: Dictionary = spec[side]
		if pick.id.is_empty() or pick.lane<=0 or pick.get("lane_frame",0)!=1:
			continue
		var lane := ceili(lanes*0.5)
		var joint := Center.pair(book.by_id[pick.id],pick.t,pick.lane,
				{"points":result.points,"lanes":lanes},lane,side=="a")
		if not joint.code.is_empty():
			result.lane = lane
			return _endpoint_failure(result,spec,side,book,joint.code,"lane_seam_mismatch",
				"车道接缝不连续，请检查车道数、位置和方向。","Check lane count, position and direction at the seam.",{"joint":joint})
	# Keep fallback endpoint coordinates useful to older readers. Bound
	# grades remain derived instead of being stored as manual overrides.
	for i in knots.size():
		var k: Dictionary = result.controls[i]
		var resolved:=_knot(Vector3(k.x,k.y,k.z))
		if _start.has("tail_v"):
			# Heights are profile inputs, including for derived arc ends.
			if i>0:resolved.y=knots[i].y
		spec.path.knots[i].merge(resolved,true)
	spec.a = _end(result.controls[0],_start)
	spec.b = _end(result.controls[-1],_finish)
	result.spec = spec
	result.lanes = lanes
	return result


static func _changed_shape(book, id: String) -> bool:
	return Path.deformed(book.data.edits.get(id,{}))


func reopen(book, id: String) -> Dictionary:
	for spec in book.data.extra:
		if spec.id != id:
			continue
		if not spec.has("path") or _changed_shape(book,id):
			return Path.error("conflict")
		_original = spec.duplicate(true)
		mouth_v = int(spec.get("mouth_v",0))
		_start = _ref(spec.a)
		_finish = _ref(spec.b)
		knots = spec.path.knots.duplicate(true)
		lanes = int(book.data.edits.get(id,{}).get("lanes",spec.lanes))
		grade_limit = spec.path.get("grade_limit",0.0)
		selected = knots.size()-1
		_gesture = {}
		return _state()
	return Path.error("conflict")


## Check only the affected subtree. No scene, traffic, full inspection or
## template generation is needed to commit a single gesture.
func commit(book) -> Dictionary:
	if _original.is_empty() and (book.data.extra.size() >= 500 or book.data.serial >= 10000000):
		return Path.error("limit")
	var index := -1
	if not _original.is_empty():
		index = book.data.extra.find(_original)
		if index < 0 or _changed_shape(book,_original.id):
			return Path.error("conflict")
		for j in range(index,book.data.extra.size()):
			var id: String = book.data.extra[j].id
			if id in [_start.get("id",""),_finish.get("id","")]:
				return Path.error("anchor")
	var result := preview(book)
	if not result.ok:
		return result
	if result.has("trim_failure"):
		# Re-evaluated against current bindings above. No checkpoint or ID yet.
		result.ok = false
		result.code = result.trim_failure
		result.hint = result.trim_hint
		result.index = result.control_index
		result.erase("spec")
		return result
	var spec: Dictionary = result.spec
	if index >= 0:
		var issue := _check_children(book,spec,index)
		if not issue.ok:
			return issue
	book.checkpoint()
	if index < 0:
		spec.id = book.add_link(spec)
	else:
		book.data.extra[index] = spec.duplicate(true)
		if book.data.edits.get(spec.id,{}).has("lanes"):
			book.data.edits[spec.id].lanes = lanes
	_original = spec.duplicate(true)
	mouth_v = int(spec.get("mouth_v",0))
	result.id = spec.id
	return result


static func _check_children(book, spec: Dictionary, index: int) -> Dictionary:
	var dirty := {spec.id:true}
	var probe = book.get_script().new()
	probe.data = book.data.duplicate()
	probe.data.edits = book.data.edits.duplicate()
	if probe.data.edits.get(spec.id,{}).has("lanes"):
		probe.data.edits[spec.id] = probe.data.edits[spec.id].duplicate()
		probe.data.edits[spec.id].lanes = spec.lanes
	probe.by_id = book.by_id.duplicate()
	var tails:=Path.Tail.Occupancy.new()
	for i in range(index,book.data.extra.size()):
		var child: Dictionary = spec if i == index else book.data.extra[i]
		if i != index and not (child.a.id in dirty or child.b.id in dirty or child.get("parallel") in dirty or child.get("fork") in dirty):
			continue
		dirty[child.id] = true
		var road: Dictionary = probe._make_custom(child,tails)
		if road.has("tail_error"):return road.tail_error
		if road.has("fork_error"):
			return road.fork_error
		if road.has("path_error"):
			var issue := Path.error(road.path_error)
			issue.id = child.id
			return issue
		if road.has("path_warning") and not book.by_id.get(child.id,{}).has("path_warning"):
			var issue := Path.error(road.path_warning)
			issue.id = child.id
			return issue
		if child.has("parallel") and probe.by_id.has(child.parallel) and _folded(probe.by_id[child.parallel].points,road.points,child.reverse):
			var issue := Path.error("offset")
			issue.id = child.id
			return issue
		probe.add_road(road)
	return {"ok":true}


static func _folded(parent: PackedVector3Array, copy: PackedVector3Array, reverse: bool) -> bool:
	for i in range(1,parent.size()):
		var step := copy[-1-i]-copy[-i] if reverse else copy[i]-copy[i-1]
		var d := parent[i]-parent[i-1]
		if d.x*step.x + d.z*step.z <= 0.0:
			return true
	return false


## Shares Blueprint's native parallel spec, including automatic regeneration.
static func parallel(book, id: String, offset: float, reverse := false, apply := false) -> Dictionary:
	if not book.by_id.has(id) or not Path.number(absf(offset),0.1,360):
		return Path.error("parallel")
	var parent: Dictionary = book.by_id[id]
	var spec: Dictionary = book.parallel_spec(parent,offset,reverse)
	var road: Dictionary = book.make_custom(spec)
	if _folded(parent.points,road.points,reverse):
		return Path.error("offset")
	if apply:
		if book.data.extra.size() >= 500 or book.data.serial >= 10000000:
			return Path.error("limit")
		book.checkpoint()
		spec.id = book.add_link(spec)
	return {"ok":true, "id":spec.id, "spec":spec, "points":road.points, "lanes":spec.lanes}


## Append one freehand gesture atomically. A first point on the old tail
## is merged. Validation failure leaves the preceding draft unchanged.
func add_stroke(raw: PackedVector3Array, tolerance := 1.25, book = null) -> Dictionary:
	var stroke := preload("res://core/road_stroke.gd").simplify(raw,tolerance)
	if not stroke.ok:
		return stroke
	var n := knots.size()
	var tail := Vector3.ZERO
	if n > 0:
		if knots[-1].get("via") == "arc" or knots[-1].has("run"):
			var prior := preview(book)
			if not prior.ok:
				return prior
			tail = prior.points[-1]
		else:
			tail = Vector3(knots[-1].x,knots[-1].y,knots[-1].z)
	var old := selected
	var issue := {}
	for i in stroke.points.size():
		if i == 0 and n > 0:
			var gap: Vector3 = stroke.points[i]-tail
			if Vector2(gap.x,gap.z).length() < Path.MIN_SPAN:
				continue
		var added := add_point(stroke.points[i])
		if not added.ok:
			issue = added
			break
	if issue.is_empty():
		issue = preview(book)
	if not issue.ok:
		knots.resize(n)
		selected = old
	return issue
