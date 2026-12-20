extends RefCounted
## Main-thread, one transaction per confirmation. Advance only on the main loop.
## Never discard an active transaction without cancel() or release().
const Preview = preload("res://core/ramp_preview.gd")
const Stage = preload("res://core/ramp_commit_stage.gd")
const Check = preload("res://core/ramp_supports.gd")
const Guard = preload("res://core/road_guard.gd")
const Solver = preload("res://core/ramp_solver.gd")
const Delta = preload("res://core/network_delta.gd")
const Roads = preload("res://view/roads.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const LOCK := &"ramp_commit"

static var _serial := 0
var _ticket := -1
var _preview: Preview
var _choice: Dictionary
var _proof: Dictionary
var _book
var _view: Roads
var _audit: Audit
var _delta: Delta
var _solver: Solver
var _stage: Stage
var _slice: Preview.Slice
var _prediction: Check.Snapshot
var _saved := {}
var _state := "idle"
var _result := {}
var _baseline := {}
var _history := []
var _revision := []
var _control := {}
var _cfg := {}
var _expected := {}
var _identity := {}
var _preview_id: int
var _stepping := false
var _document := {}
var _draft
var _road := {}
var _terrain
var _height: int


static func busy(book) -> bool:
	return book!=null and book.has_meta(LOCK)


static func _error(code: String) -> Dictionary:
	return {"ok":false,"code":code}


func _status() -> Dictionary:
	if not _result.is_empty():
		return _result
	return {"ok":true,"done":false,"ticket":_ticket,"state":_state,"phase":_slice.phase,
		"can_publish":_state=="ready","can_cancel":true,"can_save":false}


# A normal ramp must be new. The replacement transaction has its own
# identity proof and staging checks and never calls add_link.
func _accept_draft(draft, _live, _candidate: Dictionary) -> bool:
	return draft._original.is_empty()


func _new_stage() -> Stage:
	return Stage.new()


func _same_network(_id: String) -> bool:
	if _stage.book.roads.size()!=_book.roads.size()+1:
		return false
	for i in _book.roads.size():
		if not is_same(_stage.book.roads[i],_book.roads[i]):
			return false
	return true


func begin(preview: Preview, choice: Dictionary, book, delta: Delta) -> Dictionary:
	if busy(book) or _state!="idle":
		return _error("busy")
	if preview==null or not preview._current(book) or choice.get("ticket",-1)!=preview._ticket \
			or not choice.get("verified",false) or delta==null or delta._owner!=book:
		return _error("stale")
	var solver := preview._solver
	var proof: Dictionary = solver._tickets.get(choice.get("draft"),{})
	if proof.is_empty() or not proof.report.clear or proof.snapshot!=choice.get("snapshot") \
			or proof.report!=choice.get("clearance") or proof.spec!=choice.get("preview",{}).get("spec") \
			or proof.plan!=choice.get("plan") or not choice.get("road") is Dictionary or choice.draft.knots.size()<2 \
			or not _accept_draft(choice.draft,book,choice.road) \
			or not solver._preview_current(preview._ticket):
		return _error("stale")
	_serial += 1
	_ticket = _serial
	_preview = preview
	_solver = solver
	_preview_id = preview._ticket
	_view = preview._view
	_audit = solver._audit
	_delta = delta
	_book = book
	_choice = choice
	_draft = choice.draft
	_proof = proof
	_road = choice.road.duplicate(true)
	_cfg = solver._cfg.duplicate(true)
	_document = book.data
	_baseline = solver._before
	_revision = [_delta.revision,_audit.revision,_view.support_revision]
	_history = [book.past.duplicate(),book.future.duplicate()]
	_control = _draft._spec()
	_terrain = _view.terrain
	_height = Check.Snapshot.terrain_version(_terrain)
	_book.set_meta(LOCK,_ticket)
	_state = "checking"
	_slice = Preview.Slice.new()
	_drive()
	return _status()


func _owned() -> bool:
	return _book.has_meta(LOCK) and _book.get_meta(LOCK)==_ticket


func _same_input() -> bool:
	return _owned() and _preview._ticket==_preview_id and _choice.get("draft")==_draft \
			and _choice.get("ticket")==_preview_id and _choice.get("road")==_road \
			and _choice.get("plan")==_proof.plan and _choice.get("snapshot")==_proof.snapshot \
			and _choice.get("clearance")==_proof.report and _choice.get("preview",{}).get("spec")==_proof.spec \
			and _accept_draft(_draft,_book,_road) and _draft.knots.size()>=2 and _draft._spec()==_control \
			and _cfg==_solver._cfg and is_instance_valid(_view) and not _view.is_queued_for_deletion() \
			and _view.terrain==_terrain and Check.Snapshot.terrain_version(_terrain)==_height


func _published_owner() -> bool:
	# A cache refresh invalidates evidence, but is not a newer document edit.
	return _owned() and is_same(_identity,_book.data) and _expected==_book.data \
			and _history==[_book.past,_book.future] and _delta._owner==_book


func _current(book) -> bool:
	if _book!=book or not _same_input():
		return false
	if _stage!=null and _stage.installed:
		return _published_owner() and _stage.nodes_current(_view) and _delta.revision==_revision[0]+1 \
				and _audit.revision==_revision[1]+1 and _view.support_revision==_revision[2]+1
	return _preview._current(book) and is_same(_document,book.data) and _baseline==book.data \
			and _history==[book.past,book.future] and _delta.revision==_revision[0]


func advance(ticket: int, book, budget_us := 4000) -> Dictionary:
	var start := Time.get_ticks_usec()
	if ticket!=_ticket or _ticket<0 or _stepping:
		return _error("stale")
	if not _result.is_empty():
		return _error("stale")
	if not _current(book):
		return _finish(_error("stale"))
	if _state!="ready" and budget_us>0:
		_stepping = true
		_slice.deadline = start+mini(budget_us,8000)
		_slice.resume.emit()
		_stepping = false
	if not _result.is_empty():
		return _finish(_result)
	if not _current(book):
		return _finish(_error("stale"))
	return _status()


## A single non-yielding exchange. Keep editing and saving locked through post.
func publish(ticket: int, book) -> Dictionary:
	if ticket!=_ticket or _state!="ready" or _stepping:
		return _error("not_ready")
	if not _current(book) or not _prediction.complete or not _solver._index_current() \
			or _stage.book.data!=_expected or _stage.book.by_id.get(_road.id)!=_road:
		return _finish(_error("stale"))
	var binding := _bind()
	if not binding.ok:
		return _finish(binding)
	_stepping = true
	var installed := _stage.install(_book,_delta,_view,_audit)
	_stepping = false
	if _stage.installed:
		_identity = _book.data
		_history = [_book.past.duplicate(),_book.future.duplicate()]
	if not installed or not _current(book):
		return _finish(_error("publish"))
	_state = "post"
	_slice.phase = "installed"
	return _status()


func cancel(ticket: int) -> Dictionary:
	if _stepping or ticket!=_ticket or ticket<0 or not _result.is_empty():
		return _error("stale")
	return _finish(_error("cancelled"))


func release() -> void:
	if _ticket>=0 and _result.is_empty():
		cancel(_ticket)


func _finish(outcome: Dictionary) -> Dictionary:
	var published := _stage!=null and _stage.installed
	_slice.cancelled = true
	_slice.resume.emit()
	if is_instance_valid(_slice.scratch):
		_slice.scratch.free()
	if not outcome.ok and published:
		if _published_owner():
			var replaced: bool = is_instance_valid(_view) and _view.support_revision!=_revision[2]+1
			_stage.rollback(_book,_delta,_view,_audit,replaced)
			outcome.restored = true
			outcome.rebuilt = replaced
		else:
			outcome.superseded = true
	if outcome.ok:
		_draft._original = _proof.spec.duplicate(true)
	if outcome.ok or (_preview._ticket==_preview_id and _preview._slice==null):
		_preview.cancel(_preview_id)
	if _stage!=null:
		_stage.dispose()
		_stage = null
	# Do not keep large pre-commit arrays alive in a completed task handle.
	_history = []
	_document = {}
	_baseline = {}
	_identity = {}
	_expected = {}
	if _owned():
		_book.remove_meta(LOCK)
	outcome.ticket = _ticket
	outcome.done = true
	outcome.state = "complete" if outcome.ok else "failed"
	outcome.can_save = not busy(_book)
	outcome.can_cancel = false
	_state = outcome.state
	_result = outcome
	_preview = null
	_solver = null
	_proof = {}
	_choice = {}
	_draft = null
	_delta = null
	_book = null
	_audit = null
	_view = null
	return outcome


func _bind() -> Dictionary:
	for side in ["source","target"]:
		var checked := _solver._pick(_solver._from if side=="source" else _solver._to,side)
		if not checked.ok:
			return checked
	return {"ok":true}


func _drive() -> void:
	await _slice.resume
	if _slice.cancelled:
		return
	var prepared := await _prepare()
	if _slice.cancelled:
		return
	if not prepared.ok:
		_result = prepared
		return
	_state = "ready"
	_slice.phase = "ready"
	await _slice.resume
	if _slice.cancelled:
		return
	var post := await _inspect(_view.support_snapshot(),_audit,"render")
	if _slice.cancelled:
		return
	if not post.ok:
		_result = post
		return
	if not await _stage.matches(_view,_slice):
		_result = _error("mesh_mismatch")
		return
	if not _current(_book) or not post.snapshot.complete or not _stage.nodes_current(_view):
		_result = _error("stale")
		return
	# Separate the final cleanup from GPU readback and confirmation checks.
	# The search is obsolete after publication. Retire any suspended
	# candidate before the final cleanup. Cancelled posts are re-previewed.
	_slice.phase = "stop_search"
	await _slice.resume
	if _slice.cancelled:
		return
	_preview._stop_slice()
	# Only immutable geometry was cached. Drop the preview's host solids
	# gradually; its approval will not be reused for another confirmation.
	for id in _preview._reader._host_parts.keys():
		if _slice.due("retire_preview"):
			await _slice.resume
			if _slice.cancelled:
				return
		_preview._reader._host_hits.erase(id)
		_preview._reader._host_parts.erase(id)
	_slice.phase = "finalize"
	await _slice.resume
	if _slice.cancelled:
		return
	if not _current(_book) or not post.snapshot.complete or _view._support_parts!=_prediction._records \
			or not _stage.materials_current() or not _solver._index_current():
		_result = _error("stale")
		return
	var latest := _bind()
	if not latest.ok:
		_result = latest
		return
	_saved.actual = post.snapshot
	_saved.clearance = post.report
	_saved.snapshot = _prediction
	_saved.dirty = {_road.id:true}
	_result = _saved


func _prepare() -> Dictionary:
	if not _solver._preview_current(_preview_id):
		return _error("stale")
	var binding := _bind()
	if not binding.ok:
		return binding
	var p: Dictionary = _draft.preview(_book)
	if p.ok:
		if _slice.due("profile",2000):
			await _slice.resume
			if _slice.cancelled:
				return {}
		p.merge(_book.solve_saved(p.spec),true)
	if _slice.due("geometry",1600):
		await _slice.resume
		if _slice.cancelled:
			return {}
	var geometry := _solver._geometry(p,_proof.plan,"confirm")
	if not geometry.ok:
		return geometry
	if p.spec!=_proof.spec or geometry.road!=_road:
		return _error("stale")
	if _slice.due("collect",1800):
		await _slice.resume
		if _slice.cancelled:
			return {}
	_prediction = await _view.preview_supports_sliced(geometry.road,_slice)
	if _slice.cancelled:
		return {}
	var fresh := await _inspect(_prediction,_audit,"confirm")
	if _slice.cancelled or not fresh.get("ok",false):
		return fresh
	_state = "staging"
	_slice.phase = "delta"
	await _slice.resume
	if _slice.cancelled:
		return {}
	_stage = _new_stage()
	_stage.prepare(_book,_delta,_view,_audit)
	if _slice.due("draft",2500):
		await _slice.resume
		if _slice.cancelled:
			return {}
	var copy = _draft.get_script().new()
	copy._original = _draft._original.duplicate(true)
	copy.knots = _draft.knots.duplicate(true)
	copy._start = _draft._start.duplicate()
	copy._finish = _draft._finish.duplicate()
	copy.lanes = _draft.lanes
	copy.mouth_v = _draft.mouth_v
	copy.grade_limit = _draft.grade_limit
	copy.selected = _draft.selected
	_saved = copy.commit(_stage.book)
	if not _saved.ok:
		return _saved
	if _slice.due("delta",1600):
		await _slice.resume
		if _slice.cancelled:
			return {}
	var dirty := _stage.delta.apply(_stage.book)
	var id: String = _saved.id
	if dirty!={id:true} or id!=_road.id or _stage.book.by_id.get(id)!=_road \
			or not _same_network(id):
		return _error("candidate_mismatch")
	_expected = _stage.book.data.duplicate(true)
	_slice.phase = "encode"
	await _slice.resume
	if _slice.cancelled:
		return {}
	var payload := await Guard.encode_sliced(_stage.book,_slice)
	if _slice.cancelled or not payload.ok:
		return payload
	_state = "mesh"
	if _slice.due("build",1800):
		await _slice.resume
		if _slice.cancelled:
			return {}
	if not await _stage.build(_stage.book.by_id[id],_view,_slice):
		return _error("mesh")
	_state = "rehearsal"
	_slice.phase = "snapshot"
	await _slice.resume
	if _slice.cancelled:
		return {}
	var rendered := await _inspect(_stage.view.support_snapshot(),_stage.audit,"render")
	if _slice.cancelled or not rendered.get("ok",false):
		return rendered
	_saved.rendered = {"ok":true,"report":rendered.report,"affected":rendered.affected}
	return {"ok":true}


func _inspect(snapshot: Check.Snapshot, index: Audit, phase: String) -> Dictionary:
	var problem := Check.check_snapshot(_road,snapshot,phase)
	if not problem.is_empty():
		return problem
	if phase=="render" and (index._roads.get(_road.id)!=_road or snapshot.revision!=_prediction.revision+1):
		return _error("candidate_mismatch")
	if _state=="post" and (snapshot._renderer.get_ref()!=_view or snapshot._terrain!=_prediction._terrain \
			or snapshot._height_revision!=_prediction._height_revision):
		return _error("stale")
	if _slice.due("snapshot",1500):
		await _slice.resume
		if _slice.cancelled:
			return {}
	# No cached approval or intersections transfer across verification passes.
	var reader: Audit = index.reader()
	var report := await reader.check_affected_sliced(_road,snapshot,float(_cfg.clearance),_slice)
	if _slice.cancelled:
		return {}
	if _slice.due("retire",3000):
		await _slice.resume
		if _slice.cancelled:
			return {}
	var checked := Check._report(_road,snapshot,report,phase)
	if not checked.ok:
		return checked
	# A fresh reader is retired here. Never release its thousands of faces
	# in the same frame as snapshot comparison and mesh readback.
	for id in reader._host_parts.keys():
		if _slice.due("retire"):
			await _slice.resume
			if _slice.cancelled:
				return {}
		reader._host_hits.erase(id)
		reader._host_parts.erase(id)
	reader = null
	_slice.phase = "compare"
	await _slice.resume
	if _slice.cancelled:
		return {}
	var expected: Check.Snapshot = _proof.snapshot if phase=="confirm" else _prediction
	if phase=="confirm" and (expected==snapshot or not expected.complete \
			or expected._renderer.get_ref()!=snapshot._renderer.get_ref() or expected.revision!=snapshot.revision):
		return Check.failure(_road,"preview_mismatch",phase)
	# Compare exact records by owner instead of flattening and copying every
	# beam twice. Owner identity is checked in addition to item/beam order.
	if snapshot.affected!=expected.affected or snapshot._records.size()!=expected._records.size():
		return Check.failure(_road,"affected_mismatch",phase)
	for owner in expected._records:
		if _slice.due("compare",500):
			await _slice.resume
			if _slice.cancelled:
				return {}
		if snapshot._records.get(owner)!=expected._records[owner]:
			return Check.failure(_road,"records_mismatch",phase)
	if report!=_proof.report or not snapshot.complete:
		return Check.failure(_road,"report_mismatch",phase)
	return checked
