extends RefCounted
## The checked document stays live throughout a visual trim preview.
const Roads=preload("res://view/roads.gd")
const Repair=preload("res://core/sibling_repair.gd")
const Sweep=preload("res://core/lane_envelope.gd")
const Lang=preload("res://core/i18n.gd")
const MODELS=["car","bus","truck"]
var ui
var app
var preview
var grade
var tail=preload("res://ui/tail_review.gd").new()
var repair
var epoch:=0
var ticket:={}
var sweep:=Sweep.new()
var results:=[]
var target:=""
var number:=0
var blocked:={}
var focus
var span

func setup(owner):
	ui=owner
	app=ui.app
	tail.setup(owner)

func reset():
	epoch+=1
	stop_query()
	if active():finish(false)

func active()->bool:
	return preview!=null or grade!=null or tail.active()

func stop_query():
	if not ticket.is_empty():sweep.cancel()
	target=""
	ticket={}
	results.clear()

func check():
	stop_query()
	if not app.book.by_id.has(app.selected):return
	target=app.selected
	number=ui._visible_lane()
	blocked={}
	for road in app.book.data.get("passage",{}).get("blocked",[]):blocked[road]=true
	ui.page="sweep"
	ui.fold=false
	if sweep.current(app.road_view):next()
	else:ticket=sweep.begin_refresh(app.road_view,epoch)

func is_branch(rd):
	return rd.lanes==1 and (rd.get("source_lane",0)>0 or rd.get("target_lane",0)>0)

func next():
	var rd=app.book.by_id[target]
	var model=MODELS[results.size()]
	if is_branch(rd):
		ticket=sweep.begin_branch(app.road_view,epoch,target,model,blocked)
	else:
		ticket=sweep.begin_lane(app.road_view,epoch,target,number,model,0.0,1.0,blocked)

func step():
	if tail.active():return tail.step()
	if target=="":return
	if not ui.visible or ui.page!="sweep" or target!=app.selected or number!=ui._visible_lane():
		stop_query()
		return
	if ticket.is_empty():return
	if not ticket.done:ticket=sweep.advance(ticket.ticket,app.road_view,epoch,4000)
	if not ticket.done:return
	if ticket.code=="indexed":
		next()
		return
	results.append(ticket)
	ticket={}
	if results.size()<MODELS.size() and sweep.current(app.road_view):next()
	ui.sync()

func content():
	if tail.active():return tail.content()
	var inner=ui.inner
	if grade!=null:
		ui._label(inner,ui.t("匀坡预览","Grade preview"),ui.ACC,17)
		ui._label(inner,grade.candidate.name)
		ui._label(inner,ui.t("最大纵坡 %.2f%% → %.2f%%","Peak grade %.2f%% → %.2f%%")%[grade.before,grade.after],ui.ACC)
		ui._label(inner,ui.t("最大升降 %.2f m","Max height change %.2f m")%grade.displacement)
		var chart=Control.new()
		chart.custom_minimum_size=Vector2(0,50)
		chart.mouse_filter=Control.MOUSE_FILTER_IGNORE
		chart.draw.connect(_profile.bind(chart))
		inner.add_child(chart)
		ui._label(inner,ui.t("橙色原路 · 绿色预览","Orange original · Green preview"))
		ui._label(inner,ui.t("两端与平面走向不变，沿里程均匀过渡。","Both ends and the horizontal path stay fixed. Grade is constant along the road."))
		return
	if preview!=null:
		ui._label(inner,ui.t("接头裁切预览","Trim preview"),ui.ACC,17)
		ui._label(inner,ui.t("只裁两侧重叠面，保留原线形。确认后可撤销。","Trim the overlapping surfaces. Both paths stay fixed. Undo is available."))
		return
	if target.is_empty() or target!=app.selected:
		ui._label(inner,ui.t("请重新点选道路","Select the road again."))
		return
	var rd=app.book.by_id[target]
	var title=target+ui.t(" · 第 %d 道"," · Lane %d")%number
	if is_branch(rd):
		if rd.get("source_lane",0)>0:title="%s · %d → "%[rd.source,rd.source_lane]+title
		if rd.get("target_lane",0)>0:title+=" → %s · %d"%[rd.target,rd.target_lane]
	ui._label(inner,title,ui.ACC,16)
	var labels=[ui.t("轿车","Car"),ui.t("巴士","Bus"),ui.t("货车","Truck")]
	for i in results.size():
		var row=results[i]
		var ok=row.verified and row.ok
		var message=ui.t("通过","Clear") if ok else ui.t("待复核","Review required")
		if not ok and row.has("zh") and row.has("en"):message=Lang.tr_text(row.zh,row.en)
		var near=row.get("nearest",{})
		if not near.is_empty():message+="  %.2f m"%near.gap
		ui._label(inner,labels[i]+"   "+message,ui.ACC if ok else ui.GOLD)
	if not ticket.is_empty():ui._label(inner,ui.t("正在核对车道与护栏…","Checking lanes and barriers…"))
	ui._label(inner,ui.t("数值为附近最小侧距。纵坡和净空请另看冲突检查。","Nearest side gap shown. Check grades and vertical clearance separately."))
	for issue in app.report.issues:
		if target in [issue.id,issue.get("other","")]:ui._label(inner,issue.text,ui.GOLD)

