extends RefCounted
## Transient mobile lane picks are separate from the ordinary link draft.
const Session=preload("res://ui/ramp_session.gd")
const Hud=preload("res://ui/hud.gd")
signal picked_at(at:int,us:int,count:int)
var session=Session.new()
var ui
var app
var active:=false
var style:=""
var resolved_style:=""
var radius:=0.0
var lanes:=1
var multi_preview:={}
var _auto_nudged:=false
var _auto_fallback_used:=false
var points:=[{},{}]
var at:=0
var hits:=[[],[]]
var moving:={}
var move_undo:={}
var delay:=0
var visible_state:=[]
var last_result:={}
var build_us:=0
var recent_cancel:={}
var update_needed:=false
var angle:=Vector2.INF
var status_rect:=Rect2()
var marker:=Vector2.ZERO

func setup(owner):
	ui=owner
	app=owner.app
	session.app=app

func locked()->bool:
	return session.tx!=null

func _open():
	active=true
	move_undo={}
	ui.flow.enter()
	ui._reset_guides()
	style=""
	resolved_style=""
	radius=0
	lanes=1
	multi_preview={}
	_auto_nudged=false
	_auto_fallback_used=false
	last_result={}
	points=[app.first.duplicate(),app.last.duplicate()]
	for i in 2:
		if not points[i].is_empty() and points[i].get("lane",0)<=0:points[i]={}
		hits[i]=[] if points[i].is_empty() else app._pick(_screen(points[i]))
	at=0 if points[0].is_empty() else 1
	ui.note.hide()
	ui.page="ramp_style"
	ui.fold=false
	ui.return_page=""
	ui.picks=[]
	app.first={}
	app.last={}
	app.road_view.preview({})

func _fresh():
	session.clear()
	move_undo={}
	multi_preview={}
	resolved_style=""
	_auto_nudged=false
	_auto_fallback_used=false
	points=[{},{}]
	hits=[[],[]]
	at=0
	moving={}
	visible_state=[]
	update_needed=false
	delay=0
	ui.picks=[]
	ui.page=""
	ui.fold=false
	ui.return_page=""
	ui._reset_guides()
	ui.note.hide()

func _leave(ordinary:=false):
	session.clear()
	move_undo={}
	active=false
	delay=0
	moving={}
	ui.page=""
	ui.return_page=""
	ui.fold=false
	if ordinary:
		app.first=points[0]
		app.last=points[1] if not app.first.is_empty() else {}
		ui.picks=hits[1 if not app.last.is_empty() else 0]
		ui._preview()
	else:app.set_mode("select")

func tick():
	if not active:return
	if not locked() and not app.gestures.tracking_map() and angle!=Vector2(app.site.yaw,app.site.pitch):
		visible_state=[]
		update_needed=true
	if delay>0:
		if Time.get_ticks_msec()<delay or not ui.adjust.is_empty():return
		_start()
	if update_needed and ui.page!="number" and not app.gestures.tracking_map() and ui.adjust.is_empty():
		_update()
	if session.done or session.phase=="":return
	session.tick()
	if session.done and not session.last.is_empty():
		last_result=session.last
		build_us=session.elapsed
		if last_result.ok and last_result.get("state")=="complete":
			session.update_editor()
			ui.flow.record()
			_fresh()
			ui.sync()
			ui.toast(ui.t("匝道已核验并建成","Ramp verified and built")+"  ·  "+last_result.id)
			return
	if session.done and session.picked.is_empty() and style=="auto" and resolved_style=="turbine" and not _auto_fallback_used:
		_auto_fallback_used=true
		resolved_style="flyover"
		session.begin(points[0],points[1],{"style":"flyover","radius":radius,"lift":-1.0})
		visible_state=[]
		return
	if session.done and session.picked.is_empty() and not _auto_nudged and not session.failure.get("moves",[]).is_empty():
		var offer=session.failure.moves[0]
		var shift_sum=absf(float(offer.after[0].along))+absf(float(offer.after[1].along))
		if shift_sum>0.0001 and shift_sum<=1.0 and not offer.get("far_move",false) and not offer.get("requires_confirmation",false):
			_auto_nudged=true
			var previous={"points":points.duplicate(true),"hits":hits.duplicate(true),"at":at,
				"version":session.request.version,"terrain":session.request.terrain}
			if session.move():
				move_undo=previous
				for i in 2:
					points[i]=session.request["a" if i==0 else "b"].duplicate()
					hits[i]=_pick(_screen(points[i]))
				visible_state=[]
				return
	if session.done and session.picked.is_empty() and not session.failed_preview.is_empty() and moving.is_empty():
		app.road_view.preview(session.failed_preview,true)
	elif not session.picked.is_empty():
		app.road_view.preview({})
	_update()

