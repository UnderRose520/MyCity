extends RefCounted
## One per tool. Call only on the main thread, once per frame while searching.
## Always pass the live book. Release before dropping the tool or its renderer.
const Solver = preload("res://core/ramp_solver.gd")
const Check = preload("res://core/ramp_supports.gd")
const Roads = preload("res://view/roads.gd")
const Audit = preload("res://core/ramp_clearance.gd")


class Slice:
	signal resume
	var deadline := 0
	var cancelled := false
	var phase := "start"
	var scratch

	# Leave room for atomic path solves and snapshot setup at phase boundaries.
	func due(label: String, reserve_us := 0) -> bool:
		phase = label
		return Time.get_ticks_usec()+reserve_us >= deadline


# Tickets remain distinct when a closed tool is replaced by another instance.
# All instances are main-thread only.
static var _next_ticket := 0
var _solver := Solver.new()
var _slice: Slice
var _last_snapshot: Check.Snapshot
var _ticket := -1
var _view: Roads
var _renderer_version := -1
var _reader: Audit
var _progress := {}
var _pending := {}
var _failed_road := {}
var _shown := false
var _closed := false


func begin(book, audit: Audit, source: Dictionary, target: Dictionary, options: Dictionary, view: Roads) -> Dictionary:
	if _closed:
		return _stale()
	cancel()
	if not is_instance_valid(view) or view.is_queued_for_deletion() or not view.supports_current():
		return Solver._error("supports",Vector3.ZERO)
	var request := _solver.begin(book,audit,source,target,options,view.preview_supports)
	if not request.ok:
		_solver.cancel()
		return request
	_next_ticket += 1
	_ticket = _next_ticket
	request.ticket = _ticket
	_solver._revision = _ticket
	_view = view
	_renderer_version = view.support_revision
	_reader = audit.reader()
	if not _current(book):
		cancel()
		return _stale()
	_progress = {"ok":false,"done":false,"stop":"searching","checks":0,"tried":0,
			"ticket":_ticket,"candidates":[],"failures":[]}
	_slice = Slice.new()
	_drive(_slice)
	return request


func _current(book) -> bool:
	return _ticket>=0 and book==_solver._book and _solver._current(_ticket) \
			and _solver._audit.revision==_reader.revision and is_instance_valid(_view) \
			and not _view.is_queued_for_deletion() and _renderer_version==_view.support_revision \
			and _reader._terrain==_view.terrain \
			and _reader._terrain_version==Check.Snapshot.terrain_version(_view.terrain)


static func _stale() -> Dictionary:
	return Solver._error("stale",Vector3.ZERO)


## Geometry has no draft or confirmation token. Only candidates can be chosen.
func advance(ticket: int, book, budget_us := 4000) -> Dictionary:
	var start := Time.get_ticks_usec()
	if ticket!=_ticket or ticket<0:
		return _stale()
	if book!=null and book.has_meta(&"ramp_commit"):
		return {"ok":false,"code":"busy"}
	# Use revision fences between chunks. Check the document for raw in-place
	# edits too. The full support keys are validated at collection, publication
	# and confirmation, not for every projected triangle.
	if not _current(book) or _solver._before!=book.data:
		cancel()
		return _stale()
	if not _progress.done and budget_us>0:
		_slice.deadline = start+mini(budget_us,8000)
		_slice.resume.emit()
	if not _current(book) or _progress.get("code")=="stale":
		cancel()
		return _stale()
	# Do not expose an obsolete selection after in-place state changes.
	if _progress.ok and not _solver._preview_current(ticket):
		cancel()
		return _stale()
	var status := _progress.duplicate()
	status.phase_name = _slice.phase
	status.pending = _pending
	if not _failed_road.is_empty(): status.failed_road = _failed_road
	return status


func _stop_slice() -> void:
	if _slice==null:
		return
	_slice.cancelled = true
	_slice.resume.emit()
	if is_instance_valid(_slice.scratch):
		_slice.scratch.free()
	_slice = null


