extends RefCounted
## One controller per phone UI. Only the guarded candidate can publish changes.
const Draft=preload("res://core/road_draft.gd")
const Guard=preload("res://core/road_guard.gd")

var ui
var app
var draft
var result:Dictionary={}
var controls:=PackedVector3Array()
var repeat_mode:="smooth"
var mode:="smooth"
var radius:=42.0
var turn:=90.0
var sway:=12.0
var run:=35.0
var corner_radius:=40.0
var auto_corner:=true
var pair:=false
var handles:=false
var drag_state:={}
var aim_state:={}
var active_guides:Array=[]
var companion_paths:Array=[]
var bindings:={}
var choices:=[]
var lane_undo:={}
var editing:=""
var original_station:=0.5
var original_lane:=1
var last_valid:=PackedVector3Array()

func setup(owner):
	ui=owner
	app=owner.app

func active()->bool:
	return draft!=null

func editable()->bool:
	return app.book.by_id.get(app.selected,{}).has("path_tangents")

func _message(r:Dictionary)->String:
	var code=r.get("code","invalid")
	if r.get("failure_kind")=="unsupported_mouth_lane" and r.get("host_lane",0)>0:
		var host=app.book.by_id.get(r.host,{})
		if not host.has("fork_side") and r.host_lane>1 and r.host_lane<host.get("lanes",0):
			return ui.t("起点在内侧，点「起点 %d」换到外侧道","Start · Tap From %d to pick an outer lane.")%r.host_lane if r.side=="a" else ui.t("终点在内侧，点「终点 %d」换到外侧道","End · Tap To %d to pick an outer lane.")%r.host_lane
	if code=="handle" and _current().get("via")=="s":
		return ui.t("减小 S 弯侧移或拉开两端","Reduce the S offset or move the ends apart.")
	return Guard.message(r)

func _accept(r:Dictionary)->bool:
	if not r.ok:ui.toast(_message(r),true)
	return r.ok

func _open(reedit:bool):
	var pending=Draft.new()
	editing=app.selected if reedit else ""
	original_station=app.station
	original_lane=app.lane_index
	if reedit and not _accept(pending.reopen(app.book,editing)):return
	if not reedit:pending.lanes=app.pen.lanes
	draft=pending
	lane_undo={}
	bindings={}
	choices=[]
	mode="smooth" if reedit else "corner"
	repeat_mode="smooth" if reedit else "corner"
	handles=false
	pair=false
	drag_state={}
	aim_state={}
	active_guides=[]
	last_valid.clear()
	radius=42.0
	turn=90.0
	sway=12.0
	run=35.0
	corner_radius=40.0
	auto_corner=true
	if reedit:
		var original=draft.preview(app.book)
		if not original.ok:
			_accept(original)
			draft=null
			return
		for key in ["a","b"]:
			var end=original.spec[key]
			if end.id!="":bindings[0 if key=="a" else draft.knots.size()-1]=app.book.saved_pick(end)
		var best=INF
		var line=app.book.by_id[editing].points
		var selected=_screen(line[roundi(app.station*(line.size()-1))])
		for i in original.controls.size():
			var delta=selected.distance_squared_to(_screen(_vector(original.controls[i])))
			if delta<best:
				best=delta
				draft.selected=i
	var carry={} if reedit else ui.flow.tail_pick()
	var pen=app.pen.duplicate()
	app.set_mode("draw")
	app.pen=pen
	if not reedit and not carry.is_empty():_seed(carry)
	ui.picks=[]
	ui.page="" if reedit or not carry.is_empty() else "curve_modes"
	ui.fold=false
	ui.return_page=""
	if reedit:ui.snap=true
	ui.note.hide()
	refresh()
	_select(draft.selected)

func _seed(p):
	draft.add_point(app.book.anchor(p).p)
	if _accept(draft.bind_end(app.book,true,p)):
		bindings[0]=p
		app.pen.y=draft.knots[0].y

func idle()->bool:
	return editing=="" and (draft.knots.is_empty() or (draft.knots.size()==1 and ui.flow.seed!="" and bindings.get(0,{})==ui.flow.tail_pick()))

func _again(tail:=""):
	lane_undo={}
	var lanes=draft.lanes
	draft=Draft.new()
	draft.lanes=lanes
	app.pen.lanes=lanes
	ui.flow.seed=tail
	bindings={}
	choices=[]
	last_valid.clear()
	drag_state={}
	aim_state={}
	active_guides=[]
	handles=false
	auto_corner=true
	mode=repeat_mode
	ui.page=""
	ui.return_page=""
	ui.fold=false
	ui.picks=[]
	ui.note.hide()
	var pick=ui.flow.tail_pick()
	if not pick.is_empty():_seed(pick)
	else:ui.flow.seed=""
	refresh()

func _close(save:bool):
	var selected=editing
	if save:
		if draft.knots.size()<2:
			ui.toast(ui.t("至少放置两个点","Place at least two points."),true)
			return
		if mode in ["three","corner"] and draft.knots.size()<3:
			ui.toast(ui.t("再点一个位置完成三点曲线","Place all three points first."),true)
			return
		if mode=="arc":
			ui.toast(ui.t("先确定圆弧方向","Set the arc direction first."),true)
			return
		# Recheck live bindings. A pending single-end curve may be extended,
		# but it must not be built from the untrimmed preview.
		refresh()
		if result.has("trim_failure"):
			ui.toast(_message(result),true)
			return
		var tx=Guard.new(app.book)
		var use_pair:bool=pair and editing=="" and bindings.is_empty()
		var saved=tx.commit_curve_paired(draft,_parallel_specs if use_pair else Callable(),app.junction.validate.bind(app))
		if not _accept(saved):return
		selected=saved.id
		if editing=="":
			var free=not _finish_bound() and not use_pair
			ui.flow.record(saved.id if free else "")
			app.rebuild()
			app.pen.y=app.book.by_id[saved.id].points[-1].y
			_again(ui.flow.seed)
			return
		original_lane=1
		original_station=0.5
	draft=null
	controls.clear()
	last_valid.clear()
	result={}
	bindings={}
	choices=[]
	drag_state={}
	aim_state={}
	active_guides=[]
	ui.set_curve_preview(PackedVector3Array())
	ui.page=""
	ui.return_page=""
	ui.fold=false
	app.set_mode("select")
	app.selected=selected
	app.station=original_station
	app.lane_index=original_lane
	if save:app.rebuild()
	else:app.show_selection()

func back()->bool:
	if ui.page in ["number","settings","help","view","menu"]:return false
	if ui.page!="":
		ui.page=""
		ui.fold=false
	elif idle():_close(false)
	else:ui.toast(ui.t("点 × 取消，点勾应用","Tap × to cancel or ✓ to apply."))
	return true

func _name(kind:String)->String:
	var narrow:bool=ui.safe.size.x<706
	match kind:
		"corner":return ui.t("简单弯","Curve") if narrow else ui.t("简单弯","Simple")
		"three":return ui.t("三点","3 pt") if narrow else ui.t("三点","3 points")
		"line":return ui.t("直线","Line")
		"s":return ui.t("S 弯","S") if narrow else ui.t("S 弯","S bend")
		"arc":return ui.t("圆弧","Arc")
		_:return ui.t("连续弯","Cont.") if narrow else ui.t("连续弯","Continuous")

func _elev_badge()->String:
	if draft.knots.is_empty() or (draft.knots.size()==1 and bindings.has(0)):return "%dm"%roundi(app.pen.y)
	var lo:float=INF
	var hi:float=-INF
	for k in draft.knots:
		lo=minf(lo,float(k.y))
		hi=maxf(hi,float(k.y))
	if hi-lo>0.4:return "%d↗%d"%[roundi(lo),roundi(hi)]
	return "%dm"%roundi(lo)

func set_floor(h:float):
	app.pen.y=h
	if draft.knots.is_empty():
		refresh()
		return
	if draft.knots.size()==1:
		if not bindings.has(0):draft.knots[0].y=h
		refresh()
		return
	if editing=="" and bindings.is_empty():
		var lo:float=INF
		for k in draft.knots:lo=minf(lo,float(k.y))
		var delta:float=h-lo
		if ui.draft_lift.reason(ui)=="":
			if absf(delta)>0.01:
				ui.draft_lift.begin(ui)
				ui.draft_lift.change(ui,ui.draft_lift.offset+delta)
				ui.draft_lift.finish(ui,false)
		else:
			for k in draft.knots:k.y=maxf(0.0,float(k.y)+delta)
		refresh()
		return
	if draft.selected>=0 and not bindings.has(draft.selected):
		_accept(draft.set_height(draft.selected,h,null))
		refresh()

