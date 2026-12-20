extends RefCounted
## A single, reviewable profile change. Do not publish a flattened crossing
## or extrapolate this one-road check to a group of dependent roads.
const Guard=preload("res://core/road_guard.gd")
const Lang=preload("res://core/i18n.gd")
var _tx
var _revision:=[]
var candidate:={}
var before:=0.0
var after:=0.0
var displacement:=0.0

static func _stamp(app)->Array:
	return [app.network.revision,app.road_view.support_revision,app.terrain.height_revision]

static func _reject(zh:String,en:String)->Dictionary:
	return {"ok":false,"correction":Lang.tr_text(zh,en)}

func preview(app,issue:Dictionary)->Dictionary:
	_tx=null
	candidate={}
	displacement=0.0
	var id=issue.get("id","")
	if issue.get("code")!="grade" or not app.book.by_id.has(id) or issue not in app.report.issues:
		return {"ok":false,"code":"stale"}
	var old=app.book.by_id[id]
	before=issue.grade_percent
	if old.role!="custom" or old.has("fork_side") or old.has("tail_v"):
		return _reject("此段有固定接头，请调整相邻标高或延长坡道。","Fixed joint. Adjust the adjoining height or extend the approach.")
	var allowed=Guard.Legacy.capability(app.book,id,"grade")
	if not allowed.ok:return allowed
	var tx=Guard.new(app.book)
	for spec in tx.stage.data.extra:
		if spec.id!=id:continue
		if spec.has("parallel") or spec.has("fork"):
			return _reject("请先调整跟随的主路。","Adjust the parent road first.")
		spec.erase("grade_override")
		break
	tx.stage.edit(id).grade=true
	var plan=tx.check()
	if not plan.ok:return plan
	if plan.preview.size()!=1 or plan.preview[0].id!=id:
		return _reject("会改变相连道路，请在接头处手动调高。","Other roads would move. Adjust the joint height manually.")
	var road=plan.preview[0]
	var pts=road.points
	# The evaluated Hermite endpoint can differ from a zero-height control
	# by a few femtometres. Do not alter the actual stored endpoint.
	var same=pts.size()==old.points.size() and pts[0].distance_to(old.points[0])<1e-8 and pts[-1].distance_to(old.points[-1])<1e-8
	if same:
		for i in pts.size():
			var delta=pts[i]-old.points[i]
			if Vector2(delta.x,delta.z).length()>0.0001:
				same=false
				break
			displacement=maxf(displacement,absf(delta.y))
	if not same:return _reject("匀坡会移动原线，请手动修改标高。","Levelling would move the path. Edit the heights manually.")
	var result=_audit(app,road)
	if not result.ok:return result
	after=result.grade
	candidate=road.duplicate(true)
	_revision=_stamp(app)
	_tx=tx
	return result

func _audit(app,road):
	var result=app.junction.link.evaluate(app,road,false,true)
	if result.get("code")=="grade":
		var msg=_reject("两端不变仍需 %.1f%%，请延长道路或减小高差。","Fixed ends still need %.1f%%. Extend the road or reduce the rise.")
		msg.correction=msg.correction%result.issue.grade_percent
		return msg
	if not result.ok:result.correction=app.junction.link.describe(result)
	return result

func _validate(change,app)->Dictionary:
	if _revision!=_stamp(app) or change.preview.size()!=1 or change.preview[0]!=candidate:
		return {"ok":false,"code":"stale"}
	return _audit(app,change.preview[0])

func confirm(app)->Dictionary:
	if _tx==null:return {"ok":false,"code":"stale"}
	var tx=_tx
	_tx=null
	return tx.commit(_validate.bind(app))
