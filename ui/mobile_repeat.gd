extends RefCounted
## Original road stays immutable. The only authority for picks and verification
## is the versioned job shared with the ramp tool.
const Snap=preload("res://core/repeat_snap.gd")
const Signed=preload("res://core/signed_turn.gd")
var ui
var app
var s
var active:=false
var origin:=""
var pivot:=Vector3.INF
var degrees:=0.0
var shift:=Vector3.ZERO
var step:=0.0
var last_angle:=0.0
var shape:=""
var refit:=false
var side:=0
var moving:={}
var fresh:=false
var pending_sync:=false
var signature:=[]
var outcome:={}
var rechecking:=false
var moving_center:=false
var crossing:={}
var crossing_revision:=-1
var availability_key:=[]
var supported:=false
var previous_lanes:=[]
var view_angle:=Vector2.INF
var quad_queue:=[]
var quad_running:=false
var quad_built:=0
var quad_tried_refit:=false
var quad_tried_move:=false
var quad_tried_offer:=false

func _find_crossing():
	crossing_revision=app.network.revision
	crossing=preload("res://ui/repeat_pivot.gd").crossing(app.book,app.book.by_id.get(origin,{}))

func _offer_crossing():
	return not crossing.is_empty() and crossing_revision==app.network.revision and pivot!=crossing.pos

func setup(owner):
	ui=owner
	app=ui.app
	s=ui.ramp.session

func available()->bool:
	if app.mode!="select" and (app.mode!="link" or not app.last.is_empty()):return false
	var id=app.selected if app.mode=="select" else app.first.get("id","")
	var road=app.book.by_id.get(id,{})
	if not road.has("path_tangents") or road.get("lanes")!=1 or road.get("closed",false):return false
	# Resolve the editable definition only when the selection or map changes.
	var stamp=[app.network.revision,id]
	if stamp!=availability_key:
		availability_key=stamp
		var draft=s.Direction.Repeat.Draft.new()
		supported=road.role=="custom" and draft.reopen(app.book,id).ok and draft.lanes==1 and _shape(draft.knots)!=""
	return supported

func _shape(knots):
	if not Signed.reverse_turn(knots).is_empty():return "flyover"
	var sweep=0.0
	for k in knots:
		if k.get("via","line")=="arc" and sweep*k.turn>=0:sweep+=k.turn
		elif k.get("via","line")!="line" or k.has("round"):return ""
	if absf(sweep)>180 and absf(sweep)<=359:return "loop"
	if absf(sweep)<180:return "direct"
	return ""

func _open():
	var id=app.selected if app.mode=="select" else app.first.get("id","")
	var draft=s.Direction.Repeat.Draft.new()
	var road=app.book.by_id.get(id,{})
	if road.get("closed",false) or road.get("role")!="custom" or not draft.reopen(app.book,id).ok:
		ui.toast(ui.t("请选择未封闭、可改线的自绘段","Select an open, editable path."),true)
		return
	shape=_shape(draft.knots) if draft.lanes==1 else ""
	if shape=="":
		ui.toast(ui.t("此段线形不支持旋转复制。请先转为单车道直弯、环道或反弯。","This path cannot be copied. Use a single-lane turn, loop or reverse bend."),true)
		return
	origin=id
	previous_lanes=[]
	rechecking=false
	signature=[]
	_find_crossing()
	active=true
	pivot=Vector3.INF
	shift=Vector3.ZERO
	degrees=0
	step=0
	last_angle=0
	refit=false
	fresh=false
	outcome={}
	moving_center=false
	moving={}
	quad_queue=[]
	quad_running=false
	quad_built=0
	quad_tried_refit=false
	quad_tried_move=false
	quad_tried_offer=false
	ui.flow.enter()
	ui._clear()
	ui.picks=[]
	ui.page=""
	ui.return_page=""
	ui.fold=false
	app.set_mode("link")
	s.clear()

