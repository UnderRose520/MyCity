extends Node3D
const Lang=preload("res://core/i18n.gd")

const Book=preload("res://core/blueprint.gd")
const Inspect=preload("res://core/inspect.gd")
const Hud=preload("res://ui/hud.gd")
const Section=preload("res://core/section.gd")
const Nodes=preload("res://core/nodes.gd")
const TOOLS_HELP="Ctrl + 左键 多选道路，Ctrl + A 全选，PageUp / PageDown 整段升降\nN 插入节点，X 切割自绘道路，Shift 拖动节点调高\n"
const HELP="操作手册\n\nV  选择路段，拖动调整局部走向，Shift 拖动升降\nC  智能连接，从起始车道点到目标车道，沿行车方向连接\nD  自由道路，可从空地起步，也可吸附已有道路\nTab  循环选择鼠标下的车道和高架层   ·   Alt  自由落点\n[  ]  调整绕行曲率   ·   Enter  确认建造   ·   Esc  逐步取消\n鼠标右键旋转   ·   中键平移   ·   滚轮定位缩放\nF  全景   ·   T  俯视   ·   H  隐藏或恢复面板   ·   F1  帮助\nCtrl + Z / Y  撤销或重做   ·   Ctrl + S / O  保存或打开蓝图\n\n切换方案会建立新草稿，可撤销找回。转向一览可定位缺失连接。\n高差是两路面的垂直距离，车流用于查看走向，检查结果仅供创作参考。"
const DIR={"N":"北","W":"西","S":"南","E":"东","":""}
const Guard=preload("res://core/road_guard.gd")
var edit_tx
var book=Book.new()
var site=preload("res://view/site.gd").new()
var road_view=preload("res://view/roads.gd").new()
var cars=preload("res://view/cars.gd").new()
var hud=Hud.new()
var index=preload("res://core/pick_index.gd").new()
var network=preload("res://core/network_delta.gd").new()
var terrain=preload("res://core/terrain_cache.gd").new()
var audit=Inspect.new()
var junction=preload("res://core/junction_gate.gd").new()
var verifier=preload("res://core/passage_trace.gd").new()
var last_update:Dictionary={}
var _preview_ticket:=0
var _node_preview:Dictionary={}
var mobile_enabled=false
var mobile=preload("res://ui/mobile.gd").new()
var gestures=preload("res://ui/touch_map.gd").new()
var benchmarking=false
var report:Dictionary={}
var mode="select"
var selected=""
var multi=[]
var tab="线形"
var lane_index=1
var station=0.5
var tools={"gap":3.0,"copies":2,"step":1.0,"turn":5.0,"step_y":1.0}
var pairing=false
var alternating=true
var on_left=true
var first:Dictionary={}
var last:Dictionary={}
var pen={"lanes":1,"bend":0.0,"lift":0.0,"y":0.0}
var file_mode=""
var pending=false
var refit=false
var pointer=Vector2.ZERO
var candidates=[]
var hover={}
var pick_anchor={}
var cycle=0
var drag={}
var camera_drag=0
var menu:AcceptDialog
var list_panel:VBoxContainer

func _ready():
	Lang.init()
	get_window().title=Lang.tr_text("互通工坊")
	get_window().min_size=Vector2i(960,600)
	Engine.max_fps=60
	site.terrain=terrain
	road_view.terrain=terrain
	add_child(site)
	add_child(road_view)
	add_child(cars)
	add_child(hud)
	add_child(mobile)
	mobile.visible=false
	menu=AcceptDialog.new()
	hud.root.add_child(menu)
	for dialog in [menu,hud.popup]:
		dialog.add_theme_stylebox_override("panel",Hud.skin(Hud.BG,12,Color("3e625d"),16))
		dialog.add_theme_stylebox_override("embedded_border",Hud.skin(Color("19373e"),12,Color("497176"),8))
		hud.decorate(dialog.get_ok_button(),2)
		dialog.get_ok_button().custom_minimum_size=Vector2(112,36)
	menu.ok_button_text=Lang.tr_text("返回")
	var scroll=ScrollContainer.new()
	scroll.custom_minimum_size=Vector2(615,394)
	menu.add_child(scroll)
	list_panel=hud.stack(scroll,9)
	list_panel.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	rebuild(true)
	get_viewport().size_changed.connect(_resize)
	get_tree().quit_on_go_back=false
	if OS.has_feature("mobile") or "--mobile" in OS.get_cmdline_user_args():
		toggle_mobile()

func _resize():
	if mobile_enabled:
		mobile.resize.call_deferred()
	else:_cam_moved()

func ramp_transaction_locked()->bool:
	return mobile.ramp.locked()

func toggle_mobile():
	if ramp_transaction_locked():return
	if benchmarking or (mobile_enabled and OS.has_feature("mobile")):return
	if mobile_enabled and (mobile._modal() or mobile._block()):return
	commit_changes()
	gestures.reset()
	drag={}
	camera_drag=0
	mobile_enabled=not mobile_enabled
	hud.root.visible=not mobile_enabled
	mobile.visible=mobile_enabled
	if mobile_enabled:
		get_window().min_size=Vector2i(560,300) if not OS.has_feature("mobile") else Vector2i.ZERO
		mobile.activate()
	else:
		site.mobile_rect=Rect2()
		road_view.preview({})
		show_selection()
		get_window().content_scale_size=Vector2i(1440,900)
		get_window().min_size=Vector2i(960,600)
		hud.sync()
	site.fit(book.roads,site.pitch,site.yaw)
	_cam_moved()

func _notification(what):
	if not mobile_enabled:return
	if what==NOTIFICATION_WM_GO_BACK_REQUEST and not benchmarking:mobile.back()
	elif what==NOTIFICATION_APPLICATION_FOCUS_OUT:gestures.reset()

func mobile_tap(pos):mobile.tap(pos)
func mobile_drag_begin(pos)->bool:return mobile.start_drag(pos)
func mobile_drag(pos):mobile.drag_to(pos)
func mobile_drag_end(cancelled):mobile.end_drag(cancelled)

func language(requested:String) -> void:
	commit_changes()
	Lang.set_language(requested)
	get_window().title=Lang.tr_text("互通工坊")
	menu.ok_button_text=Lang.tr_text("返回")
	network.relabel(book)
	_inspect_roads(false,{})
	hud.sync()
	refresh_preview()
	if mobile_enabled:mobile.sync()

func icon_roads(kind:String):
	if kind=="empty":return []
	return Book.Layout.generate(kind,Book.fresh(kind).params)

func _stage(name:String,t:int)->int:
	var now=Time.get_ticks_usec()
	last_update[name+"_ms"]=(now-t)*0.001
	return now