func floating(left,top,right,bottom):
	var narrow:bool=ui.safe.size.x<706
	ui._cluster([["menu",ui.t("工坊","Menu")],["view",ui.t("视图","View")]],Vector2(left,top))
	var top_actions=[]
	if _current().get("via")=="arc" and draft.selected==draft.knots.size()-1:
		top_actions.append(["extend_run",ui.t("沿切线延长","Extend along tangent"),ui.t("延长","Extend")])
	if choices.size()>1:top_actions.append(["layers",ui.t("换车道","Pick lane"),ui.t("换车道","Lanes")])
	if editing=="" and bindings.is_empty():
		top_actions.append(["pair",ui.t("双线平行","Pair"),"","active" if pair else ""])
	top_actions.append(["angle_snap",ui.t("角度对齐","Angle snap"),"","active" if ui.angle_snap else ""])
	top_actions.append(["snap",ui.t("吸附车道","Snap to lane"),"" if narrow else ui.t("吸附","Snap"),"active" if ui.snap and not pair else ""])
	ui._cluster(top_actions,Vector2(right,top),true)
	if (draft.knots.size()==1 or _host_arc()) and ui.page=="" and editing=="" and ui.lane_key=="":
		var switches=[]
		for kind in ["line","corner","smooth","arc"]:
			switches.append(["via_"+kind,_name(kind),_name(kind),"active" if kind==("arc" if _host_arc() else mode) else ""])
		ui._mini_bar(switches,ui.blocks[-1].position.x-4,top,4)
	var history=[["back",ui.t("返回","Back")]]
	if idle():
		ui.flow.history(history)
		if not draft.knots.is_empty():history.append(["new_start",ui.t("另起","New"),ui.t("另起","New")])
	elif not draft.knots.is_empty():history.append(["undo",ui.t("撤回换道","Undo lane change") if not lane_undo.is_empty() else ui.t("撤回末点","Undo last point")])
	ui.draft_lift.history(ui,history)
	var display_mode:String="arc" if _host_arc() or _is_chord_arc() else mode
	var actions=[["curve",ui.t("切换线形","Choose segment"),_name(display_mode),"active" if ui.page=="curve_modes" else ""],
		["elev_pop",ui.t("层高","Height"),_elev_badge(),"active" if ui.popover=="elev" else ""],
		["curve_detail",ui.t("调参数","Adjust"),"" if narrow else ui.t("参数","Adjust")]]
	if not idle() and not draft.knots.is_empty() and mode!="arc" and not _finish_bound():
		actions.append(["arc",_name("arc"),"" if narrow else _name("arc")])
	if idle():actions.append(ui.flow.finish())
	else:actions.append(["cancel",ui.t("取消本次","Cancel draft")])
	if draft.knots.size()>=2:
		var confirm=ui.t("建造","Build") if editing.is_empty() else ui.t("应用","Apply")
		if ui.review.tail.eligible():
			actions.append(["ok",ui.t("预览终点标高建议","Preview end height"),ui.t("建议","Review"),"active"])
		elif result.has("trim_failure"):
			actions.append(["ok",ui.t("接头受阻，查看原因","Blocked joint. Show reason"),ui.t("受阻","Blocked"),"alert"])
		else:actions.append(["ok",confirm,confirm,"primary"])
	ui._lane_actions(history,actions)
	ui._cluster(history,Vector2(left,bottom))
	ui._cluster(actions,Vector2(right,bottom),true)
	if ui.popover=="elev":
		var chips:Array=[]
		var active_y:float=float(_current().get("y",app.pen.y)) if not bindings.has(draft.selected) and not draft.knots.is_empty() else app.pen.y
		for h in [0,9,18,27,36]:
			chips.append(["el_"+str(h),str(h)+"m",str(h)+"m","active" if is_equal_approx(active_y,float(h)) else "",false])
		ui._mini_bar(chips,right,bottom-ui.H-3,10)

func change_lane(key:String,pick:Dictionary)->bool:
	var i=0 if key=="first" else draft.knots.size()-1
	if not bindings.has(i) or not _accept(draft.bind_end(app.book,i==0,pick)):return false
	lane_undo={"i":i,"prior":bindings[i]}
	bindings[i]=pick
	_realign()
	_select(i)
	refresh()
	return true

func _step(key:String,title:String):
	ui._step(key,title,formatted(key))

func _current()->Dictionary:
	return draft.knots[draft.selected] if active() and draft.selected>=0 else {}

func _finish_bound()->bool:
	return draft.knots.size()>1 and bindings.has(draft.knots.size()-1)

func _host_arc()->bool:
	return editing=="" and draft.knots.size()==2 and bindings.has(0) and draft.knots[1].via=="arc"

func _is_chord_arc()->bool:
	return active() and draft.knots.size()==2 and draft.knots[1].get("via","")=="arc" and not bindings.has(0) and not bindings.has(1)

func _chord_endpoints()->Array:
	if controls.size()>=2 and not _is_chord_arc():return [controls[0],controls[1]]
	return [_vector(draft.knots[0]),_vector(draft.knots[1])]

func _apply_chord_arc(a:Vector3,b:Vector3,deg_turn:float)->bool:
	if not _fit_chord(draft,a,b,deg_turn):
		ui.toast(ui.t("弦长超出圆弧范围","Chord outside arc limits."),true)
		return false
	radius=draft.knots[1].radius
	turn=draft.knots[1].turn
	return true

func _fit_chord(target,a:Vector3,b:Vector3,deg_turn:float)->bool:
	var chord:=Vector2(b.x-a.x,b.z-a.z)
	var L:float=chord.length()
	if L<Draft.Path.MIN_SPAN or L>10000.0:return false
	var sgn:float=1.0 if deg_turn>=0.0 else -1.0
	var lower:=maxf(1.0,rad_to_deg(2.0*asin(L/10000.0)))
	var upper:=rad_to_deg(2.0*asin(minf(1.0,L*0.5)))
	var mag:=clampf(minf(absf(deg_turn),360.0-absf(deg_turn)),lower,upper)
	var r:=clampf(L/(2.0*sin(deg_to_rad(mag*0.5))),1.0,5000.0)
	if absf(deg_turn)>180.0:mag=360.0-mag
	var signed_turn:float=mag*sgn
	var d_a:=chord.normalized().rotated(-deg_to_rad(signed_turn*0.5))
	var arm:float=minf(r*0.4,20.0)
	target.knots[0].x=a.x
	target.knots[0].y=a.y
	target.knots[0].z=a.z
	target.knots[0].hx=d_a.x*arm
	target.knots[0].hz=d_a.y*arm
	target.knots[1].x=b.x
	target.knots[1].y=b.y
	target.knots[1].z=b.z
	target.knots[1].via="arc"
	target.knots[1].radius=Draft.Path.stable_parameter(r)
	target.knots[1].turn=Draft.Path.stable_parameter(signed_turn)
	return true

func _corner_max_radius(target,i:int)->float:
	if i<1 or i+1>=target.knots.size():return 0.0
	if target.knots[i].get("via","")!="line" or target.knots[i+1].get("via","")!="line":return 0.0
	var p0:=Vector2(target.knots[i-1].x,target.knots[i-1].z)
	var p1:=Vector2(target.knots[i].x,target.knots[i].z)
	var p2:=Vector2(target.knots[i+1].x,target.knots[i+1].z)
	var leg1:float=p0.distance_to(p1)
	var leg2:float=p1.distance_to(p2)
	if leg1<0.5 or leg2<0.5:return 0.0
	var d1:=p0.direction_to(p1)
	var d2:=p1.direction_to(p2)
	var ang:float=absf(d1.angle_to(d2))
	if ang<0.02 or ang>PI-0.05:return 0.0
	return minf(5000.0,minf(leg1,leg2)*0.985/maxf(0.001,tan(ang*0.5)))

func _apply_corner_round(i:int,preferred:float)->bool:
	var max_r:float=_corner_max_radius(draft,i)
	if max_r<1.0:
		draft.knots[i].erase("round")
		return false
	var target_r:float=max_r if auto_corner else preferred
	var r:float=clampf(target_r,1.0,max_r)
	var res:Dictionary=draft.set_round(i,r)
	if res.ok:corner_radius=draft.knots[i].round
	return res.ok

func _refit_rounds():
	var selected:int=draft.selected
	for i in range(1,draft.knots.size()-1):
		if draft.knots[i].has("round"):
			_apply_corner_round(i,draft.knots[i].round)
	draft.selected=selected