func _exit():
	quad_queue=[]
	quad_running=false
	quad_built=0
	s.clear()
	active=false
	ui.page=""
	ui.return_page=""
	ui.fold=false
	app.set_mode("select")

func _screen(p):
	return app.site.cam.unproject_position(p)

func _handle():
	var c=_screen(pivot)
	var axis=Vector2.RIGHT.rotated(deg_to_rad(degrees))
	var d=_screen(pivot+Vector3(axis.x,0,axis.y)*10)-c
	for radius in [78,58,-78,-58]:
		var pos=c+d.normalized()*radius
		if ui.map_rect.grow(-14).has_point(pos):return pos
	return c+d.normalized()*78

func _pair():
	if not s.guide.is_empty():
		var pair=[]
		for i in 2:
			var q=_anchor(i)
			pair.append(q.duplicate(true) if not q.is_empty() else {"id":"","lane":-1,"t":-1.0})
		return pair
	return previous_lanes

func _start(previous=null):
	rechecking=false
	if previous==null:previous=_pair()
	ui.page=""
	ui.return_page=""
	ui.fold=false
	moving_center=false
	ui.note.hide()
	fresh=false
	s.clear()
	if pivot.is_finite():
		s.rotate(origin,pivot,degrees,shift,shape,previous,refit)
		if not previous_lanes.is_empty():s.request.rotation.keep_lanes=true
		previous_lanes=[]
	signature=[]
	ui.redraw()

func set_degrees(value):
	degrees=value
	_start()

func _anchor(i):
	if not s.change.is_empty():return s.change.anchors[i]
	if s.guide.is_empty() or s.selected[i]<0:return {}
	return s.guide["source" if i==0 else "target"].candidates[s.selected[i]]

func _list(i):
	ui.page="" if ui.page=="rp_lanes" and side==i else "rp_lanes"
	side=i
	ui.return_page=""
	ui.fold=false
	ui.last_page=""

func tap(pos):
	if s.tx!=null:return
	if not pivot.is_finite() or moving_center:
		var previous=_pair()
		pivot=app.site.ground_at(pos)
		moving_center=false
		_start(previous)
	elif not s.guide.is_empty():
		var a=_screen(s.guide.source.desired)
		var b=_screen(s.guide.target.desired)
		var i=0 if pos.distance_to(a)<pos.distance_to(b) else 1
		if minf(pos.distance_to(a),pos.distance_to(b))<=24:
			side=i
			ui.page="rp_lanes"
			ui.fold=false
		elif ui.page=="rp_lanes":ui.page=""
		else:ui.toast(ui.t("拖中心或角度圆点，点上方换道","Drag the pivot or angle. Tap above to pick lanes."))
	ui.sync()

func start_drag(pos):
	if s.tx!=null or not pivot.is_finite():return false
	var kind=""
	if pos.distance_to(_screen(pivot))<=24:kind="pivot"
	elif pos.distance_to(_handle())<=24:kind="turn"
	elif not s.guide.is_empty():
		for x in ["source","target"]:
			if pos.distance_to(_screen(s.guide[x].desired))<=24:kind="shift"
	if kind=="":return false
	moving={"kind":kind,"pivot":pivot,"degrees":degrees,"shift":shift,"start":pos}
	if ui.buttons.has("ok"):ui.buttons.ok.disabled=true
	ui.note.hide()
	return true

func drag(pos):
	if moving.is_empty():return
	var delta=app.site.ground_at(pos)-app.site.ground_at(moving.start)
	match moving.kind:
		"pivot":pivot=moving.pivot+delta
		"shift":shift=moving.shift+delta
		"turn":
			var v=Snap.flat(app.site.ground_at(pos)-pivot)
			var u=Snap.flat(app.site.ground_at(moving.start)-pivot)
			if pos.distance_to(_screen(pivot))>15:
				degrees=snappedf(wrapf(moving.degrees+rad_to_deg(u.angle_to(v)),-180.0,180.0),0.1)
	ui.redraw()

