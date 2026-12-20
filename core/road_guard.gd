extends RefCounted
## One guard per gesture or batch, created BEFORE the first legacy edit.
## Mutate stage only. The caller owns selection, any RoadDraft and rebuild().
const Book = preload("res://core/blueprint.gd")
const Path = preload("res://core/road_path.gd")
const Draft = preload("res://core/road_draft.gd")
const Section = preload("res://core/section.gd")
const Legacy = preload("res://core/road_legacy.gd")
const MAX_BYTES := 8388608
const HINT := {
	"stale":"文档或历史已改变，请基于当前道路重新操作。",
	"lost":"道路未经过删除操作就消失，请撤销本次改动。",
	"cache":"场景和蓝图不一致，请先完成重建，核对路段后再保存。",
	"binding":"引用的宿主不存在或排序在后，请先恢复宿主或重新选路。",
	"lane":"请保留接入处的完整行车道，或先把支路接到可用车道。",
	"controls":"该操作会丢弃控制点，请改用参数线编辑。",
	"size":"蓝图超过 8 MiB，请减少采样数据后再保存。",
	"reload":"保存内容无法还原，请检查参数与道路引用。",
	"template":"请将切换整份方案作为单独操作处理。",
	"invalid":"参数格式或数值不在蓝图允许范围内。",
	"busy":"匝道正在核验，请等待或取消后再操作。"
}

const EN={
	"tail_width":"Keep the lane count and width at the road end.",
	"tail_end":"Pick an open end and leave the new end unbound.",
	"tail_used":"This end is taken. Continue from the next open end.",
	"mouth_fold":"Move the joint along this lane to avoid a folded edge.",
	"mouth_inside":"The branch enters the adjacent lane. Pick an outer lane.",
	"mouth_end":"Slide the joint along this lane to reduce the skew.",
	"mouth_width":"Choose an outer lane away from the taper.",
	"mouth_host":"Choose a constant-width outside lane.",
	"mouth_run":"Move the exit or adjust the bend to separate the roads.",
	"mouth_grade":"Extend the approach or reduce the climb.",
	"mouth_level":"Match the height of the connecting lane.",
	"incomplete":"Tap the next point.",
	"invalid":"Check the value and map position.",
	"limit":"Split this long road into shorter roads.",
	"short":"Move the points at least 0.5 m apart.",
	"reverse":"Move the point or use an arc for a U-turn.",
	"handle":"Shorten the handle or reduce the S offset.",
	"fixed":"Detach the lane or adjust the fixed segment.",
	"heading":"Tap a direction or start on a lane.",
	"radius":"Set 1–5000 m and 1–359 degrees.",
	"corner":"Use a smaller radius between straight lines.",
	"anchor":"Pick an earlier road with an open lane.",
	"join":"Use a smooth segment to match the lane direction.",
	"below_ground":"Raise a point to stay above ground.",
	"grade_limit":"Reduce the climb or lengthen the road.",
	"offset":"Reduce spacing to avoid folding the parallel.",
	"conflict":"Road changed. Cancel and select it again.",
	"parallel":"Select a road and a nonzero offset.",
	"stale":"The plan changed. Select the road again.",
	"lost":"A dependent road would disappear. Adjust its connection.",
	"cache":"The plan and map differ. Check the roads before saving.",
	"binding":"Restore or reselect the parent road.",
	"lane":"Keep the attached lane open or reconnect its branch.",
	"controls":"Use Reshape to edit this curve or detach its ends.",
	"size":"Plan exceeds 8 MiB. Reduce the number of samples.",
	"reload":"Check road parameters and connections before saving.",
	"template":"Switch the entire layout separately.",
	"busy":"A ramp transaction is being verified. Wait or cancel before editing or saving.",
	"level_gap":"The joint heights differ. Check the selected level.",
	"lateral_gap":"Align the lanes or use a single-lane branch.",
	"joint_gap":"Check the position where the lanes meet.",
	"wrong_direction":"Check the lane direction at the joint.",
	"undefined_heading":"Choose a point farther along the lane."
}

static func message(result: Dictionary) -> String:
	var key: String = result.get("code","invalid")
	if result.has("correction"): return result.correction
	if result.has("trim_detail"):
		var detail: Dictionary = result.trim_detail
		return Book.Lang.tr_text(detail.zh,detail.en)
	var zh: String = result.get("hint",HINT.get(key,Path.HINT.get(key,"请检查控制点。")))
	zh=Book.Mouth.EdgePath.HINT.get(key,Book.Mouth.REASON.get(key,zh))
	return Book.Lang.tr_text(zh,EN.get(key,"Check the road and its attachments."))


var stage = Book.new()
var _live
var _before: Dictionary
var _identity: Dictionary
var _past: Array
var _future: Array
var _removed := {}
var _done := false