func _solve_corner_apex(p0:Vector3,d0:Vector2,p2:Vector3,d2:Vector2):
	var a2:=Vector2(p0.x,p0.z)
	var b2:=Vector2(p2.x,p2.z)
	var ix=_line_intersect(a2,d0,b2,d2)
	if ix==null:return null
	var t0:float=(ix-a2).dot(d0)
	var t2:float=(b2-ix).dot(d2)
	if t0<0.6 or t2<0.6:return null
	var frac:float=t0/maxf(0.001,t0+t2)
	return Vector3(ix.x,lerpf(p0.y,p2.y,frac),ix.y)

func _guide_sources(origin:Vector3,skip_idx:int=-1)->Array:
	var sources:Array=[]
	if bindings.has(0) and _has_host(0) and (skip_idx==1 or (skip_idx<0 and controls.size()==1)):
		var hd:Vector3=app.book.anchor(bindings[0]).d
		var h2:=Vector2(hd.x,hd.z)
		if h2.length()>0.01:
			sources.append({"p":Vector2(controls[0].x,controls[0].z),"d":h2.normalized(),"host":true})
	elif skip_idx>=2 and skip_idx<controls.size():
		var a:=Vector2(controls[skip_idx-2].x,controls[skip_idx-2].z)
		var b:=Vector2(controls[skip_idx-1].x,controls[skip_idx-1].z)
		if a.distance_to(b)>0.5:
			sources.append({"p":b,"d":a.direction_to(b),"host":true})
	elif skip_idx<0 and controls.size()>=2:
		var a:=Vector2(controls[-2].x,controls[-2].z)
		var b:=Vector2(controls[-1].x,controls[-1].z)
		if a.distance_to(b)>0.5:
			sources.append({"p":b,"d":a.direction_to(b),"host":true})
	else:
		var ref:Vector2=ui._ref_axis(origin)
		sources.append({"p":Vector2(origin.x,origin.z),"d":ref,"host":false})
	# Gather up to 5 nearest existing road endpoints for guide-line intersections.
	var cands:Array=[]
	for rd in app.book.roads:
		if rd.id==editing:continue
		var pts:PackedVector3Array=rd.points
		if pts.size()<2:continue
		for is_end in [false,true]:
			var ep:Vector3=pts[-1] if is_end else pts[0]
			var tan3:Vector3=(pts[-1]-pts[-2]) if is_end else (pts[1]-pts[0])
			var t2:=Vector2(tan3.x,tan3.z)
			if t2.length()<0.01:continue
			var d_sq:float=Vector2(ep.x-origin.x,ep.z-origin.z).length_squared()
			cands.append({"d_sq":d_sq,"p":Vector2(ep.x,ep.z),"d":t2.normalized(),"host":false})
	cands.sort_custom(func(x,y):return x.d_sq<y.d_sq)
	for j in mini(5,cands.size()):
		sources.append(cands[j])
	return sources

func _line_intersect(p1:Vector2,d1:Vector2,p2:Vector2,d2:Vector2):
	var denom:float=d1.cross(d2)
	if absf(denom)<0.05:return null
	var t:float=(p2-p1).cross(d2)/denom
	return p1+d1*t

func _compute_guides(origin:Vector3,raw:Vector3,lock_host_tangent:bool=false,skip_idx:int=-1)->Dictionary:
	var out:Dictionary={"p":raw,"guides":[],"snap_kind":""}
	var sources:Array=_guide_sources(origin,skip_idx)
	var raw2:=Vector2(raw.x,raw.z)
	var raw_px:Vector2=_screen(raw)
	# First: if host tangent lock requested (corner point 2 starting on a road), project straight along host tangent!
	if lock_host_tangent and not sources.is_empty() and sources[0].host:
		var hp:Vector2=sources[0].p
		var hd:Vector2=sources[0].d
		var along:float=(raw2-hp).dot(hd)
		if along<Draft.Path.MIN_SPAN:
			out.snap_kind="behind"
			return out
		else:
			var proj2:=hp+hd*along
			var proj3:=Vector3(proj2.x,raw.y,proj2.y)
			out.p=proj3
			out.snap_kind="tangent"
			out.guides.append({"a":hp,"b":proj2,"kind":"tangent"})
			return out
	if not ui.angle_snap:
		return out
	var rays:Array=[]
	for s in sources:
		for rot in [0.0,PI*0.5]:
			rays.append({"p":s.p,"d":s.d.rotated(rot),"host":s.host,"perp":rot>0.1})
	# Second: check guide-line intersections (CS iconic corner snap!)
	var best_ix_px:=15.0
	var best_ix=null
	var best_pair:Array=[]
	for a_i in rays.size():
		if not rays[a_i].host:continue
		for b_i in range(a_i+1,rays.size()):
			var ix=_line_intersect(rays[a_i].p,rays[a_i].d,rays[b_i].p,rays[b_i].d)
			if ix==null:continue
			var ix3:=Vector3(ix.x,raw.y,ix.y)
			if ix.distance_to(Vector2(origin.x,origin.z))<0.8:continue
			var d_px:float=raw_px.distance_to(_screen(ix3))
			if not drag_state.is_empty() and drag_state.has("intersection") and ix.is_equal_approx(drag_state.intersection):d_px-=4.0
			if d_px<best_ix_px:
				best_ix_px=d_px
				best_ix=ix3
				best_pair=[rays[a_i],rays[b_i]]
	if best_ix!=null:
		drag_state.erase("angle")
		if not drag_state.is_empty():drag_state.intersection=Vector2(best_ix.x,best_ix.z)
		out.p=best_ix
		out.snap_kind="intersect"
		for r in best_pair:
			out.guides.append({"a":r.p,"b":Vector2(best_ix.x,best_ix.z),"kind":"intersect"})
		return out
	# Third: soft snap to 0/45/90/135/180° relative to primary reference axis
	drag_state.erase("intersection")
	var delta:=Vector2(raw.x-origin.x,raw.z-origin.z)
	var dist:float=delta.length()
	if dist>=8.0 and not sources.is_empty():
		var ref:Vector2=sources[0].d
		var signed_deg:float=rad_to_deg(ref.angle_to(delta))
		for a in [0.0,45.0,90.0,135.0,180.0,-45.0,-90.0,-135.0,-180.0]:
			var tolerance:=8.0 if drag_state.get("angle")==a else 6.0
			if absf(signed_deg-a)<=tolerance:
				if not drag_state.is_empty():drag_state.angle=a
				var d:=ref.rotated(deg_to_rad(a))
				var snp2:=Vector2(origin.x+d.x*dist,origin.z+d.y*dist)
				out.p=Vector3(snp2.x,raw.y,snp2.y)
				out.snap_kind="angle"
				out.guides.append({"a":Vector2(origin.x,origin.z),"b":snp2,"kind":"angle","deg":absf(a)})
				return out
	drag_state.erase("angle")
	return out

func _parallel_specs(rd:Dictionary)->Array:
	var specs:Array=[]
	var widest:float=float(rd.lanes)
	var step:float=widest*3.6+2.0+maxf(0.05,app.tools.gap)
	for i in range(1,int(app.tools.copies)):
		specs.append(app.book.parallel_spec(rd,step*i*(-1 if app.on_left else 1),app.alternating and i%2==1))
	return specs

func _parallel_previews(rd:Dictionary)->Array:
	var items:Array=[]
	var p:PackedVector3Array=rd.points
	var tangs:PackedVector3Array=rd.get("tangents",PackedVector3Array())
	if p.size()<2:return items
	for spec in _parallel_specs({"id":"","lanes":draft.lanes}):
		var off:float=spec.offset
		var rev:bool=spec.reverse
		var pts:=PackedVector3Array()
		for j in p.size():
			var d:Vector3=tangs[j] if j<tangs.size() else (p[mini(j+1,p.size()-1)]-p[maxi(j-1,0)])
			pts.append(p[j]+d.cross(Vector3.UP).normalized()*off)
		if rev:pts.reverse()
		items.append({"points":pts,"lanes":draft.lanes})
	return items

func _can_insert()->bool:
	var i:int=draft.selected
	if i<1 or i>=draft.knots.size() or draft.knots.size()>=Draft.Path.MAX_KNOTS:return false
	var k:Dictionary=draft.knots[i]
	if k.get("via","")=="arc" or k.has("run"):return false
	return true