func end_drag(cancelled):
	if moving.is_empty():return
	if cancelled:
		degrees=moving.degrees
		pivot=moving.pivot
		shift=moving.shift
	else:
		moving_center=false
		_start()
	moving={}
	ui.sync()

func _stale():
	return s.tx==null and not s.request.is_empty() and (s.request.version!=app.network.revision or s.request.terrain!=s.Snapshot.terrain_version(app.terrain))

func _expire():
	rechecking=false
	previous_lanes=_pair()
	s.clear()
	s.failure={"code":"stale"}
	_find_crossing()
	if ui.page=="rp_lanes":ui.page=""
	signature=[]

func tick():
	if _stale():_expire()
	if not moving.is_empty():return
	if not s.done and s.phase!="":
		s.tick()
		if s.done:rechecking=false
		if s.done and not s.last.is_empty():
			outcome=s.last
			if outcome.ok and outcome.get("state")=="complete":
				s.update_editor()
				_find_crossing()
				ui.flow.record()
				step=wrapf(degrees-last_angle,-180.0,180.0)
				last_angle=degrees
				s.clear()
				fresh=true
				ui.page=""
				if quad_running:
					quad_built+=1
					_step_quad()
				else:
					ui.toast(ui.t("复制已核验","Copy verified")+" · "+outcome.id)
			elif quad_running:
				s.clear()
				_step_quad()
		ui.redraw()
	if quad_running and s.tx==null and s.done:
		if not s.picked.is_empty():
			s.confirm()
		elif not quad_tried_refit and not s.request.get("rotation",{}).get("auto_refit",false) and not s.guide.is_empty():
			var pair=[]
			if not s.selected.has(-1):
				pair=_pair()
			elif not s.guide.source.candidates.is_empty() and not s.guide.target.candidates.is_empty():
				var ca=s.guide.source.candidates[0]
				var cb=s.guide.target.candidates[0]
				var orig_rd:Dictionary=app.book.by_id.get(origin,{})
				if ca.id!=cb.id and not (ca.id==orig_rd.get("source","") and cb.id==orig_rd.get("target","")):
					pair=[ca,cb]
			if pair.size()==2:
				quad_tried_refit=true
				refit=true
				_start(pair)
			else:
				_step_quad()
		elif not quad_tried_move and not s.failure.get("moves",[]).is_empty():
			quad_tried_move=true
			s.move()
		elif not quad_tried_offer and shape=="flyover" and not s.selected.has(-1) and s.failure.get("code","") in ["intersection","support","clearance","mouth_run","mouth_end","grade"]:
			quad_tried_offer=true
			s.offer_rotation(s.failure.get("seam","source"))
		else:
			_step_quad()
	var angle=Vector2(app.site.yaw,app.site.pitch)
	if not app.gestures.tracking_map() and angle!=view_angle:
		view_angle=angle
		pending_sync=true
	var now=[s.phase=="lanes",s.guide.is_empty(),s.done,s.tx!=null,s.progress.get("can_cancel",false),s.picked.is_empty(),fresh]
	if now!=signature:
		signature=now
		pending_sync=true
	if pending_sync and ui.page!="number" and not app.gestures.tracking_map() and not ui.buttons.values().any(func(b):return b.button_pressed):
		pending_sync=false
		ui.sync()

func _stop():
	if not s.progress.get("can_cancel",false):return
	var previous=_pair()
	s.stop()
	outcome=s.last
	if s.tx==null:
		_start(previous)
		rechecking=true

func back():
	if not active or ui.page=="number":return false
	if s.tx!=null:_stop()
	elif ui.page=="view":ui._resume()
	elif ui.page!="":ui.page=""
	elif moving_center:moving_center=false
	else:_exit()
	return true