func _update():
	var state=[locked(),session.choices.size(),session.done]
	if state==visible_state:
		ui.redraw()
		return
	visible_state=state
	update_needed=false
	if ui.page!="number" and ui.adjust.is_empty() and not app.gestures.tracking_map() and not ui.buttons.values().any(func(b):return b.button_pressed):
		ui.sync()
	else:
		visible_state=[]
		update_needed=true
	ui.redraw()

func _is_before_after_crossing(a:Dictionary,b:Dictionary)->bool:
	var fa=app.book.anchor(a)
	var fb=app.book.anchor(b)
	var da=Vector2(fa.d.x,fa.d.z).normalized()
	var db=Vector2(fb.d.x,fb.d.z).normalized()
	var det=da.cross(db)
	if absf(det)<0.05:return false
	var delta=Vector2(fb.p.x-fa.p.x,fb.p.z-fa.p.z)
	var s_a=delta.cross(db)/det
	var s_b=delta.cross(da)/det
	return s_a>0.0 and s_b<0.0

func _resolve_style()->String:
	if style!="auto":return style
	var fa=app.book.anchor(points[0])
	var fb=app.book.anchor(points[1])
	var da=Vector2(fa.d.x,fa.d.z).normalized()
	var db=Vector2(fb.d.x,fb.d.z).normalized()
	var deg=rad_to_deg(da.angle_to(db))
	if deg>18.0:return "direct"
	if deg<-18.0:
		return "turbine" if _is_before_after_crossing(points[0],points[1]) else "loop"
	return "direct"

func _build_multi_preview():
	multi_preview={}
	app.road_view.preview({})
	var fa=app.book.anchor(points[0])
	var fb=app.book.anchor(points[1])
	var da=Vector3(fa.d.x,0.0,fa.d.z).normalized()
	var db=Vector3(fb.d.x,0.0,fb.d.z).normalized()
	if da.length()<0.01 or db.length()<0.01:return
	var ra=da.cross(Vector3.UP).normalized()
	var rb=db.cross(Vector3.UP).normalized()
	var extra_off:float=(lanes-1)*1.8
	var p0:Vector3=fa.p+ra*extra_off
	var p1:Vector3=fb.p+rb*extra_off
	var eff:=_resolve_style()
	var lift_val:=0.0
	var bend_val:=0.0
	if eff in ["turbine","flyover"]:
		lift_val=7.5 if p0.y<=p1.y else 0.0
		bend_val=38.0 if eff=="turbine" else 18.0
	var pts:PackedVector3Array=app.Book.Layout.connect_points(p0,p1,da,db,bend_val,lift_val)
	if pts.size()<2:return
	var len_m:=0.0
	var max_g:=0.0
	for i in range(1,pts.size()):
		var seg=pts[i]-pts[i-1]
		len_m+=seg.length()
		max_g=maxf(max_g,100.0*absf(seg.y)/maxf(0.01,Vector2(seg.x,seg.z).length()))
	var spec:Dictionary={
		"id":"preview",
		"a":{"id":"","t":0.0,"lane":0,"x":p0.x,"y":p0.y,"z":p0.z},
		"b":{"id":"","t":0.0,"lane":0,"x":p1.x,"y":p1.y,"z":p1.z},
		"bend":bend_val,"lift":lift_val,"lanes":lanes,
		"path":{"v":1,"knots":[
			{"x":p0.x,"y":p0.y,"z":p0.z,"hx":da.x*minf(len_m*0.33,80.0),"hz":da.z*minf(len_m*0.33,80.0)},
			{"x":p1.x,"y":p1.y,"z":p1.z,"via":"smooth","hx":db.x*minf(len_m*0.33,80.0),"hz":db.z*minf(len_m*0.33,80.0)}
		]}
	}
	if lift_val>0.1:
		var mid_p=pts[pts.size()/2]
		spec.path.knots.insert(1,{"x":mid_p.x,"y":mid_p.y,"z":mid_p.z,"via":"smooth"})
	var rd=app.book.make_custom(spec)
	if rd.points.size()<2:
		spec.erase("path")
		rd=app.book.make_custom(spec)
	multi_preview={"spec":spec,"road":rd,"length":len_m,"grade":max_g,"style":eff}
	app.road_view.preview(rd,max_g>10.5)

