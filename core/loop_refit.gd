extends "res://core/repeat_road.gd"
## A single new link or a user-selected rotated copy. No quadrant assumptions.
const Signed = preload("res://core/signed_turn.gd")
const Shift = preload("res://core/link_retry.gd")
const Move = preload("res://core/link_move.gd")
var _empty_plan := {}
var _report := {}
var _spent := 0
var _moves := []
var _proposal_ticket := -1
var _anchors := []
var _pair := false
var _original_sweep := 0.0


func _renew() -> void:
	_empty_plan={}
	_report={}
	_proposal_ticket=-1
	_moves=[]
	_anchors=[]
	super._renew()


func begin(book, audit: Audit, view: Roads, id: String, pivot: Vector3, degrees: float,
		shift := Vector3.ZERO, options := {}, radius := Snap.SNAP) -> Dictionary:
	var g := super.begin(book,audit,view,id,pivot,degrees,shift,options,radius)
	if g.ok:
		_pair = false
	return g


func refresh(ticket: int, book) -> Dictionary:
	if _pair:
		return {"ok":false,"code":"pick"}
	return super.refresh(ticket,book)


func connect_lanes(book, audit: Audit, view: Roads, a: Dictionary, b: Dictionary, options: Dictionary) -> Dictionary:
	if _closed or _tx!=null or Tx.busy(book):
		return {"ok":false,"code":"busy" if not _closed else "stale"}
	cancel()
	_pair = true
	_cfg = Solver.DEFAULT.duplicate(true)
	_cfg.merge(options.duplicate(true),true)
	_policy = options
	if not Solver._options(_cfg) or _cfg.clearance<Audit.DEFAULT_CLEAR or _cfg.style not in ["direct","loop","flyover","turbine"]:
		return {"ok":false,"code":"options"}
	if book==null or not is_instance_valid(view) or view.is_queued_for_deletion() or not view.supports_current() or audit==null \
			or view.terrain!=audit._terrain or Preview.Check.Snapshot.terrain_version(view.terrain)!=audit._terrain_version:
		return {"ok":false,"code":"supports"}
	var check := Solver.new()
	var req := check.begin(book,audit,a,b,_cfg,view.preview_supports)
	if not req.ok and req.get("code")!="space":
		return req
	_guide = {}
	_draft = Draft.new()
	_draft.mouth_v = 2
	_draft.interactive = true
	_section = {}
	for side in ["source","target"]:
		var q: Dictionary = check._from if side=="source" else check._to
		var f: Dictionary = book.anchor(q)
		var point := _draft.add_point(f.p,"line")
		if not point.ok:
			return point
		_guide[side] = {"desired":f.p,"tangent":f.d,"auto":0,"candidates":[_item(q,f.p,f.d,book)]}
	_spec = _draft._spec()
	_book = book
	_before = book.data.duplicate(true)
	_document = book.data
	_cache = book.by_id
	_audit = audit
	_view = view
	_stamp = [audit.revision,view.support_revision,view.terrain,audit._terrain_version]
	_range = Snap.SNAP
	_renew()
	return choose(_ticket,book,0,0,true)


func _item(q: Dictionary, desired: Vector3, tangent: Vector3, book) -> Dictionary:
	var a: Dictionary = book.anchor(q)
	return {"id":q.id,"lane":q.lane,"t":q.t,"pos":a.p,"direction":a.d,"offset":a.p-desired,
			"distance":Snap.flat(a.p-desired).length(),"dy":a.p.y-desired.y,
			"degrees":rad_to_deg(Snap.flat(tangent).angle_to(Snap.flat(a.d))),"pairs":[[q.lane,1]]}


func choose(ticket: int, book, source := -1, target := -1, refit := true) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	_moves = []
	_spent = 0
	_original_sweep = 0.0
	if not _pair:
		if _cfg.style in ["flyover","turbine"]:
			_renew()
			return Signed.reject(_ticket)
		for k in _draft.knots:
			if k.get("via")=="arc" and k.turn*_original_sweep>=0:
				_original_sweep += k.turn
			elif k.get("via","line")!="line" or k.has("round"):
				_renew()
				return Signed.reject(_ticket)
		if _draft.lanes!=1 or not _valid_turn(_original_sweep):
			_renew()
			return Signed.reject(_ticket)
	if not refit:
		return {"ok":false,"code":"options","ticket":ticket}
	return _start(ticket,book,source,target)


