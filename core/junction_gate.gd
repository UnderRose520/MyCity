extends RefCounted
## Runs once on the guard's final candidate. No edits to the live document,
## its spatial index, the renderer or undo history are needed to reject it.
const Inspect = preload("res://core/inspect.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Lang = preload("res://core/i18n.gd")
var link=preload("res://core/link_check.gd").new()
var clearance
var last := {}

func changed(roads,dirty,full):
	link.reset()
	if full: clearance=null
	elif clearance!=null: clearance.update_local(roads,dirty)

func deny(code,why,problem):
	last={"ok":false,"code":code,"correction":why,"issue":problem}
	return last

func validate(change,app):
	last={}
	if app.mode=="link":
		if change.preview.size()!=1 or not change.removed.is_empty():
			return deny("stale",Lang.tr_text("请重新预览","Refresh the preview"),{})
		last=link.commit(app,change.preview[0])
		return last
	if change.preview.is_empty(): return {"ok":true}
	var local:Dictionary={}
	var edited:Dictionary={}
	var mouth=false
	var exits=false
	for road in change.preview:
		if road.role!="custom":continue
		edited[road.id]=road
		var points=road.points
		if points.size()<2:return {"ok":false,"code":"invalid"}
		var rect=Rect2(Vector2(points[0].x,points[0].z),Vector2.ZERO)
		for p in points:rect=rect.expand(Vector2(p.x,p.z))
		local.merge(app.index.ids_in_rect(rect.grow(32.0)))
		exits=exits or (road.get("source_lane",0)>0 and road.get("target","")=="" and road.lanes==1)
	if edited.is_empty():return {"ok":true}
	var subset=[]
	for id in local:
		if not edited.has(id) and app.book.by_id.has(id):
			subset.append(app.book.by_id[id])
	subset.append_array(edited.values())
	for road in subset:
		if not road.get("mouths",[]).is_empty():mouth=true
	if not exits and not mouth:return {"ok":true}
	var problems=Inspect.analyze(subset,change.data.get("passage",{})).issues
	for issue in problems:
		if not issue.has("detail") or not (edited.has(issue.id) or edited.has(issue.other)):continue
		if issue.detail.code=="uncut" and app.report.issues.any(func(old):
			return old.id==issue.id and old.get("other")==issue.other and old.get("detail",{}).get("code")=="uncut"):
			continue # A historical overlap remains visible until explicit repair.
		var d=issue.detail
		var text=Lang.tr_text(d.zh,d.en)
		return deny(d.code,"%s · %.1f m  "%[d.id,d.station]+text,issue)
	# Do not approve a multi-road edit against supports for a different map.
	# Render a private snapshot when an attached subtree changed together.
	var samples=edited.values().filter(func(rd):return not rd.get("mouths",[]).is_empty())
	if samples.is_empty():return {"ok":true}
	var view=app.road_view
	var index=clearance
	if edited.size()>1:
		var network=app.book.roads.filter(func(r):return not edited.has(r.id) and r.id not in change.removed)
		network.append_array(edited.values())
		view=preload("res://view/roads.gd").new()
		view.terrain=Audit.Supports.probe(app.terrain)
		view.rebuild(network)
		index=Audit.new()
		index.rebuild(network,view.terrain)
	elif index==null:
		clearance=Audit.new()
		clearance.rebuild(app.book.roads,app.terrain)
		index=clearance
	for rd in samples:
		var snap=view.preview_supports(rd) if view==app.road_view else view.support_snapshot()
		var gap=index.check_affected(rd,snap)
		if not gap.clear:
			if view!=app.road_view:view.free()
			var where=rd.id
			if not gap.issues.is_empty():
				var hit=gap.issues[0]
				where="%s / %s · %.1f m"%[hit.id,hit.other,hit.station]
			return deny("clearance",where+"  "+Lang.tr_text("请调整弯道，检查梁底和支撑净空。","Adjust the bend and check beam and pier clearances."),gap)
	if view!=app.road_view:view.free()
	return {"ok":true}
