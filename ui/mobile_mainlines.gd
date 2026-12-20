extends RefCounted
## A repeatable two-way pen. A tap or drag always projects onto one plane.
## Only committing a finished pair touches the blueprint or its history.
const Guard=preload("res://core/road_guard.gd")
var ports=preload("res://ui/mobile_ports.gd").new()
var ui
var app
var active:=false
var lanes:=2
var gap:=3.0
var left:=true
var level:=0.0
var upper:=9.0
var align:=true
var reference:=Vector3.ZERO
var previous:={}
var dragging:={}
var preview:=[]
var axis:=""
var angle:=0.0
var finger:=Vector2.ZERO
var valid:=false
var heading_until:=0

func setup(owner):
	ui=owner
	app=ui.app
	ports.setup(owner)

func _enter():
	level=0.0
	previous={"copies":app.tools.copies,"gap":app.tools.gap,"left":app.on_left,
		"alternate":app.alternating,"snap":ui.snap}
	active=true
	_reset_pen()

func _reset_pen():
	heading_until=0
	app.set_mode("draw")
	app.pairing=true
	app.alternating=true
	app.on_left=left
	app.tools.copies=2
	app.tools.gap=gap
	app.pen.lanes=lanes
	app.pen.y=level
	ui.page=""
	ui.return_page=""
	ui.fold=false
	ui.picks=[]
	ui.note.hide()
	ui._clear()
	_reference()

func _leave():
	heading_until=0
	active=false
	app.tools.copies=previous.copies
	app.tools.gap=previous.gap
	app.on_left=previous.left
	app.alternating=previous.alternate
	ui.snap=previous.snap
	app.set_mode("select")
	ui.page=""
	ui.return_page=""
	ui.fold=false
	ui._clear()

func _reference():
	reference=Vector3.ZERO
	# Only on mode entry or a completed history change. Never pick a host
	# at either endpoint, including when another layer lies under a finger.
	var items=app.book.data.extra
	for i in range(items.size()-1,-1,-1):
		var spec=items[i]
		if not spec.has("parallel") or not spec.get("reverse",false):continue
		if not app.book.by_id.has(spec.id) or not app.book.by_id.has(spec.parallel):continue
		var line=app.book.by_id[spec.parallel].points
		var delta:Vector3=line[-1]-line[0]
		delta.y=0
		if delta.length()>0.1:
			reference=delta.normalized()
			break

func _free(pos:Vector2)->Dictionary:
	var p=ui._free_at(pos,level)
	p.y=level
	return p

func _point(p:Dictionary)->Vector3:
	return Vector3(p.x,level,p.z)

func _screen(p:Vector3)->Vector2:
	return app.site.cam.unproject_position(p)

func tap(pos:Vector2):
	ui.note.hide()
	if app.first.is_empty():
		app.first=_free(pos)
		ui.sync()
		return
	_target(pos)
	_finish()

func start_drag(pos:Vector2)->bool:
	ui.note.hide()
	dragging={"anchor":app.first.duplicate()}
	if app.first.is_empty():app.first=_free(pos)
	return true

func drag(pos:Vector2):
	_target(pos)
	ui.redraw()

func end_drag(cancelled:bool):
	if dragging.is_empty():return
	var prior=dragging.anchor
	if cancelled or not valid:
		app.first=prior
		_clear_end()
		if not cancelled:_short()
		ui.sync()
	else:
		dragging={}
		_finish()

func _short():
	ui.toast(ui.t("两端至少 10 米。太近请放大。","Allow 10 m. Zoom in for short roads."),true)

func _target(pos:Vector2):
	finger=pos
	var start=_point(app.first)
	var end=_free(pos)
	var v=_point(end)-start
	var d=reference if not reference.is_zero_approx() else Vector3.RIGHT
	axis=""
	# Match the final position in world space. Limit both the angle and
	# the screen correction to keep short and very long strokes predictable.
	if align and v.length()>=10:
		for vector in [d,d.cross(Vector3.UP)]:
			var projected=v.project(vector)
			if projected.length()>=10 and projected.length()/v.length()>=cos(deg_to_rad(5)) and _screen(start+projected).distance_to(pos)<=12:
				end.x=start.x+projected.x
				end.z=start.z+projected.z
				axis="parallel" if vector==d else "normal"
				v=projected
				break
	angle=rad_to_deg(atan2(v.z,v.x))
	valid=app._separated(app.first,end) and _screen(start).distance_to(pos)>=24
	app.last=end
	refresh()