func _valid_turn(angle: float) -> bool:
	var size := absf(angle)
	return (_cfg.style=="loop" and size>180 and size<=359) or (_cfg.style=="direct" and size<180)


func _start(ticket: int, book, source: int, target: int) -> Dictionary:
	var req := super.choose(ticket,book,source,target,true)
	var missing:bool = not req.ok and _cfg.style not in ["flyover","turbine"] and req.get("code")=="space" and _change.has("anchors")
	if not req.ok and not missing:
		return req
	_anchors = _change.anchors.duplicate(true)
	var turn := rad_to_deg(Snap.flat(_anchors[0].direction).angle_to(Snap.flat(_anchors[1].direction)))
	var sweep := Signed.sweep(_cfg.style,turn)
	var allowed := absf(turn)>=1 and absf(turn)<180 if _cfg.style in ["flyover","turbine"] else _valid_turn(sweep)
	if not allowed or (not _pair and not Signed.compatible(_cfg.style,_original_sweep,turn,Snap.MAX_ANGLE)):
		_renew()
		return Signed.reject(_ticket)
	if missing:
		# A short/long turn cannot change sides to reach an interior
		# opening. Keep the endpoint exception within actual snap reach.
		for i in 2:
			var pick:Dictionary=_anchors[i]
			var host:Dictionary=book.by_id[pick.id]
			var edge_lane:=int(host.lanes) if sweep>0 else 1
			var end:=Solver.Lane.Center.position(host,1.0 if i==0 else 0.0,pick.lane)
			if host.get("widths",[]).is_empty() and pick.lane!=edge_lane and Snap.flat(end-pick.pos).length()>_range:
				return Signed.reject(_ticket)
		_empty_plan=req.duplicate(true)
		_change.merge({"angle":turn,"sweep":sweep,"original_sweep":null if _pair else _original_sweep,
			"level_delta":_anchors[1].pos.y-_anchors[0].pos.y,"lines":[]})
		for q in _anchors:
			_change.lines.append(PackedVector3Array([q.pos-q.offset,q.pos]))
		return {"ok":true,"ticket":_ticket,"plans":0,"status":"pending","verified":false,
				"selectable":false,"remaining":_cfg.budget-_spent,"change":_change.duplicate(true)}
	var solver := _preview._solver
	var plans: Array = solver._queue
	if _cfg.style in ["flyover","turbine"]:
		# Ascending: prefer a short 3rd-tier crest above the high lane.
		# Descending: prefer a mid-span glide that crosses OVER the low road first
		# and drops cleanly to pass UNDER the high mainline without a 4th tier.
		if _cfg.lift<0 and _cfg.bend==0:
			var curated := []
			if _anchors[0].pos.y>_anchors[1].pos.y+3.0:
				for base in plans.slice(0,3):
					for drop_at in [0.50, 0.44, 0.56]:
						var option: Dictionary = base.duplicate(true)
						option.profile = true
						option.glide = true
						option.drop_at = drop_at
						curated.append(option)
			elif _anchors[0].pos.y<=_anchors[1].pos.y:
				for base in plans:
					if curated.size()>=(5 if _cfg.style=="turbine" else 2):
						break
					var option: Dictionary = base.duplicate(true)
					option.profile = true
					option.low = true
					if _cfg.style=="turbine": option.turbine = true
					curated.append(option)
			plans = curated+plans
	elif _cfg.style=="direct":
		plans = Preview.Outside.plans(book,solver)+plans
	else:
		plans.sort_custom(func(x,y):return x.radius<y.radius)
	for plan in plans:
		plan.single = true
	solver._queue = plans
	solver._cfg.budget -= _spent
	req.plans = plans.size()
	req.remaining = solver._cfg.budget
	_change.angle = turn
	_change.sweep = sweep
	_change.lines = []
	for a in _anchors:
		_change.lines.append(PackedVector3Array([a.pos-a.offset,a.pos]))
	_change.original_sweep = null if _pair else _original_sweep
	_change.level_delta = _anchors[1].pos.y-_anchors[0].pos.y
	req.change = _change.duplicate(true)
	return req


