extends RefCounted
## Ports are names for entry/exit pairs, not new graph edges.
const Ports=preload("res://core/custom_ports.gd")
const Guard=preload("res://core/road_guard.gd")
var ui
var app
var editing:=false
var pairs:=[]
var selected:=-1
var chains:={}
var choices:=[]
var focus:=""
var tags:=[]
var review:={}
var frame_on_open:=true

func setup(owner):
	ui=owner
	app=owner.app

func available()->bool:
	return app.book.data.kind=="empty" and app.report.has("ports") and (not app.book.roads.is_empty() or app.report.mode=="manual")

# Single, unrelated free roads remain reviewable from the drawer. Keep the
# thumb shortcut for divided, manually pinned or ambiguous approaches.
func shortcut()->bool:
	return available() and (app.report.mode=="manual" or not app.report.ports.is_empty() or app.report.problems.any(func(p):return p.code=="ambiguous_port"))

func showing()->bool:
	return ui.page in ["check","port_edit"] and not ui.fold and available()

var selected_route:={}
var target_id:=""

func reset_report():
	focus=""
	target_id=""
	selected_route={}
	frame_on_open=true

# Frame the external ends once when the drawer opens. Subsequent navigation
# is user-owned, including zooming in to separate close parallel decks.
func frame_ports():
	if not showing():
		frame_on_open=true
		return
	if not frame_on_open:return
	frame_on_open=false
	var site=app.site
	var bounds=ui.map_rect.grow(-35)
	if not bounds.has_area():return
	var limits=Rect2()
	var first=true
	for chain in app.audit.passage_snapshot().chains.values():
		for p in [chain.a,chain.b]:
			var pos=site.cam.unproject_position(p)
			limits=Rect2(pos,Vector2.ZERO) if first else limits.expand(pos)
			first=false
	if first or bounds.encloses(limits):return
	site.focus+=site.ground_at(limits.get_center())-site.ground_at(bounds.get_center())
	var ratio=limits.size/bounds.size
	site.span=clampf(site.span*maxf(1,ratio[ratio.max_axis_index()]),24,site.zoom_limit())
	site.update_camera()

func _config()->Dictionary:
	var cfg=app.book.data.get("passage",{})
	return cfg.duplicate(true) if Ports.valid(cfg) else {}

func _begin():
	var resolved=app.audit.passage_snapshot()
	chains=resolved.chains
	choices=chains.keys()
	choices.sort()
	if choices.size()<2 and app.report.mode!="manual":
		ui.toast(ui.t("至少需要两条开放的单向道路","Draw two open carriageways first."),true)
		return
	var by_entry={}
	var ids={}
	for p in app.report.ports:
		by_entry[p.entry]=p
		ids[p.id]=true
	pairs=[]
	for key in choices:
		var p=by_entry.get(key,{}).duplicate(true)
		if p.is_empty():
			var uid="p-"+key
			while ids.has(uid):uid+="-"
			ids[uid]=true
			p={"id":uid,"entry":key,"exit":"","entry_lane":0,"exit_lane":0}
		if not app.book.by_id.has(p.exit):p.exit=""
		pairs.append(p)
	selected=-1
	_review()
	editing=true
	ui.page="port_edit"
	ui.fold=false

func _end():
	editing=false
	selected=-1
	pairs=[]
	choices=[]
	chains={}
	ui.page="check"
	ui.fold=false

func _choose(key:String):
	var other=chains[key].exit
	var pair=pairs[selected]
	if pair.exit==other:
		selected=-1
		return
	if pair.entry==key:
		ui.toast(ui.t("这是同一条路的另一端，请选回程路","Choose a return road, not the far end."),true)
		return
	for p in pairs:
		if p.exit==other and p!=pair:
			p.exit=pair.exit
			p.exit_lane=pair.exit_lane
	pair.exit=other
	pair.exit_lane=0
	_review()
	selected=-1
	ui.scroll_value=0
	ui.last_page=""

func _issue()->String:
	if pairs.size()<2:return ui.t("道路不足，请先恢复自动配对","Too few roads. Restore auto pairing.")
	if pairs.size()%2:return ui.t("缺一条回程路，请补画或恢复自动","Add the missing return or restore Auto.")
	for p in pairs:
		if p.exit=="":return ui.t("为每个入口选同侧出口","Pick an exit on the same side for each entry.")
		if chains[p.entry].exit==p.exit:return ui.t("同一路段两端不能配成一个口","Choose the return road for each entry.")
	if not review.is_empty():return ui.t("请把标红入口与同侧回程出口配对","Pair red entries with same-side returns.")
	return ""

