extends RefCounted
## A height proposal is separate from the editable gesture until confirmed.
const Suggest=preload("res://core/tail_grade.gd")
const Guard=preload("res://core/road_guard.gd")
const Audit=preload("res://core/ramp_clearance.gd")
const Lang=preload("res://core/i18n.gd")
var tool=Suggest.new()
var ui
var app
var state:={}
var revision:=0
var stamp:=[]
var saved:={}
var candidate:={}
var transaction

func setup(owner):
	ui=owner
	app=owner.app

func active()->bool:
	return not state.is_empty()

func prompt()->String:
	return ui.t("坡度过陡，点「建议」调整终点标高","Steep grade. Tap Review to adjust end height.")

func eligible()->bool:
	if app.mode!="draw" or app.pairing:return false
	if ui.curve.active():
		var c=ui.curve
		return c.editing=="" and c.draft.knots.size()>=2 and c.bindings.get(0,{}).has("tail_v") \
			and not c._finish_bound() and c.result.get("code")=="grade_limit" and c.mode!="arc" \
			and (c.mode!="three" or c.draft.knots.size()>=3)
	return app.first.has("tail_v") and app.last.get("id",null)=="" and ui.tail_error.get("code")=="grade_limit"

func _input():
	return ui.curve.draft if ui.curve.active() else app.link_spec(app.last)

func _stamp():
	return [app.network.revision,app.road_view.support_revision,app.terrain.height_revision,
		app.book.data.serial,app.book.data.get("passage",{}),app.pen,ui.curve.active(),ui.flow.seed]

func begin():
	if not eligible() or active():return
	revision+=1
	stamp=_stamp().duplicate(true)
	saved={"page":ui.page,"fold":ui.fold,"focus":app.site.focus,"span":app.site.span,
		"pitch":app.site.pitch,"yaw":app.site.yaw,
		"scroll":ui.scroll.scroll_vertical if ui.scroll else 0}
	state=tool.begin(app.book,_input(),revision)
	if state.done:
		_failed(state)
		return
	ui.page="tail_review"
	ui.fold=false
	ui.lane_key=""
	app.road_view.preview({})

func _failed(result):
	var message=Guard.message(result)
	match result.get("code",""):
		"fixed_grade","fixed_span":
			message=Lang.tr_text("固定段已达 %.2f%%，请加长或调整前段坡度。","Fixed grade %.2f%%. Extend or adjust the previous span.")%result.actual
		"search_limit":
			message=Lang.tr_text("未找到合适标高，请拉长道路或减小弯曲。","No height found. Try a longer or gentler curve.")
			if not result.get("blocker",{}).is_empty():message=Guard.message(result.blocker)
	cancel()
	ui.toast(message,true)

func _check(road):
	var report=app.audit.probe_link(road)
	for issue in report.issues:
		return {"ok":false,"code":issue.get("code","joint"),"correction":issue.text}
	if app.junction.clearance==null:
		app.junction.clearance=Audit.new()
		app.junction.clearance.rebuild(app.book.roads,app.terrain)
	var snap=app.road_view.preview_supports(road)
	var gap=app.junction.clearance.check_affected(road,snap)
	if not gap.clear or not gap.supports_verified:
		var why=Lang.tr_text("无法核验支撑，请调整落点。","Support check incomplete. Move the end.")
		if not gap.issues.is_empty():
			var hit=gap.issues[0]
			why=app.junction.link.describe({"id":hit.id,"other":hit.other,"station":hit.station,
				"issue":hit,"code":"beam" if hit.support=="" else "support"})
		return {"ok":false,"code":"clearance","correction":why}
	return {"ok":true}

func step():
	if not active():return
	if not eligible() or _stamp()!=stamp:
		_failed({"code":"stale"})
		ui.sync()
		return
	if state.done:return
	state=tool.advance(state.ticket,app.book,revision,2500)
	if not state.done:return
	if state.ok:
		var spec=_input()._spec() if ui.curve.active() else _input()
		spec.b.y=state.to_y
		if spec.has("path"):spec.path.knots[-1].y=state.to_y
		transaction=Guard.new(app.book)
		transaction.stage.add_link(spec)
		var checked=transaction.check()
		if not checked.ok:state=checked
		elif checked.preview.size()!=1 or checked.preview[0].points!=state.points:state={"ok":false,"code":"stale"}
		else:
			candidate=checked.preview[0].duplicate(true)
			var verdict=_check(candidate)
			if not verdict.ok:state=verdict
	if not state.ok:_failed(state)
	else:
		app.road_view.preview(candidate)
		app.site.fit([candidate],app.site.pitch,app.site.yaw)
	ui.sync()

func content():
	ui._label(ui.inner,ui.t("续画标高建议","Suggested end height"),ui.ACC,17)
	if candidate.is_empty():
		ui._label(ui.inner,ui.t("正在检查坡度和接缝…","Checking grade and joints…"))
		return
	ui._label(ui.inner,ui.t("终点 %.2f → %.2f m","End %.2f → %.2f m")%[state.from_y,state.to_y],ui.ACC)
	ui._label(ui.inner,ui.t("升降量 %+.2f m","Change %+.2f m")%state.delta_y)
	ui._label(ui.inner,ui.t("最大纵坡 %.2f%% → %.2f%%","Peak grade %.2f%% → %.2f%%")%[state.original_peak,state.peak])
	ui._label(ui.inner,ui.t("只改终点标高。走向与起坡不变，已检查接缝和净空。","Only the end height changes. Path and starting grade stay fixed. Joints and clearance checked."))

func _validate(change):
	if stamp!=_stamp() or change.preview.size()!=1 or change.preview[0]!=candidate or not change.removed.is_empty():
		return {"ok":false,"code":"stale"}
	var check=app.junction.validate(change,app)
	return _check(change.preview[0]) if check.ok else check

func confirm():
	if not active() or candidate.is_empty():return
	if not eligible() or _stamp()!=stamp:
		_failed({"code":"stale"})
		return
	var accepted=tool.accept(state.ticket,app.book,_input(),revision)
	if not accepted.ok:
		_failed(accepted)
		return
	for key in ["from_y","to_y","delta_y","original_peak","peak"]:
		if accepted[key]!=state.get(key):
			_failed({"code":"stale"})
			return
	var spec=accepted.spec.duplicate(true)
	spec.id=candidate.id
	if spec!=transaction.stage.data.extra[-1] or accepted.points!=candidate.points:
		_failed({"code":"stale"})
		return
	var result=transaction.commit(_validate)
	if not result.ok:
		_failed(result)
		return
	var id=candidate.id
	var curve=ui.curve.active()
	cancel(false)
	ui.flow.record(id)
	app.rebuild()
	app.pen.y=app.book.by_id[id].points[-1].y
	if curve:ui.curve._again(id)
	else:ui.flow.ordinary(id)

func cancel(restore:=true):
	if not active():return
	tool.cancel()
	revision+=1
	state={}
	candidate={}
	transaction=null
	stamp=[]
	ui.page=saved.page
	ui.fold=saved.fold
	# The next sync must not replace the original offset with the review drawer's.
	ui.scroll=null
	ui.last_page=ui.page
	ui.scroll_value=saved.scroll
	app.site.focus=saved.focus
	app.site.span=saved.span
	app.site.pitch=saved.pitch
	app.site.yaw=saved.yaw
	app.site.update_camera()
	saved={}
	app.road_view.preview({})
	if restore:ui._preview()