func _step_quad():
	if quad_queue.is_empty():
		quad_running=false
		if quad_built>0:
			ui.toast(ui.t("四象限补全完成 · 新增 %d 条","4-way fill complete · +%d ramps")%quad_built)
			quad_built=0
		else:
			ui.toast(ui.t("未找到可新增的象限副本","No new quadrant copy available."),true)
		return
	var next_deg:float=quad_queue.pop_front()
	degrees=next_deg
	refit=false
	quad_tried_refit=false
	quad_tried_move=false
	quad_tried_offer=false
	_start([])

func _mirror_copy():
	if not pivot.is_finite():
		if _offer_crossing():pivot=crossing.pos
		else:
			ui.toast(ui.t("请先点选对称中心或轴交点","Place a pivot or use Crossing first."),true)
			return
	var rd:Dictionary=app.book.by_id.get(origin,{})
	if rd.is_empty() or rd.points.size()<2:return
	var axis:=Vector2.RIGHT
	if not crossing.is_empty() and not crossing.axes.is_empty():
		axis=crossing.axes[0]
	var a_p:=Snap.mirror_point(rd.points[0],pivot,axis)
	var b_p:=Snap.mirror_point(rd.points[-1],pivot,axis)
	var a_d:=Snap.mirror_tangent(rd.points[1]-rd.points[0],axis).normalized()
	var b_d:=Snap.mirror_tangent(rd.points[-1]-rd.points[-2],axis).normalized()
	# In right-hand traffic, mirroring across an axis swaps inbound/outbound roles;
	# check both forward-mirrored and reversed-mirrored endpoint orientations.
	if s.audit==null or not s._matches():
		s.audit=s.Preview.Audit.new()
		s.audit.rebuild(app.book.roads,app.terrain)
		s.index_revision=app.network.revision
	var cfg:Dictionary=s.Preview.Solver.DEFAULT
	var cache:Dictionary={}
	var old_hosts:Array=[rd.get("source",""),rd.get("target","")]
	var best_pair:=[]
	for rev in [false,true]:
		var pa:=b_p if rev else a_p
		var pb:=a_p if rev else b_p
		var da:=(-b_d) if rev else a_d
		var db:=(-a_d) if rev else b_d
		var sa:Dictionary=Snap.search(s.audit,origin,pa,da,old_hosts,cfg,Snap.SNAP*2.0,cache,1,true)
		var sb:Dictionary=Snap.search(s.audit,origin,pb,db,old_hosts,cfg,Snap.SNAP*2.0,cache,1,false)
		if not sa.candidates.is_empty() and not sb.candidates.is_empty():
			var ca=sa.candidates[0]
			var cb=sb.candidates[0]
			if ca.id!=cb.id:
				best_pair=[ca,cb]
				break
	if best_pair.is_empty():
		ui.toast(ui.t("镜像落点附近未找到可接入车道","No matching lanes found at mirrored ends."),true)
		return
	var p0:Dictionary={"id":best_pair[0].id,"lane":best_pair[0].lane,"t":best_pair[0].t,"lane_frame":1,
		"x":best_pair[0].pos.x,"y":best_pair[0].pos.y,"z":best_pair[0].pos.z}
	var p1:Dictionary={"id":best_pair[1].id,"lane":best_pair[1].lane,"t":best_pair[1].t,"lane_frame":1,
		"x":best_pair[1].pos.x,"y":best_pair[1].pos.y,"z":best_pair[1].pos.z}
	_exit()
	app.set_mode("link")
	ui.ramp._open()
	ui.ramp.style="auto"
	ui.ramp.points=[p0,p1]
	ui.ramp.at=1
	ui.page=""
	ui.ramp._retry()
	ui.toast(ui.t("已生成镜像预览，确认后建造","Mirrored preview ready. Tap Build."))