func _review():
	review=Ports.resolve(app.book.by_id,Ports.settings({"ports":pairs})).invalid

func _commit(auto:bool):
	var cfg=_config()
	if auto:cfg.erase("ports")
	else:
		var reason=_issue()
		if reason!="":
			ui.toast(reason,true)
			return
		cfg=Ports.settings({"ports":pairs},cfg)
	if not Ports.valid(cfg):
		ui.toast(ui.t("配对有重复，请重选","Duplicate pair. Choose again."),true)
		return
	var guard=Guard.new(app.book)
	if cfg.is_empty():guard.stage.data.erase("passage")
	else:guard.stage.data.passage=cfg
	var result=guard.commit()
	if not result.ok:
		ui.toast(ui.t("道路数据有误，配对未保存","Check the roads before applying."),true)
		return
	_end()
	if result.changed:app.rebuild()

func back()->bool:
	if not editing and ui.page=="check" and not focus.is_empty():
		_clear_selection()
		return true
	if not editing:return false
	if selected>=0:selected=-1
	else:_end()
	return true

func press(id:String)->bool:
	if id=="port_pairs":
		_begin()
		return true
	if id.begins_with("port_show_"):
		var p=app.report.ports[int(id.trim_prefix("port_show_"))]
		_clear_selection()
		focus=p.id
		return true
	if id=="port_all":
		_clear_selection()
		return true
	if id.begins_with("port_to_"):
		var to=app.report.ports[int(id.trim_prefix("port_to_"))]
		target_id=to.id
		selected_route=app.verifier.trace(focus+">"+target_id)
		ui.last_page=""
		return true
	if not editing:return false
	if id.begins_with("port_in_"):
		selected=int(id.trim_prefix("port_in_"))
		ui.last_page=""
	elif id.begins_with("port_out_"):_choose(choices[int(id.trim_prefix("port_out_"))])
	elif id=="ok":_commit(false)
	elif id=="port_auto":_commit(true)
	elif id=="cancel":_end()
	else:return false
	return true

func floating(l,t,r,b):
	ui._cluster([["back",ui.t("返回","Back")]],Vector2(l,b))
	ui._cluster([["port_auto",ui.t("恢复自动配对","Restore auto pairing"),ui.t("自动","Auto")]],Vector2(r,t),true)
	var actions=[["cancel",ui.t("取消","Cancel"),ui.t("取消","Cancel")]]
	if selected<0:actions.append(["ok",ui.t("应用","Apply"),ui.t("应用","Apply"),"primary" if _issue().is_empty() else ""])
	ui._cluster(actions,Vector2(r,b),true)

func _number(p)->String:
	return p.id.trim_prefix("p-")

func _compass(p)->String:
	var rd:Dictionary=app.book.by_id.get(p.entry,{})
	if rd.is_empty() or rd.points.size()<2:return ""
	var v:Vector3=rd.points[0]-rd.points[-1]
	var deg:=fposmod(rad_to_deg(atan2(v.z,v.x))+360.0,360.0)
	match posmod(roundi(deg/45.0),8):
		0:return ui.t("东","E")
		1:return ui.t("东南","SE")
		2:return ui.t("南","S")
		3:return ui.t("西南","SW")
		4:return ui.t("西","W")
		5:return ui.t("西北","NW")
		6:return ui.t("北","N")
		_:return ui.t("东北","NE")

func _short(p)->String:
	var dir:=_compass(p)
	var pre:=dir+" " if not dir.is_empty() else ""
	return pre+ui.t("入%s 出%s","%s/%s")%[p.entry,p.exit if p.exit!="" else "?"]

func _clear_selection():
	ui.last_page=""
	selected_route={}
	focus=""
	target_id=""

func reason(code:String)->String:
	match code:
		"ambiguous_port":return ui.t("端口相近，请手动配对","Nearby ends. Review pairs.")
		"wrong_pair":return ui.t("请配对同组、同侧的出入口","Pair same-side ends of the same road.")
		"unpaired_port","insufficient_ports":return ui.t("有端点未配对，请核对回程路","Check unpaired return roads.")
		"missing_port_road":return ui.t("配对道路已删除，请修正或恢复自动","Road removed. Re-pair or restore Auto.")
		"missing_lane","lane_ends":return ui.t("沿途车道不足或中断","A lane ends along this route.")
		"lane_closed","road_closed":return ui.t("道路或车道已封闭","Road or lane closed.")
		"shoulder","bus_only":return ui.t("当前车辆不能驶入此车道","Lane access is restricted.")
		"wrong_direction","undefined_heading","upstream":return ui.t("行驶方向或接入顺序不符","Wrong direction or join order.")
		"wrong_station","joint_gap","lateral_gap":return ui.t("车道接缝错开，请重选接入点","Lane gap. Reselect the join.")
		"wrong_level","level_gap":return ui.t("标高不同，请核对上下层","Check the two deck heights.")
		"lane_mismatch","wrong_lane":return ui.t("车道不对应，请重新选道","Lane mismatch. Reselect a lane.")
		"indirect":return ui.t("需借其他主线绕行，缺少直连","Detour via another mainline.")
		"zero_length","zero_run":return ui.t("有效行驶距离为零","No usable travel distance.")
		"disconnected","no_path","missing_host":return ui.t("还没有接通这两个方向","These ends are disconnected.")
		_:return ui.t("请检查道路、接缝和配对","Check the roads, joins and ports.")