# All stages complete on this thread before the commit returns. Fall back on
# document replacement, template/parameter changes or an explicit full request.
func _inspect_roads(full:bool,dirty:Dictionary):
	var cfg=book.data.get("passage",{})
	report=audit.rebuild(book.roads,cfg) if full else audit.update_local(book.roads,dirty,cfg)
	if report.has("ports"):verifier.bind(book.by_id,report,cfg,audit.passage_snapshot())
	else:verifier=preload("res://core/passage_trace.gd").new()
	mobile.mainlines.ports.reset_report()

func rebuild(fit=false,force_full=false):
	var start=Time.get_ticks_usec()
	mobile.review.reset()
	_preview_ticket+=1
	_node_preview={}
	var dirty:Dictionary=network.apply(book,force_full)
	var full:bool=network.full
	last_update={"mode":"full" if full else "local","reason":network.reason,
		"revision":network.revision,"dirty_count":dirty.size(),"dirty":dirty.keys()}
	var tick=_stage("generate",start)
	if full:index.build(book.roads)
	else:index.update_local(book.roads,dirty)
	tick=_stage("pick",tick)
	_inspect_roads(full,dirty)
	tick=_stage("audit",tick)
	if full:road_view.rebuild(book.roads)
	else:road_view.update_local(book.roads,dirty)
	junction.changed(book.roads,dirty,full)
	tick=_stage("mesh",tick)
	if full:site.populate(book.roads)
	else:site.update_local(book.roads,dirty)
	tick=_stage("site",tick)
	if full:cars.rebuild(book.roads)
	else:cars.update_local(book.roads,dirty)
	tick=_stage("traffic",tick)
	last_update.merge({"mesh":road_view.stats.duplicate(),"site":site.stats.duplicate(),
		"traffic":cars.stats.duplicate(),"audit":audit.stats.duplicate(),"pick":index.stats.duplicate()})
	if fit:site.fit(book.roads)
	if not book.by_id.has(selected):selected=""
	multi=multi.filter(func(id):return book.by_id.has(id))
	if selected=="" or multi.size()<2:multi=[]
	show_selection()
	candidates=[]
	hover={}
	hud.sync()
	_cam_moved()
	_stage("ui",tick)
	_stage("cpu",start)

func invalidate_terrain(rect:Rect2):
	mobile.review.reset()
	terrain.invalidate(rect)
	site.invalidate_terrain(rect)
	# Cover the outside edge of a six-lane taper and its roadside furniture.
	var dirty=index.ids_in_rect(rect.abs().grow(26.0))
	road_view.update_local(book.roads,dirty)
	junction.changed(book.roads,dirty,false)
	show_selection()
	if mobile_enabled:mobile._preview()
	else:refresh_preview()
	return dirty

func reset_pick():
	junction.link.reset()
	_preview_ticket+=1
	_node_preview={}
	selected=""
	multi=[]
	tab="线形"
	station=0.5
	pairing=false
	pick_anchor={}
	mode="select"
	first={}
	last={}
	hover={}
	drag={}
	cycle=0
	road_view.highlight("")
	road_view.preview({})
	hud.mark_a=false
	hud.mark_b=false
	hud.marker.queue_redraw()

func set_mode(m:String):
	if ramp_transaction_locked():return
	commit_changes()
	reset_pick()
	mode=m
	pen={"lanes":1,"bend":0.0,"lift":0.0,"y":0.0}
	hud.sync()

func link_selected():
	if ramp_transaction_locked():return
	var a=pick_anchor
	var road=book.by_id.get(selected,{})
	if not road.is_empty():
		var lane=clampi(lane_index,1,floori(Section.count_at(road,roundi(station*(road.points.size()-1)))))
		var f=Book.frame(road,station,lane)
		a={"id":selected,"x":f.p.x,"y":f.p.y,"z":f.p.z,"lane":lane,"t":station}
	set_mode("link")
	first=a
	hud.sync()
	refresh_preview()

func accepted(result:Dictionary)->bool:
	if result.ok:return true
	var id=str(result.get("id",""))
	var label=id+"  ·  " if not id.is_empty() and not result.has("candidate_id") else ""
	hud.toast(label+Guard.message(result),true)
	return false

func swap_ramp(kind:String):
	if ramp_transaction_locked():return
	var tx=Guard.new(book)
	tx.stage.edit(selected).variant=kind
	if not accepted(tx.commit()):return
	rebuild()
	hud.toast(Lang.tr_text("已只替换所选转向，检查结果已更新"))

func split_tail(count:int):
	if ramp_transaction_locked() or not book.by_id.has(selected):return
	var n=book.by_id[selected].lanes
	if n==1:
		var tx1=Guard.new(book)
		tx1.stage.split_y(selected)
		if not accepted(tx1.commit()):return
		reset_pick()
		rebuild()
		site.fit(book.roads,site.pitch,site.yaw)
		hud.toast(Lang.tr_text("已生成 1 + 1 分叉，可分别延长两侧"))
		return
	if count<1 or count>=n:return
	var tx=Guard.new(book)
	tx.stage.split_tail(selected,count)
	if not accepted(tx.commit()):return
	reset_pick()
	rebuild()
	site.fit(book.roads,site.pitch,site.yaw)
	hud.toast(Lang.tr_text("已生成 %d + %d 分流，可单独延长两侧")%[count,n-count])

func template(kind:String,keep_params:=false):
	if ramp_transaction_locked() or not commit_changes():return
	var tx=Guard.new(book)
	tx.stage.data=Book.fresh(kind)
	if keep_params:tx.stage.data.params=book.data.params.duplicate()
	if not accepted(tx.replace_document()):return
	reset_pick()
	rebuild(true)
	var recover = "    ·    可撤销恢复" if mobile_enabled else "    ·    Ctrl + Z 可恢复上一方案"
	hud.toast(Lang.tr_text("已切换至 ")+Lang.tr_text(Hud.NAMES[kind])+Lang.tr_text(recover))

func change(scope:String,key:String,n:float):
	if ramp_transaction_locked():return
	var val = int(n) if key=="lanes" else n
	if scope=="tools":
		tools[key]=val
		if tab=="并行" or pairing:refresh_preview()
		return
	if scope=="station":
		station=n/100.0
		hud.marker.queue_redraw()
		return
	if scope=="pen":
		pen[key]=val
		if key=="y" and not last.is_empty() and last.id=="":last.y=n
		refresh_preview()
		return
	if not pending:edit_tx=Guard.new(book)
	pending=true
	if scope=="params":refit=true
	if scope=="edits":
		for id in targets():
			var e=edit_tx.stage.edit(id)
			e[key]=val
			if key=="lift":e.erase("grade")
	elif scope=="taper":
		for id in targets():
			var e=edit_tx.stage.edit(id)
			var t=e.taper if e.has("taper") else new_taper(id)
			t[key]=val
			if key=="start":t.end=maxf(t.end,val+5.0)
			if key=="end":t.start=minf(t.start,val-5.0)
			e.taper=t
	else:edit_tx.stage.data.params[key]=val
	# A cheap translucent ribbon follows the active edit. Mesh baking waits for release.
	_preview_ticket+=1
	_preview_change.call_deferred(_preview_ticket,scope)