func _init(book) -> void:
	_live = book
	_identity = book.data
	_before = book.data.duplicate(true)
	_past = book.past.duplicate()
	_future = book.future.duplicate()
	stage.data = _before.duplicate(true)
	# Legacy operations need the last committed frames for picking and pivots.
	# The preflight itself always resolves from the live committed cache.
	for road in book.roads:
		var copy: Dictionary = road.duplicate(true)
		stage.by_id[road.id] = copy
		stage.roads.append(copy)


static func _fail(code: String, id := "", index := -1) -> Dictionary:
	return {"ok":false, "code":code, "id":id, "index":index,
			"hint":HINT.get(code,Path.HINT.get(code,"请检查该道路的参数。"))}


func _current() -> bool:
	return not _done and is_same(_live.data,_identity) and _live.data==_before \
			and _live.past==_past and _live.future==_future


## Only removals performed here may reduce the original set of roads.
## Book.remove also detaches a sampled tail and cascades ordinary children.
func remove(ids: Array) -> Dictionary:
	if not _current():
		return _fail("stale")
	if not Book.valid(stage.data):
		return _fail("invalid")
	for id in ids:
		if not stage.by_id.has(id):
			return _fail("lost",id)
	var present := _specs(stage.data)
	for id in ids:
		if present.has(id) and not _specs(stage.data).has(id):
			continue
		stage.remove(id)
		if not present.has(id) and stage.by_id[id].role!="custom":
			_removed[id] = true
	var remaining := _specs(stage.data)
	for id in present:
		if not remaining.has(id):
			_removed[id] = true
	return {"ok":true,"removed":_removed.keys()}


static func _specs(data: Dictionary) -> Dictionary:
	var specs := {}
	for spec in data.extra:
		specs[spec.id] = spec
	return specs


static func _refs(s: Dictionary) -> Array:
	var refs := []
	for side in ["a","b"]:
		if not s[side].id.is_empty():
			refs.append(s[side].id)
	for key in ["parallel","fork"]:
		if s.has(key):
			refs.append(s[key])
	return refs


static func _location(issue: Dictionary, spec: Dictionary, probe, dirty: Dictionary) -> Dictionary:
	issue.id = spec.id
	issue.parents = _refs(spec)
	# Prefer the precise failing control, then a changed binding.
	var side := ""
	var last: int = spec.path.knots.size()-1 if spec.has("path") else -1
	if issue.index==0 and not spec.a.id.is_empty():
		side = "a"
	elif issue.index==last and last>0 and not spec.b.id.is_empty():
		side = "b"
	for key in ["a","b"]:
		if side.is_empty() and dirty.has(spec[key].id):
			side = key
	if side.is_empty():
		side = "a" if not spec.a.id.is_empty() else "b"
	var pick: Dictionary = spec[side]
	if not pick.id.is_empty():
		issue.side = side
		issue.parent = pick.id
		issue.lane = int(pick.lane)
		issue.t = pick.t
		issue.position = probe.anchor(Book.saved_pick(pick)).p
	elif spec.has("path") and issue.index>=0 and issue.index<=last:
		var k: Dictionary = spec.path.knots[issue.index]
		issue.position = Vector3(k.x,k.y,k.z)
	return issue


static func _binding(s: Dictionary, probe) -> Dictionary:
	for key in ["a","b"]:
		var pick: Dictionary = s[key]
		if pick.id.is_empty():
			continue
		var error := ""
		if not probe.by_id.has(pick.id):
			error = "binding"
		elif pick.lane > 0 or s.has("path"):
			var host: Dictionary = probe.by_id[pick.id]
			var f: float = pick.t*(host.points.size()-1)
			var width := lerpf(Section.count_at(host,floori(f)),Section.count_at(host,ceili(f)),f-floorf(f))
			error = "lane"
			for lane in range(1,floori(width+0.0001)+1):
				if (pick.lane==0 or pick.lane==lane) and Section.drivable(host,lane):
					error = ""
					break
		if error != "":
			var issue := _fail(error,s.id)
			issue.merge({"side":key,"parent":pick.id,"lane":int(pick.lane),"t":pick.t,
					"position":probe.anchor(Book.saved_pick(pick)).p})
			return issue
	for key in ["parallel","fork"]:
		if s.has(key) and not probe.by_id.has(s[key]):
			var issue := _fail("binding",s.id)
			issue.parent = s[key]
			return issue
	return {"ok":true}


static func _base_changed(before: Dictionary, data: Dictionary) -> bool:
	if before.is_empty() or before.params!=data.params:
		return true
	for edits in [before.edits,data.edits]:
		for id in edits:
			if not str(id).begins_with("C") and before.edits.get(id,{})!=data.edits.get(id,{}):
				return true
	return false