func _start():
	delay=0
	multi_preview={}
	_auto_nudged=false
	_auto_fallback_used=false
	resolved_style=_resolve_style()
	if lanes>1:
		_build_multi_preview()
		visible_state=[]
		ui.sync()
		ui.redraw()
		return
	session.begin(points[0],points[1],{"style":resolved_style,"radius":radius,"lift":-1.0})
	visible_state=[]

func _retry(wait:=false):
	session.clear()
	multi_preview={}
	app.road_view.preview({})
	delay=0
	last_result={}
	if style!="" and not points[0].is_empty() and not points[1].is_empty():
		if wait:delay=Time.get_ticks_msec()+200
		else:_start()
	ui.redraw()

func _name(k:String)->String:
	match k:
		"auto":return ui.t("智能推荐","Auto")
		"direct":return ui.t("直接转弯","Direct")
		"loop":return ui.t("环道","Loop")
		"turbine":return ui.t("涡轮大弯","Turbine")
		"flyover":return ui.t("反弯飞跨","Flyover")
	return ui.t("匝道","Ramp")

func _which(i:int)->String:
	return ui.t("出发","From") if i==0 else ui.t("目标","To")

func _screen(p:Dictionary)->Vector2:
	return app.site.cam.unproject_position(app.book.anchor(p).p)

func _arrow(p:Dictionary)->String:
	var f=app.book.anchor(p)
	var dir=app.site.cam.unproject_position(f.p+f.d*10)-_screen(p)
	return ["→","↘","↓","↙","←","↖","↑","↗"][posmod(roundi(dir.angle()*4/PI),8)]

func _lane(p:Dictionary)->String:
	return "%s %s · "%[p.id,_arrow(p)]+ui.t("%d 道","L%d")%p.lane

func _pick(pos:Vector2)->Array:
	var start=Time.get_ticks_usec()
	var found=app._pick(pos)
	picked_at.emit(start,Time.get_ticks_usec()-start,found.size())
	# At overview scale two lane centres can be closer than a single pixel.
	# Within the selected carriageway prefer the outer lane for new ramps;
	# the Levels panel always offers the precise lane alternatives.
	if not found.is_empty():
		var best=found[0]
		for p in found:
			if p.id==best.id and p.lane>best.lane and p.dist<=found[0].dist+5:best=p
		found.erase(best)
		found.push_front(best)
	return found

func _place(index:int,list:Array,n:=0):
	if list.is_empty():
		ui.toast(ui.t("请点行车道，双指可放大","Tap a travel lane. Pinch to zoom."),true)
		return
	var p=list[n].duplicate()
	if p.id==points[1-index].get("id",""):
		ui.toast(ui.t("请选另一条道路","Pick a different road."),true)
		return
	p.lane_frame=1
	# Store a reproducible sample fraction for the pick, and show the exact
	# frame that the solver will use. At 1 km this changes the pick by < 1 mm.
	p.t=snappedf(p.t,1.0/1048576.0)
	var point=app.book.anchor(p).p
	p.x=point.x
	p.y=point.y
	p.z=point.z
	move_undo={}
	points[index]=p
	hits[index]=list
	at=index
	ui.note.hide()
	ui.page="ramp_style" if style=="" else ""
	_retry()

func tap(pos:Vector2):
	if locked():return
	var i=at
	if points[0].is_empty():i=0
	elif points[1].is_empty() and ui.page!="ramp_lanes":i=1
	_place(i,_pick(pos))
	ui.sync()

