extends "res://core/ramp_preview.gd"
## Narrow adapter to the frozen RampPreview/RampCommit pipeline. A fixed
## spline need not have a solution in Alignment's circular-arc families.
const CopyDraft = preload("res://core/repeat_draft.gd")
const Snap = preload("res://core/repeat_snap.gd")
const Section = preload("res://core/section.gd")
const Outside = preload("res://core/outer_turn.gd")
const Signed = preload("res://core/signed_turn.gd")
const Fly = preload("res://core/fly_profile.gd")


class CopySolver extends Solver:
	var fixed := false
	var section := {}
	var lane_count := 1

	func begin(book,audit,source: Dictionary,target: Dictionary,options := {},supports := Callable()) -> Dictionary:
		var r := super.begin(book,audit,source,target,options,supports)
		if fixed and (r.ok or r.get("code")=="space"):
			_queue = [{"style":"copy","radius":0.0,"bend":0.0,"lift":0.0}]
			return {"ok":true,"ticket":_revision,"plans":1}
		return r

	func _feedback(plan: Dictionary, p: Dictionary, issue: Dictionary, phase: String) -> Dictionary:
		if plan.has("profile"):
			issue.peak_grade = p.max_grade
			return issue
		return super._feedback(plan,p,issue,phase)

	func _record_plan(plan: Dictionary, result: Dictionary) -> void:
		super._record_plan(plan,result)
		# Near an end face a larger single arc may leave the host
		# later than the split bend. Try it next within the same budget.
		if plan.has("middle") and result.get("code")=="mouth_end":
			for i in range(_tried,_queue.size()):
				if not _queue[i].has("middle"):
					_queue.insert(_tried,_queue.pop_at(i))
					break
		if plan.has("single") and result.ok:
			_queue.resize(_tried)
		if not plan.has("profile"):
			return
		if result.ok:
			_queue.resize(_tried)
			return
		# Further changes of the central arc cannot be relied on to fix
		# a shared end seam. Offer a same-lane adjustment for this plan.
		var hits: Array = result.get("clearance",{}).get("issues",[])
		if plan.get("offer",false) and result.get("code")=="intersection" and _tried<_cfg.budget and not hits.is_empty():
			for side in ["target","source"]:
				var host: String = _to.id if side=="target" else _from.id
				if hits.all(func(h):return h.id==result.get("candidate_id","") and h.other==host and h.code=="intersection" and h.support==""):
					result.seam = side
					_queue.resize(_tried)
					break

	func _pick(pick: Dictionary, side: String) -> Dictionary:
		var one := pick.duplicate()
		if lane_count>1:
			one.lane = 1
		var checked := super._pick(one,side)
		if not checked.ok:
			return checked
		var failure := Snap.allowed(_hosts[pick.id],pick.lane,pick.t,lane_count,side=="source",_cfg)
		if not failure.is_empty():
			return _error("lane",failure.pos,{"side":side,"cause":failure.code,"id":pick.id,"lane":failure.lane})
		return checked

	func _geometry(p: Dictionary, plan: Dictionary, phase: String) -> Dictionary:
		# A failed mouth can still provide a complete path. Retain the
		# original joint failure while locating the coincident lane.
		if not p.ok and p.has("joint") and p.get("points",[]).size()>=2:
			var conflict := _overlap(p.points)
			if not conflict.is_empty():
				conflict.merge({"joint":p.joint,"cause":p.code,"phase":phase})
				return conflict
		if p.ok and plan.get("style") in ["flyover","turbine","direct","loop"]:
			var angle := rad_to_deg(Snap.flat(p.tangents[0]).angle_to(Snap.flat(p.tangents[-1])))
			var expected := Signed.sweep(plan.style,angle)
			var sum := 0.0
			for arc in p.arcs:
				if plan.style not in ["flyover","turbine"] and arc.turn*expected<=0:
					return _error("direction",p.points[0])
				sum += arc.turn
			var reverse := Signed.reverse_turn(p.controls) if plan.style in ["flyover","turbine"] else {}
			var reverse_family := str(plan.get("reverse_family",reverse.get("family","")))
			if absf(sum-expected)>0.01 or (plan.style in ["flyover","turbine"] and \
					(reverse.is_empty() or reverse.get("family","")!=reverse_family)):
				return _error("direction",p.points[0])
		var g := super._geometry(p,plan,phase)
		if not g.ok:
			return g
		var road: Dictionary = g.road
		if road.lanes!=lane_count or "sharp" in p.warnings:
			return _error("direction",p.points[0])
		Section.apply(road,section)
		var branch := Lane.new(road)
		for j in range(1,lane_count+1):
			var bad := branch.obstruction(j,0,1,_cfg.vehicle,_cfg.blocked)
			if not bad.is_empty():
				return _error("lane",bad.pos,{"cause":bad.code,"lane":bad.lane})
		for side in ["source","target"]:
			var link := branch.binding(side,_hosts)
			if not link.error.is_empty() or link.pairs.size()!=lane_count:
				return _error("lane",road.points[0 if side=="source" else -1],{"side":side,"cause":"lane_count"})
			if lane_count>1:
				for pair in link.pairs:
					if pair[0]!=pair[1]:
						return _error("lane",road.points[0],{"side":side,"cause":"wrong_lane"})
		var width: float = road.lanes
		for w in road.get("widths",PackedFloat32Array()):
			width = maxf(width,w)
		if _cfg.bounds!=null:
			var inner: Rect2 = _cfg.bounds.grow(-1.0-1.8*maxf(lane_count,2.0*width-lane_count))
			for point in road.points:
				if not inner.has_area() or not inner.has_point(Snap.flat(point)):
					return _error("space",point)
		var duplicate := _overlap(p.points)
		return g if duplicate.is_empty() else duplicate

	func _overlap(points: PackedVector3Array) -> Dictionary:
		if _from.id==_to.id and _from.lane==_to.lane and Snap.on_lane(points,_hosts[_from.id].road,_from,_to):
			var issue := Snap.duplicate_issue(_from.id,points)
			issue.merge({"lane":_from.lane,"t":_from.t,"end_t":_to.t})
			return issue
		var same := Snap.same_road(_audit,points)
		return {} if same.is_empty() else Snap.duplicate_issue(same,points)