## Recompute changed ancestors and their transitive dependents in document
## order. No inspection, scene rebuild or mutation of the live delta cache.
static func _probe(data: Dictionary, live = null, before := {}, removed := {}) -> Dictionary:
	return _probe_sliced.call(data,live,before,removed,null)


static func _probe_sliced(data: Dictionary, live, before: Dictionary, removed: Dictionary, slice) -> Dictionary:
	if not Book.valid(data):
		return _fail("invalid")
	var prior := {} if before.is_empty() else _specs(before)
	var specs := _specs(data)
	var dirty := removed.duplicate()
	var probe := Book.new()
	var tails:=Book.Tail.Occupancy.new()
	probe.data = data
	var mixed: bool = data.extra.any(func(s):return s.has("path"))
	if live != null:
		if before.kind != data.kind:
			return _fail("template")
		for id in prior:
			if not specs.has(id) and not removed.has(id):
				return _fail("lost",id)
			if specs.has(id) and prior[id].has("path") and not specs[id].has("path"):
				return _fail("controls",id)
	var base_changed := _base_changed(before,data)
	if base_changed:
		probe.generate_base()
		for r in probe.roads:
			if live==null or r!=live.by_id.get(r.id,{}):
				dirty[r.id] = true
	else:
		for r in live.roads:
			if r.role!="custom":
				probe.by_id[r.id] = r
	if live != null:
		for r in live.roads:
			if r.role!="custom" and not probe.by_id.has(r.id) and not removed.has(r.id):
				return _fail("lost",r.id)
	var rebuilt := []
	var previews := []
	if live==null:
		previews.append_array(probe.roads)
	for s in data.extra:
		if slice!=null and slice.due("encode",1400):
			await slice.resume
			if slice.cancelled:return _fail("stale")
		var id: String = s.id
		var edit: Dictionary = data.edits.get(id,{})
		if edit.get("deleted",false):
			if not mixed and (live==null or not live.by_id.has(id)):
				continue
			return _fail("lost",id)
		if s.has("path") and Path.deformed(edit):
			return _fail("controls",id)
		if mixed:
			var bound := _binding(s,probe)
			if not bound.ok:
				return bound
		if s.a.has("tail_v"):
			var existing:bool=prior.has(id) and prior[id].a.get("tail_v")==1 and prior[id].a.id==s.a.id
			var available:=Book.Tail._available(probe,s.a.id,id,live==null or existing,tails)
			if not available.ok:
				available.id=id
				return available
		var changed: bool = live==null or not live.by_id.has(id) or s!=prior.get(id,{}) \
				or edit!=before.edits.get(id,{}) or _refs(s).any(func(p):return dirty.has(p))
		if not changed:
			probe.by_id[id] = live.by_id[id]
			continue
		rebuilt.append(id)
		dirty[id] = true
		var road := probe._make_custom(s,tails)
		if road.has("tail_error"):
			road.tail_error.id=id
			return road.tail_error
		if road.has("path_error"):
			var detail := probe._solve_saved(s,tails)
			return _location(_fail(detail.code,id,detail.index),s,probe,dirty)
		if road.has("path_warning"):
			return _location(_fail("lane",id),s,probe,dirty)
		if mixed and s.has("parallel") and probe.by_id.has(s.parallel) and Draft._folded(probe.by_id[s.parallel].points,road.points,s.reverse):
			var issue := _fail("offset",id)
			issue.parent = s.parallel
			return issue
		if not probe.apply_edit(road):
			return _fail("lost",id)
		if s.has("path"):
			for key in ["a","b"]:
				var pick: Dictionary = s[key]
				if pick.id=="" or pick.lane==0 or pick.get("lane_frame",0)!=1:continue
				var joint := Book.Center.pair(probe.by_id[pick.id],pick.t,pick.lane,road,ceili(road.lanes*0.5),key=="a")
				if joint.code!="":
					var reason := _fail(joint.code,id,0 if key=="a" else s.path.knots.size()-1)
					reason.hint="接缝未对齐，请核对所选车道、车道数和方向。"
					return _location(reason,s,probe,dirty)
		probe.by_id[id] = road
		previews.append(road)
	if live != null:
		for r in live.roads:
			if not probe.by_id.has(r.id) and not removed.has(r.id):
				return _fail("lost",r.id)
	return {"ok":true, "dirty":dirty.keys(), "rebuilt":rebuilt, "preview":previews,
			"base_rebuilt":base_changed,"removed":removed.keys()}


func _prepare() -> Dictionary:
	if _live.has_meta(&"ramp_commit"):
		return _fail("busy")
	if not _current():
		return _fail("stale")
	if not Book.valid(stage.data):
		return _fail("invalid")
	var data: Dictionary = stage.data.duplicate(true)
	var converted := Legacy.convert(data,_before)
	if not converted.ok:
		return converted
	var result := _probe(data,_live,_before,_removed)
	if result.ok:
		result.data = data
		result.converted = converted.ids
	return result