func press(id):
	if not active:
		if id!="rp_open":return false
		_open()
		return true
	if s.tx!=null:
		if id=="cancel":
			quad_queue=[]
			quad_running=false
			quad_built=0
			_stop()
		return true
	if _stale():
		_expire()
		if id!="done":return true
	if not moving.is_empty():return true
	match id:
		"view","top","fit","perspective","cars","rotate","sensor":return false
		"done":_exit()
		"rp_quad":
			if not pivot.is_finite():
				if _offer_crossing():pivot=crossing.pos
				else:
					ui.toast(ui.t("请先点选中心或轴交点","Place pivot or tap Crossing first."),true)
					return true
			quad_built=0
			quad_running=true
			quad_queue=[180.0,90.0,-90.0]
			_step_quad()
		"rp_mirror":
			_mirror_copy()
		"rp_crossing":
			if _offer_crossing():
				pivot=crossing.pos
				_start()
				s.request.rotation.keep_lanes=true
		"rp_center":
			moving_center=not moving_center
			ui.page=""
		"rp_angle":
			ui.page=""
			ui._edit_number({"key":"rp_angle","title":ui.t("旋转角度","Rotation"),"value":degrees})
		"rp_next":
			degrees=wrapf(degrees+step,-180.0,180.0)
			_start()
		"rp_from","rp_to":_list(0 if id=="rp_from" else 1)
		"rp_refit":
			if shape=="":ui.toast(ui.t("仅单车道直弯、环道或反弯可重算","Refit needs a single-lane turn, loop or reverse bend."),true)
			else:
				refit=not refit
				_start()
		"rp_retry":_start()
		"rp_offer":
			s.offer_rotation("source" if side==0 else "target")
			signature=[]
			ui.page=""
		"move_next":
			if not s.failure.get("moves",[]).is_empty():s.move_index=(s.move_index+1)%s.failure.moves.size()
		"take_move":
			s.move()
			ui.page=""
		"ok":
			if not s.picked.is_empty() and s.done and not moving_center:
				ui.page=""
				outcome={}
				s.confirm()
		"undo","redo":
			s.clear()
			var mode=app.mode
			ui.flow.travel(id)
			app.mode=mode
			app.selected=origin
			_find_crossing()
			fresh=true
		_:
			if id.begins_with("rp_lane_"):
				s.select_lane(side,int(id.trim_prefix("rp_lane_")))
				signature=[]
				ui.page=""
	return true

func _name(i):
	return ui.t("出发","From") if i==0 else ui.t("目标","To")

func _lane(q):
	var d=_screen(q.pos).direction_to(_screen(q.pos+q.direction*10))
	var arrow=["→","↘","↓","↙","←","↖","↑","↗"][posmod(roundi(d.angle()*4/PI),8)]
	return "%s%s%s %.1fm"%[q.id,arrow,"L"+str(q.lane) if q.lane else ui.t("全","All"),q.pos.y]

func _reason(reason):
	match reason:
		"reverse","direction":return ui.t("方向不符，调整角度","Wrong direction. Rotate.")
		"levels","height","wrong_level":return ui.t("有高差，请选层","Check height and choose a level.")
		"road_closed","shoulder","closed","blocked","restricted","lane_closed":return ui.t("车道禁行，请换道","Restricted lane. Pick another.")
		"no_lane","no_approach":return ui.t("拖端点平移，靠近车道","Drag an end closer to a lane.")
		"duplicate":return ui.t("与已有路重合，请旋转","Overlaps a road. Rotate.")
		"conflict":return ui.t("原段已更改或封闭","Original modified or closed.")
		"stale":return ui.t("数据已变，重新吸附","Map changed. Snap again.")
	return ui.t("点上方选择车道","Pick a lane above.")