func _preview_change(ticket:int,scope:String):
	if ticket!=_preview_ticket or not pending:return
	if scope in ["edits","taper"] and selected!="":
		road_view.preview_network(network.preview(edit_tx.stage,targets()))
	elif scope=="params":
		var base=Book.new()
		base.data=edit_tx.stage.data
		base.generate_base()
		road_view.preview_network(base.roads)

func commit_changes()->bool:
	if ramp_transaction_locked() and pending:return false
	if not pending:return true
	pending=false
	var result=edit_tx.commit()
	edit_tx=null
	_preview_ticket+=1
	road_view.preview({})
	if not result.ok:
		refit=false
		hud.sync()
		return accepted(result)
	if result.changed:rebuild()
	if refit:site.fit(book.roads,site.pitch,site.yaw)
	refit=false
	_cam_moved()
	return true

func cancel():
	if ramp_transaction_locked():return
	junction.link.reset()
	if not last.is_empty():last={}
	elif not first.is_empty():first={}
	else:
		set_mode("select")
		return
	hud.sync()
	refresh_preview()

func _cam_moved():
	site.update_camera()
	if mobile_enabled:
		mobile.redraw()
		return
	hud.compass.queue_redraw()
	hud.marker.queue_redraw()
	if mode!="select":refresh_preview()

func anchor_label(a:Dictionary) -> String:
	if a.id=="":return Lang.tr_text("自由点   ·   标高 %.1f m")%a.y
	var r=book.by_id[a.id]
	return r.name+(Lang.tr_text("   ·   第 %d 道")%a.lane if a.lane>0 else Lang.tr_text("   ·   末端"))

func _pick(pos:Vector2) -> Array:
	var options=[]
	var cam=site.cam
	var px=get_viewport().get_visible_rect().size.y/site.span
	var capture=clampf(1.9*px,24 if mobile_enabled else 10,24)
	for road in index.candidates(site,pos,capture):
		var pts:PackedVector3Array=road.points
		var best=INF
		var best_t=0.0
		for interval in index.ranges(road.id):
			var a=cam.unproject_position(pts[interval.x])
			for i in range(interval.x+1,interval.y+1):
				var b=cam.unproject_position(pts[i])
				var edge=b-a
				var f=clampf((pos-a).dot(edge)/maxf(edge.length_squared(),0.0001),0,1)
				var delta=pos.distance_squared_to(a+edge*f)
				if delta<best:
					best=delta
					best_t=(i-1+f)/(pts.size()-1)
				a=b
		var count=floori(Section.count_at(road,roundi(best_t*(pts.size()-1)))+0.001)
		var reach=maxf(road.lanes*1.8,(count-road.lanes*0.5)*3.6)
		if sqrt(best)>capture+(reach+1.0)*px:continue
		# Keep the lane marker, draft and eventual stored station identical.
		if mode!="select":best_t=Book.RoadPath.stable_station(best_t)
		var chosen=[]
		for lane in range(1,count+1):
			if mode!="select" and not Section.drivable(road,lane):continue
			var frame=Book.frame(road,best_t,lane)
			var p=frame.p
			var d=pos.distance_to(cam.unproject_position(p))
			if d<=capture or (mode!="select" and sqrt(best)<reach*px+9):
				chosen.append({"x":p.x,"y":p.y,"z":p.z,"id":road.id,"lane":lane,"t":best_t,"dist":d})
		chosen.sort_custom(func(x,y):return x.dist<y.dist)
		if not chosen.is_empty():
			options.append(chosen[0])
			if mode!="select":options.append_array(chosen.slice(1))
	options.sort_custom(func(x,y):return x.dist<y.dist)
	return options

func select_hover():
	if candidates.is_empty():
		hover={}
	elif mode=="draw" and Input.is_key_pressed(KEY_ALT):
		hover={}
	else:
		hover=candidates[cycle%candidates.size()]
	if mode=="draw" and hover.is_empty():
		var pos=site.ground_at(pointer,pen.y)
		hover={"id":"","lane":0,"t":0.0,"x":pos.x,"y":pen.y,"z":pos.z}
	if mode=="select":
		hud.mark_b=cycle>0 and not hover.is_empty()
		if hud.mark_b:
			hud.end_point=pointer
			hud.marker_text=anchor_label(hover)
			road_view.highlight(hover.id)
		hud.marker.queue_redraw()
	else:refresh_preview()

func link_spec(b:Dictionary):
	var id="C%d"%int(book.data.serial) if mode=="link" else "draft"
	var spec=Book.new_link_spec({"id":id,"a":first,"b":b,"bend":pen.bend,"lift":pen.lift,"lanes":pen.lanes})
	if mode=="link" and b==last and junction.link.keeping_grade(self):spec.grade_override=true
	return spec

var adjusting_link:=false

func refresh_preview():
	if mobile_enabled and mobile.get("curve") and mobile.curve.active():
		mobile.curve.refresh()
		return
	if mode=="select":
		if tab=="并行" and book.by_id.has(selected) and (hud.root.visible or mobile_enabled):
			road_view.preview_network(parallels(book.by_id[selected],false))
		return
	hud.mark_a=not first.is_empty()
	var b=last if not last.is_empty() else hover
	hud.mark_b=not b.is_empty()
	road_view.preview({})
	if hud.mark_a:hud.marker_point=site.cam.unproject_position(book.anchor(first).p)
	if hud.mark_b:
		hud.end_point=site.cam.unproject_position(book.anchor(b).p)
		hud.marker_text=anchor_label(b)
		if hud.mark_a and _separated(first,b):
			var draft=book.make_custom(link_spec(b))
			if draft.has("tail_error"):
				hud.marker_text=Guard.message(draft.tail_error)
				road_view.preview(draft,true)
				hud.marker.queue_redraw()
				return
			var copies=parallels(draft,false) if pairing and mode=="draw" else []
			if mode=="link" and adjusting_link:
				junction.link.reset()
				road_view.preview(draft)
			elif mode=="link" and not last.is_empty():
				junction.link.preview(self,draft)
				road_view.preview(draft,not junction.link.result.ok)
			elif copies.is_empty():road_view.preview(draft)
			else:road_view.preview_network([draft]+copies)
			var length=0.0
			var grade=0.0
			for i in range(1,draft.points.size()):
				var d=draft.points[i]-draft.points[i-1]
				length+=d.length()
				grade=maxf(grade,100*absf(d.y)/maxf(0.01,Vector2(d.x,d.z).length()))
			hud.marker_text+="    %.0f m   %.1f%%"%[length,grade]
			if junction.link.current(self) and not junction.link.result.ok:
				hud.marker_text=junction.link.message()
	hud.marker.queue_redraw()