func check() -> Dictionary:
	var result := _prepare()
	result.erase("data")
	return result


## Mutate a private copy of the control draft, not the editable object.
## The candidate checkpoints are isolated. Only commit publishes history.
func commit_curve(draft, validate := Callable()) -> Dictionary:
	return commit_curve_paired(draft, Callable(), validate)


## Commit a curve and any companion parallel child specs in one undoable transaction.
func commit_curve_paired(draft, pair_specs_fn := Callable(), validate := Callable()) -> Dictionary:
	var candidate=Draft.new()
	for key in ["knots","_start","_finish","_original"]:
		candidate.set(key,draft.get(key).duplicate(true))
	candidate.mouth_v=draft.mouth_v
	candidate.selected=draft.selected
	candidate.lanes=draft.lanes
	candidate.grade_limit=draft.grade_limit
	var saved=candidate.commit(stage)
	if not saved.ok:return saved
	var added_ids:Array=[]
	if pair_specs_fn.is_valid():
		var preview_road:Dictionary={"id":saved.id,"lanes":saved.lanes,"points":saved.points,"path_tangents":saved.tangents}
		var extras:Array=pair_specs_fn.call(preview_road)
		for spec in extras:
			if stage.data.extra.size()>=500 or stage.data.serial>=10000000:
				return _fail("limit")
			added_ids.append(stage.add_link(spec))
	var result=commit(validate)
	if result.ok:
		result.id=saved.id
		if not added_ids.is_empty():result.paired_ids=added_ids
	return result


## Only for the explicit whole-layout command, never for ordinary changes.
func replace_document() -> Dictionary:
	if _live.has_meta(&"ramp_commit"):return _fail("busy")
	if not _current():return _fail("stale")
	if not Book.valid(stage.data) or not stage.data.extra.is_empty() or not stage.data.edits.is_empty():
		return _fail("template")
	_live.checkpoint()
	_live.data=stage.data.duplicate(true)
	_done=true
	return {"ok":true,"changed":true}


func commit(validate := Callable()) -> Dictionary:
	var result := _prepare()
	if not result.ok:
		return result
	result.changed = result.data!=_before
	if result.changed:
		if validate.is_valid():
			var gate: Dictionary = validate.call(result)
			if not gate.ok: return gate
			if not _current(): return _fail("stale")
		_live.checkpoint()
		_live.data = result.data
	result.erase("data")
	_done = true
	return result


## Call before opening a file for WRITE. Validate the exact bytes to write,
## including the editor's 8 MiB limit. Failure never returns a payload.
static func encode(book) -> Dictionary:
	return encode_sliced.call(book,null)


static func encode_sliced(book, slice) -> Dictionary:
	if book.has_meta(&"ramp_commit"):
		return _fail("busy")
	if not Book.valid(book.data):
		return _fail("invalid")
	var text := JSON.stringify(book.data,"  ",true,true)
	if text.to_utf8_buffer().size()>MAX_BYTES:
		return _fail("size")
	var decoded = JSON.parse_string(text)
	if not Book.valid(decoded):
		return _fail("reload")
	decoded.params.lanes = int(decoded.params.lanes)
	decoded.serial = int(decoded.serial)
	var result := await _probe_sliced(decoded,null,{},{},slice)
	if not result.ok:
		return result
	var ids := {}
	for road in result.preview:
		if slice!=null and slice.due("encode_compare",1400):
			await slice.resume
			if slice.cancelled:return _fail("stale")
		ids[road.id] = true
	for road in book.roads:
		if slice!=null and slice.due("encode_compare",1400):
			await slice.resume
			if slice.cancelled:return _fail("stale")
		if not ids.has(road.id):
			return _fail("lost",road.id)
	for i in result.preview.size():
		if slice!=null and slice.due("encode_compare",1400):
			await slice.resume
			if slice.cancelled:return _fail("stale")
		var road: Dictionary = result.preview[i]
		# Compare the two live views exactly. JSON can decode a legacy station
		# such as t=1 as a float. Apply the station rule only at that boundary.
		if i>=book.roads.size() or book.by_id.get(road.id,{})!=book.roads[i] or not _matches_cache(road,book.roads[i]):
			return _fail("cache",road.id)
	return {"ok":true,"text":text}


static func _matches_cache(decoded: Dictionary, live: Dictionary) -> bool:
	if decoded==live:return true
	var normalized=decoded.duplicate()
	for key in ["source_t","target_t"]:
		if decoded.has(key) and live.has(key) and (live[key] is float or live[key] is int) and absf(decoded[key]-live[key])<=1e-13:
			normalized[key]=live[key]
	return normalized==live