func describe(issue):
	var d=issue.detail
	ui._label(ui.inner,Lang.tr_text(d.zh,d.en)+"  %s · %.1f m"%[d.id,d.station],ui.GOLD)

func begin(issue):
	if ui._pending() or preview!=null:return
	stop_query()
	repair=Repair.new()
	var proposal=repair.preview(app.book,[issue.id,issue.other],app.terrain)
	if not proposal.ok:
		var msg=ui.t("无法安全裁切。请改选车道或调整线形。","Cannot trim safely. Change lane or edit the curve.")
		if proposal.code=="shape_change":msg=ui.t("裁切会移动原线形，已拒绝。","Trim would move the original path. No changes made.")
		ui.toast(msg,true)
		repair=null
		return
	preview=Roads.new()
	preview.terrain=Repair.Audit.Supports.probe(app.terrain)
	preview.rebuild(repair._guard.stage.roads)
	app.add_child(preview)
	app.road_view.visible=false
	focus=app.site.focus
	span=app.site.span
	app.site.focus=issue.pos
	app.site.span=85.0
	app.site.update_camera()
	ui.page="trim"
	ui.fold=false

func _profile(chart):
	if grade==null:return
	var line=grade.candidate.points
	var old=app.book.by_id[grade.candidate.id].points
	var distance=PackedFloat64Array([0.0])
	var low=old[0].y
	var high=low
	for i in line.size():
		low=minf(low,minf(old[i].y,line[i].y))
		high=maxf(high,maxf(old[i].y,line[i].y))
		if i>0:
			var d=line[i]-line[i-1]
			distance.append(distance[-1]+Vector2(d.x,d.z).length())
	var chart_size=chart.size-Vector2(12,10)
	for layer in [old,line]:
		var points=PackedVector2Array()
		for i in line.size():
			var pos=Vector2(distance[i]/maxf(0.001,distance[-1]),(high-layer[i].y)/maxf(0.001,high-low))
			points.append(Vector2(6,5)+pos*chart_size)
		chart.draw_polyline(points,ui.GOLD if layer==old else ui.ACC,2.5,true)

func begin_grade(issue):
	if ui._pending() or active():return
	var plan=preload("res://core/grade_repair.gd").new()
	var result=plan.preview(app,issue)
	if not result.ok:
		ui.toast(app.Guard.message(result),true)
		return
	stop_query()
	grade=plan
	focus=app.site.focus
	span=app.site.span
	app.site.fit([app.book.by_id[issue.id],plan.candidate],app.site.pitch,app.site.yaw)
	app.road_view.preview(plan.candidate)
	ui.set_curve_preview(plan.candidate.points)
	ui.page="grade_preview"
	ui.fold=false

func finish(accept):
	if tail.active():
		if accept:tail.confirm()
		else:tail.cancel()
		return
	if grade!=null:
		var plan=grade
		grade=null
		ui.page="check"
		ui.set_curve_preview(PackedVector3Array())
		app.road_view.preview({})
		app.site.focus=focus
		app.site.span=span
		app.site.update_camera()
		if accept and app.accepted(plan.confirm(app)):
			ui.page=""
			app.selected=plan.candidate.id
			app.pick_anchor={}
			app.multi=[]
			ui.picks=[]
			app.rebuild()
			ui.toast(ui.t("已匀坡，可撤销","Grade adjusted. Undo available."))
		return
	if preview==null:return
	preview.free()
	preview=null
	app.road_view.visible=true
	ui.page=""
	app.site.focus=focus
	app.site.span=span
	app.site.update_camera()
	var outcome=repair.confirm(accept)
	repair=null
	if not accept:return
	if not outcome.ok:
		ui.toast(ui.t("预览已过期，请重新检查。","Preview expired. Check again."),true)
		return
	app.rebuild()
	ui.toast(ui.t("已裁切两处接头，可撤销","Both junctions trimmed. Undo available."))

func press(id):
	if active():
		if id in ["back","cancel","ok"]:finish(id=="ok")
		return true
	if id=="ok" and not ui._modal() and tail.eligible():
		tail.begin()
		return true
	if id.begins_with("grade_"):
		var i=int(id.trim_prefix("grade_"))
		if i>=0 and i<app.report.issues.size():begin_grade(app.report.issues[i])
		return true
	if id=="inspect_lane":
		check()
		return true
	if id.begins_with("trim_"):
		var i=int(id.trim_prefix("trim_"))
		if i>=0 and i<app.report.issues.size():begin(app.report.issues[i])
		return true
	return false