func _separated(a,b):
	return Vector2(a.x,a.z).distance_to(Vector2(b.x,b.z))>=10

func click(pos:Vector2,ctrl=false):
	if ramp_transaction_locked():return
	if mode=="select" and not ctrl and tab=="节点" and selected!="" and book.by_id.has(selected):
		var hit=node_at(pos)
		if hit>=0:
			var nodes=book.data.edits[selected].nodes
			station=nodes[hit].t
			drag={"start":pos,"t":station,"node":hit,"move":{},"nodes":nodes.duplicate(true)}
			hud.sync()
			hud.marker.queue_redraw()
			return
	if pointer.distance_to(pos)>3 or candidates.is_empty():cycle=0
	pointer=pos
	candidates=_pick(pos)
	select_hover()
	if mode=="select":
		road_view.preview({})
		hud.mark_b=false
		if ctrl and not hover.is_empty():
			var ids=targets()
			if hover.id in ids:ids.erase(hover.id)
			else:ids.append(hover.id)
			set_group(ids)
			return
		multi=[]
		selected=hover.get("id","")
		station=hover.get("t",0.5)
		lane_index=hover.get("lane",1)
		pick_anchor=hover.duplicate()
		show_selection()
		hud.sync()
		hud.marker.queue_redraw()
		refresh_preview()
		if selected!="":
			drag={"start":pos,"t":clampf(hover.t,0.08,0.92),"original":book.by_id[selected].points,"move":{}}
		return
	if hover.is_empty():
		hud.toast(Lang.tr_text("请点选车道，或切换到自由道路" if mobile_enabled else "请点选路面车道，或按 D 从空地开始"),true)
		return
	if first.is_empty():
		first=hover.duplicate()
	elif not _separated(last if junction.link.replace_end=="first" else first,hover):
		hud.toast(Lang.tr_text("两端水平距离至少需要 10 米"),true)
		return
	elif mode=="link" and junction.link.replace_end=="first":
		first=hover.duplicate()
	else:
		last=hover.duplicate()
	junction.link.replace_end=""
	refresh_preview()
	hud.sync()

func move_point(pos,vertical):
	if ramp_transaction_locked() or drag.is_empty() or drag.start.distance_to(pos)<3:return
	var diff=site.ground_at(pos)-site.ground_at(drag.start)
	if vertical:diff=Vector3.UP*(drag.start.y-pos.y)*site.span/get_viewport().get_visible_rect().size.y
	if diff.length()>250:diff=diff.normalized()*250
	drag.move={"t":drag.t,"x":diff.x,"y":diff.y,"z":diff.z}
	if not drag.has("tx"):drag.tx=Guard.new(book)
	if drag.has("node"):
		var e=drag.tx.stage.edit(selected)
		var n=e.nodes[drag.node]
		var org=drag.nodes[drag.node]
		n.x=clampf(org.x+diff.x,-2000,2000)
		n.y=clampf(org.y+diff.y,-2000,2000)
		n.z=clampf(org.z+diff.z,-2000,2000)
		if vertical:e.erase("grade")
		_node_preview=network.preview(drag.tx.stage,[selected])[0]
		road_view.preview(_node_preview)
		hud.marker.queue_redraw()
		return
	var draft=book.by_id[selected].duplicate()
	draft.points=Book.deform(drag.original,{"moves":[drag.move]})
	road_view.preview(draft)

func finish_drag():
	if ramp_transaction_locked() or drag.is_empty():return
	if not drag.move.is_empty():
		var tx=drag.tx
		if not drag.has("node"):
			var e=tx.stage.edit(selected)
			if drag.move.y!=0.0:e.erase("grade")
			if not e.has("moves"):e.moves=[]
			e.moves.append(drag.move)
		var result=tx.commit()
		_node_preview={}
		road_view.preview({})
		hud.marker.queue_redraw()
		if accepted(result) and result.changed:rebuild()
	drag={}

func _process(_dt):
	junction.link.step_search(self)
	if pending and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):commit_changes()

func _input(ev):
	if benchmarking:
		get_viewport().set_input_as_handled()
		return
	if ev is InputEventKey and ev.pressed and not ev.echo and ev.keycode==KEY_F8 and not (menu.visible or hud.popup.visible or hud.native.visible):
		toggle_mobile()
		get_viewport().set_input_as_handled()
		return
	if mobile_enabled:
		if gestures.handle(self,ev,mobile.safe,mobile.accepts_map):
			get_viewport().set_input_as_handled()
		return
	if ev is InputEventKey and ev.pressed and ev.keycode==KEY_TAB and not (menu.visible or hud.popup.visible or hud.native.visible):
		_unhandled_input(ev)
		get_viewport().set_input_as_handled()
		return
	if ev is InputEventMouseButton and not ev.pressed:
		if ev.button_index==MOUSE_BUTTON_LEFT:finish_drag()
		if ev.button_index==camera_drag:camera_drag=0