func content():
	if ui.page!="rp_lanes" or s.guide.is_empty():return
	var g=s.guide["source" if side==0 else "target"]
	var hint=ui.t("点选车道","Choose a lane") if not g.candidates.is_empty() else _reason(g.reason)
	ui._label(ui.inner,_name(side)+" · "+hint,ui.ACC,14)
	if refit and shape=="flyover" and not s.selected.has(-1):
		ui._button(ui.inner,"rp_offer",ui.t("查看此端移点建议","Suggest shift here"))
	for i in g.candidates.size():
		var q=g.candidates[i]
		var text=_lane(q)+"\n"+ui.t("偏","Off ")+"%.1fm  Δ%+.1fm  %+.1f°"%[q.distance,q.dy,q.degrees]
		ui._wide(ui.inner,"rp_lane_"+str(i),text,2 if i==s.selected[side] else 0)
	for q in g.rejected.slice(0,3):
		ui._label(ui.inner,_lane(q)+" · "+_reason(q.reason),ui.GOLD,13)

func floating(l,top,r,b):
	if s.tx!=null:
		if s.progress.can_cancel:ui._cluster([["cancel",ui.t("取消","Cancel"),ui.t("取消","Cancel")]],Vector2(l,top))
		return
	var ends=[]
	if not s.guide.is_empty():
		for i in 2:
			var q=_anchor(i)
			var title=_name(i)+" "+(_lane(q) if not q.is_empty() else "?")
			ends.append(["rp_from" if i==0 else "rp_to",title,title,"active" if q.is_empty() else ""])
	ui._cluster(ends,Vector2(l,top))
	var opts=[["view",ui.t("视图","View")]]
	if _offer_crossing() and (not fresh or moving_center):
		opts.append(["rp_crossing",ui.t("使用两条道路中轴交点","Use intersection of road axes"),ui.t("轴交点","Crossing"),"active"])
	opts.append(["rp_center",ui.t("重选中心","Move pivot") if not s.guide.is_empty() else ui.t("放置中心","Place pivot"),ui.t("中心","Pivot"),"active" if moving_center else ""])
	ui._cluster(opts,Vector2(r,top),true)
	var nav=[["back",ui.t("返回","Back")]]
	if fresh:ui.flow.history(nav)
	ui._cluster(nav,Vector2(l,b))
	var actions=[]
	if pivot.is_finite():
		actions.append(["rp_angle",ui.t("输入旋转角","Enter angle"),"%.1f°"%degrees])
		if fresh:
			if not is_zero_approx(step):actions.append(["rp_next",ui.t("下一角度","Next angle"),ui.t("再转","Next")+" %+.1f°"%step,"active"])
		elif s.failure.get("code")=="stale":
			actions.append(["rp_retry",ui.t("重新吸附","Snap again"),ui.t("重吸附","Resnap")])
		elif not s.request.is_empty():
			if not s.guide.is_empty():actions.append(["rp_refit",ui.t("切换重算","Toggle refit"),ui.t("还原","As is") if refit else ui.t("重算","Refit")])
			if s.done and not s.picked.is_empty() and not moving_center:
				var label=ui.t("建造","Build")
				actions.append(["ok",label,label,"primary"])
			elif not s.failure.get("moves",[]).is_empty():
				if s.failure.moves.size()>1:actions.append(["move_next",ui.t("下一建议","Next shift"),"%d/%d"%[s.move_index+1,s.failure.moves.size()]])
				actions.append(["take_move",ui.t("移点复核","Shift & test"),ui.t("移点复核","Shift & test"),"active"])
			elif not s.failure.is_empty():actions.append(["rp_retry",ui.t("重新吸附","Snap again"),ui.t("重吸附","Resnap")])
		if quad_queue.is_empty() and s.picked.is_empty():
			actions.append(["rp_quad",ui.t("一键补全四象限","Fill all 4 quadrants"),"×4","active"])
			if ui.safe.size.x>=720:
				actions.append(["rp_mirror",ui.t("镜像复制","Mirror copy"),ui.t("镜像","Mirror")])
	elif _offer_crossing():
		actions.append(["rp_quad",ui.t("一键补全四象限","Fill all 4 quadrants"),ui.t("×4 补全","×4 Fill"),"active"])
		actions.append(["rp_mirror",ui.t("镜像复制","Mirror copy"),ui.t("镜像","Mirror")])
	var done_item:Array=ui.flow.finish()
	if s.done and not s.picked.is_empty() and not moving_center:
		done_item=[done_item[0],done_item[1],done_item[2],""]
	actions.append(done_item)
	ui._cluster(actions,Vector2(r,b),true)