func _insert_point():
	if not _can_insert():return
	var i:int=draft.selected
	var a:=controls[i-1]
	var b:=controls[i]
	var mid:Vector3=a.lerp(b,0.5)
	if result.ok and draft.knots[i].via!="line" and result.has("stations") and i<result.stations.size():
		var s_mid:float=(result.stations[i-1]+result.stations[i])*0.5
		var idx:int=clampi(result.chain.bsearch(s_mid),0,result.points.size()-1)
		mid=result.points[idx]
	if a.distance_to(mid)<0.5 or b.distance_to(mid)<0.5:
		ui.toast(ui.t("当前路段过短，无法插入点","This segment is too short to split."),true)
		return
	var was_end_bound:bool=bindings.has(draft.knots.size()-1)
	var old_end_idx:int=draft.knots.size()-1
	var end_pick:Dictionary=bindings.get(old_end_idx,{})
	var new_k:Dictionary={"x":mid.x,"y":mid.y,"z":mid.z,"via":draft.knots[i].via}
	if new_k.via=="s":
		new_k.via="smooth"
		draft.set_span(i,"smooth")
	draft.knots.insert(i,new_k)
	_refit_rounds()
	if was_end_bound:
		bindings.erase(old_end_idx)
		bindings[old_end_idx+1]=end_pick
	_select(i)
	ui.toast(ui.t("已在段中插入控制点","Inserted a point on the segment."))
	refresh()

func content():
	var parent=ui.inner
	if ui.page=="curve_modes":
		ui._label(parent,ui.t("下一段","Next segment"),ui.ACC,16)
		for row_keys in [["corner","line"],["three","smooth"]]:
			var row=ui._row()
			for k in row_keys:ui._button(row,"via_"+k,_name(k),2 if mode==k else 0)
		var b_row=ui._row()
		ui._button(b_row,"via_s",_name("s"),2 if mode=="s" else 0)
		ui._button(b_row,"via_arc",ui.t("圆弧 · 两点","Arc · 2 pt"),2 if mode=="arc" else 0)
		return
	if ui.page=="curve_lanes":
		ui._label(parent,ui.t("顺接车道","Connect a lane"),ui.ACC,16)
		for i in choices.size():
			var pick=choices[i]
			var label=app.book.by_id[pick.id].name+ui.t(" · 第 %d 道"," · Lane %d")%pick.lane
			var bound=bindings.get(draft.selected,{})
			ui._wide(parent,"pick_"+str(i),label,2 if bound.get("id")==pick.id and bound.get("lane")==pick.lane else 0)
		return
	var k=_current()
	var via=k.get("via","")
	var title=ui.t("控制点 %d / %d","Point %d / %d")%[draft.selected+1,draft.knots.size()]
	ui._label(parent,title if not k.is_empty() else ui.t("绘制参数","Drawing options"),ui.ACC,15)
	# Keep the existing point controls above the fold when reshaping.
	if pair and editing=="" and bindings.is_empty():
		_step("gap",ui.t("路缘间距","Edge spacing"))
		_step("copies",ui.t("含原路总数","Roads in all"))
		var prow=ui._row()
		ui._button(prow,"side",ui.t("左侧","Left") if app.on_left else ui.t("右侧","Right"),2)
		ui._button(prow,"reverse",ui.t("交替反向","Alternate") if app.alternating else ui.t("同向","Same way"),2)
	if editing=="":ui.draft_lift.row(ui)
	if via=="arc" or mode=="arc" or _is_chord_arc():
		_step("c_radius",ui.t("半径","Radius"))
		_step("c_turn",ui.t("转角","Turn"))
		var row=ui._row()
		ui._button(row,"mirror",ui.t("向右","Right") if turn>0 else ui.t("向左","Left"),2)
		ui._button(row,"half_arc","180°")
		ui._button(row,"long_arc","270°")
		if _is_chord_arc():
			ui._label(parent,ui.t("两点弦圆弧：改角度或半径时两端保持不动。","Chord arc: both endpoints stay pinned."))
	elif k.has("round") or mode=="corner":
		_step("c_radius",ui.t("圆角半径","Corner R"))
		if not auto_corner and (k.has("round") or _simple_corner()):
			ui._button(parent,"full_round",ui.t("最大切线圆角","Full tangent curve"),2)
	elif via=="s" or mode=="s":
		_step("c_sway",ui.t("侧移","S offset"))
		ui._button(parent,"mirror",ui.t("翻转 S 弯","Mirror S bend"))
	if bindings.has(draft.selected):
		ui._button(parent,"detach",ui.t("解除车道吸附","Detach lane") if bindings[draft.selected].lane>0 else ui.t("解除末端顺接","Detach road end"))
	elif not k.is_empty():
		_step("c_height",ui.t("当前点标高","Point height"))
		if _can_handle():
			var row=ui._row()
			ui._button(row,"handles",ui.t("拖手柄","Handle"),2 if handles else 0)
			ui._button(row,"automatic",ui.t("自动切向","Auto"))
	if via in ["line","smooth","s"] and not k.has("run") and not k.has("round") and not draft.knots[draft.selected-1].has("round"):
		var srow=ui._row()
		ui._button(srow,"smooth_span",ui.t("改为平滑","Smooth"))
		if _can_insert():ui._button(srow,"insert_pt",ui.t("插入点","Insert"))
	elif _can_insert():
		ui._button(parent,"insert_pt",ui.t("插入中点","Insert midpoint"))
	if not k.is_empty():
		if k.has("run"):_step("c_run",ui.t("直段长度","Length"))
		if not _finish_bound() and not ui.buttons.has("extend_run") and _has_heading():
			ui._button(parent,"extend_run",ui.t("末端沿切线延长","Extend along tangent"))
	_step("c_lanes",ui.t("车道数","Lanes"))
	if editing!="":ui.draft_lift.row(ui)
	ui._label(parent,ui.t("点控制点重选。左右滑数值，点数值直接输入。","Tap any point to edit. Slide values or tap to type."))

func value(key:String)->float:
	match key:
		"c_radius":
			if _simple_corner():return draft.knots[1].get("round",corner_radius)
			return _current().get("round",corner_radius) if (_current().has("round") or mode=="corner") else radius
		"c_turn":return absf(turn)
		"c_sway":return absf(sway)
		"c_height":return _current().get("y",0.0)
		"c_run":return run
		"gap","copies":return app.tools[key]
		_:return draft.lanes

func formatted(key:String)->String:
	if key=="gap" and app.tools.gap<0.05:return "0.05 m"
	var unit=ui.LIMITS[key][3]
	return ("%.1f"%value(key) if unit==" m" else str(roundi(value(key))))+unit

func set_value(key:String,n:float):
	lane_undo={}
	var k=_current()
	match key:
		"c_radius","c_turn":
			if key=="c_radius" and (k.has("round") or mode=="corner"):
				auto_corner=false
				corner_radius=clampf(n,1.0,5000.0)
				if k.has("round"):_apply_corner_round(draft.selected,corner_radius)
				elif _simple_corner():_realign()
			elif _is_chord_arc():
				var ends:=_chord_endpoints()
				var a:Vector3=ends[0]
				var b:Vector3=ends[1]
				if key=="c_radius":
					var L:float=Vector2(b.x-a.x,b.z-a.z).length()
					var min_r:float=maxf(1.0,L*0.5)
					var target_r:float=clampf(n,min_r,5000.0)
					if n<min_r-0.01:
						ui.toast(ui.t("弦长 %.1f m，半径至少 %.1f m","Chord %.1f m · min radius %.1f m")%[L,min_r],true)
					var alpha:float=rad_to_deg(2.0*asin(clampf(L/(2.0*target_r),0.0,1.0)))
					var sgn:float=1.0 if turn>=0.0 else -1.0
					var next_mag:float=alpha if absf(turn)<=180.0 else (360.0-alpha)
					_apply_chord_arc(a,b,clampf(next_mag,1.0,359.0)*sgn)
				else:
					var sgn:float=1.0 if turn>=0.0 else -1.0
					_apply_chord_arc(a,b,clampf(n,1.0,359.0)*sgn)
			else:
				if key=="c_radius":radius=n
				else:turn=n*signf(turn)
				if k.get("via")=="arc":_accept(draft.set_arc(draft.selected,radius,turn))
		"c_sway":
			sway=n*signf(sway)
			if k.get("via")=="s":_accept(draft.set_span(draft.selected,"s",sway))
		"c_run":
			run=n
			_accept(draft.set_run(draft.selected,run))
		"c_height":_accept(draft.set_height(draft.selected,n,k.get("grade")))
		"c_lanes":draft.lanes=int(n)
	refresh()

func _page(name:String):
	ui.page="" if ui.page==name else name
	ui.fold=false
	ui.last_page=""
	ui.return_page=""