func _unhandled_input(ev):
	if ramp_transaction_locked():
		if ev is InputEventKey and ev.pressed and not ev.echo and ev.keycode==KEY_ESCAPE:mobile.back()
		get_viewport().set_input_as_handled()
		return
	if mobile_enabled:
		if ev is InputEventKey and ev.pressed and not ev.echo and ev.keycode==KEY_ESCAPE:mobile.back()
		return
	if ev is InputEventMouseButton and ev.pressed:
		match ev.button_index:
			MOUSE_BUTTON_WHEEL_UP:site.zoom(0.86,ev.position);_cam_moved()
			MOUSE_BUTTON_WHEEL_DOWN:site.zoom(1.0/0.86,ev.position);_cam_moved()
			MOUSE_BUTTON_RIGHT,MOUSE_BUTTON_MIDDLE:camera_drag=ev.button_index
			MOUSE_BUTTON_LEFT:click(ev.position,ev.ctrl_pressed)
	if ev is InputEventMouseMotion:
		if camera_drag==MOUSE_BUTTON_RIGHT:
			site.yaw-=ev.relative.x*0.008
			site.pitch=clampf(site.pitch+ev.relative.y*0.006,0.22,PI*0.4997)
			_cam_moved()
		elif camera_drag==MOUSE_BUTTON_MIDDLE:
			site.focus+=site.ground_at(ev.position-ev.relative)-site.ground_at(ev.position)
			_cam_moved()
		elif not drag.is_empty():move_point(ev.position,ev.shift_pressed)
		elif mode!="select" and last.is_empty():
			if ev.position.distance_to(pointer)>3:cycle=0
			pointer=ev.position
			candidates=_pick(pointer)
			select_hover()
		elif mode=="select" and hud.mark_b and ev.position.distance_to(pointer)>3:
			hud.mark_b=false
			hud.marker.queue_redraw()
			road_view.highlight(selected)
			cycle=0
	if ev is InputEventKey and ev.pressed and not ev.echo:
		if ev.ctrl_pressed:
			match ev.keycode:
				KEY_Z:action("redo" if ev.shift_pressed else "undo")
				KEY_Y:action("redo")
				KEY_S:action("save")
				KEY_O:action("open")
				KEY_A:
					if mode=="select":set_group(book.by_id.keys())
			return
		match ev.keycode:
			KEY_ESCAPE:cancel()
			KEY_TAB:
				var p=get_viewport().get_mouse_position()
				if p.distance_to(pointer)>3:cycle=0
				pointer=p
				candidates=_pick(p)
				if candidates.is_empty():return
				cycle+=1
				select_hover()
			KEY_V:set_mode("select")
			KEY_D:set_mode("draw")
			KEY_C:link_selected() if selected!="" else set_mode("link")
			KEY_ENTER,KEY_KP_ENTER:action("apply")
			KEY_DELETE:action("delete")
			KEY_PAGEUP,KEY_PAGEDOWN:
				var rise=tools.step_y*(1 if ev.keycode==KEY_PAGEUP else -1)
				if selected!="":pose(Vector3.UP*rise)
				elif mode=="draw":
					change("pen","y",clampf(pen.y+rise,0,Hud.PEN_HEIGHT_MAX))
					hud.sync()
			KEY_N:node_op("add")
			KEY_X:node_op("split")
			KEY_F:action("fit")
			KEY_H:action("clean")
			KEY_T:action("top")
			KEY_P:action("perspective")
			KEY_F1:action("help")
			KEY_BRACKETLEFT,KEY_BRACKETRIGHT:
				if mode!="select":
					pen.bend=clampf(pen.bend+(5 if ev.keycode==KEY_BRACKETRIGHT else -5),-150,150)
					hud.sync()
					refresh_preview()

func action(key:String):
	if ramp_transaction_locked() and key not in ["fit","top","cars","trees","clean","help","compare","check","routes"]:return false
	if not commit_changes():return false
	match key:
		"undo","redo":
			var previous=book.data.kind
			if book.undo(key=="redo"):
				reset_pick()
				rebuild(previous!=book.data.kind)
		"reset":template(book.data.kind)
		"auto_link":auto_link()
		"auto_scale":auto_scale()
		"fit":site.fit(book.roads);_cam_moved()
		"top":site.fit(book.roads,PI*0.4997,0.0);_cam_moved()
		"perspective":site.toggle_perspective();hud.sync();_cam_moved()
		"reverse":
			if not book.by_id.has(selected):return false
			var tx_rev=Guard.new(book)
			if not tx_rev.stage.reverse_road(selected):
				hud.toast(Lang.tr_text("仅支持反转独立自绘道路"),true)
				return false
			if not accepted(tx_rev.commit()):return false
			rebuild()
			hud.toast(Lang.tr_text("已反转道路行驶方向"))
			return true
		"quad_copy":return desktop_quad_copy()
		"cars":cars.visible=not cars.visible;hud.sync()
		"trees":site.toggle_land();hud.sync()
		"clean":
			hud.root.visible=not hud.root.visible
			if hud.root.visible:
				show_selection()
				refresh_preview()
			else:
				road_view.preview({})
				road_view.highlight("")
		"help":
			hud.popup.title=Lang.tr_text("互通工坊  /  快捷操作")
			hud.popup.dialog_text=Lang.tr_text(HELP)
			var paragraph=hud.popup.dialog_text.find("\n\n")+2
			hud.popup.dialog_text=hud.popup.dialog_text.insert(paragraph,Lang.tr_text(TOOLS_HELP))
			hud.popup.popup_centered()
		"delete","restore":
			if selected=="":return
			var tx=Guard.new(book)
			if key=="delete":
				var before=book.roads.size()
				if not accepted(tx.remove(targets())) or not accepted(tx.commit()):return false
				reset_pick()
				rebuild()
				var count=before-book.roads.size()
				hud.toast(Lang.tr_text("已移除 %d 段及其绑定关系，可撤销恢复" if mobile_enabled else "已移除 %d 段及其绑定关系，可按 Ctrl + Z 恢复")%count)
			else:
				for id in targets():tx.stage.data.edits.erase(id)
				if not accepted(tx.commit()):return false
				rebuild()
			return true
		"left","straight","right":
			pen.bend={"left":-42.0,"straight":0.0,"right":42.0}[key]
			hud.sync()
			refresh_preview()
		"extend":
			if not book.by_id.has(selected):return
			var rd=book.by_id[selected]
			var tail=Book.Tail.available(book,selected)
			if rd.role=="custom" and not accepted(tail):return false
			var end=Book.frame(rd,1.0,0).p
			var prev_pairing:bool=pairing
			set_mode("draw")
			pairing=prev_pairing
			pen.lanes=rd.lanes
			pen.y=end.y
			first=tail.pick if tail.ok else {"id":rd.id,"t":1.0,"lane":0,"x":end.x,"y":end.y,"z":end.z}
			hud.sync()
			refresh_preview()
			return true
		"parallel","along":
			if not book.by_id.has(selected):return
			var rd=book.by_id[selected]
			var tx=Guard.new(book)
			var spacing=maxi(rd.lanes,book.data.edits.get(selected,{}).get("taper",{}).get("lanes",1))*3.6+4.0
			var rev=key=="parallel"
			var rid=tx.stage.add_link(book.parallel_spec(rd,-spacing if rev else spacing,rev))
			if not accepted(tx.commit()):return false
			selected=rid
			pick_anchor={}
			rebuild()
			hud.toast(Lang.tr_text("已生成平行道路，中心间距 %.1f m")%spacing)
		"apply":
			if first.is_empty() or last.is_empty():return
			if first.has("tail_v"):
				var preview=book.make_custom(link_spec(last))
				if preview.has("tail_error"):return accepted(preview.tail_error)
			var tx=Guard.new(book)
			var rid=tx.stage.add_link(link_spec(last))
			if mode=="draw" and pairing:
				var rd=tx.stage.make_custom(tx.stage.data.extra[-1])
				for spec in parallels(rd,true):tx.stage.add_link(spec)
			var verdict=tx.commit(junction.validate.bind(self))
			if not accepted(verdict):
				if mode=="link" and verdict.code=="stale":
					junction.link.reset()
					if mobile_enabled:mobile._preview()
					else:refresh_preview()
				return false
			reset_pick()
			selected=rid
			rebuild()
			hud.toast(Lang.tr_text("已创建 ")+rid+("" if mobile_enabled else Lang.tr_text("   ·   可拖动路面调整走向")))
			return true
		"save","open","export":
			file_mode=key
			var dlg=hud.native
			dlg.file_mode=FileDialog.FILE_MODE_OPEN_FILE if key=="open" else FileDialog.FILE_MODE_SAVE_FILE
			dlg.filters=PackedStringArray([Lang.tr_text("*.glb ; GLB 道路模型")] if key=="export" else [Lang.tr_text("*.json ; 互通工坊蓝图")])
			dlg.current_dir=OS.get_system_dir(OS.SYSTEM_DIR_DOCUMENTS)
			dlg.current_file="" if key=="open" else Lang.tr_text(Hud.NAMES[book.data.kind])+("_Roads.glb" if key=="export" else "_Plan.json")
			dlg.title={"save":Lang.tr_text("保存蓝图"),"open":Lang.tr_text("打开蓝图"),"export":Lang.tr_text("导出道路模型")}[key]
			dlg.popup_centered_ratio(0.65)
		"compare","check","routes":show_list(key)