var exact: CopyDraft
var grade_limit := 0.0


func configure(draft: CopyDraft, attributes: Dictionary, refit: bool) -> void:
	_solver = CopySolver.new()
	_solver.section = attributes.duplicate(true)
	_solver.lane_count = draft.lanes
	_solver.fixed = not refit
	grade_limit = draft.grade_limit
	if not refit:
		exact = draft


func _attempt(plan: Dictionary, slice: Slice) -> Dictionary:
	var d := exact
	if d==null:
		var estimate: float = plan.lead+plan.tail+plan.get("middle",0.0)
		for arc in plan.arcs:
			estimate += arc.length
		if estimate>_solver._cfg.max_length:
			return Solver._error("length",_solver._book.anchor(_solver._from).p,{"actual":estimate})
		var built: Dictionary
		if plan.has("middle"):
			built = Outside.build(_solver._book,_solver._from,_solver._to,plan)
		elif plan.has("profile"):
			built = Fly.build(_solver._book,_solver._from,_solver._to,plan,_solver._cfg,grade_limit)
		else:
			built = Solver.Alignment.draft(_solver._book,_solver._from,_solver._to,plan)
		if not built.ok:
			return Solver._error(built.code,_solver._book.anchor(_solver._from).p)
		d = CopyDraft.new()
		d.interactive = true
		d.knots = built.draft.knots.duplicate(true)
		d.lanes = _solver.lane_count
		d.grade_limit = grade_limit
		d.selected = built.draft.selected
		d._start = built.draft._start.duplicate()
		d._finish = built.draft._finish.duplicate()
		if plan.has("lift_retry") or plan.has("profile"):
			Solver.Lift.stabilize(d)
	# Every bound single-lane copy is a new road. Never upgrade the source.
	if d.lanes==1:
		d.mouth_v = 2
	d.attach_section(_solver.section)
	var p := d.preview(_solver._book)
	if p.ok:
		if _failed_road.is_empty():
			_failed_road = {"points":p.points.duplicate(),"lanes":p.lanes,"role":"custom","id":"C%d"%_solver._serial}
		if slice.due("profile",1800):
			await slice.resume
			if slice.cancelled:
				return {}
		p.merge(_solver._book.solve_saved(p.spec),true)
	if slice.due("geometry",1800):
		await slice.resume
		if slice.cancelled:
			return {}
	var g := _solver._geometry(p,plan,"preview")
	if not g.ok:
		return g
	var road: Dictionary = g.road
	_pending = {"road":road.duplicate(true),"verified":false,"selectable":false,"status":"pending"}
	slice.phase = "pending"
	await slice.resume
	if slice.cancelled:
		return {}
	var snap := await _view.preview_supports_sliced(road.duplicate(true),slice)
	if slice.cancelled:
		return {}
	if slice.due("snapshot",1200):
		await slice.resume
		if slice.cancelled:
			return {}
	var evidence := Check.check_snapshot(road,snap,"preview")
	if evidence.is_empty():
		var report := await _reader.check_affected_sliced(road,snap,float(_solver._cfg.clearance),slice)
		if slice.cancelled:
			return {}
		evidence = Check._report(road,snap,report,"preview")
	_last_snapshot = snap
	return _solver._evaluate(d,plan,_ticket,p,road,snap,evidence,"preview")


func commit(_choice: Dictionary, _book) -> Dictionary:
	return {"ok":false,"code":"use_transaction"}