func advance(ticket: int, book, budget_us := 4000) -> Dictionary:
	if not _empty_plan.is_empty() and ticket==_ticket and ticket>=0:
		var issue:=_check(ticket,book)
		if not issue.is_empty():return issue
		if budget_us<=0 and _report.is_empty():
			return {"ok":false,"ticket":ticket,"done":false,"tried":0,"total_tried":_spent,"candidates":[],"phase_name":"adjust"}
		if _report.is_empty():
			var search:=Shift.new()
			search.search(self)
			_moves=search.moves
			_proposal_ticket=ticket
			_report=search.report(_empty_plan,_change,_cfg.budget-_spent)
		return _report.duplicate(true)
	var r := super.advance(ticket,book,budget_us)
	if not r.has("done"):
		return r
	r.total_tried = _spent+r.tried
	if _cfg.style not in ["flyover","turbine"]:r.remaining=_cfg.budget-r.total_tried
	if not r.done or r.ok or _change.mode!="refit":
		return r
	r.zh = "请沿原车道拉开接点，留出转弯和变坡空间。"
	r.en = "Space the connections farther apart along these lanes."
	if r.get("code")=="supports":
		r.zh = "请检查标记处的支撑和分流接缝。"
		r.en = "Check the marked supports and split seams."
	elif r.get("code")=="lane":
		r.zh = "请重新选择可通行的车道。"
		r.en = "Select an open lane."
	if r.total_tried>=_cfg.budget:
		r.exhausted = true
		if _cfg.style not in ["flyover","turbine"]:
			r.retry_status="budget"
			r.moves=[]
			r.zh="核验次数已用完，保留原选择。请调整接点后重试。"
			r.en="Check budget reached. Your picks are kept. Adjust and retry."
	elif _cfg.style not in ["flyover","turbine"] and _spent==0 and (str(r.get("code","")).begins_with("mouth_") or
			r.get("code","") in ["intersection","clearance","grade_limit","join","direction","short"]):
		if _proposal_ticket!=ticket:
			_report=Move.new().after_failure(self,r)
			_moves=_report.moves
			_proposal_ticket=ticket
		r.merge(_report.duplicate(true),true)
	return r


func _budget_used() -> bool:
	return _preview!=null and _spent+_preview._solver._tried>=_cfg.budget \
			and _preview._progress.get("done",false) and not _preview._progress.ok


func suggest_move(ticket:int,book,side:String) -> Dictionary:
	var issue:=_check(ticket,book)
	if not issue.is_empty():return issue
	if _budget_used():
		return {"ok":false,"code":"budget","ticket":ticket,"moves":[],"remaining":0}
	if ticket!=_proposal_ticket or side not in ["source","target","both"]:
		return {"ok":false,"code":"pick"}
	var out:=_report.duplicate(true)
	out.moves=_moves.duplicate(true)
	if side!="both":
		out.moves=out.moves.filter(func(m):return m.get("side","both")==side)
	out.ok=not out.moves.is_empty()
	out.ticket=ticket
	out.verified=false
	out.selectable=false
	if not out.ok and _moves.is_empty() and not out.has("code"):out.code="no_fit"
	if not out.ok and not _moves.is_empty():
		out.code="no_fit"
		out.zh="此端不能单独调整，请查看双端建议。"
		out.en="No shift for this end alone. Review both ends."
	return out


func accept_move(ticket: int, book, index: int) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	if _budget_used():
		return {"ok":false,"code":"budget","ticket":ticket}
	if ticket!=_proposal_ticket or index<0 or index>=_moves.size() or (_preview==null and _empty_plan.is_empty()):
		return {"ok":false,"code":"pick"}
	var move: Dictionary = _moves[index]
	_moves = []
	if _preview!=null:_spent += _preview._solver._tried
	var old := _guide
	_guide = {"source":{"candidates":[move.after[0]]},"target":{"candidates":[move.after[1]]}}
	var req := _start(ticket,book,0,0)
	_guide = old
	if req.ok:
		_change.move = move.duplicate(true)
		if move.after[0].has("rise"):_change.lines=move.lines.duplicate(true)
		req.change = _change.duplicate(true)
	return req