func start_drag(pos:Vector2)->bool:
	if locked() or style=="":return false
	var nearest=-1
	var d=24.0
	for i in 2:
		if points[i].is_empty():continue
		var distance=_screen(points[i]).distance_to(pos)
		if distance<=d:
			d=distance
			nearest=i
	if nearest<0:return false
	moving={"i":nearest,"pos":pos,"hits":[]}
	if ui.buttons.has("ok"):ui.buttons.ok.disabled=true
	ui.note.hide()
	return true

func drag(pos:Vector2):
	if moving.is_empty():return
	moving.pos=pos
	moving.hits=_pick(pos)
	ui.redraw()

func end_drag(cancelled:bool):
	if moving.is_empty():return
	var old=moving
	moving={}
	if not cancelled:_place(old.i,old.hits)
	ui.sync()

func _stop():
	session.stop()
	recent_cancel=session.last
	_retry()
	ui.toast(ui.t("已取消，保留两端","Cancelled. Lane picks kept."))

func back()->bool:
	if not active or ui.page=="number":return false
	if locked():
		if session.progress.can_cancel:_stop()
	elif ui.page=="view":ui._resume()
	elif ui.page!="" and style!="":ui.page=""
	elif not points[0].is_empty():_fresh()
	else:_leave()
	return true

func _page(key:String):
	ui.page="" if ui.page==key else key
	ui.fold=false

func _restore_move():
	var previous=move_undo
	move_undo={}
	if previous.version!=app.network.revision or previous.terrain!=Session.Snapshot.terrain_version(app.terrain):
		ui.toast(ui.t("道路已变，无法撤回移点","Road changed. Cannot undo shift."),true)
		return
	points=previous.points
	hits=previous.hits
	at=previous.at
	ui.page=""
	ui.note.hide()
	_retry()

func press(id:String)->bool:
	if not active:
		if id!="ramp":return false
		_open()
		return true
	if locked():
		if id=="cancel" and session.progress.can_cancel:_stop()
		return true
	match id:
		"view","top","fit","perspective","cars","rotate","sensor":return false
		"done":_leave()
		"cancel":_fresh()
		"ordinary":_leave(true)
		"ramp":_page("ramp_style")
		"draw_settings":_page("ramp_options")
		"layers":_page("ramp_lanes")
		"from","to":
			at=0 if id=="from" else 1
			ui.page="ramp_lanes" if not points[at].is_empty() else ""
			ui.last_page=""
		"undo","redo":
			if id=="undo" and not move_undo.is_empty():
				_restore_move()
				return true
			if points[0].is_empty():
				ui.flow.travel(id)
				_fresh()
				return true
			var i=1 if not points[1].is_empty() else 0
			points[i]={}
			hits[i]=[]
			at=i
			ui.page="ramp_style" if style=="" else ""
			_retry()
		"auto","direct","loop","turbine","flyover":
			if style!=id:move_undo={}
			style=id
			ui.page=""
			ui.note.hide()
			_retry()
		"switch_turbine":
			move_undo={}
			style="turbine"
			ui.page=""
			ui.note.hide()
			_retry()
		"next_choice":
			session.cycle()
		"more_options":
			session.another()
		"move_next":
			if not session.failure.get("moves",[]).is_empty():
				session.move_index=(session.move_index+1)%session.failure.moves.size()
		"take_move":
			if session.failure.get("moves",[]).is_empty():return true
			var previous={"points":points.duplicate(true),"hits":hits.duplicate(true),"at":at,
				"version":session.request.version,"terrain":session.request.terrain}
			if session.move():
				move_undo=previous
				for i in 2:
					points[i]=session.request["a" if i==0 else "b"].duplicate()
					hits[i]=_pick(_screen(points[i]))
				ui.page=""
				ui.note.hide()
				visible_state=[]
		"auto_radius":
			if radius!=0:move_undo={}
			radius=0
			_retry()
		"retry":
			last_result={}
			session.retry()
			visible_state=[]
		"ok":
			if not multi_preview.is_empty() and moving.is_empty():
				var tx=app.Guard.new(app.book)
				var rid=tx.stage.add_link(multi_preview.spec)
				var verdict=tx.commit()
				if app.accepted(verdict):
					app.rebuild()
					ui.flow.record()
					_fresh()
					ui.toast(ui.t("多车道匝道已建成","Multi-lane ramp built")+" · "+rid)
				return true
			if session.picked.is_empty() or not moving.is_empty():return true
			ui.page=""
			ui.note.hide()
			session.confirm()
			visible_state=[]
		_:
			if id.begins_with("r_lane_"):_place(at,hits[at],int(id.trim_prefix("r_lane_")))
	return true