func _caption():
	if s.tx!=null:return ui.ramp._caption()
	if rechecking:return ui.t("已撤回，重新核验原落点","Rolled back. Rechecking the same lanes.")
	if not pivot.is_finite() or moving_center:
		var label=ui.t("原段","Source")+" "+origin+" · "
		if _offer_crossing():return label+ui.t("点地图放中心，或点「轴交点」对准黄标","Tap the map or use Crossing for the gold mark.")
		return label+ui.t("点地图选择旋转中心","Tap the map to place the pivot.")
	if not moving.is_empty():return ui.t("松手重新吸附","Release to resnap")+" · %.1f°"%degrees
	if _offer_crossing() and ui.page=="" and not fresh:
		var delta="%.2f m"%pivot.distance_to(crossing.pos)
		if s.failure.get("code")=="join":return ui.t("接头不合 · 点轴交点可移中心 ","Join mismatch · Crossing moves pivot ")+delta
		if degrees==0 and shift==Vector3.ZERO:return ui.t("距轴交点 ","Distance to crossing ")+delta+ui.t(" · 点角度旋转"," · Tap angle to rotate")
	if fresh:return ui.t("保留原段和中心 · 继续旋转","Original and pivot kept. Rotate again.")
	if s.failure.get("code")=="stale":return _reason("stale")
	if s.request.is_empty():return ui.t("拖蓝点旋转，或点角度输入","Drag the blue dot or tap the angle.")
	if degrees==0 and ui.page=="" and s.failure.get("code")=="duplicate" and shift==Vector3.ZERO and not crossing.is_empty() and pivot==crossing.pos:
		return ui.t("已对准轴交点 · 拖蓝点或点角度输入","Pivot aligned · Drag blue dot or enter angle.")
	if not s.failure.is_empty():
		if s.failure.get("code")=="join":return ui.t("接头不合 · 换道或调整角度","Join mismatch. Change lane or angle.") if refit else ui.t("接头不合 · 换道或点重算","Join mismatch. Switch lanes or tap Refit.")
		if s.failure.get("code")=="no_fit":return ui.t("此端无建议，请重新吸附","No shift for this end. Resnap.")
		if s.failure.get("code") in ["mouth_level","mouth_run","mouth_grade"] and not refit and shape!="":return ui.t("原样接头不合 · 点重算或调整角度","Join mismatch. Refit or change angle.")
		if s.failure.get("code") in ["duplicate","conflict","stale","direction"]:return _reason(s.failure.code)
		return ui.ramp._hint()
	if not s.guide.is_empty():
		if s.selected.has(-1):
			var i=s.selected.find(-1)
			return _name(i)+" · "+_reason(s.guide["source" if i==0 else "target"].reason)
		if ui.page=="rp_lanes":return ui.t("选择方向和高度","Choose direction and height")
		var mode=ui.t("重算","Refit") if refit else (ui.t("吸附调整","Adjusted") if s.change.get("shape_changed",false) else ui.t("原样","As is"))
		var label=ui.t("可建","Verified") if not s.picked.is_empty() else ui.t("待验","Pending")
		var a=_anchor(0)
		var b=_anchor(1)
		return mode+" · "+label+ui.t(" · 偏移/高差 "," · Offset/Δh ")+"%.1f/%+.1f → %.1f/%+.1f m"%[a.distance,a.dy,b.distance,b.dy]
	return ui.t("正在查找车道","Finding lanes")