func summary(route:Dictionary)->String:
	if not route.ok:
		return reason(route.error.code)+"  "+route.error.get("id","")
	var turn=ui.t("方向待确认","Uncertain")
	match route.turn:
		"left":turn=ui.t("左转","Left")
		"right":turn=ui.t("右转","Right")
		"straight":turn=ui.t("直行","Through")
	var items=[]
	for part in route.segments:
		items.append(ui.t("%s %d道","%s lane %d")%[part.id,part.lane])
	return turn+" · %.1f m\n"%route.length+" → ".join(items)

func _details():
	ui._button(ui.inner,"port_all",ui.t("返回全部入口","All entries"))
	if not selected_route.is_empty():
		ui._label(ui.inner,summary(selected_route),ui.ACC if selected_route.ok else ui.GOLD,14)
		if selected_route.ok and not app.report.issues.is_empty():
			ui._label(ui.inner,ui.t("路网仍有几何提示","Check geometry warnings below."),ui.GOLD,13)
	var source=app.report.ports.filter(func(x):return x.id==focus).front()
	for i in app.report.ports.size():
		var p=app.report.ports[i]
		if p.id==focus:continue
		var ok=app.report.paths.has(focus+">"+p.id)
		var title=ui.t("入 %s → 出 %s","In %s → Out %s")%[source.entry,p.exit]
		title+="  ·  "+(ui.t("可达","Open") if ok else ui.t("缺失","Missing"))
		ui._wide(ui.inner,"port_to_"+str(i),title,2 if target_id==p.id else 0)

func _draw_route(g):
	if not selected_route.ok:
		var issue=selected_route.error
		if issue.has("pos"):g._dot(issue.pos,g.WARN,9)
		return
	for segment in selected_route.segments:
		var points=segment.points
		g._trace(points)
		g.draw_polyline(g.trace_px,g.GOLD,2.8,true)
		var i=points.size()/2
		var v=g.cam.unproject_position(points[i])
		var d=g.cam.unproject_position(points[i-1]).direction_to(v)
		if g._open(Rect2(v-Vector2.ONE*14,Vector2.ONE*28)):g._arrow(v-d*14,d,g.GOLD)

func content():
	if editing:
		_pair_content()
		return
	var report=app.report
	var state=ui.t("自动","Auto") if report.mode=="auto" else ui.t("手动","Manual")
	if focus!="":
		_details()
		return
	var title=ui.t("%d 口 · 可达 %d/%d","%d ports · %d/%d routes")%[report.ports.size(),report.reachable,report.required] if report.required>0 else ui.t("出入口不足","Need more ports")
	ui._label(ui.inner,title+" · "+state,ui.ACC,15)
	if not report.problems.is_empty():
		var removed=report.problems.any(func(p):return p.code=="missing_port_road")
		ui._label(ui.inner,reason("missing_port_road" if removed else report.problems[0].code),ui.GOLD,14)
	ui._button(ui.inner,"port_pairs",ui.t("确认或修改配对","Review pairs"))
	var row
	var compact=report.ports.size()<=4 and report.ports.all(func(q):return q.entry.length()<=3 and q.exit.length()<=3 and _number(q).length()<=3)
	for i in report.ports.size():
		var p=report.ports[i]
		var to=[]
		for dest in report.ports:
			if report.paths.has(p.id+">"+dest.id):to.append(_number(dest))
		var line=_short(p)+"\n"+_number(p)+" → "+(", ".join(to) if not to.is_empty() else "—")
		if not compact or i%2==0:row=ui._row()
		var button=ui._wide(row,"port_show_"+str(i),line,2 if focus==p.id else 0)
		button.add_theme_font_size_override("font_size",13)
		button.alignment=HORIZONTAL_ALIGNMENT_CENTER
	ui._label(ui.inner,ui.t("点入口查看逐道路径","Tap an entry to inspect lanes"),ui.MUTED,13)