func cancel(ticket := -1) -> void:
	if ticket>=0 and ticket!=_ticket:
		return
	_stop_slice()
	_solver.cancel()
	_last_snapshot = null
	_reader = null
	_view = null
	_ticket = -1
	_progress = {}
	_pending = {}
	_failed_road = {}
	_shown = false


func release() -> void:
	cancel()
	_closed = true


## Synchronous user confirmation, including the full independent rehearsal.
## A successful commit invalidates the pending search; a rejected draft never
## changes the document. A stale callback must not cancel a newer gesture.
func commit(choice: Dictionary, book) -> Dictionary:
	if book!=null and book.has_meta(&"ramp_commit"):
		return {"ok":false,"code":"busy"}
	if _ticket<0 or choice.get("ticket")!=_ticket or not _solver._tickets.has(choice.get("draft")):
		return _stale()
	if not _current(book):
		cancel()
		return _stale()
	var result := _solver.commit(choice)
	if result.ok:
		cancel()
	return result


func _drive(slice: Slice) -> void:
	while true:
		await slice.resume
		if slice.cancelled:
			return
		var plan: Dictionary = _solver._queue[_solver._tried]
		_last_snapshot = null
		var outcome := await _attempt(plan,slice)
		if slice.cancelled:
			return
		_pending = {}
		_solver._tried += 1
		_solver._record_plan(plan,outcome)
		_progress = _solver._results(_ticket)
		slice.phase = "result"
		if _progress.get("done",true):
			return


func _attempt(plan: Dictionary, slice: Slice) -> Dictionary:
	var book = _solver._book
	var estimate: float = plan.lead+plan.tail
	for arc in plan.arcs:
		estimate += arc.length
	if estimate>_solver._cfg.max_length:
		return Solver._error("length",book.anchor(_solver._from).p,{"actual":estimate})
	var built := Solver.Alignment.draft(book,_solver._from,_solver._to,plan)
	if not built.ok:
		return Solver._error(built.code,book.anchor(_solver._from).p)
	var draft = built.draft
	draft.mouth_v = 2
	if plan.has("lift_retry"):
		Solver.Lift.stabilize(draft)
	var p: Dictionary = draft.preview(book)
	if p.ok:
		if _failed_road.is_empty():
			_failed_road = {"points":p.points.duplicate(),"lanes":p.lanes,"role":"custom","id":"C%d"%_solver._serial}
		if not _shown:
			_shown = true
			_pending = {"status":"pending","verified":false,"selectable":false,
				"road":{"points":p.points.duplicate(),"lanes":p.lanes,"role":"custom","id":"C%d"%_solver._serial}}
			if p.has("mouths"): _pending.road.mouths = p.mouths.duplicate(true)
			slice.phase = "pending"
			await slice.resume
			if slice.cancelled:
				return {}
		elif slice.due("profile",2000):
			await slice.resume
			if slice.cancelled:
				return {}
		p.merge(book.solve_saved(p.spec),true)
	if slice.due("geometry",2000):
		await slice.resume
		if slice.cancelled:
			return {}
	var geometry := _solver._geometry(p,plan,"preview")
	if not geometry.ok:
		return geometry
	var road: Dictionary = geometry.road
	if slice.due("collect",1700):
		await slice.resume
		if slice.cancelled:
			return {}
	var snapshot = await _view.preview_supports_sliced(road.duplicate(true),slice)
	if slice.cancelled:
		return {}
	if slice.due("snapshot",1200):
		await slice.resume
		if slice.cancelled:
			return {}
	var evidence := Check.check_snapshot(road,snapshot,"preview")
	if evidence.is_empty():
		var report := await _reader.check_affected_sliced(road,snapshot,float(_solver._cfg.clearance),slice)
		if slice.cancelled:
			return {}
		evidence = Check._report(road,snapshot,report,"preview")
	_last_snapshot = snapshot
	return _solver._evaluate(draft,plan,_ticket,p,road,snapshot,evidence,"preview")
