extends "res://core/repeat_road.gd"
## Explicit flyover refit. Never move an anchor until its option is chosen.
const Signed = preload("res://core/signed_turn.gd")
var _move_ticket := -1
var _moves := []
var _selected := []
var _preferred := 0.0
var _spent := 0
var _adjusted := false
var _original_turn := {}


static func _turn(knots: Array) -> Dictionary:
	return Signed.reverse_turn(knots)


func choose(ticket: int, book, source := -1, target := -1, refit := false) -> Dictionary:
	if not refit:
		return super.choose(ticket,book,source,target,false)
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	_moves = []
	_preferred = 0.0
	_spent = 0
	_adjusted = false
	_original_turn = _turn(_draft.knots)
	if _cfg.style not in ["flyover","turbine"] or _original_turn.is_empty() or _draft.lanes!=1:
		_renew()
		return Signed.reject(_ticket)
	return _start_turn(ticket,book,source,target)


func _start_turn(ticket: int, book, source: int, target: int) -> Dictionary:
	var req := super.choose(ticket,book,source,target,true)
	if not req.ok:
		return req
	var solver := _preview._solver
	var a: Dictionary = book.anchor(solver._from)
	var b: Dictionary = book.anchor(solver._to)
	var turn := rad_to_deg(Snap.flat(a.d).angle_to(Snap.flat(b.d)))
	if not Signed.compatible("flyover",_original_turn.net,turn,Snap.MAX_ANGLE):
		_renew()
		return Signed.reject(_ticket)
	_selected = _change.anchors.duplicate(true)
	var max_arc_r := 0.0
	for k in _draft.knots:
		if k.get("via")=="arc":
			max_arc_r = maxf(max_arc_r,float(k.get("radius",0.0)))
	var is_turb: bool = _cfg.style == "turbine" or (_original_turn.get("family","") == "outer_opposes_net" and (absf(float(_original_turn.get("bend",0.0))) >= 43.5 or max_arc_r > 120.5))
	if is_turb:
		_original_turn.turbine = true
	solver._queue = Preview.Fly.plans(book,solver,_original_turn)
	if a.p.y > b.p.y + 3.0 and _cfg.lift < 0:
		var glides := []
		for base in solver._queue.slice(0, 3):
			for drop_at in [0.50, 0.44, 0.56]:
				var opt: Dictionary = base.duplicate(true)
				opt.profile = true
				opt.glide = true
				opt.drop_at = drop_at
				glides.append(opt)
		solver._queue = glides + solver._queue
	elif a.p.y <= b.p.y and _cfg.lift < 0:
		var lows := []
		for base in solver._queue.slice(0, 5):
			var opt: Dictionary = base.duplicate(true)
			opt.profile = true
			opt.low = true
			if is_turb: opt.turbine = true
			lows.append(opt)
		solver._queue = lows + solver._queue
	for plan in solver._queue:
		if plan.has("profile"):
			plan.offer = not _adjusted and _range>=Solver.Path.STEP
	if _adjusted and _preferred>0:
		var i := solver._queue.find_custom(func(p):return is_equal_approx(float(p.bend),_preferred))
		if i>0:
			solver._queue.push_front(solver._queue.pop_at(i))
	solver._cfg.budget -= _spent
	_change.angle = turn
	_change.sweep = turn
	_change.original_sweep = _original_turn.net
	_change.level_delta = b.p.y-a.p.y
	_change.lines = []
	for q in _selected:
		_change.lines.append(PackedVector3Array([q.pos-q.offset,q.pos]))
	req.change = _change.duplicate(true)
	req.plans = solver._queue.size()
	req.remaining = solver._cfg.budget
	return req


## Optional map action after explicit endpoint selection, before searching.
## The guide itself has no approval. Accepting one point starts a fresh check.
func suggest_move(ticket: int, book, side: String) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	if side not in ["source","target"] or _adjusted or _preview==null or _change.get("mode")!="refit" \
			or _preview._solver._tried!=0 or _preview._slice.phase!="start":
		return {"ok":false,"code":"pick"}
	if ticket==_move_ticket:
		return {"ok":false,"code":"pick"}
	_moves = []
	_suggest(side)
	if _moves.is_empty():
		return {"ok":false,"code":"space"}
	_move_ticket = ticket
	return {"ok":true,"ticket":ticket,"verified":false,"selectable":false,"moves":_moves.duplicate(true)}