func _pair_content():
	if selected<0:
		ui._label(ui.inner,ui.t("点入口改配同侧出口","Tap an entry to change its exit"),ui.ACC,15)
		for i in pairs.size():
			var p=pairs[i]
			ui._wide(ui.inner,"port_in_"+str(i),_short(p),4 if _suspect(p) else 0)
		ui._label(ui.inner,_issue() if pairs.size()%2 else ui.t("红色为错配或未配对","Red = wrong or missing exit"),ui.GOLD,13)
	else:
		var entry=pairs[selected]
		ui._label(ui.inner,ui.t("入 %s · 高 %.1f m · 选出口","In %s · H %.1f m · Pick exit")%[entry.entry,chains[entry.entry].a.y],ui.ACC,16)
		for i in choices.size():
			var dest=chains[choices[i]]
			var distance=chains[entry.entry].a.distance_to(dest.b)
			var label=ui.t("出 %s · 高 %.1f · 距 %.1f m","Out %s · H %.1f · %.1f m")%[dest.exit,dest.b.y,distance]
			ui._wide(ui.inner,"port_out_"+str(i),label,2 if dest.exit==entry.exit else 0)
		ui._label(ui.inner,ui.t("已占用的出口会互换","An assigned exit swaps places."))

func _suspect(p:Dictionary)->bool:
	if not app.book.by_id.has(p.exit) or not app.book.by_id.has(p.entry):return true
	return review.has(p.id) if editing else app.audit.passage_snapshot().get("invalid",{}).has(p.id)

func _tag(g,p:Vector2,s:String,ink:Color,occupied:Array):
	var font=ui.root.theme.default_font
	var w=font.get_string_size(s,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x+14
	var radial=ui.map_rect.get_center().direction_to(p)
	var far=p+radial*27-Vector2(w*0.5,13)
	var near=far.clamp(ui.map_rect.position,ui.map_rect.end-Vector2(w,26))
	for offset in [near-p,Vector2(-w*0.5,-36),Vector2(-w*0.5,12),Vector2(12,-13),Vector2(-w-12,-13),
			Vector2(9,9),Vector2(-w-9,9),Vector2(9,-35),Vector2(-w-9,-35),Vector2(-w*0.5,-53),Vector2(-w*0.5,27)]:
		var rect=Rect2(p+offset,Vector2(w,26))
		if rect.grow(7).has_point(p) or not g._open(rect) or tags.any(func(r):return r.intersects(rect)):continue
		if occupied.any(func(r):return r.intersects(rect)):continue
		tags.append(rect)
		g.draw_style_box(ui.Hud.skin(g.DARK,7),rect)
		g.draw_string(font,rect.position+Vector2(7,18),s,HORIZONTAL_ALIGNMENT_LEFT,-1,14,ink)
		return

func draw(g):
	tags=[]
	if not editing and not selected_route.is_empty():_draw_route(g)
	var data=pairs if editing else app.report.ports
	var labels=[]
	var occupied=[]
	var ends=app.audit.passage_snapshot().chains
	for i in data.size():
		var p=data[i]
		if not app.book.by_id.has(p.entry):continue
		var road=app.book.by_id[p.entry].points
		var a=g.cam.unproject_position(road[0])
		var b=g.cam.unproject_position(road[-1])
		var ink=g.GOLD if (i==selected if editing else p.id==focus) else g.MINT
		var inward=a.direction_to(g.cam.unproject_position(road[1]))
		g._arrow(a,inward,ink)
		occupied.append(Rect2(a,Vector2.ZERO).expand(a+inward*25).grow(8))
		g._dot(road[0],ink,5)
		var chain=ends.get(p.entry,{})
		var tail=app.book.by_id[chain.exit].points if not chain.is_empty() else road
		b=g.cam.unproject_position(tail[-1])
		var out_dir=g.cam.unproject_position(tail[-2]).direction_to(b)
		g._arrow(b-out_dir*29,out_dir,g.WHITE)
		occupied.append(Rect2(b,Vector2.ZERO).expand(b-out_dir*15).grow(8))
		if editing and selected>=0:
			labels.append([b,ui.t("出 ","Out ")+chains[p.entry].exit,g.WHITE])
			if i==selected:labels.push_front([a,ui.t("入 ","In ")+p.entry,ink])
		else:
			if app.book.by_id.has(p.exit):
				var end=g.cam.unproject_position(app.book.by_id[p.exit].points[-1])
				g._line(a,end,g.WARN if _suspect(p) else ink)
			labels.append([a,_number(p),ink])
	for label in labels:_tag(g,label[0],label[1],label[2],occupied)
