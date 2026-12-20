extends RefCounted
## Actual renderer evidence for one added road. Keep snapshots in memory only.
const Snapshot = preload("res://core/support_snapshot.gd")
const Roads = preload("res://view/roads.gd")
const Clearance = preload("res://core/ramp_clearance.gd")
const Book = preload("res://core/blueprint.gd")
const Guard = preload("res://core/road_guard.gd")
const Path = preload("res://core/road_path.gd")


## RoadDraft writes control coordinates via Vector3 in the returned spec.
## Re-sample that exact spec before comparing a decimal elevation edit.
static func editable_preview(draft, book) -> Dictionary:
	var previous: int = draft.mouth_v
	if draft._original.is_empty() and draft.lanes==1: draft.mouth_v = 2
	var p: Dictionary = draft.preview(book)
	if p.ok:
		p.merge(book.solve_saved(p.spec),true)
	if not p.ok: draft.mouth_v = previous
	return p


static func failure(road: Dictionary, cause: String, phase: String, report := {}) -> Dictionary:
	var points: PackedVector3Array = road.get("points",PackedVector3Array())
	var mid: Vector3 = points[points.size()>>1] if not points.is_empty() else Vector3.ZERO
	return {"ok":false,"code":"supports","cause":cause,"phase":phase,
			"id":road.get("id",""),"candidate_id":road.get("id",""),"pos":mid,"clearance":report,
			"hint":"布墩或地形数据未同步，请刷新道路、地形及净空索引后重新预览。"}


static func conflict(road: Dictionary, report: Dictionary, affected: Array, phase: String) -> Dictionary:
	var worst: Dictionary = report.issues[0]
	for hit in report.issues:
		if hit.margin < worst.margin:
			worst = hit
	var issue := worst.duplicate(true)
	issue.merge({"ok":false,"hint":worst.action,"candidate_id":road.id,"affected":affected,
			"phase":phase,"clearance":report})
	return issue


static func inspect(road: Dictionary, snapshot, audit: Clearance, required: float,
		phase := "preview") -> Dictionary:
	var problem := check_snapshot(road,snapshot,phase)
	if not problem.is_empty():
		return problem
	return _report(road,snapshot,audit.check_affected(road,snapshot,required),phase)


static func check_snapshot(road: Dictionary, snapshot, phase: String) -> Dictionary:
	if not snapshot is Snapshot:
		return failure(road,"missing_supports" if snapshot == null else "invalid_snapshot",phase)
	var reason: String = snapshot.reason()
	if not reason.is_empty():
		return failure(road,reason,phase)
	if not snapshot._renderer.get_ref() is Roads:
		return failure(road,"invalid_renderer",phase)
	var expected: String = "" if phase == "render" else road.id
	if snapshot.preview_id != expected or not snapshot.affected.has(road.id):
		return failure(road,"candidate_mismatch",phase)
	return {}


static func _report(road: Dictionary, snapshot: Snapshot, report: Dictionary, phase: String) -> Dictionary:
	if not report.verified:
		# The query also emits a generic supports_unverified flag. Prefer
		# the actionable cause regardless of lexical ordering.
		var rejected := failure(road,"supports_unverified",phase,report)
		for issue in report.unchecked:
			if issue.code in ["fork_pair","fork_anchor","fork_seam"]:
				rejected.merge(issue,true)
				rejected.code = "supports"
				rejected.cause = issue.code
				rejected.hint = "请先检查分流两侧、接头与共边，再重新预览。"
				return rejected
		for issue in report.unchecked:
			if issue.code != "supports_unverified":
				rejected.cause = issue.code
				rejected.id = issue.id
				break
		return rejected
	if not report.clear:
		return conflict(road,report,snapshot.affected,phase)
	return {"ok":true,"report":report,"affected":snapshot.affected,"snapshot":snapshot}


static func same_preview(previous: Snapshot, next: Snapshot) -> bool:
	return previous != null and next != null and previous != next and previous.complete \
			and previous._renderer.get_ref() == next._renderer.get_ref() \
			and previous.revision == next.revision and previous.affected == next.affected \
			and previous.items == next.items and previous.beams == next.beams


## Use the prediction only as immutable comparison data after publication.
## The actual check always uses a fresh committed snapshot.
static func verify_rendered(road: Dictionary, view: Roads, audit: Clearance,
		prediction, report: Dictionary) -> Dictionary:
	if not prediction is Snapshot or prediction.preview_id != road.get("id") or not report.get("clear",false) \
			or report.get("id") != road.get("id") or not Path.number(report.get("required"),0.01,20000.0):
		return failure(road,"missing_preview","render")
	if not is_instance_valid(view) or view != prediction._renderer.get_ref() or view.support_revision != prediction.revision+1:
		return failure(road,"stale_supports","render")
	if view.terrain != prediction._terrain or Snapshot.terrain_version(view.terrain) != prediction._height_revision:
		return failure(road,"stale_terrain","render")
	return _compare(road,view,audit,prediction,report)


static func _compare(road: Dictionary, view: Roads, audit: Clearance,
		prediction: Snapshot, report: Dictionary) -> Dictionary:
	if audit._roads.get(road.id) != road or prediction._geometry.get(road.id) != Snapshot.key(road):
		return failure(road,"candidate_mismatch","render")
	var actual := view.support_snapshot()
	var checked := inspect(road,actual,audit,report.required,"render")
	if not checked.ok:
		return checked
	for field in ["affected","items","beams"]:
		if actual.get(field) != prediction.get(field):
			return failure(road,field+"_mismatch","render",checked.report)
	if checked.report != report:
		return failure(road,"report_mismatch","render",checked.report)
	return checked


## Confirm once, off-tree. Use the real mesh upload path and re-create the
## same local dirty set before changing the user's document or undo stack.
static func rehearse(book, choice: Dictionary) -> Dictionary:
	var road: Dictionary = choice.road
	var snapshot: Snapshot = choice.snapshot
	var trial := Book.new()
	trial.data = book.data.duplicate(true)
	var id := trial.add_link(choice.preview.spec)
	trial.generate()
	if id != road.id or trial.by_id.get(id) != road or trial.roads.size() != book.roads.size()+1:
		return failure(road,"candidate_mismatch","render")
	for i in book.roads.size():
		if trial.roads[i] != book.roads[i]:
			return failure(road,"network_mismatch","render")
	var payload := Guard.encode(trial)
	if not payload.ok:
		payload.phase = "encode"
		payload.candidate_id = id
		payload.pos = road.points[0]
		return payload
	var view := Roads.new()
	view.terrain = Snapshot.probe(snapshot._terrain)
	view.rebuild(book.roads)
	view.update_local(trial.roads,{id:true})
	var audit := Clearance.new()
	audit.rebuild(trial.roads,view.terrain)
	var checked := _compare(trial.by_id[id],view,audit,snapshot,choice.clearance)
	view.free()
	if not checked.ok:
		return checked
	return {"ok":true,"report":checked.report,"affected":checked.affected}