func set_radius(n):
	if radius!=n:move_undo={}
	radius=n
	if not ui.adjust.is_empty():ui.buttons.param_r_radius.text=ui.adjust.title+"\n"+("%.1f m"%n)
	_retry(true)

func set_lanes(n):
	var next:=clampi(int(n),1,3)
	if lanes!=next:
		lanes=next
		move_undo={}
		if not ui.adjust.is_empty() and ui.buttons.has("param_r_lanes"):
			ui.buttons.param_r_lanes.text=ui.adjust.title+"\n"+str(lanes)
		_retry(true)

func content():
	var parent=ui.inner
	match ui.page:
		"ramp_style":
			ui._label(parent,ui.t("选匝道形态 · 自动调高","Ramp style · Auto height"),ui.ACC,16)
			for item in [["auto","ramp_auto",ui.t("智能推荐 · 自动选型","Auto · Smart shape")],
				["direct","direct",ui.t("直接转弯 · 外侧右转","Direct · Outer turn")],
				["loop","loop",ui.t("环道 · 约 270° 苜蓿叶","Loop · ~270° cloverleaf")],
				["turbine","turbine",ui.t("涡轮大弯 · 三层风车左转","Turbine · 3-tier sweep")],
				["flyover","flyover",ui.t("反弯飞跨 · 紧凑跨层","Flyover · Reverse bend")],
				["ordinary","ordinary",ui.t("普通连接 · 手动贝塞尔","Regular link · Manual")]]:
				var b=ui._wide(parent,item[0],item[2],2 if style==item[0] else 0)
				b.icon=ui.Icons.make(item[1],ui.ACC if style==item[0] else ui.INK,ui.icon_size)
				b.add_theme_constant_override("h_separation",8)
		"ramp_lanes":
			ui._label(parent,_which(at)+ui.t(" · 点地图重选"," · Tap map to repick"),ui.ACC,15)
			for i in hits[at].size():
				var p=hits[at][i]
				var chosen=p.id==points[at].id and p.lane==points[at].lane
				ui._wide(parent,"r_lane_"+str(i),_lane(p)+"  ·  %.1f m"%p.y,2 if chosen else 0)
		"ramp_options":
			ui._label(parent,ui.t("自动调高 · 匝道参数","Auto height · Ramp options"),ui.ACC,15)
			ui._step("r_lanes",ui.t("匝道车道","Ramp lanes"),str(lanes))
			ui._step("r_radius",ui.t("半径","Radius"),"%.1f m"%radius if radius else ui.t("自动","Auto"))
			ui._button(parent,"auto_radius",ui.t("自动选半径","Auto radius"))
			var offers=session.failure.get("moves",[])
			if not offers.is_empty() and offers[session.move_index].has("estimated_grade"):
				ui._label(parent,_hint(false),ui.GOLD,14)
				ui._label(parent,_hint(),ui.GOLD,14)
				return
			ui._label(parent,ui.t("1 道走精确裁口；2–3 道支持盘龙式大流量定向匝道。","1 lane trims host mouths; 2–3 lanes build wide directional ramps."))
			if not session.failure.is_empty():
				ui._label(parent,_hint(),ui.GOLD,14)
				if not session.failure.get("moves",[]).is_empty():ui._label(parent,_hint(false),ui.GOLD,14)