func press(id:String)->bool:
	if not active():
		if id not in ["curve","curve_edit"]:return false
		_open(id=="curve_edit")
		return true
	if id!="elev_pop":ui.popover=""
	if id.begins_with("via_") and _host_arc() and ui.page=="":
		if id=="via_arc":return true
		draft.undo_point()
		_select(0)
	if id not in ["undo","layers","curve_detail","snap","curve","view","menu","fold","angle_snap","pair","elev_pop"]:lane_undo={}
	match id:
		"done":_close(false)
		"cancel","new_start":
			if editing!="":_close(false)
			else:_again()
		"ok":_close(true)
		"curve":_page("curve_modes")
		"curve_detail":_page(id)
		"layers":_page("curve_lanes")
		"snap":
			if pair:
				pair=false
				ui.snap=true
				refresh()
			else:ui.snap=not ui.snap
		"angle_snap":
			ui.angle_snap=not ui.angle_snap
			ui.toast(ui.t("已开启 90°/45°/平行对齐","Angle snap 90°/45°/parallel On") if ui.angle_snap else ui.t("已关闭角度对齐（自由角度）","Angle snap Off (free angle)"))
			refresh()
		"pair":
			if editing!="" or not bindings.is_empty():
				ui.toast(ui.t("仅自由新建曲线支持双线并行","Pair works on new unbound curves only."),true)
			else:
				pair=not pair
				ui.toast(ui.t("已开启双线平行曲线","Paired curve On") if pair else ui.t("已关闭双线平行曲线","Paired curve Off"))
				refresh()
		"side","reverse":
			app.toggle_pair(id)
			refresh()
		"insert_pt":_insert_point()
		"full_round":
			auto_corner=true
			if _current().has("round"):_apply_corner_round(draft.selected,corner_radius)
			elif _simple_corner():_realign()
			refresh()
		"undo","redo":
			if id=="undo" and not lane_undo.is_empty():
				var i=lane_undo.i
				if _accept(draft.bind_end(app.book,i==0,lane_undo.prior)):
					bindings[i]=lane_undo.prior
					_realign()
					_select(i)
					refresh()
				lane_undo={}
			elif idle():
				ui.flow.travel(id)
				_again(ui.flow.seed)
			elif not draft.knots.is_empty():
				bindings.erase(draft.knots.size()-1)
				var chord=_is_chord_arc()
				draft.undo_point()
				if chord:
					draft.knots[0].erase("hx")
					draft.knots[0].erase("hz")
				active_guides=[]
				choices=[]
				handles=false
				if draft.knots.size()<=1 or (draft.knots.size()==2 and repeat_mode in ["three","corner"]):mode=repeat_mode
				_select(draft.selected)
				ui.page=""
				refresh()
		"arc","via_arc":
			if _finish_bound():
				ui.toast(ui.t("请先解除末端吸附","Detach the end lane first."),true)
				return true
			repeat_mode="arc"
			mode="arc"
			handles=false
			ui.page=""
			if _has_heading():_append_arc(id=="arc" or draft.knots.size()>1)
			else:refresh()
		"detach":
			if _accept(draft.bind_end(app.book,draft.selected==0,{})):
				bindings.erase(draft.selected)
				choices=[]
				refresh()
		"mirror","long_arc","half_arc":
			if _current().get("via")=="arc" or mode=="arc" or _is_chord_arc():
				if id=="half_arc":turn=180.0*(1.0 if turn>=0.0 else -1.0)
				elif id=="long_arc":turn=270.0*(1.0 if turn>=0.0 else -1.0)
				else:turn=-turn
				set_value("c_turn",absf(turn))
			else:
				sway=-sway
				set_value("c_sway",absf(sway))
		"handles":
			handles=not handles
			ui.page=""
		"automatic":
			_accept(draft.set_handle(draft.selected,Vector2.ZERO))
			handles=false
			refresh()
		"smooth_span":
			if _accept(draft.set_span(draft.selected,"smooth")):
				mode="smooth"
				ui.page=""
				refresh()
		"extend_run":
			if _accept(draft.extend_line(run,-1,app.book)):
				_select(draft.selected)
				mode="smooth"
				ui.page=""
				ui.fold=false
				refresh()
		_:
			if id.begins_with("via_"):
				mode=id.trim_prefix("via_")
				repeat_mode=mode
				if mode=="corner":auto_corner=true
				handles=false
				ui.page=""
				refresh()
			elif id.begins_with("pick_"):
				var pick=choices[int(id.trim_prefix("pick_"))]
				if _accept(draft.bind_end(app.book,draft.selected==0,pick)):
					bindings[draft.selected]=pick
					_realign()
					ui.page=""
					refresh()
			else:return false
	return true

func _has_heading()->bool:
	return draft.knots.size()>1 or (not draft.knots.is_empty() and (draft.knots[0].has("hx") or bindings.has(0)))

func _append_arc(show_settings:=true):
	var height:float=app.pen.y if draft.knots.size()==1 and bindings.has(0) else -1.0
	if not _accept(draft.add_arc(radius,turn,height)):
		mode="smooth"
		return
	_select(draft.selected)
	mode="smooth"
	ui.page="curve_detail" if show_settings else ""
	ui.fold=false
	ui.last_page=""
	refresh()

func _select(i:int):
	draft.selected=i
	handles=false
	var k=_current()
	if k.has("radius"):
		radius=k.radius
		turn=k.turn
	if k.has("sway"):sway=k.sway
	if k.has("run"):run=k.run
	choices=[]
	if _has_host(i) and bindings[i].lane>0:choices=_hits(_screen(app.book.anchor(bindings[i]).p),true)

func _has_host(i:int)->bool:
	return bindings.has(i) and app.book.by_id.get(bindings[i].id,{}).get("points",[]).size()>=2

func _hits(pos:Vector2,force:=false)->Array:
	if (not ui.snap or pair) and not force:return []
	var hits=app._pick(pos)
	if not editing.is_empty():hits=hits.filter(func(p):return p.id!=editing)
	return hits

func _vector(k)->Vector3:
	return Vector3(k.x,k.y,k.z)

func _screen(p:Vector3)->Vector2:
	return app.site.cam.unproject_position(p)

func point():
	if draft.selected<0 or draft.selected>=controls.size():return null
	return controls[draft.selected]

func _direction()->Vector3:
	if draft.selected<0:return Vector3.ZERO
	if _has_host(draft.selected):return app.book.anchor(bindings[draft.selected]).d
	var k=_current()
	if k.has("hx"):return Vector3(k.hx,0,k.hz).normalized()
	if result.ok:
		var idx=result.chain.bsearch(result.stations[draft.selected])
		return result.tangents[mini(idx,result.tangents.size()-1)]
	return Vector3.RIGHT

func _near(pos)->int:
	var dist=24.0
	var nearest=-1
	for i in controls.size():
		var d=pos.distance_to(_screen(controls[i]))
		if d<=dist:
			dist=d
			nearest=i
	return nearest

func _can_handle()->bool:
	var i=draft.selected
	if i<0 or bindings.has(i) or _is_chord_arc():return false
	var via=_current().get("via","")
	if via in ["line","arc"]:return false
	if i+1<draft.knots.size() and draft.knots[i+1].via=="line":return false
	return true

func _knob()->Vector2:
	var origin=_screen(point())
	var dir=origin.direction_to(_screen(point()+_direction()))
	var length=56.0
	if _current().has("hx"):
		length=clampf(origin.distance_to(_screen(point()+Vector3(_current().hx,0,_current().hz))),48,100)
	return origin+dir*length

func reveal_handle():
	if not handles or not _can_handle() or point()==null:return
	var knob=_knob()
	var goal=knob.clamp(ui.map_rect.position+Vector2(26,26),ui.map_rect.end-Vector2(26,26))
	if not knob.is_equal_approx(goal):
		app.site.focus+=app.site.ground_at(knob)-app.site.ground_at(goal)
		app.site.update_camera()

func _realign():
	if not _simple_corner():return
	var selected:int=draft.selected
	_align_corner(draft,bindings)
	draft.selected=selected

func _simple_corner()->bool:
	return editing=="" and mode=="corner" and draft.knots.size()==3 and draft.knots[1].via=="line" and draft.knots[2].via=="line"