func file_selected(path:String):
	if ramp_transaction_locked() or not commit_changes():return false
	if file_mode=="open":
		var file=FileAccess.open(path,FileAccess.READ)
		if file==null or file.get_length()>8388608 or not book.load_json(file.get_as_text()):
			hud.toast(Lang.tr_text("无法读取蓝图，请检查文件格式"),true)
			return false
		reset_pick()
		rebuild(true,true)
	elif file_mode=="save":
		var payload=Guard.encode(book)
		if not accepted(payload):return false
		# Sibling temporary file keeps a short write away from the original plan.
		var tmp=path+".pending-"+str(OS.get_process_id())+"-"+str(Time.get_ticks_usec())
		if FileAccess.file_exists(tmp):return false
		var file=FileAccess.open(tmp,FileAccess.WRITE)
		if file==null:
			hud.toast(Lang.tr_text("保存失败，请换个目录"),true)
			return false
		file.store_string(payload.text)
		file.flush()
		var success=file.get_error()==OK
		file.close()
		if not success or FileAccess.get_file_as_string(tmp)!=payload.text or DirAccess.rename_absolute(tmp,path)!=OK:
			if FileAccess.file_exists(tmp):DirAccess.remove_absolute(tmp)
			hud.toast(Lang.tr_text("写入蓝图失败"),true)
			return false
	elif file_mode=="export":
		if book.roads.is_empty():return
		road_view.preview({})
		road_view.highlight("")
		var doc=GLTFDocument.new()
		var state=GLTFState.new()
		var err=doc.append_from_scene(road_view,state)
		if err==OK:err=doc.write_to_filesystem(state,path)
		show_selection()
		refresh_preview()
		if err!=OK:hud.toast(Lang.tr_text("GLB 导出失败  ")+error_string(err),true);return
	hud.toast({"open":Lang.tr_text("已加载  "),"save":Lang.tr_text("已保存  "),"export":Lang.tr_text("已导出  ")}[file_mode]+path.get_file())
	return true

func show_list(key:String):
	hud.clear_children(list_panel)
	menu.title={"compare":Lang.tr_text("方案比选"),"check":Lang.tr_text("检查明细"),"routes":Lang.tr_text("转向一览")}[key]
	if key=="check":
		hud.caption(list_panel,Lang.tr_text("纵坡建议 ≤ 10%    ·    独立路面高差 ≥ 6 m    ·    不含梁厚"),16)
		hud.caption(list_panel,Lang.tr_text("按路面扫掠范围抽检。选择一条记录前往对应位置。"),14,Hud.DIM)
		if report.issues.is_empty():hud.caption(list_panel,Lang.tr_text("当前采样未发现冲突。"),17,Hud.ACC)
		for issue in report.issues:
			hud.btn(list_panel,issue.text,func():locate(issue.id,issue.pos),2 if issue.get("severity","")=="advisory" else 4)
			if issue.has("detail"):
				hud.caption(list_panel,Lang.tr_text(issue.detail.zh,issue.detail.en),15,Hud.DIM)
	elif key=="routes" and report.has("ports"):
		_custom_routes()
	elif key=="routes":
		hud.caption(list_panel,Lang.tr_text("按外部端口汇总，选择已接通的转向查看道路。"),16)
		hud.caption(list_panel,Lang.tr_text("根据路段行驶方向和接入位置检查，不模拟车辆变道。"),14,Hud.DIM)
		var keys=[]
		for r in book.roads:
			for k in [r.from,r.to]:
				if k!="" and not k in keys:keys.append(k)
		for a in keys:
			var row=hud.line(list_panel)
			hud.caption(row,Lang.tr_text(DIR[a])+Lang.tr_text(" 入口    "),15)
			for b in keys:
				if a==b:continue
				var ok=(a+">"+b) in report.routes
				var id=""
				for road in book.roads:
					if road.from==a and road.to==b:id=road.id;break
				id=report.route_ids.get(a+">"+b,id)
				var button=hud.btn(row,Lang.tr_text(DIR[a])+" → "+Lang.tr_text(DIR[b])+(Lang.tr_text("    已连") if ok else Lang.tr_text("    缺少")),func():locate(id),2 if ok else 4,0,50)
				button.disabled=id==""
		if keys.is_empty():hud.caption(list_panel,Lang.tr_text("空白场地没有预设的外部端口。"),16,Hud.DIM)
	else:
		hud.caption(list_panel,Lang.tr_text("沿用现有整体参数，比较基础方案。应用后可撤销。"),16)
		hud.caption(list_panel,Lang.tr_text("不含手动修改与额外道路，优先比较同类、转向完整的方案。"),14,Hud.DIM)
		var choices=[]
		for k in ["clover","stack","turbine","trumpet","cross"]:
			var r=Inspect.analyze(Book.Layout.generate(k,book.data.params))
			var mismatch=1 if (book.data.kind=="trumpet")!=(k=="trumpet") else 0
			choices.append({"kind":k,"r":r,"score":mismatch*1e7+(r.required-r.reachable)*1e6+r.issues.size()*100000+r.length})
		choices.sort_custom(func(a,b):return a.score<b.score)
		for c in choices:
			var row=hud.line(list_panel,12)
			var r=c.r
			hud.caption(row,Lang.tr_text(Hud.NAMES[c.kind]),17,Hud.INK,true)
			hud.caption(row,Lang.tr_text("%d/%d 转向     %.2f km     纵坡 %.1f%%     %d 项提示")%[r.reachable,r.required,r.length/1000,r.grade,r.issues.size()],15,Hud.DIM)
			hud.btn(row,Lang.tr_text("应用"),func():choose(c.kind),2,76,46)
	if not menu.visible:menu.popup_centered()