func floating(l,t,r,b):
	if locked():
		if session.progress.can_cancel:ui._cluster([["cancel",ui.t("取消","Cancel"),ui.t("取消","Cancel")]],Vector2(l,t))
		return
	angle=Vector2(app.site.yaw,app.site.pitch)
	var ends=[]
	for i in 2:
		var title=_which(i)
		if not points[i].is_empty():title+=" "+_lane(points[i])
		ends.append(["from" if i==0 else "to",title,title,"active" if at==i else ""])
	ui._cluster(ends,Vector2(l,t))
	var settings=[["view",ui.t("视图","View")]]
	if style!="":settings.append(["draw_settings",ui.t("半径 · 自动高度","Radius · Auto height"),ui.t("参数","Adjust")])
	ui._cluster(settings,Vector2(r,t),true)
	var nav=[["back",ui.t("返回","Back")]]
	if not move_undo.is_empty():
		var revert=ui.t("撤回移点","Undo shift")
		nav.append(["undo",revert,revert])
	elif not points[0].is_empty():nav.append(["undo",ui.t("撤回落点","Undo pick")])
	else:ui.flow.history(nav)
	ui._cluster(nav,Vector2(l,b))
	var actions=[["ramp",_name(style),_name(style)],ui.flow.finish() if points[0].is_empty() else ["cancel",ui.t("取消本次","Cancel picks")]]
	if session.done and not session.picked.is_empty() and not session.alternatives.is_empty() and session.choices.size()<3:
		var more=ui.t("再算","More")
		actions.push_front(["more_options",more,more])
	if session.done and session.choices.size()>1:
		var title="%d / %d"%[session.choices.find(session.picked)+1,session.choices.size()]
		actions.push_front(["next_choice",ui.t("切换候选","Next option"),title])
	if not multi_preview.is_empty() and moving.is_empty():actions.append(["ok",ui.t("建造","Build"),ui.t("建造","Build"),"primary"])
	elif not session.picked.is_empty() and moving.is_empty():actions.append(["ok",ui.t("建造","Build"),ui.t("建造","Build"),"primary"])
	elif not session.failure.get("moves",[]).is_empty():
		if session.failure.moves.size()>1:
			actions.push_front(["move_next",ui.t("下一建议","Next shift"),"%d/%d"%[session.move_index+1,session.failure.moves.size()]])
		var accept=ui.t("移点复核","Shift & test")
		actions.append(["take_move",accept,accept,"active"])
	if style=="loop" and session.done and session.picked.is_empty() and not points[0].is_empty() and not points[1].is_empty() and _is_before_after_crossing(points[0],points[1]):
		actions.push_front(["switch_turbine",ui.t("改用涡轮左转","Use Turbine instead"),ui.t("切涡轮","Turbine"),"active"])
	if session.done and session.picked.is_empty() and not session.failure.is_empty() and session.failure.get("code")!="exhausted" \
			and (not session.rejected.is_empty() or session.failure.get("moves",[]).is_empty()):
		var title=ui.t("换方案","Try another") if not session.rejected.is_empty() else ui.t("重试","Retry")
		actions.append(["retry",title,title])
	ui._cluster(actions,Vector2(r,b),true)

func _hint(with_move:=true)->String:
	var f=session.failure
	if not f.get("moves",[]).is_empty():
		var offer=f.moves[session.move_index]
		if offer.has("estimated_grade"):
			if not with_move:
				return ui.t("上限 %.2f%%。沿原车道移点，复核后再建造。","Limit %.2f%%. Stay in lane. Verify before building.")%offer.grade_limit
			var shifts=[]
			for i in 2:
				if absf(offer.after[i].along)>0.001:
					shifts.append(_which(i)+" %+.1f m"%offer.after[i].along)
			var estimate=ui.t("待验 %.2f%% → 约%.2f%%","Pending %.2f%% → ~%.2f%%")%[f.actual,offer.estimated_grade]
			return estimate+" · "+"  ".join(shifts)
	if with_move and not f.get("moves",[]).is_empty():
		var m=f.moves[session.move_index].after
		var why=ui.t("接头 · ","Join · ") if str(f.get("code")).begins_with("mouth_") else ""
		if f.get("code")=="grade_limit":why=ui.t("坡度 · ","Grade · ")
		if f.get("code") in ["intersection","clearance"]:why=ui.t("冲突 · ","Conflict · ")
		return why+ui.t("待验 · 出发 %+.2f m  目标 %+.2f m","Untested · From %+.2f m  To %+.2f m")%[m[0].along,m[1].along]
	if str(f.get("code","")).begins_with("mouth_"):
		var side=_which(0 if f.get("side")=="source" else 1) if f.has("side") else ""
		var name=side+" "+str(f.get("id",""))
		match f.code:
			"mouth_level":return name+ui.t(" · 减小接头高差"," · Reduce height change")
			"mouth_host","mouth_end":return name+ui.t(" · 沿外道远离路端"," · Move inward along outer lane")
		return name+ui.t(" · 选外侧道，留出分流长度"," · Leave more room on outer lane")
	if f.has("gap") and f.has("other"):
		var support=f.get("support","")
		var name=ui.t("梁底","Beam")
		if support!="":
			name=(ui.t("盖梁 ","Cap ") if support.ends_with("/cap") else ui.t("支撑 ","Pier "))+support.trim_suffix("/cap")
		var gap=("%.3f m" if absf(f.gap)<0.1 else "%.1f m")%f.gap
		return "%s / %s · %s %s · "%[f.id,f.other,name,gap]+ui.t("移动接点","Move join")
	match f.get("code",""):
		"cache","reload":
			if not session.rejected.is_empty():
				return ui.t("回读不一致 · 已保留两端，点换方案","Reload mismatch · Joins kept. Tap Try another.")
			return ui.t("回读不一致，请重新核验","Reload mismatch. Recheck the preview.")
		"exhausted":return ui.t("没有其他方案，请移动接点","No alternatives. Move a join.")
		"grade_limit","below_ground":return ui.t("坡度过大，拉开两端","Too steep. Space the ends farther apart.")
		"stale","index","supports":return ui.t("数据已变，请重试","Roads changed. Retry.")
		"lane","direction","joint_gap","wrong_direction":return ui.t("方向不合，请换道","Check direction. Pick another lane.")
		"radius","options":return ui.t("请改用自动半径","Try Auto radius.")
	if f.has("zh") and f.has("en"):return ui.t(f.zh,f.en)
	if style=="loop":return ui.t("试试过路口后出发，接到路口前","Start after the crossing. Join before it.")
	return ui.t("请沿箭头拉开接点或换线形","Move joins apart or change shape.")

