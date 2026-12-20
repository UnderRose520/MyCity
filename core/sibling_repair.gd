extends RefCounted
## Explicit, opt-in trim of an existing pair. Never run this on load.
const Guard=preload("res://core/road_guard.gd")
const Inspect=preload("res://core/inspect.gd")
const Roads=preload("res://view/roads.gd")
const Env=preload("res://core/lane_envelope.gd")
const Audit=preload("res://core/ramp_clearance.gd")
const Edge=preload("res://core/sibling_mouth.gd")

var _guard
var _plan:={}
var _terrain
var _revision:=-1


func preview(book,ids: Array,terrain=null) -> Dictionary:
	_guard=null
	if ids.size()!=2 or ids[0]==ids[1]: return {"ok":false,"code":"pair"}
	if book.has_meta(&"ramp_commit"): return {"ok":false,"code":"busy"}
	var guard:=Guard.new(book)
	var b=guard.stage
	var found:=0
	for spec in b.data.extra:
		if spec.id not in ids: continue
		if not spec.has("path") or spec.has("mouth_v") or spec.lanes!=1 or not spec.b.id.is_empty() or spec.a.id.is_empty() or spec.a.lane<1:
			return {"ok":false,"code":"unsupported","id":spec.id}
		spec.mouth_v=2
		spec.a.lane_frame=1
		found+=1
	if found!=2: return {"ok":false,"code":"missing"}
	var valid:=guard.check()
	if not valid.ok: return valid
	b.generate()
	for rd in book.roads:
		if not b.by_id.has(rd.id) or rd.points!=b.by_id[rd.id].points:
			return {"ok":false,"code":"shape_change","id":rd.id}
	var a: Dictionary=b.by_id[ids[0]]
	var host: Dictionary=b.by_id.get(a.source,{})
	if not host.is_empty() and (a.source!=b.by_id[ids[1]].source or host.has("fork_side")): return {"ok":false,"code":"unverified_pair"}
	if not Edge.separated(a,0,b.by_id[ids[1]],0,host): return {"ok":false,"code":"unverified_pair"}
	var report:=Inspect.analyze(b.roads,b.data.get("passage",{}))
	for issue in report.issues:
		if issue.id in ids or issue.get("other") in ids: return {"ok":false,"code":"conflict","issue":issue}
	var view:=Roads.new()
	view.terrain=Audit.Supports.probe(terrain) if terrain is Audit.Supports.Terrain else terrain
	view.rebuild(b.roads)
	var result:=_check(b,ids,host,view)
	view.free()
	if result.ok:
		_guard=guard
		_plan=b.data.duplicate(true)
		_terrain=terrain
		_revision=Audit.Supports.terrain_version(terrain)
		result.preview=_plan.duplicate(true)
	return result


static func _check(b,ids: Array,host: Dictionary,view) -> Dictionary:
	var index:=Env.new()
	if not index.refresh(view): return {"ok":false,"code":"stale_rails"}
	var audit:=Audit.new()
	audit.rebuild(b.roads,view.terrain)
	for id in ids:
		var gap:=audit.check_affected(b.by_id[id],view.support_snapshot())
		if not gap.clear: return {"ok":false,"code":"clearance","result":gap}
	var blocked:={}
	for road in b.data.get("passage",{}).get("blocked",[]): blocked[road]=true
	for id in ids:
		for model in ["car","truck","bus"]:
			var result:=index.branch(id,model,blocked)
			if not result.ok or not result.verified: return {"ok":false,"code":"lane_review","result":result}
	for id in ids+[host.id]:
		for lane in range(1,b.by_id[id].lanes+1):
			for model in ["car","truck","bus"]:
				var result:=index.lane(id,lane,model,0.0,1.0,blocked)
				if not result.ok: return {"ok":false,"code":"lane_review","result":result}
	return {"ok":true,"code":"confirm_trim"}


func confirm(accepted: bool) -> Dictionary:
	var guard=_guard
	_guard=null
	if not accepted: return {"ok":false,"code":"cancelled"}
	if guard==null or guard.stage.data!=_plan or _revision!=Audit.Supports.terrain_version(_terrain):
		return {"ok":false,"code":"stale"}
	if guard._live.has_meta(&"ramp_commit"): return {"ok":false,"code":"busy"}
	return guard.commit()