func _custom_routes(entry=null):
	if entry!=null:
		for item in list_panel.get_children():
			list_panel.remove_child(item)
			item.queue_free()
		hud.btn(list_panel,mobile.t("全部入口","All entries"),func():show_list("routes"))
	if report.required==0:
		hud.caption(list_panel,mobile.t("配对不足，请按 F8 检查出入口","Press F8 to review unpaired ends."),16,Hud.DIM)
	else:
		hud.caption(list_panel,mobile.t("可达 %d / %d · 选择入口与出口","%d / %d reachable · Choose entry and exit")%[report.reachable,report.required],16)
	if not report.problems.is_empty():hud.caption(list_panel,mobile.mainlines.ports.reason(report.problems[0].code),15,Hud.DIM)
	for dest in report.ports:
		if entry==null:
			hud.btn(list_panel,mobile.mainlines.ports._short(dest),_custom_routes.bind(dest))
		elif entry.id!=dest.id:
			var k=entry.id+">"+dest.id
			var available=report.paths.has(k)
			var label=mobile.t("入 %s → 出 %s","In %s → Out %s")%[entry.entry,dest.exit]
			label+="  ·  "+(mobile.t("可达","Open") if available else mobile.t("缺失","Missing"))
			hud.btn(list_panel,label,_inspect_direction.bind(k),2 if available else 4)

func _inspect_direction(key:String):
	var route=verifier.trace(key)
	if route.ok:
		locate(report.route_ids[key])
	else:
		locate(route.error.get("id",""),route.error.get("pos"))
	hud.toast(mobile.mainlines.ports.summary(route))

func choose(kind):
	menu.hide()
	template(kind,true)

func locate(id:String,point=null):
	menu.hide()
	if not book.by_id.has(id):return
	reset_pick()
	selected=id
	road_view.highlight(id)
	if point!=null:site.focus=point;site.span=120
	else:site.fit([book.by_id[id]])
	hud.sync()
	_cam_moved()

func auto_scale():
	if ramp_transaction_locked():return
	var tx=Guard.new(book)
	var prospect=tx.stage
	for n in range(14,33):
		prospect.data.params.scale=n*0.05
		prospect.generate()
		var test=Inspect.analyze(prospect.roads,prospect.data.get("passage",{}))
		if test.issues.is_empty() and test.reachable>=report.reachable:
			if not tx.commit().ok:continue
			rebuild(true)
			hud.toast(Lang.tr_text("已找到通过当前检查的尺度   %.2f ×")%book.data.params.scale)
			return
	hud.toast(Lang.tr_text("没有找到合适的尺寸，保留原方案。请检查冲突位置。"),true)

func auto_link():
	if ramp_transaction_locked():return
	if first.is_empty() or last.is_empty():return
	if mode=="link":
		junction.link.preview(self,book.make_custom(link_spec(last)))
		junction.link.find(self)
		if not mobile_enabled:
			refresh_preview()
			hud.sync()
		return
	# Free drawing has no pair of declared lanes.
	var best={}
	var cost=INF
	var current=link_spec(last)
	for rise in [0,7,11,17,25]:
		for bend in [0,-22,22,-55,55,-105,105]:
			current.bend=bend
			current.lift=rise
			var draft=book.make_custom(current)
			var test=Inspect.analyze(book.roads+[draft],book.data.get("passage",{}))
			var conflicts=0
			for issue in test.issues:
				if issue.id=="draft" or issue.get("other")=="draft":conflicts+=1
			var score=conflicts*1000000.0+test.length+test.grade*2.0
			if score<cost:
				cost=score
				best={"bend":bend,"lift":rise,"issues":conflicts}
			if conflicts==0:break
		if best.issues==0:break
	if best.issues>0:
		hud.toast(Lang.tr_text("35 个候选均有冲突，请移动端点或调整高度"),true)
		return
	pen.bend=best.bend
	pen.lift=best.lift
	hud.sync()
	refresh_preview()
	hud.toast(Lang.tr_text("连接已通过检查，点按建造" if mobile_enabled else "已找到通过当前检查的连接，按 Enter 建造"))

func targets()->Array:
	if selected=="" or not book.by_id.has(selected):return []
	if multi.size()>1 and selected in multi:return multi.duplicate()
	return [selected]

func set_group(ids:Array):
	reset_pick()
	multi=ids.duplicate()
	if ids.size()>0:selected=ids[-1]
	tab="变换" if ids.size()>1 else "线形"
	hud.sync()
	show_selection()

func show_selection():
	road_view.highlight(selected)
	hud.marker.queue_redraw()
	if targets().size()>1:
		road_view.preview_network(targets().map(func(id):return book.by_id[id]))

func switch_tab(next:String):
	tab=next
	road_view.preview({})
	show_selection()
	hud.sync()
	refresh_preview()

func pose(shift:Vector3,angle:float=0.0):
	if ramp_transaction_locked():return
	if targets().is_empty():return
	var tx=Guard.new(book)
	tx.stage.transform_group(targets(),shift,angle)
	if accepted(tx.commit()):rebuild()

func clear_pose():
	if ramp_transaction_locked():return
	var tx=Guard.new(book)
	for id in targets():tx.stage.edit(id).erase("pose")
	if accepted(tx.commit()):rebuild()

func smooth_profile():
	if ramp_transaction_locked():return
	var tx=Guard.new(book)
	for id in targets():
		var e=tx.stage.edit(id)
		e.grade=true
		e.erase("lift")
		for m in e.get("moves",[]):m.y=0
		for n in e.get("nodes",[]):n.y=0;n.dy=0
	if not accepted(tx.commit()):return
	rebuild()
	hud.toast(Lang.tr_text("已按水平里程匀坡，请核对跨越高差"))

func new_taper(id:String)->Dictionary:
	var n=book.by_id[id].lanes
	return {"start":15.0,"end":85.0,"lanes":n+1 if n<6 else 5,"fade":35.0}

func toggle_taper():
	if ramp_transaction_locked():return
	var enable=not book.data.edits.get(selected,{}).has("taper")
	var tx=Guard.new(book)
	for id in targets():
		if enable:tx.stage.edit(id).taper=new_taper(id)
		else:tx.stage.edit(id).erase("taper")
	if accepted(tx.commit()):rebuild()

func set_lane(kind:String):
	if ramp_transaction_locked():return
	var tx=Guard.new(book)
	var total=0
	for id in targets():
		var e=tx.stage.edit(id)
		if lane_index>maxi(book.by_id[id].lanes,e.get("taper",{}).get("lanes",1)):continue
		if not e.has("kinds"):e.kinds={}
		e.kinds[str(lane_index)]=kind
		total+=1
	if not accepted(tx.commit()):return
	rebuild()
	hud.toast(Lang.tr_text("已替换 %d 段道路的第 %d 道")%[total,lane_index])