func _caption()->String:
	if locked():
		match session.phase:
			"post":return ui.t("正在复核实景，仍可取消","Verifying built road · Can cancel")
			"mesh","staging":return ui.t("正在布置道路和桥墩","Building road and supports")
			"rehearsal":return ui.t("正在复核净空","Checking clearance")
		return ui.t("正在核验，仍可取消","Checking ramp · Can cancel")
	if not moving.is_empty():return ui.t("对准车道，松手复核","Aim at a lane. Release to recheck.")
	if ui.page=="ramp_lanes":return ui.t("按箭头和高度换道","Check direction and height.")
	if style=="":return ui.t("选择匝道类型","Choose a ramp type")
	if points[0].is_empty():
		if style=="loop":return ui.t("过路口后点出发道 · 看箭头","Start just past the crossing. Check arrow.")
		if style=="flyover":return ui.t("提前分流，点远端出发道","Start well before the crossing.")
		return ui.t("路口前点外侧车道","Start on the outside lane before the crossing.")
	if points[1].is_empty():
		if style=="loop":return ui.t("接到路口前 · 点上方换道","Join before the crossing. Tap above to switch.")
		return ui.t("过路口后接入 · 点上方换道","Join after the crossing. Tap above to switch.")
	if not multi_preview.is_empty():
		return ui.t("%d道 · %.0f m · %.1f%%","%dL · %.0f m · %.1f%%")%[lanes,multi_preview.length,multi_preview.grade]
	if style=="loop" and session.done and session.picked.is_empty() and not points[0].is_empty() and not points[1].is_empty() and _is_before_after_crossing(points[0],points[1]):
		return ui.t("环道需过路口出发、路口前接入 · 可点「切涡轮」","Loops start after the crossing · Tap Turbine for a direct left")
	if not session.picked.is_empty():
		var c=session.picked
		if session.fallback:return ui.t("未找到新方案 · 原方案仍可建","No new option · Previous choice verified")
		var prefix=ui.t("已微调 · 可建","Auto-nudged · Verified") if _auto_nudged else ui.t("可建","Verified")
		return prefix+" · R %.1f m · %.2f%%"%[c.plan.radius,c.preview.max_grade]
	if not session.failure.is_empty():return _hint()
	return ui.t("待验 · 检查坡度、桥墩和净空","Pending · Grade, piers and clearance")