# Offer the adjacent span centre along the same lane at a conflicted
# connection. The option is guidance only, with independent checks to come.
func _suggest(side: String) -> void:
	var index := 0 if side=="source" else 1
	var old: Dictionary = _selected[index]
	var host: Dictionary = _book.by_id[old.id]
	var n: int = host.points.size()-1
	var u: float = old.t*n
	var forward := 1 if index==1 else -1
	var lane := Solver.Lane.new(host)
	for dir in [forward,-forward]:
		var t: float = (floorf(u+0.5)+0.5*dir)/n
		if t<=0 or t>=1 or absf(t-old.t)*n<0.1:
			continue
		if not lane.obstruction(old.lane if old.lane>0 else 1,minf(t,old.t),maxf(t,old.t),_cfg.vehicle,_cfg.blocked).is_empty():
			continue
		if not Snap.allowed(lane,old.lane,t,_draft.lanes,index==0,_cfg).is_empty():
			continue
		var a := Snap.Book.frame(host,t,old.lane)
		var g: Dictionary = _guide[side]
		var angle := rad_to_deg(Snap.flat(g.tangent).angle_to(Snap.flat(a.d)))
		var distance := Snap.flat(g.desired-a.p).length()
		if distance>_range or absf(angle)>Snap.MAX_ANGLE or absf(a.p.y-g.desired.y)>Snap.MAX_DY:
			continue
		if absf(a.p.y-old.pos.y)>0.7 or a.d.dot(old.direction)<0.99:
			continue
		var start: Vector3 = a.d if index==0 else _selected[0].direction
		var finish: Vector3 = a.d if index==1 else _selected[1].direction
		var sweep := rad_to_deg(Snap.flat(start).angle_to(Snap.flat(finish)))
		if not Signed.compatible("flyover",_original_turn.net,sweep,Snap.MAX_ANGLE):
			continue
		var next := old.duplicate(true)
		next.merge({"t":t,"pos":a.p,"direction":a.d,"offset":a.p-g.desired,"distance":distance,
				"dy":a.p.y-g.desired.y,"degrees":angle,"span":floori(t*n)},true)
		var delta: Vector3 = a.p-old.pos
		next.score = distance+absf(next.dy)*0.7+absf(angle)*0.08
		_moves.append({"side":side,"sweep":sweep,"before":old,"after":next,"delta":delta,"along":delta.dot(old.direction),
				"line":PackedVector3Array([old.pos,a.p]),"verified":false,"selectable":false,
				"zh":"沿原车道微调接点，再验净空","en":"Shift along the same lane and recheck"})


func accept_move(ticket: int, book, index: int) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	if ticket!=_move_ticket or _preview==null or index<0 or index>=_moves.size() or _spent>=_cfg.budget:
		return {"ok":false,"code":"pick"}
	if _spent+_preview._solver._tried>=_cfg.budget:
		return {"ok":false,"code":"budget"}
	var move: Dictionary = _moves[index]
	_moves = []
	_spent += _preview._solver._tried
	_adjusted = true
	var old := _guide
	_guide = {"source":{"candidates":[_selected[0]]},"target":{"candidates":[_selected[1]]}}
	_guide[move.side].candidates[0] = move.after
	var req := _start_turn(ticket,book,0,0)
	_guide = old
	if req.ok:
		_change.move = move.duplicate(true)
		req.change = _change.duplicate(true)
	return req


func advance(ticket: int, book, budget_us := 4000) -> Dictionary:
	if ticket==_move_ticket and _preview!=null and not _preview._progress.done:
		_moves = []
		_move_ticket = -1
	var r := super.advance(ticket,book,budget_us)
	if not r.has("done") or _change.get("mode")!="refit":
		return r
	r.total_tried = _spent+r.tried
	if not r.done:
		return r
	if r.ok:
		var c: Dictionary = r.candidates[0]
		r.turn = _turn(c.preview.controls)
		r.before = _original_turn.duplicate(true)
		return r
	r.zh = "沿同一车道拉开接入点，留出爬坡距离。"
	r.en = "Space the connections farther apart on the same lanes."
	if r.get("code")=="supports":
		r.zh = "刷新地形和支撑后重新核验。"
		r.en = "Refresh terrain and supports, then recheck."
	elif r.get("code")=="length" or r.get("code")=="space":
		r.zh = "检查可用范围和最大长度。"
		r.en = "Check the available area and length limit."
	elif r.get("support","")!="":
		r.zh = "支撑冲突，请沿车道微调接入点。"
		r.en = "Support conflict. Shift the connection along the lane."
	if r.total_tried>=_cfg.budget:
		r.exhausted = true
	if not _adjusted and r.total_tried<_cfg.budget and _moves.is_empty() and not r.failures.is_empty():
		var last: Dictionary = r.failures[-1]
		if last.has("seam"):
			_preferred = last.plan.bend
			_suggest(last.seam)
		else:
			for side in ["target","source"]:
				var host: String = _selected[0 if side=="source" else 1].id
				if r.failures.any(func(x):return x.get("other")==host):
					_suggest(side)
	if not r.failures.is_empty() and r.failures[-1].has("seam"):
		r.blocker = r.failures[-1].duplicate(true)
	if not _moves.is_empty():
		r.zh = _moves[0].zh
		r.en = _moves[0].en
	_move_ticket = ticket
	r.moves = _moves.duplicate(true)
	return r