func refresh():
	preview=[]
	if valid and not app.last.is_empty():
		var road=app.book.make_custom(app.link_spec(app.last))
		preview=[road]+app.parallels(road,false)
		app.road_view.preview_network(preview)
	else:app.road_view.preview({})
	ui.redraw()

func _clear_end():
	dragging={}
	app.last={}
	valid=false
	axis=""
	refresh()

func _finish():
	if not valid:
		_clear_end()
		_short()
		ui.sync()
		return
	var guard=Guard.new(app.book)
	var stage=guard.stage
	stage.add_link(app.link_spec(app.last))
	var road=stage.make_custom(stage.data.extra[-1])
	var parallel=app.parallels(road,true)
	if parallel.size()!=1 or not parallel[0].reverse:
		dragging={}
		ui.toast(ui.t("请重新选择双向主线","Choose the divided tool again."),true)
		ui.sync()
		return
	stage.add_link(parallel[0])
	var saved=guard.commit()
	if not saved.ok:
		dragging={}
		ui.toast(ui.t("建造失败，请检查位置与道路上限","Cannot build this pair. Check its position and the road limit."),true)
		ui.sync()
		return
	app.first={}
	_clear_end()
	heading_until=Time.get_ticks_msec()+1400
	app.rebuild()
	_reference()
	ui.sync()
	if app.report.get("mode")=="manual":
		ui.toast(ui.t("已保留原配对，请检查新增端口","Saved pairs kept. Review new ends."))

func _drop():
	app.first={}
	_clear_end()

func back()->bool:
	if not active or ui.page in ["menu","settings","help","view","number"]:return false
	if ui.page!="":ui.page=""
	elif not app.first.is_empty():_drop()
	else:_leave()
	return true

func press(id:String)->bool:
	if not active:
		if id!="mainlines":return ports.press(id)
		_enter()
		return true
	match id:
		"draw_settings":
			ui.page="" if ui.page==id else id
			ui.fold=false
		"ml_level":
			ui._set_value("y",upper if level==0 else 0.0)
		"ml_y_0","ml_y_9","ml_y_18","ml_y_27","ml_y_36":
			var target_y := float(id.trim_prefix("ml_y_"))
			ui._set_value("y",target_y)
			ui.page=""
			ui.fold=false
		"snap":align=not align
		"side":
			left=not left
			app.on_left=left
		"cancel":_drop()
		"ok":_leave()
		"check":
			if app.first.is_empty():
				_leave()
				ui.page="check"
		"undo","redo":
			if not app.first.is_empty():_drop()
			else:
				app.action(id)
				_reset_pen()
		_:return false
	return true

func setting(key:String,n:float):
	match key:
		"y":
			level=n
			if n>0:upper=n
			if not app.first.is_empty():app.first.y=level
		"penlanes":lanes=int(n)
		"gap":gap=n

func content():
	var row=ui._row()
	ui._button(row,"side",ui.t("对向在左","Oncoming left") if left else ui.t("对向在右","Oncoming right"),2)
	ui._label(ui.inner,ui.t("快捷层高（1F–5F）","Quick levels (1F–5F)"),ui.ACC,13)
	for group in [[0,9,18],[27,36]]:
		var floors=ui._row()
		for h in group:
			var b=ui._button(floors,"ml_y_"+str(h),str(h)+"m",2 if is_equal_approx(level,float(h)) else 0)
			b.add_theme_font_size_override("font_size",13)
			b.accessibility_name=ui.t("层高 %d 米","Level %d m")%h
	ui._step("penlanes",ui.t("单向车道","Each way"),str(lanes))
	ui._step("gap",ui.t("路缘间距","Edge gap"),"%.1f m"%gap)
	ui._step("y",ui.t("整组标高","Elevation"),"%.1f m"%level)
	ui._label(ui.inner,ui.t("双指移图。交叉不接道。","Two fingers to move. Crossings stay separate."),ui.MUTED,13)