func _align_corner(target,ends:Dictionary)->bool:
	var middle:Dictionary=target.knots[1]
	if ends.has(2):
		var finish:Dictionary=app.book.anchor(target._finish)
		var incoming:=Vector2(finish.d.x,finish.d.z).normalized()
		if ends.has(0):
			var start:Dictionary=app.book.anchor(target._start)
			var apex=_solve_corner_apex(start.p,Vector2(start.d.x,start.d.z).normalized(),finish.p,incoming)
			if apex==null:return false
			middle.merge({"x":apex.x,"y":apex.y,"z":apex.z},true)
		else:
			var end2:=Vector2(finish.p.x,finish.p.z)
			var length:float=(end2-Vector2(middle.x,middle.z)).dot(incoming)
			if length<Draft.Path.MIN_SPAN:return false
			var projected:=end2-incoming*length
			middle.x=projected.x
			middle.z=projected.y
	elif ends.has(0):
		var start:Dictionary=app.book.anchor(target._start)
		var axis:=Vector2(start.d.x,start.d.z).normalized()
		var base:=Vector2(start.p.x,start.p.z)
		var projected:=base+axis*maxf(Draft.Path.MIN_SPAN,(Vector2(middle.x,middle.z)-base).dot(axis))
		middle.x=projected.x
		middle.z=projected.y
	var limit:=_corner_max_radius(target,1)
	if limit>=1.0:target.set_round(1,limit if auto_corner else minf(corner_radius,limit))
	else:middle.erase("round")
	return true

func _placement(pos:Vector2)->Dictionary:
	var count:int=draft.knots.size()
	var chord:bool=mode=="arc" and count==1 and not _has_heading()
	var guide_point:bool=count==1 and mode in ["corner","three"]
	var hits:Array=[] if chord or guide_point else _hits(pos)
	var height:float=app.pen.y if count==0 or (count==1 and bindings.has(0)) else controls[-1].y
	var p:Vector3=app.site.ground_at(pos,height)
	p.y=height
	var info:Dictionary={"finger":pos,"p":p,"snap_kind":"","hits":hits,"guides":[],"preview":{},"controls":PackedVector3Array()}
	if not hits.is_empty():
		if drag_state.get("aim",false):
			var prior:Dictionary=drag_state.get("lane",{})
			for index in range(1,hits.size()):
				var hit:Dictionary=hits[index]
				if hit.id==prior.get("id") and hit.lane==prior.get("lane") and hit.dist<=hits[0].dist+1.0:
					hits.push_front(hits.pop_at(index))
					break
			drag_state.lane=hits[0]
		p=app.book.anchor(hits[0]).p
	elif count>0:
		drag_state.erase("lane")
		var lock_axis:bool=count==1 and bindings.has(0) and mode in ["corner","line"]
		var snap:=_compute_guides(controls[-1],p,lock_axis)
		info.guides=snap.guides
		info.snap_kind=snap.snap_kind
		if snap.snap_kind=="behind":return info
		p=snap.p
	info.p=p
	var target=Draft.new()
	for key in ["knots","_start","_finish","_original"]:target.set(key,draft.get(key).duplicate(true))
	target.lanes=draft.lanes
	target.mouth_v=draft.mouth_v
	target.grade_limit=draft.grade_limit
	var ends:=bindings.duplicate()
	var via:String="smooth" if mode in ["three","arc"] or (mode=="corner" and count>=3) else ("line" if mode=="corner" else mode)
	var added:Dictionary=target.add_point(p,via,sway)
	if added.ok and not hits.is_empty():
		added=target.bind_end(app.book,count==0,hits[0])
		if added.ok:ends[count]=hits[0]
	if not added.ok:
		info.error=added
		return info
	if chord:
		if not _fit_chord(target,controls[0],p,turn):
			info.error=Draft.Path.error("radius")
			return info
		info.radius=target.knots[1].radius
		info.turn=target.knots[1].turn
	elif mode=="corner" and count==2 and target.knots[1].via=="line":
		if not _align_corner(target,ends):
			target.knots.remove_at(1)
			target.knots[1].via="smooth"
			target.selected=1
			ends[1]=ends[2]
			ends.erase(2)
			info.fallback=true
		elif target.knots[1].has("round"):
			info.radius=target.knots[1].round
	info.target=target
	info.ends=ends
	var solved:Dictionary=target.preview(app.book)
	if solved.ok:info.preview=solved
	for knot in solved.controls if solved.ok else target.knots:info.controls.append(_vector(knot))
	if info.controls.size()==3 and info.has("radius"):
		var first:Vector3=info.controls[1]-info.controls[0]
		var last:Vector3=info.controls[2]-info.controls[1]
		info.angle_deg=absf(rad_to_deg(Vector2(first.x,first.z).angle_to(Vector2(last.x,last.z))))
	return info

func tap(pos:Vector2,placement:Dictionary={}):
	lane_undo={}
	ui.note.hide()
	ui.popover=""
	active_guides=[]
	var index:=_near(pos) if placement.is_empty() else -1
	if index>=0:
		_select(index)
		if ui.page=="curve_lanes":ui.page=""
	elif mode=="arc" and draft.knots.size()==1 and _has_heading():_append_arc(false)
	elif _finish_bound():
		ui.toast(ui.t("末端已接车道，点参数解除后续画","End attached. Use Adjust to detach before continuing."),true)
	else:
		var candidate:=_placement(pos) if placement.is_empty() else placement
		if candidate.has("target"):
			draft=candidate.target
			bindings=candidate.ends
			_select(draft.selected)
			if bindings.has(draft.selected):choices=candidate.hits
			if draft.knots.size()==1 and bindings.has(0):app.pen.y=draft.knots[0].y
			if candidate.has("turn"):
				mode="smooth"
				_page("curve_detail")
			elif mode=="arc" and _has_heading():_append_arc()
			elif candidate.has("fallback") or (mode=="three" and draft.knots.size()>=3) or (mode=="s" and draft.knots.size()>=2):mode="smooth"
			if ui.page in ["curve_modes","curve_lanes"]:ui.page=""
		elif candidate.has("error"):_accept(candidate.error)
		else:ui.toast(ui.t("请沿箭头点前方","Place ahead of the arrow."),true)
	refresh()
	ui.sync()

func _can_aim()->bool:
	if editing!="" or draft.knots.is_empty() or _finish_bound() or handles:return false
	return mode!="arc" or not _has_heading()

func _update_aim(pos:Vector2):
	aim_state=_placement(pos)
	active_guides=aim_state.guides
	var preview:Dictionary=aim_state.preview
	if not preview.is_empty():
		_show_preview(preview)
		ui.set_curve_preview(preview.points,aim_state.p,_direction())
	else:
		var ghost:PackedVector3Array=controls.duplicate()
		ghost.append(aim_state.p)
		app.road_view.preview({"points":ghost,"lanes":draft.lanes},true)
		ui.set_curve_preview(PackedVector3Array(),aim_state.p,_direction())

func start_drag(pos:Vector2)->bool:
	lane_undo={}
	ui.lane_key=""
	var is_arm=handles and _can_handle() and _knob().distance_to(pos)<=24
	var i=draft.selected if is_arm else _near(pos)
	if i<0:
		if _can_aim():
			ui.note.hide()
			drag_state={"aim":true,"start":pos,"finger":pos}
			_update_aim(pos)
			return true
		return false
	ui.note.hide()
	draft.begin_drag()
	var chord:bool=_is_chord_arc()
	drag_state={"i":i,"arm":is_arm,"chord":chord,"bindings":bindings.duplicate(),"start":pos,
		"origin":controls[i],"choices":choices,"last":last_valid,"finger":pos,"radius":radius,
		"handles":handles,"prior_radius":radius,"prior_turn":turn,"prior_height":app.pen.y,"prior_corner":corner_radius}
	draft.selected=i
	handles=is_arm
	choices=[]
	if _current().get("via")=="arc" and not chord:
		drag_state.radius=_current().radius
		drag_state.axis=(controls[i]-controls[i-1])/drag_state.radius
	return true