func node_at(pos:Vector2)->int:
	var nodes=book.data.edits.get(selected,{}).get("nodes",[])
	for i in nodes.size():
		var p=Book.frame(book.by_id[selected],nodes[i].t).p
		if site.cam.unproject_position(p).distance_to(pos)<14:return i
	return -1

func node_op(op:String)->bool:
	if ramp_transaction_locked():return false
	if targets().size()!=1:return false
	var capability=Guard.Legacy.capability(book,selected,"split" if op=="split" else "nodes")
	if not accepted(capability):return false
	var tx=Guard.new(book)
	var ok=false
	var next=""
	match op:
		"add":ok=Nodes.insert(tx.stage,selected,station)
		"erase":ok=Nodes.erase(tx.stage,selected,station)
		"split":
			next=Nodes.split(tx.stage,selected,station)
			ok=next!=""
	if not ok:
		hud.toast(Lang.tr_text("请在普通自绘路中段切割，先移除渐变或平行副本") if op=="split" else Lang.tr_text("请另选一个中段位置或已有节点"),true)
		return false
	if not accepted(tx.commit()):return false
	if next!="":
		selected=next
		station=0.5
		pick_anchor={}
	tab="节点"
	rebuild()
	return true

func parallels(road:Dictionary,specs:bool)->Array:
	var items=[]
	var widest=float(road.lanes)
	for n in road.get("widths",[]):widest=maxf(widest,n)
	var step=widest*3.6+2.0+tools.gap
	for i in range(1,int(tools.copies)):
		var spec=book.parallel_spec(road,step*i*(-1 if on_left else 1),alternating and i%2==1)
		if specs:items.append(spec)
		else:
			var p=road.points
			var points=PackedVector3Array()
			for j in p.size():
				var d=p[mini(j+1,p.size()-1)]-p[maxi(j-1,0)]
				if road.has("path_tangents"):d=road.path_tangents[j]
				points.append(p[j]+d.cross(Vector3.UP).normalized()*spec.offset)
			if spec.reverse:points.reverse()
			items.append({"points":points,"lanes":road.lanes})
	return items

func place_parallel():
	if ramp_transaction_locked():return
	if not book.by_id.has(selected):return
	var specs=parallels(book.by_id[selected],true)
	var tx=Guard.new(book)
	for s in specs:tx.stage.add_link(s)
	if not accepted(tx.commit()):return false
	tab="线形"
	rebuild()
	hud.toast(Lang.tr_text("已添加 %d 条平行道路，整组可撤销")%specs.size())
	return true

func solve_desktop_ramp(style:String)->bool:
	if ramp_transaction_locked() or first.is_empty() or last.is_empty():return false
	if first.get("lane",0)<=0 or last.get("lane",0)<=0:
		hud.toast(Lang.tr_text("请点选路面车道，或按 D 从空地开始"),true)
		return false
	var clearance_audit=preload("res://core/ramp_clearance.gd").new()
	clearance_audit.rebuild(book.roads,terrain)
	var ctrl=preload("res://core/direction_refit.gd").new()
	var a:Dictionary=first.duplicate()
	var b:Dictionary=last.duplicate()
	a.lane_frame=1
	b.lane_frame=1
	var req=ctrl.connect_lanes(book,clearance_audit,road_view,a,b,{"style":style,"radius":0.0,"lift":-1.0})
	if not req.ok:
		ctrl.release()
		hud.toast(Lang.tr_text("当前起终点未找到可行匝道，请拉开接点或切换形态"),true)
		return false
	var ticket:int=req.ticket
	var picked:Dictionary={}
	for _i in 600:
		var r=ctrl.advance(ticket,book,8000)
		for c in r.get("candidates",[]):
			if c.verified and c.selectable:
				picked=c
				break
		if not picked.is_empty() or r.get("done",true):break
	if picked.is_empty():
		ctrl.release()
		hud.toast(Lang.tr_text("当前起终点未找到可行匝道，请拉开接点或切换形态"),true)
		return false
	var tx=Guard.new(book)
	var saved=tx.commit_curve(picked.draft)
	ctrl.release()
	if not accepted(saved):return false
	reset_pick()
	selected=saved.id
	rebuild()
	hud.toast(Lang.tr_text("已通过智能求解建成匝道  ")+saved.id)
	return true

func desktop_quad_copy()->bool:
	if ramp_transaction_locked() or not book.by_id.has(selected):return false
	var rd:Dictionary=book.by_id[selected]
	var crossing=preload("res://ui/repeat_pivot.gd").crossing(book,rd)
	if crossing.is_empty():
		hud.toast(Lang.tr_text("未检测到交叉主线轴交点，请先建两条交叉主线"),true)
		return false
	var shape:String=mobile.repeat_tool._shape(book.data.extra[book.data.extra.find_custom(func(s):return s.id==selected)].get("path",{}).get("knots",[]))
	if shape=="":
		hud.toast(Lang.tr_text("未找到可新增的象限副本"),true)
		return false
	var added:=0
	for deg in [180.0,90.0,-90.0]:
		var clearance_audit=preload("res://core/ramp_clearance.gd").new()
		clearance_audit.rebuild(book.roads,terrain)
		var ctrl=preload("res://core/direction_refit.gd").new()
		var g=ctrl.begin(book,clearance_audit,road_view,selected,crossing.pos,deg,Vector3.ZERO,{"style":shape})
		if not g.ok:
			ctrl.release()
			continue
		var s0:int=g.source.auto if g.source.auto>=0 else (0 if g.source.get("cross_level",false) else -1)
		var s1:int=g.target.auto if g.target.auto>=0 else (0 if g.target.get("cross_level",false) else -1)
		if s0<0 or s1<0:
			ctrl.release()
			continue
		var req=ctrl.choose(g.ticket,book,s0,s1)
		if not req.ok:
			ctrl.release()
			continue
		var chosen:Dictionary={}
		for _i in 600:
			var r=ctrl.advance(req.ticket,book,8000)
			for c in r.get("candidates",[]):
				if c.verified and c.selectable:
					chosen=c
					break
			if not chosen.is_empty() or r.get("done",true):break
		if not chosen.is_empty():
			var tx=Guard.new(book)
			if tx.commit_curve(chosen.draft).ok:
				added+=1
				rebuild()
		ctrl.release()
	if added>0:
		hud.toast(Lang.tr_text("四象限补全完成，新增 %d 条匝道")%added)
		return true
	hud.toast(Lang.tr_text("未找到可新增的象限副本"),true)
	return false

func toggle_pair(key:String):
	match key:
		"pair":pairing=not pairing
		"reverse":alternating=not alternating
		"side":on_left=not on_left
	hud.sync()
	refresh_preview()