func floating(l,t,r,b):
	ui._cluster([["menu",ui.t("工坊","Menu")],["view",ui.t("视图","View")]],Vector2(l,t))
	var top=[]
	if app.first.is_empty() and not app.book.roads.is_empty():
		top.append(["check",ui.t("结束并检查出入口","Finish and check ports"),ui.t("检查","Check"),"alert" if app.report.issues.size() else ""])
	top.append(["snap",ui.t("只吸附方向","Snap direction only"),ui.t("对齐","Align"),"active" if align else ""])
	ui._cluster(top,Vector2(r,t),true)
	var history=[["back",ui.t("返回","Back")]]
	if not app.first.is_empty() or (not app.book.roads.is_empty() and not app.book.past.is_empty()):history.append(["undo",ui.t("撤回","Undo")])
	if app.first.is_empty() and not app.book.future.is_empty():history.append(["redo",ui.t("重做","Redo")])
	ui._cluster(history,Vector2(l,b))
	var actions=[["draw_settings",ui.t("主线设置","Mainline settings"),ui.t("主线","Mainline")],
		["ml_level",ui.t("切换层高","Switch levels"),"%.1f m"%level,"active"],
		["elev_pop",ui.t("选层高","Pick level"),"","active" if ui.popover=="elev" else ""]]
	if app.first.is_empty():actions.append(["ok",ui.t("结束画主线","Finish drawing"),ui.t("完成","Done"),"primary"])
	else:actions.append(["cancel",ui.t("取消起点","Cancel start"),ui.t("取消","Cancel")])
	ui._cluster(actions,Vector2(r,b),true)
	if ui.popover=="elev":
		var chips:Array=[]
		for h in [0,9,18,27,36]:
			chips.append(["el_"+str(h),str(h)+"m",str(h)+"m","active" if is_equal_approx(level,float(h)) else "",false])
		ui._mini_bar(chips,r,b-ui.H-3,10)

func _arrows(g,line,color):
	var distance=_screen(line[0]).distance_to(_screen(line[-1]))
	for f in [0.29,0.72] if distance>138 else [0.5]:
		var i=roundi((line.size()-1)*f)
		var at=_screen(line[i])
		var dir=_screen(line[maxi(i-1,0)]).direction_to(_screen(line[mini(i+1,line.size()-1)]))
		if g._open(Rect2(at-Vector2.ONE*9,Vector2.ONE*18)):g._arrow(at-dir*20,dir,color)

func expire_hint():
	if heading_until>0 and Time.get_ticks_msec()>=heading_until:
		heading_until=0
		ui.redraw()

func draw(g):
	var text=ui.t("双向各 %d 道 · 间距 %.1f m","%d each way · gap %.1f m")%[lanes,gap]
	if not app.first.is_empty():
		g._dot(_point(app.first),g.MINT,6)
		if not app.last.is_empty():
			var end=_point(app.last)
			g.target_px=_screen(end)
			g.target_axis=_screen(_point(app.first)).direction_to(g.target_px)
			if valid:
				if axis!="":
					g._line(_screen(_point(app.first))-g.target_axis*32,g.target_px+g.target_axis*48,g.GOLD)
				for i in preview.size():
					g._trace(preview[i].points)
					_arrows(g,preview[i].points,g.GOLD if i else g.MINT)
				var kind=""
				if axis!="":
					kind=ui.t("垂直","Perp.") if axis=="normal" else ui.t("平行","Parallel")
					if reference.is_zero_approx():kind=ui.t("对齐","Aligned")
				text="%s %.1f°  ·  %d×2  ·  "%[kind,angle,lanes]+ui.t("间距 %.1f m","gap %.1f m")%gap
			else:text=ui.t("再拉远一些","Drag farther")
			g._dot(end,g.GOLD if valid else g.WARN,7)
			g._detail(finger,g.GOLD if valid else g.WARN)
		else:text=ui.t("点终点","Tap end")+"  ·  "+text
	else:
		var prefix="%.1f°"%angle if heading_until>0 else ui.t("拖画或点两端","Drag or tap ends")
		text=prefix+"  ·  "+text
		for i in mini(4,app.book.roads.size()):
			var road=app.book.roads[-1-i]
			if road.role=="custom":_arrows(g,road.points,g.MINT if i%2 else g.GOLD)
	g.caption=text
	g._label()