func drag(pos:Vector2):
	if drag_state.is_empty():return
	if drag_state.get("aim",false):
		drag_state.finger=pos
		_update_aim(pos)
		return
	var s=drag_state
	active_guides=[]
	s.finger=pos
	var target=s.origin+app.site.ground_at(pos,s.origin.y)-app.site.ground_at(s.start,s.origin.y)
	target.y=s.origin.y
	if s.arm:
		var arm=app.site.ground_at(pos,s.origin.y)-s.origin
		_accept(draft.set_handle(s.i,Vector2(arm.x,arm.z)))
	elif s.get("chord",false):
		var ends:=_chord_endpoints()
		var a:Vector3=ends[0]
		var b:Vector3=ends[1]
		var snap:=_compute_guides(b if s.i==0 else a,target,false,s.i)
		active_guides=snap.guides
		if s.i==0:a=snap.p
		else:b=snap.p
		_apply_chord_arc(a,b,turn)
	elif s.has("axis"):
		var axis=Vector2(s.axis.x,s.axis.z)
		var diff=target-s.origin
		radius=clampf(snappedf(s.radius+Vector2(diff.x,diff.z).dot(axis)/maxf(0.001,axis.length_squared()),0.1),1,5000)
		turn=_current().turn
		_accept(draft.set_arc(s.i,radius,turn))
	else:
		var endpoint=s.i==0 or s.i==draft.knots.size()-1
		choices=_hits(_screen(target)) if endpoint and not (s.i==1 and mode in ["corner","three"]) else []
		if not choices.is_empty():
			if _accept(draft.bind_end(app.book,s.i==0,choices[0])):
				bindings[s.i]=choices[0]
				if s.i==0 and controls.size()==1:app.pen.y=draft.knots[0].y
		else:
			if bindings.has(s.i):
				draft.bind_end(app.book,s.i==0,{})
				bindings.erase(s.i)
			if s.i>0 and not s.arm:
				var lock_axis:bool=s.i==1 and bindings.has(0) and mode in ["line","corner"]
				var g_info:Dictionary=_compute_guides(controls[s.i-1],target,lock_axis,s.i)
				if g_info.snap_kind=="behind":return
				target=g_info.p
				active_guides=g_info.guides
			_accept(draft.move_point(s.i,target))
		if _simple_corner():_realign()
		else:_refit_rounds()
	refresh()

func end_drag(cancelled:bool):
	if drag_state.is_empty():return
	if drag_state.get("aim",false):
		var placement:=aim_state
		var finger:Vector2=drag_state.finger
		cancelled=cancelled or not ui.accepts_map(finger)
		drag_state={}
		aim_state={}
		active_guides=[]
		if not cancelled:
			tap(finger,placement)
		else:
			refresh()
			ui.sync()
		return
	cancelled=cancelled or not ui.accepts_map(drag_state.finger)
	draft.end_drag(not cancelled)
	if cancelled:
		bindings=drag_state.bindings
		choices=drag_state.choices
		last_valid=drag_state.last
		radius=drag_state.prior_radius
		turn=drag_state.prior_turn
		app.pen.y=drag_state.prior_height
		corner_radius=drag_state.get("prior_corner",corner_radius)
		handles=drag_state.handles
	else:
		var arm=handles
		_select(draft.selected)
		handles=arm
	drag_state={}
	active_guides=[]
	refresh()
	ui.sync()

func _show_preview(preview:Dictionary):
	if pair and editing=="" and bindings.is_empty():
		companion_paths=_parallel_previews(preview)
		app.road_view.preview_network([preview]+companion_paths)
	else:app.road_view.preview(preview)

func refresh():
	result=draft.preview(app.book)
	controls.clear()
	for i in draft.knots.size():
		var k=draft.knots[i]
		var p=_vector(k)
		if result.ok:p=_vector(result.controls[i])
		elif _has_host(i):p=app.book.anchor(bindings[i]).p
		elif (k.get("via")=="arc" or k.has("run")) and i<last_valid.size():p=last_valid[i]
		controls.append(p)
	if result.ok:
		last_valid=controls.duplicate()
		_show_preview(result)
	elif controls.size()>=2:
		# Keep a visible red ghost road instead of wiping the preview during an invalid drag.
		app.road_view.preview({"points":controls,"lanes":draft.lanes},true)
	else:
		app.road_view.preview({})
	ui.set_curve_preview(result.points if result.ok else PackedVector3Array(),point(),_direction())

func conflict_point():
	return result.get("trim_detail",{}).get("pos")

func _angle_badge()->String:
	if controls.size()<2:return ""
	var i:int=1 if _simple_corner() else clampi(draft.selected,1,controls.size()-1)
	if i+1<controls.size() and (draft.knots[i].has("round") or mode in ["corner","three"]):
		var d1:=Vector2(controls[i].x-controls[i-1].x,controls[i].z-controls[i-1].z)
		var d2:=Vector2(controls[i+1].x-controls[i].x,controls[i+1].z-controls[i].z)
		if d1.length()>0.5 and d2.length()>0.5:
			var turn_deg:float=absf(rad_to_deg(d1.angle_to(d2)))
			if absf(turn_deg-90.0)<=1.5:return "⊥ 90°"
			if absf(turn_deg-45.0)<=1.5 or absf(turn_deg-135.0)<=1.5:return "∠ %d°"%roundi(turn_deg)
			if turn_deg<=1.5:return "∥ 0°"
			return "∠ %d°"%roundi(turn_deg)
	var a_d:Dictionary={"x":controls[i-1].x,"y":controls[i-1].y,"z":controls[i-1].z}
	var b_d:Dictionary={"x":controls[i].x,"y":controls[i].y,"z":controls[i].z}
	var info:Dictionary=ui._angle_info(a_d,b_d)
	return info.get("label","")

func caption()->String:
	var lanes:String=ui.t("%d 道","%d lanes")%draft.lanes
	if draft.lanes==1:lanes=ui.t("1 道","1 lane")
	if pair:lanes+=" × %d · %.2f m"%[app.tools.copies,maxf(0.05,app.tools.gap)]
	return lanes+"  ·  "+_status()

func _status()->String:
	if not aim_state.is_empty():
		var pr:Dictionary=aim_state.get("preview",{})
		if not pr.is_empty():
			if aim_state.has("radius") and aim_state.has("turn"):
				return "R %.1f m  ·  %+.0f°  ·  %.1f m"%[aim_state.radius,aim_state.turn,pr.length]
			if aim_state.has("radius") and aim_state.has("angle_deg"):
				return "R %.1f m  ·  %.0f°  ·  %.1f m"%[aim_state.radius,aim_state.angle_deg,pr.length]
			return "%.1f m   ·   %.1f%%"%[pr.length,pr.max_grade]
		if aim_state.snap_kind=="behind":return ui.t("请沿箭头点前方","Place ahead of the arrow.")
		if controls.size()>=1:
			var d_m:float=Vector2(aim_state.p.x-controls[-1].x,aim_state.p.z-controls[-1].z).length()
			return "%.1f m"%d_m
	if ui.lane_key!="":return ui.t("按行车方向，从左到右选道","Choose left to right in travel direction")
	if ui.review.tail.eligible():return ui.review.tail.prompt()
	if draft.knots.is_empty():return ui.t("点起点，可接车道","Tap a start point or lane")
	if idle():
		if mode=="arc":return ui.t("点地图续接圆弧，或另起","Tap to extend the arc, or tap New")
		return ui.t("沿箭头续画，或点另起","Continue along the arrow or tap New")
	if result.has("trim_failure"):
		var start=result.side=="a"
		var side=ui.t("起点","Start") if start else ui.t("终点","End")
		if result.failure_kind in ["unsupported_mouth_lane","lane_closed","lane_binding_invalid"]:
			return ui.t("点%s编号，换到开放外侧道","Tap %s to choose an open outer lane")%(
				ui.t("起点","From") if start else ui.t("终点","To"))
		if result.trim_failure=="mouth_run":
			return side+ui.t("未分开，延长或调整弯道"," · Extend or adjust the bend")
		return _message(result)
	if not result.ok and draft.knots.size()>1:return _message(result)
	if handles:return ui.t("拖动方形手柄调切向","Drag the square to steer")
	if mode=="arc":return ui.t("再点终点自动生成圆弧","Tap end point for a chord arc")
	if draft.knots.size()==1:
		if mode=="corner":return ui.t("点转角切线顶点","Tap the corner guide point")
		if mode=="three":return ui.t("点曲线经过的中间点","Tap a point on the curve")
		return ui.t("点下一点，或选圆弧","Tap next point or choose Arc")
	if mode=="corner" and controls.size()==2:return ui.t("点终点生成切线圆角","Tap the end point for a tangent bend")
	if mode=="three":return ui.t("点终点完成三点曲线","Tap the third point")
	var ang:String=_angle_badge()
	var prefix:String=(ang+"  ·  ") if not ang.is_empty() else ""
	var status="%.1f m   ·   %.1f%%"%[result.length,result.max_grade]
	if bindings.has(draft.selected):
		if bindings[draft.selected].lane==0:return prefix+ui.t("顺接道路","Road end")+"  ·  "+status
		return prefix+ui.t("第 %d 道","Lane %d")%bindings[draft.selected].lane+"   ·   "+status
	if _current().get("via")=="arc" or _is_chord_arc():
		return "R %.1f m  ·  %+.0f°  ·  %.1f m"%[radius,turn,result.length]
	if _current().has("round") or (_simple_corner() and draft.knots[1].has("round")):
		return prefix+"R %.1f m  ·  %.1f m"%[value("c_radius"),result.length]
	if "sharp" in result.warnings:return prefix+ui.t("折角","Sharp corner")+"  ·  "+status
	return prefix+ui.t("%d 点","%d pts")%draft.knots.size()+"   ·   "+status