func covers(rect:Rect2)->bool:
	var margin=rect.grow(16)
	if pivot.is_finite() and (margin.has_point(_screen(pivot)) or margin.has_point(_handle())):return true
	if _offer_crossing() and margin.has_point(_screen(crossing.pos)):return true
	if not s.guide.is_empty():
		for i in 2:
			var q=_anchor(i)
			if not q.is_empty() and margin.has_point(_screen(q.pos)):return true
			if margin.has_point(_screen(s.guide["source" if i==0 else "target"].desired)):return true
	return false

func _path(g,path,color):
	if path.size()<2:return
	g._trace(path)
	if g.trace_px.size()<2:return
	g.draw_polyline(g.trace_px,color,2.3,true)
	var k=g.trace_px.size()/2
	var d=g.trace_px[k-1].direction_to(g.trace_px[k])
	g._arrow(g.trace_px[k]-d*14,d,g.WHITE)

func draw(g):
	if s.tx==null and not _stale() and app.book.by_id.has(origin):
		var source=app.book.by_id[origin].points
		var blue=Color("72c5ff")
		if not pivot.is_finite() or fresh:_path(g,source,blue)
		else:
			if not s.guide.is_empty() and moving.is_empty():
				_path(g,s.guide.road.points,blue)
				for i in 2:
					var pick=s.guide["source" if i==0 else "target"]
					var q=_anchor(i)
					g._dot(pick.desired,blue,6)
					if q.is_empty() or not app.book.by_id.has(q.id):
						g._direction(pick.desired,pick.tangent,g.GOLD)
						continue
					g.lane_path.clear()
					g._lane(app.book.by_id[q.id],q.t,q.lane,g.GOLD if i==0 else g.MINT)
					g._line(_screen(pick.desired),_screen(q.pos),g.WHITE)
					g._dot(q.pos,g.WHITE,5)
				var c=s.pending if s.picked.is_empty() else s.picked
				if not c.is_empty():
					_path(g,c.road.points,g.MINT if c.verified else g.GOLD)
					for mouth in c.road.get("mouths",[]):
						g._dot(c.road.points[mouth.last],g.WHITE,3)
				if not s.failure.get("moves",[]).is_empty():
					for line in s.failure.moves[s.move_index].lines:
						g._line(_screen(line[0]),_screen(line[-1]),g.GOLD)
					for q in s.failure.moves[s.move_index].after:
						g.draw_circle(_screen(q.pos),11,g.GOLD,false,3,true)
			else:
				var ghost=PackedVector3Array()
				for i in range(0,source.size()-1,maxi(1,ceili(source.size()/300.0))):
					ghost.append(Snap.transform_point(source[i],pivot,deg_to_rad(degrees),shift))
				ghost.append(Snap.transform_point(source[-1],pivot,deg_to_rad(degrees),shift))
				_path(g,ghost,blue)
		if s.failure.get("pos") is Vector3:g.draw_circle(_screen(s.failure.pos),13,g.WARN,false,2.5,true)
		if pivot.is_finite():
			var center=_screen(pivot)
			var knob=_handle()
			g._line(center,knob,blue)
			g._dot(pivot,g.WHITE,8)
			g.draw_circle(knob,11,g.DARK,true)
			g.draw_circle(knob,8,blue,true)
			g.draw_arc(knob,15,0,TAU,40,blue,1.5,true)
		if _offer_crossing() and moving.is_empty() and (not fresh or moving_center) and ui.page=="":
			var c=_screen(crossing.pos)
			if g._open(Rect2(c-Vector2.ONE*16,Vector2.ONE*32)):
				for axis in crossing.axes:
					var d=c.direction_to(_screen(crossing.pos+Vector3(axis.x,0,axis.y)*10))
					g._line(c-d*32,c-d*10,g.GOLD)
					g._line(c+d*10,c+d*32,g.GOLD)
				g.draw_circle(c,13,g.DARK,false,4,true)
				g.draw_circle(c,13,g.GOLD,false,2,true)
	g.caption=_caption()
	g._label()
