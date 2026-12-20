extends RefCounted
## One active copy. Main thread only. All lengths in metres, degrees positive
## from +X to +Z. A map guide is never permission to build.
const Preview = preload("res://core/repeat_preview.gd")
const Snap = preload("res://core/repeat_snap.gd")
const Draft = preload("res://core/repeat_draft.gd")
const Solver = preload("res://core/ramp_solver.gd")
const Tx = preload("res://core/ramp_commit.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Roads = preload("res://view/roads.gd")

static var _next := 0
var _ticket := -1
var _closed := false
var _book
var _audit: Audit
var _view: Roads
var _stamp := []
var _before := {}
var _document := {}
var _cache := {}
var _cfg := {}
var _section := {}
var _original := ""
var _range := 0.0
var _raised := false
var _draft: Draft
var _spec := {}
var _stations := PackedFloat64Array()
var _policy := {}
var _levels := []
var _guide := {}
var _preview: Preview
var _tx: Tx
var _change := {}


func _renew() -> void:
	_next += 1
	_ticket = _next
	if _preview!=null:
		_preview.release()
	_preview = null
	_change = {}


func cancel(ticket := -1) -> Dictionary:
	if ticket>=0 and ticket!=_ticket:
		return {"ok":false,"code":"stale"}
	var outcome := {"ok":false,"code":"cancelled","ticket":_ticket}
	if _tx!=null:
		outcome = _tx.cancel(_tx._ticket).duplicate()
		outcome.ticket = _ticket
	_tx = null
	_renew()
	_ticket = -1
	_draft = null
	_spec = {}
	_guide = {}
	_before = {}
	_cache = {}
	_document = {}
	_stamp = []
	_policy = {}
	_levels = []
	_stations.clear()
	_book = null
	_view = null
	_audit = null
	return outcome


func release() -> void:
	cancel()
	_closed = true


func _policy_current() -> bool:
	var latest := Solver.DEFAULT.duplicate()
	latest.merge(_policy,true)
	return latest==_cfg


func _current(book) -> bool:
	return _ticket>=0 and book==_book and book!=null and is_same(_document,book.data) \
			and is_same(_cache,book.by_id) and _before==book.data and _policy_current() and is_instance_valid(_view) \
			and not _view.is_queued_for_deletion() and _view.terrain==_audit._terrain \
			and _stamp==[_audit.revision,_view.support_revision,_view.terrain,Preview.Check.Snapshot.terrain_version(_view.terrain)]


func _check(ticket: int, book, editing := false) -> Dictionary:
	if ticket!=_ticket or ticket<0:
		return {"ok":false,"code":"stale"}
	if _tx!=null or Tx.busy(book):
		return {"ok":false,"code":"busy"}
	if not _current(book):
		cancel()
		return {"ok":false,"code":"stale"}
	if not editing and (_draft.knots.size()<2 or _draft._spec()!=_spec):
		return {"ok":false,"code":"refresh"}
	return {}


func begin(book, audit: Audit, view: Roads, id: String, pivot: Vector3, degrees: float,
		shift := Vector3.ZERO, options := {}, radius := Snap.SNAP) -> Dictionary:
	if _closed:
		return {"ok":false,"code":"stale"}
	if _tx!=null or Tx.busy(book):
		return {"ok":false,"code":"busy"}
	cancel()
	_cfg = Solver.DEFAULT.duplicate(true)
	_cfg.merge(options.duplicate(true),true)
	_policy = options
	if not Solver._options(_cfg) or _cfg.clearance<Audit.DEFAULT_CLEAR or not pivot.is_finite() \
			or not is_finite(degrees) or not shift.is_finite() or not Solver.Path.number(radius,0.1,50):
		return Solver._error("options",pivot)
	if book==null or book.by_id.get(id,{}).get("role")!="custom":
		return Solver._error("conflict",pivot)
	if audit==null or audit._roads.size()!=book.by_id.size():
		return Solver._error("index",pivot)
	for owner in book.by_id:
		if not is_same(book.by_id[owner],audit._roads.get(owner)):
			return Solver._error("index",pivot)
	if not is_instance_valid(view) or view.is_queued_for_deletion() or not view.supports_current() \
			or view.terrain!=audit._terrain or Preview.Check.Snapshot.terrain_version(view.terrain)!=audit._terrain_version:
		return Solver._error("supports",pivot)
	var src := Draft.new()
	var opened := src.reopen(book,id)
	if not opened.ok:
		return opened
	var p := src.preview(book)
	if not p.ok:
		return p
	if p.points!=book.by_id[id].points or book.by_id[id].get("closed",false) or _cfg.blocked.has(id):
		return Solver._error("conflict",p.points[0])
	_section = {}
	var edit: Dictionary = book.data.edits.get(id,{})
	for key in ["kinds","taper"]:
		if edit.has(key):
			_section[key] = edit[key].duplicate(true)
	_draft = Draft.new()
	_draft.interactive = true
	_draft.knots = p.controls.duplicate(true)
	_draft.lanes = src.lanes
	_draft.mouth_v = 2 if src.lanes==1 else 0
	_draft.grade_limit = src.grade_limit
	_draft.selected = src.selected
	var angle := deg_to_rad(fmod(degrees,360.0))
	for k in _draft.knots:
		# Imported controls bypass Draft.add_arc. Only the new copy owns
		# these numbers. The source (including unversioned paths) is immutable.
		for field in ["turn","radius","round","run"]:
			if k.has(field) and k[field] is float:
				k[field] = Draft.Path.stable_parameter(k[field])
		var point := Snap.transform_point(Vector3(k.x,k.y,k.z),pivot,angle,shift)
		if not Draft._valid_point(point):
			return Solver._error("invalid",point)
		k.merge(Draft._knot(point),true)
		if k.has("hx"):
			var v := Vector2(k.hx,k.hz).rotated(angle)
			k.hx = v.x
			k.hz = v.y
	# Restore the endpoint constraints that used to come from the hosts.
	for i in [0,-1]:
		if (src._start if i==0 else src._finish).is_empty():
			continue
		var k: Dictionary = _draft.knots[i]
		var other: Dictionary = _draft.knots[1 if i==0 else -2]
		var size := Vector2(k.x-other.x,k.z-other.z).length()/3.0
		var dir := Snap.flat(p.tangents[i]).normalized().rotated(angle)*maxf(size,0.05)
		k.hx = dir.x
		k.hz = dir.y
	_book = book
	_before = book.data.duplicate(true)
	_document = book.data
	_cache = book.by_id
	_audit = audit
	_view = view
	_stamp = [audit.revision,view.support_revision,view.terrain,audit._terrain_version]
	_original = id
	_range = radius
	_raised = not is_zero_approx(shift.y)
	_levels = [p.points[0].y,p.points[-1].y]
	return _scan()


## Call on the unbound guide draft after a control-point drag. A failed
## refresh retires all previous evidence, even if the edit is later undone.
func refresh(ticket: int, book) -> Dictionary:
	var issue := _check(ticket,book,true)
	if not issue.is_empty():
		return issue
	return _scan()


func _scan() -> Dictionary:
	_renew()
	_guide = {}
	_spec = {}
	if not _draft._start.is_empty() or not _draft._finish.is_empty() or not _draft._original.is_empty() \
			or _draft.lanes!=_book.by_id[_original].lanes:
		return {"ok":false,"code":"conflict","ticket":_ticket}
	var p := _draft.preview()
	if not p.ok:
		p.ticket = _ticket
		return p
	var same := Snap.same_road(_audit,p.points)
	if not same.is_empty():
		var issue := Snap.duplicate_issue(same,p.points)
		issue.ticket = _ticket
		return issue
	_spec = _draft._spec()
	_stations = p.stations.duplicate()
	var cache := {}
	var start: Dictionary = _book.by_id[_original]
	for side in ["source","target"]:
		var i := 0 if side=="source" else -1
		var g := Snap.search(_audit,_original,p.points[i],p.tangents[i],
				[start.source,start.target],_cfg,_range,cache,_draft.lanes,side=="source")
		if (_raised or absf(p.points[i].y-_levels[i])>0.01) and g.auto>=0:
			g.auto = -1
			g.reason = "height"
		_guide[side] = g
	var road := {"points":p.points,"lanes":_draft.lanes,"path_tangents":p.tangents,"role":"custom"}
	Preview.Section.apply(road,_section)
	var out := _guide.duplicate(true)
	out.merge({"ok":true,"ticket":_ticket,"draft":_draft,"controls":p.controls,"road":road,
		"status":"pending","verified":false,"selectable":false,"length":p.length,"arcs":p.arcs,
		"peak_grade":p.max_grade,"min_radius":p.min_radius,"stations":p.stations})
	return out


## A negative default means auto only if unambiguous. The UI supplies indices,
## never a host dictionary. A refit must be requested explicitly.
func choose(ticket: int, book, source := -1, target := -1, refit := false) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	_renew()
	var selected := []
	for side in ["source","target"]:
		var g: Dictionary = _guide[side]
		var idx: int = source if side=="source" else target
		if idx==-1:
			idx = g.auto
		if idx<0 or idx>=g.candidates.size():
			return {"ok":false,"code":"no_lane" if g.candidates.is_empty() else "pick",
					"side":side,"cause":g.reason,"pos":g.desired,"ticket":_ticket}
		selected.append(g.candidates[idx])
	var d := Draft.new()
	d.interactive = true
	d.knots = _draft.knots.duplicate(true)
	d.lanes = _draft.lanes
	d.mouth_v = _draft.mouth_v
	d.grade_limit = _draft.grade_limit
	var anchors := []
	var changes := []
	for q in selected:
		anchors.append({"id":q.id,"t":q.t,"lane":q.lane})
		var side := "source" if anchors.size()==1 else "target"
		var i := 0 if side=="source" else -1
		var k: Dictionary = d.knots[i]
		if q.distance>0.001 or absf(q.dy)>0.001 or absf(q.degrees)>0.01:
			changes.append({"side":side,"reason":"snap"})
		var slope: float = q.direction.y*100.0/Snap.flat(q.direction).length()
		if absf(slope-k.get("grade",0.0))>0.001:
			changes.append({"side":side,"reason":"grade"})
		var j := 1 if i==0 else -1
		if k.has("hx") and d.knots[j].via in ["smooth","s"]:
			var other: Dictionary = d.knots[1 if i==0 else -2]
			var arm := Vector2(k.x-other.x,k.z-other.z).length()/3.0
			if absf(Vector2(k.hx,k.hz).length()-arm)>0.001:
				changes.append({"side":side,"reason":"handle"})
	_preview = Preview.new()
	_preview.configure(d,_section,refit)
	var req := _preview.begin(book,_audit,anchors[0],anchors[1],_cfg,_view)
	if not req.ok:
		if refit and _cfg.style in ["direct","loop","flyover"] and req.get("code")=="space":
			_change={"mode":"refit","anchors":selected.duplicate(true)}
		_preview.release()
		_preview = null
		req.ticket = _ticket
		return req
	if not refit:
		for i in range(1,d.knots.size()-1):
			d.knots[i].y += lerpf(selected[0].dy,selected[1].dy,_stations[i]/_stations[-1])
		for first in [true,false]:
			var pick := _preview._solver._from if first else _preview._solver._to
			var bound := d.bind_end(book,first,pick)
			if not bound.ok:
				_preview.release()
				_preview = null
				bound.ticket = _ticket
				return bound
	if refit:
		changes.append({"side":"both","reason":"refit"})
	_change = {"mode":"refit" if refit else ("copy" if changes.is_empty() else "adjusted"),
		"shape_changed":not changes.is_empty(),"reasons":changes,"anchors":selected.duplicate(true)}
	return {"ok":true,"ticket":_ticket,"verified":false,"selectable":false,"status":"pending",
			"plans":req.plans,"change":_change.duplicate(true)}


func advance(ticket: int, book, budget_us := 4000) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	if _preview==null:
		return {"ok":false,"code":"pick"}
	var r := _preview.advance(_preview._ticket,book,budget_us)
	r.ticket = _ticket
	r.change = _change.duplicate(true)
	for c in r.get("candidates",[]):
		c.selectable = c.verified and c.clearance.clear and c.snapshot.complete
	return r


## External ticket rotates at every edit, selection and successful start of
## confirmation. Keep the document locked until advance_commit returns done.
func begin_commit(ticket: int, book, delta, choice: Dictionary) -> Dictionary:
	var issue := _check(ticket,book)
	if not issue.is_empty():
		return issue
	if _preview==null or not choice.get("selectable",false) or not _preview._solver._choices.any(
			func(c):return is_same(c,choice)) or choice.draft._start.get("_section")!=_section:
		return {"ok":false,"code":"unchecked"}
	_tx = Tx.new()
	var r := _tx.begin(_preview,choice,book,delta)
	if not r.ok:
		_tx = null
		return r
	_next += 1
	_ticket = _next
	r.ticket = _ticket
	return r


func advance_commit(ticket: int, book, budget_us := 4000) -> Dictionary:
	return _commit_step(ticket,book,false,budget_us)


func publish(ticket: int, book) -> Dictionary:
	return _commit_step(ticket,book,true,0)


func _commit_step(ticket: int, book, install: bool, budget: int) -> Dictionary:
	if _tx==null or ticket!=_ticket:
		return {"ok":false,"code":"stale"}
	if not _policy_current() or _draft.knots.size()<2 or _draft._spec()!=_spec:
		var aborted := _tx.cancel(_tx._ticket).duplicate()
		aborted.ticket = ticket
		aborted.code = "stale"
		cancel()
		return aborted
	var r := _tx.publish(_tx._ticket,book) if install else _tx.advance(_tx._ticket,book,budget)
	r = r.duplicate()
	r.ticket = ticket
	if r.get("done",false):
		cancel()
	return r