func _draw_badge(g,pos:Vector2,text:String,color:Color):
	var font=g.ui.root.theme.default_font
	var sz:Vector2=font.get_string_size(text,HORIZONTAL_ALIGNMENT_LEFT,-1,12)
	var rect:=Rect2(pos-Vector2(sz.x*0.5+5,10),Vector2(sz.x+10,20))
	if not ui.map_rect.encloses(rect) or not g._open(rect):return
	for used in g.badges:
		if rect.intersects(used):return
	g.badges.append(rect)
	g.draw_rect(rect,Color("0a212ad8"),true)
	g.draw_string(font,rect.position+Vector2(5,14),text,HORIZONTAL_ALIGNMENT_LEFT,-1,12,color)

func _draw_corner_angle(g,p0:Vector3,p1:Vector3,p2:Vector3,color:Color):
	var s0:Vector2=_screen(p0)
	var s1:Vector2=_screen(p1)
	var s2:Vector2=_screen(p2)
	var d1:=s1.direction_to(s0)
	var d2:=s1.direction_to(s2)
	var w0:=Vector2(p1.x-p0.x,p1.z-p0.z)
	var w1:=Vector2(p2.x-p1.x,p2.z-p1.z)
	if w0.length()<0.5 or w1.length()<0.5:return
	var turn_deg:float=absf(rad_to_deg(w0.angle_to(w1)))
	if absf(turn_deg-90.0)<=1.5:
		var q1:=s1+d1*16.0
		var q2:=s1+d2*16.0
		var qc:=q1+d2*16.0
		g.draw_polyline(PackedVector2Array([q1,qc,q2]),g.DARK,4.0,true)
		g.draw_polyline(PackedVector2Array([q1,qc,q2]),color,2.0,true)
		_draw_badge(g,s1+(d1+d2).normalized()*34.0,"90°",color)
	else:
		var a0:float=d1.angle()
		var sweep:float=d1.angle_to(d2)
		g.draw_arc(s1,20.0,a0,a0+sweep,18,g.DARK,4.0,true)
		g.draw_arc(s1,20.0,a0,a0+sweep,18,color,2.0,true)
		var mid_dir:=d1.rotated(sweep*0.5)
		_draw_badge(g,s1+mid_dir*36.0,"%d°"%roundi(turn_deg),color)
	var bisector:Vector2=(d1+d2).normalized()
	var n1:Vector2=d1.orthogonal()
	if n1.dot(bisector)>0.0:n1=-n1
	var n2:Vector2=d2.orthogonal()
	if n2.dot(bisector)>0.0:n2=-n2
	_draw_badge(g,s0.lerp(s1,0.5)+n1*18.0,"%dm"%roundi(w0.length()),Color("d6f5ff"))
	_draw_badge(g,s1.lerp(s2,0.5)+n2*18.0,"%dm"%roundi(w1.length()),Color("d6f5ff"))

func draw(g):
	var CYAN:=Color("45f0ff")
	# Always-on host tangent guide ray right after placing P0 on a road (CS instant visual cue!).
	if controls.size()==1 and bindings.has(0) and _has_host(0):
		var hd3:Vector3=app.book.anchor(bindings[0]).d
		var hd2:=Vector2(hd3.x,hd3.z)
		if hd2.length()>0.01:
			var s0:Vector2=_screen(controls[0])
			var s1:Vector2=_screen(controls[0]+Vector3(hd2.normalized().x,0,hd2.normalized().y)*100.0)
			g._line(s0,s1,CYAN)
	# Projected CS cyan guide lines (host tangent, 0/90° axes, intersections).
	for ray in active_guides:
		var pa:=Vector3(ray.a.x,controls[-1].y if controls.size() else app.pen.y,ray.a.y)
		var pb:=Vector3(ray.b.x,pa.y,ray.b.y)
		var sa:Vector2=_screen(pa)
		var sb:Vector2=_screen(pb)
		var ext:Vector2=sa.direction_to(sb)*48.0 if sa.distance_to(sb)>1.0 else Vector2.ZERO
		g._line(sa,sb+ext,CYAN)
		if ray.kind=="intersect":
			g.draw_polyline(PackedVector2Array([sb+Vector2(0,-9),sb+Vector2(9,0),sb+Vector2(0,9),sb+Vector2(-9,0),sb+Vector2(0,-9)]),CYAN,2.2,true)
	if not aim_state.is_empty():
		var pr:Dictionary=aim_state.get("preview",{})
		if not pr.is_empty():
			g._trace(pr.points)
		else:g._line(_screen(controls[-1]),_screen(aim_state.p),g.WARN)
		var aim_p:Vector3=aim_state.p
		if controls.size()==1:
			var leg_len:float=Vector2(aim_p.x-controls[0].x,aim_p.z-controls[0].z).length()
			if mode in ["corner","line"]:
				g._line(_screen(controls[0]),_screen(aim_p),CYAN)
			_draw_badge(g,_screen(controls[0]).lerp(_screen(aim_p),0.5),"%dm"%roundi(leg_len),CYAN)
		elif controls.size()==2 and mode=="corner" and aim_state.controls.size()==3:
			var path:PackedVector3Array=aim_state.controls
			g._line(_screen(path[0]),_screen(path[1]),CYAN)
			g._line(_screen(path[1]),_screen(path[2]),CYAN)
			_draw_corner_angle(g,path[0],path[1],path[2],CYAN)
			g._dot(path[1],g.WHITE,5)
		g._dot(aim_p,CYAN if not pr.is_empty() else g.WARN,7)
	elif result.ok:
		g._trace(g.points)
	elif controls.size()>=2:
		for j in range(1,controls.size()):
			g._line(_screen(controls[j-1]),_screen(controls[j]),g.WARN)
	# Dashed tangent guide polygon + on-canvas corner metrics for committed corner curves.
	if aim_state.is_empty() and controls.size()>=2 and (mode in ["corner","three"] or draft.knots.any(func(k):return k.has("round"))):
		for j in range(1,controls.size()):
			if draft.knots[j].get("via","")!="arc":
				g._line(_screen(controls[j-1]),_screen(controls[j]),Color(1,1,1,0.45))
		for j in range(1,controls.size()-1):
			if draft.knots[j].has("round"):
				_draw_corner_angle(g,controls[j-1],controls[j],controls[j+1],CYAN)
	var shown:Dictionary=result if aim_state.is_empty() else aim_state.preview
	if pair and shown.get("ok",false):
		for copy in companion_paths:g._trace(copy.points,CYAN)
	var i=draft.selected
	if not aim_state.is_empty():
		g.target_px=_screen(aim_state.p)
		g._dot(controls[0],g.MINT,5)
		if mode!="corner":
			for index in range(1,controls.size()):g._dot(controls[index],g.WHITE,5)
		g.caption=caption()
		g._label()
		return
	var risk=conflict_point()
	var ink=g.GOLD if (result.ok and risk==null) or controls.size()<2 else g.WARN
	for j in controls.size():
		if j!=i:g._dot(controls[j],g.MINT if bindings.has(j) else g.WHITE,5)
	if i>=0 and point()!=null:
		if _has_host(i):
			var pick=bindings[i]
			g._lane(app.book.by_id[pick.id],pick.t,pick.lane,ink)
		elif (controls.size()>1 and result.ok and not _current().has("round")) or handles:g._direction(point(),_direction(),ink)
		g.target_px=_screen(point())
		g._dot(point(),ink,8)
		if handles and _can_handle():
			var knob=_knob()
			g._line(g.target_px,knob,g.WHITE)
			g.draw_rect(Rect2(knob-Vector2.ONE*9,Vector2.ONE*18),g.DARK)
			g.draw_rect(Rect2(knob-Vector2.ONE*6,Vector2.ONE*12),ink)
		if not drag_state.is_empty() and not drag_state.get("aim",false):
			if handles:g.target_px=_knob()
			g._detail(drag_state.finger,ink)
	if risk!=null:
		var px=_screen(risk)
		if g._open(Rect2(px-Vector2.ONE*13,Vector2.ONE*26)):
			g.draw_arc(px,11,0,TAU,32,g.DARK,5,true)
			g.draw_arc(px,11,0,TAU,32,g.WARN,3,true)
	g.caption=caption()
	g._label()