func draw(g):
	var s=session
	if not locked():
		if points[1].is_empty():
			ui.flow.traffic(g,points[0].get("id",""))
		var c=s.picked if not s.picked.is_empty() else s.pending
		if not c.is_empty() and moving.is_empty():
			var line=c.road.points
			g._trace(line)
			g.draw_polyline(g.trace_px,g.MINT if c.verified else g.GOLD,2.4,true)
			for cut in c.road.get("mouths",[]):
				for index in [cut.tip,cut.last]:
					var pixel=g.cam.unproject_position(line[index])
					g.draw_circle(pixel,4,g.DARK,true)
					g.draw_circle(pixel,3,g.WHITE,true)
			var mid=line.size()/2
			var pos=g.cam.unproject_position(line[mid])
			var axis=g.cam.unproject_position(line[mid-1]).direction_to(pos)
			g._arrow(pos-axis*20,axis,g.WHITE)
		elif not s.failed_preview.is_empty() and moving.is_empty():
			var fline:PackedVector3Array=s.failed_preview.points
			if fline.size()>=2:
				g._trace(fline)
				if g.trace_px.size()>=2:
					g.draw_polyline(g.trace_px,Color("ff795dc8"),2.4,true)
					var fmid=fline.size()/2
					var fpos=g.cam.unproject_position(fline[fmid])
					var faxis=g.cam.unproject_position(fline[fmid-1]).direction_to(fpos)
					g._arrow(fpos-faxis*20,faxis,g.WARN)
		for i in [1-at,at]:
			var p=points[i]
			var color=g.GOLD if i==0 else g.MINT
			if moving.get("i")==i:
				if moving.hits.is_empty():
					g.draw_circle(moving.pos,10,g.WARN,false,2)
					continue
				p=moving.hits[0]
			if p.is_empty():continue
			g.lane_path.clear()
			g._lane(app.book.by_id[p.id],p.t,p.lane,color)
			g._dot(app.book.anchor(p).p,color,7)
			if moving.get("i")==i:g._detail(moving.pos,color)
		if moving.is_empty():
			for range_hint in s.failure.get("retry",s.failure.get("joint",{}).get("retry",[])):
				var road=app.book.by_id.get(range_hint.id)
				if road==null:continue
				var path=PackedVector2Array()
				for j in 9:
					path.append(g.cam.unproject_position(ui.Book.frame(road,lerpf(range_hint.from_t,range_hint.to_t,j/8.0),range_hint.lane).p))
				g.draw_polyline(path,g.WARN,3.0,true)
			if not s.failure.get("moves",[]).is_empty():
				var offer=s.failure.moves[s.move_index]
				for i in offer.lines.size():
					var segment=offer.lines[i]
					if segment.size()<2 or absf(offer.after[i].along)<0.001:continue
					var pixels=PackedVector2Array()
					var stride=maxi(1,ceili((segment.size()-1)/64.0))
					for k in range(0,segment.size()-1,stride):
						pixels.append(g.cam.unproject_position(segment[k]))
					var b=g.cam.unproject_position(segment[-1])
					pixels.append(b)
					g.draw_polyline(pixels,g.WHITE,2,true)
					g.draw_circle(b,11,g.DARK,false,5,true)
					g.draw_circle(b,11,g.GOLD,false,2,true)
		if s.failure.has("pos") and moving.is_empty() and s.failure.get("code") not in ["options","stale","index","supports","pick"]:
			marker=g.cam.unproject_position(s.failure.pos)
			g.draw_circle(marker,12,g.DARK,false,5,true)
			g.draw_circle(marker,12,g.WARN,false,3,true)
	g.caption=_caption()
	g._label()
	if not g.label_rect.has_area() and not ui.note.visible:
		var font=ui.root.theme.default_font
		var w=font.get_string_size(g.caption,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x+18
		var box=ui.map_rect
		if w<=box.size.x:
			var rect=Rect2(Vector2(box.get_center().x-w/2,box.position.y+3),Vector2(w,28))
			if rect.grow(16).has_point(g.target_px) or rect.intersects(g.lens):rect.position.y=box.end.y-31
			g.label_rect=rect
			g.draw_style_box(Hud.skin(g.DARK,9),rect)
			g.draw_string(font,rect.position+Vector2(9,19),g.caption,HORIZONTAL_ALIGNMENT_LEFT,-1,14,g.WHITE)
	status_rect=g.label_rect
