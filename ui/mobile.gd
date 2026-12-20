extends CanvasLayer
## Mobile owns a separate control tree, input rectangles and uncommitted edits.
## The blueprint remains the only persisted geometry. Keys never use UI text.
const Lang=preload("res://core/i18n.gd")
const Hud=preload("res://ui/hud.gd")
const Book=preload("res://core/blueprint.gd")
const Section=preload("res://core/section.gd")
const Nodes=preload("res://core/nodes.gd")
const Benchmark=preload("res://core/benchmark.gd")
const ReuseGuides=preload("res://core/reuse_guides.gd")
const PLANS="user://plans/"
const BG=Color("0d2128fa")
const INK=Color("f0faf8")
const MUTED=Color("adc5cc")
const ACC=Color("64e8bf")
const GOLD=Color("ffbf78")
const Icons=preload("res://ui/pocket_icons.gd")
const H=48
const GAP=2
const BARS=54
const PREFS="user://pocket.cfg"
var compact:=true
var face:int:
	get:return 34 if compact else 38
var icon_size:int:
	get:return 20 if compact else 23
var params={}
var adjust={}
var blocked_fingers:={}
var number_key=""
var number_title=""
var number_origin=""
var number_scroll=0
var app
var flow=preload("res://ui/continuous.gd").new()
var ramp=preload("res://ui/mobile_ramp.gd").new()
var repeat_tool=preload("res://ui/mobile_repeat.gd").new()
var mainlines=preload("res://ui/mobile_mainlines.gd").new()
var curve=preload("res://ui/mobile_curve.gd").new()
var builder=preload("res://ui/mobile_builder.gd").new()
var net_studio=preload("res://ui/net_studio.gd").new()
var root=Control.new()
var canvas=preload("res://ui/pocket_guides.gd").new()
var picked_end:="last"
var lane_key:=""
var tail_error:={}
var correction:={}
var draft_lift=preload("res://ui/draft_lift.gd").new()
var node_undo:={}
var preview_points:=PackedVector3Array()
var preview_length:=0.0
var note=Label.new()
var note_time=0.0
var map_rect=Rect2()
var blocks:Array[Rect2]=[]
var label_rect:Rect2:
	get:return canvas.label_rect
var return_page=""
var return_fold=false
var return_scroll=0
var previous_orientation=DisplayServer.SCREEN_SENSOR_LANDSCAPE
var frame_samples=[]
var measured_size=""
var safe=Rect2()
var sim_keyboard=0.0
var sim_insets=Vector4.ZERO
var keyboard=0.0
var page=""
var popover=""
var origin=""
var fold=false
var buttons={}
var scroll:ScrollContainer
var last_page=""
var input=LineEdit.new()
var confirm_action=""
var chosen_file=""
var draft={}
var draft_road={}
var moving={}
var picks=[]
var snap=true
var angle_snap=true
var scroll_value=0
var busy=false
var density=1.0
var panel_width=0.0
var inner:VBoxContainer
var file_origin=""
var input_previous=""
var input_history=[]
var _last_safe_check=0.0
var review=preload("res://ui/junction_review.gd").new()

func _ready():
	app=get_parent()
	curve.setup(self)
	builder.setup(self)
	net_studio.setup(self)
	mainlines.setup(self)
	ramp.setup(self)
	repeat_tool.setup(self)
	flow.setup(self)
	review.setup(self)
	var cfg=ConfigFile.new()
	if cfg.load(PREFS)==OK:compact=cfg.get_value("ui","compact",true)
	layer=3
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter=Control.MOUSE_FILTER_IGNORE
	root.theme=app.hud.root.theme
	add_child(canvas)
	move_child(canvas,0)
	add_child(note)
	note.theme=root.theme
	note.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	note.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	note.mouse_filter=Control.MOUSE_FILTER_IGNORE
	note.add_theme_stylebox_override("normal",Hud.skin(BG,9,Color("446368"),7))
	note.hide()
	add_child(input)
	input.hide()
	input.theme=root.theme
	input.max_length=44
	input.add_theme_font_size_override("font_size",17)
	input.add_theme_stylebox_override("normal",Hud.skin(Color("263f47"),9,Color("426068"),9))
	input.add_theme_stylebox_override("focus",Hud.skin(Color("263f47"),9,ACC,9))
	input.text_submitted.connect(func(_s):
		if page=="number":_press("ok")
		else:_hide_keyboard())
	input.text_changed.connect(func(s):
		if s!=input_previous:input_history.append(input_previous)
		input_previous=s)

func t(zh:String,en:String)->String:
	if Lang.code=="zh":return zh
	if Lang.code=="en":return en
	return Lang.tr_text(zh,en)

func _exit_tree():
	ramp.session.release()

func _process(dt):
	review.step()
	if not visible:return
	if repeat_tool.active:repeat_tool.tick()
	if ramp.active:ramp.tick()
	_hold(dt)
	if mainlines.active:mainlines.expire_hint()
	if OS.has_feature("android") and OS.is_debug_build() and frame_samples.size()<121:
		frame_samples.append(Time.get_ticks_usec())
		if frame_samples.size()==121:
			var elapsed=[]
			for i in range(1,121):elapsed.append((frame_samples[i]-frame_samples[i-1])*0.001)
			elapsed.sort()
			print("UXFRAMES ",JSON.stringify({"layout":measured_size,"n":120,"median_ms":elapsed[59],"p95_ms":elapsed[113],"max_ms":elapsed[-1]}))
	if note_time>0:
		note_time-=dt
		if note_time<=0:
			note.hide()
			redraw()
	var height=_keyboard_height()
	_last_safe_check+=dt
	if height!=keyboard or (_last_safe_check>0.5 and _bounds()!=safe):
		resize()
	if _last_safe_check>0.5:_last_safe_check=0

func toast(words:String,warning=false):
	note_time=3.1 if warning else 2.0
	note.text=words
	note.add_theme_color_override("font_color",GOLD if warning else ACC)
	note.show()
	_note_position()
	if app.mode=="link" or curve.active():_fit_tool_note()

func _fit_tool_note():
	# Label publishes its shaped minimum after text and wrap changes.
	await get_tree().process_frame
	if note.visible and (app.mode=="link" or curve.active()):_note_position()

func _note_position():
	var box=map_rect if map_rect.has_area() else safe
	var width=minf(420,box.size.x-12)
	if app.mode!="select":
		var font=note.get_theme_font("font")
		width=minf(width,font.get_string_size(note.text,HORIZONTAL_ALIGNMENT_LEFT,-1,note.get_theme_font_size("font_size")).x+28)
	if (app.mode=="link" or curve.active()) and note.visible:
		# Measure each line before assigning the box. A previously narrow
		# wrapped label otherwise keeps its old minimum height for one frame.
		var font=note.get_theme_font("font")
		var longest=0.0
		for line in note.text.split("\n"):
			longest=maxf(longest,font.get_string_size(line,HORIZONTAL_ALIGNMENT_LEFT,-1,note.get_theme_font_size("font_size")).x)
		width=minf(box.size.x-12,longest+28)
		note.autowrap_mode=TextServer.AUTOWRAP_OFF if longest+28<=width else TextServer.AUTOWRAP_WORD_SMART
	else:
		note.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	note.size=Vector2(width,0)
	note.position=Vector2(box.get_center().x-note.size.x*0.5,box.position.y+6)
	if app.mode!="select" and note.visible and map_rect.has_area():
		var anchor=_point()
		if curve.active() and curve.conflict_point()!=null:
			var risk=app.site.cam.unproject_position(curve.conflict_point())
			if note.get_rect().grow(16).has_point(risk):note.position.y=box.end.y-note.size.y-6
		elif app.mode=="link" and app.junction.link.current(app) and not app.junction.link.result.ok:
			var risk=app.site.cam.unproject_position(app.junction.link.result.pos)
			var places=[box.position+Vector2(6,6),Vector2(box.end.x-note.size.x-6,box.position.y+6)]
			var score=INF
			for corner in places:
				for y in [corner.y,box.end.y-note.size.y-6]:
					var rect=Rect2(Vector2(corner.x,y),note.size).grow(12)
					var cost=10.0 if rect.has_point(risk) else 0.0
					for p in preview_points:
						if rect.has_point(app.site.cam.unproject_position(p)):cost+=1.0
					if cost<score:
						score=cost
						note.position=Vector2(corner.x,y)
		elif anchor!=null and note.get_rect().grow(16).has_point(app.site.cam.unproject_position(anchor)):
			note.position.y=box.end.y-note.size.y-6
	if input.visible and safe.size.y<129 and note.visible:
		note.position.y=maxf(box.position.y,box.end.y-note.size.y)

func activate():
	# Desktop commands may have changed the active history since the last visit.
	flow.enter()
	_reset_guides()
	page=""
	return_page=""
	origin=""
	fold=false
	picks=[]
	draft={}
	draft_road={}
	app.tab="线形"
	app.road_view.preview({})
	app.show_selection()
	app.refresh_preview()
	resize()

func _hide_keyboard():
	input.release_focus()
	if DisplayServer.has_feature(DisplayServer.FEATURE_VIRTUAL_KEYBOARD):
		DisplayServer.virtual_keyboard_hide()

func _keyboard_height():
	return maxf(sim_keyboard,ceilf(DisplayServer.virtual_keyboard_get_height()/density) if OS.has_feature("mobile") else 0)

func _bounds():
	var size=get_viewport().get_visible_rect().size
	var r=Rect2(Vector2.ZERO,size)
	if OS.has_feature("mobile"):
		var pixels=Vector2(get_window().size)
		var area=Rect2(DisplayServer.get_display_safe_area())
		if area.has_area():
			var clipped=area.intersection(Rect2(Vector2.ZERO,pixels))
			if clipped.size.x>pixels.x*0.6:
				r=Rect2((clipped.position*size/pixels).ceil(),(clipped.size*size/pixels).floor())
		for cut in DisplayServer.get_display_cutouts():
			var c=Rect2(cut)
			if c.end.x<pixels.x*0.2:
				var x=maxf(r.position.x,ceilf(c.end.x/density))
				r=Rect2(x,r.position.y,r.end.x-x,r.size.y)
			elif c.position.x>pixels.x*0.8:r.size.x=minf(r.size.x,floorf(c.position.x/density)-r.position.x)
		r=r.grow_individual(-8,-3,-8,-9)
	else:
		r=r.grow_individual(-sim_insets.x,-sim_insets.y,-sim_insets.z,-sim_insets.w)
	r.size.y=minf(r.size.y,size.y-r.position.y-_keyboard_height())
	return r

func resize():
	if not app.mobile_enabled:return
	var win=get_window()
	if OS.has_feature("mobile"):
		density=maxf(1.0,DisplayServer.screen_get_dpi()/160.0)
		if OS.get_model_name().contains("24129PN74C"):density=maxf(3.25,density)
	else:
		density=maxf(1.0,minf(win.size.x/800.0,win.size.y/380.0)) if win.size.x>1000 else 1.0
	var logical=Vector2i((Vector2(win.size)/density).floor())
	if logical.x>0 and logical.y>0 and win.content_scale_size!=logical:win.content_scale_size=logical
	keyboard=_keyboard_height()
	safe=_bounds()
	if OS.has_feature("android") and OS.is_debug_build() and keyboard==0:
		var screen=str(safe)+" "+str(DisplayServer.screen_get_orientation())
		if screen!=measured_size:
			measured_size=screen
			frame_samples.clear()
			print("UXSAFE ",JSON.stringify({"logical":str(logical),"safe":str(safe),"pixels":str(win.size),"dpi":DisplayServer.screen_get_dpi(),"orientation":DisplayServer.screen_get_orientation(),"cutouts":str(DisplayServer.get_display_cutouts())}))
	sync()

func accepts_map(pos:Vector2)->bool:
	if _modal() or not safe.has_point(pos):return false
	for r in blocks:
		if r.has_point(pos):return false
	return true

func active_end()->String:
	return "first" if app.last.is_empty() else picked_end

func _reset_guides():
	draft_lift.clear()
	app.junction.link.reset()
	lane_key=""
	tail_error={}
	picked_end="last"
	correction={}
	node_undo={}
	preview_points=PackedVector3Array()
	preview_length=0
	set_curve_preview(PackedVector3Array())

# Coordinates are world meters. Null handle and an empty array clear the override.
func set_curve_preview(points:PackedVector3Array,control_point=null,tangent:=Vector3.ZERO):
	canvas.set_preview(points,control_point,tangent)

func _stable_pick(p):
	if p.get("lane",0)>0:
		p=p.duplicate()
		p.t=snappedf(p.t,1.0/1048576.0)
		var actual=app.book.anchor(p).p
		p.x=actual.x
		p.y=actual.y
		p.z=actual.z
	return p

func _choose(p,replace=false,exact_station=false):
	if app.mode=="select":
		app.selected=p.id
		app.station=p.t
		app.lane_index=p.lane
		app.pick_anchor=p.duplicate()
		app.multi=[]
		app.show_selection()
		return
	if not exact_station:p=_stable_pick(p)
	var key=active_end() if replace else ("first" if app.first.is_empty() else "last")
	if app.mode=="link" and app.junction.link.replace_end!="":key=app.junction.link.replace_end
	var other=app.last if key=="first" else app.first
	if not other.is_empty() and not app._separated(other,p):
		toast(t("两端水平距离至少需要 10 米","Allow at least 10 m between endpoints."),true)
		picks=[]
		return
	var prior=app.get(key)
	correction={"key":key,"prior":prior} if not prior.is_empty() and prior!=p else {}
	picked_end=key
	app.junction.link.replace_end=""
	app.set(key,p.duplicate())
	app.hover={}
	note.hide()

# Select the lane on the specified host at the original station. Re-picking
# screen coordinates here could switch levels or shift a curved connection.
func _bound_pick(key:String)->Dictionary:
	if curve.active():
		var i=0 if key=="first" else curve.draft.knots.size()-1
		if i<0 or (key=="last" and i==0):return {}
		return curve.bindings.get(i,{})
	return app.get(key)

func _lane_actions(history:Array,actions:Array):
	if lane_key!="":history.clear()
	for key in ["first","last"]:
		var pick=_bound_pick(key)
		if pick.get("lane",0)<=0 or not app.book.by_id.has(pick.id):continue
		var start=key=="first"
		var caption=t("起点 %d","From %d")%pick.lane if start else t("终点 %d","To %d")%pick.lane
		var title=t("起点换道 · 第 %d 道","Start lane %d · change lane")%pick.lane if start else t("终点换道 · 第 %d 道","End lane %d · change lane")%pick.lane
		history.append(["repick_start" if start else "repick_end",title,caption,"active" if lane_key==key else ""])
		if key!=lane_key:continue
		var road=app.book.by_id[pick.id]
		var config=app.book.data.get("passage",{})
		actions.clear()
		var u=pick.t*(road.points.size()-1)
		var j=mini(floori(u),road.points.size()-2)
		var count=floori(lerpf(Section.count_at(road,j),Section.count_at(road,j+1),u-j)+0.001)
		for lane in range(1,count+1):
			var kind=Section.kind(road,lane)
			var denied=not Section.drivable(road,lane) or (kind=="bus" and config.get("vehicle")=="car") or road.get("closed",false) or pick.id in config.get("blocked",[])
			var text=t("第 %d 道","Lane %d")%lane+" · "+Lang.tr_text(Section.KINDS[kind])
			actions.append(["choose_"+str(lane),text,str(lane)+("×" if denied else ""),"alert" if denied else ("primary" if lane==pick.lane else "")])
		actions.append(["close_lanes",t("收起选道","Close lanes"),t("收起","Close")])

func _lane_press(id:String)->bool:
	if id in ["repick_start","repick_end"]:
		var key="first" if id=="repick_start" else "last"
		lane_key="" if lane_key==key else key
		app.junction.link.replace_end=""
		if lane_key=="":return true
		picked_end=key
		if curve.active():
			curve._select(0 if key=="first" else curve.draft.knots.size()-1)
			curve.refresh()
		else:
			picks=app._pick(app.site.cam.unproject_position(app.book.anchor(app.get(key)).p))
			if app.mode=="link" and app.junction.link.current(app):
				app.junction.link.choose_end(key)
		page=""
		fold=false
		return true
	if id.begins_with("choose_") and not lane_key.is_empty():
		var pick=_bound_pick(lane_key)
		if pick.is_empty() or not app.book.by_id.has(pick.id):return true
		var lane=int(id.trim_prefix("choose_"))
		var host=app.book.by_id[pick.id]
		var config=app.book.data.get("passage",{})
		var blocked={}
		for rid in config.get("blocked",[]):blocked[rid]=true
		var track=preload("res://core/custom_lane.gd").new(host)
		if not track.obstruction(lane,pick.t,pick.t,config.get("vehicle","any"),blocked).is_empty():
			toast(t("第 %d 道不可通行，请换道","Lane %d unavailable. Choose another.")%lane,true)
			return true
		var point=Book.frame(host,pick.t,lane).p
		var next={"id":pick.id,"t":pick.t,"lane":lane,"x":point.x,"y":point.y,"z":point.z}
		if lane!=pick.lane:
			if curve.active():
				if not curve.change_lane(lane_key,next):return true
			else:
				picked_end=lane_key
				_choose(next,true,true)
				if app.get(lane_key)!=next:return true
				_preview()
		lane_key=""
		app.junction.link.replace_end=""
		return true
	if not lane_key.is_empty():
		lane_key=""
		app.junction.link.replace_end=""
		if id in ["back","close_lanes"]:return true
	return false

func _ref_axis(origin:Vector3)->Vector2:
	var best:=Vector2.RIGHT
	var best_d:=INF
	for rd in app.book.roads:
		if curve.active() and rd.id==curve.editing:continue
		var pts:PackedVector3Array=rd.points
		if pts.size()<2:continue
		var mid:Vector3=pts[pts.size()>>1]
		var d:float=Vector2(mid.x-origin.x,mid.z-origin.z).length()
		if d<best_d:
			var seg:=Vector2(pts[-1].x-pts[0].x,pts[-1].z-pts[0].z)
			if seg.length()>1.0:
				best_d=d
				best=seg.normalized()
	return best

func _angle_info(a:Dictionary,b:Dictionary)->Dictionary:
	var v:=Vector2(b.x-a.x,b.z-a.z)
	var dist:=v.length()
	if dist<1.0:return {}
	var ref:=_ref_axis(Vector3(a.x,a.y,a.z))
	var ang:=absf(rad_to_deg(ref.angle_to(v)))
	if ang>180.0:ang=360.0-ang
	var label:="∠ %d°"%roundi(ang)
	if ang<=1.5 or ang>=178.5:label="∥ 0°"
	elif absf(ang-90.0)<=1.5:label="⊥ 90°"
	elif absf(ang-45.0)<=1.5 or absf(ang-135.0)<=1.5:label="∠ 45°"
	return {"deg":ang,"dist":dist,"ref":ref,"label":label}

func _free_at(pos:Vector2,height:float):
	var v=app.site.ground_at(pos,height)
	var out={"id":"","lane":0,"x":v.x,"y":height,"z":v.z,"t":0.0}
	if angle_snap and app.mode=="draw" and not app.first.is_empty():
		var delta:=Vector2(v.x-app.first.x,v.z-app.first.z)
		var dist:=delta.length()
		if dist>=8.0:
			var ref:=_ref_axis(Vector3(app.first.x,app.first.y,app.first.z))
			var signed_deg:=rad_to_deg(ref.angle_to(delta))
			for target in [0.0,45.0,90.0,135.0,180.0,-45.0,-90.0,-135.0,-180.0]:
				if absf(signed_deg-target)<=6.0:
					var dir:=ref.rotated(deg_to_rad(target))
					out.x=app.first.x+dir.x*dist
					out.z=app.first.z+dir.y*dist
					break
	return out

func _end_near(pos:Vector2)->String:
	var dist=24.0
	var hit=""
	for key in ["last","first"]:
		var a=app.get(key)
		if a.is_empty():continue
		var d=app.site.cam.unproject_position(app.book.anchor(a).p).distance_to(pos)
		if d<=dist:
			hit=key
			dist=d
	return hit

func _hit_node(pos):
	var nearest=-1
	var dist=24.0
	var nodes=_nodes()
	for i in nodes.size():
		var p=app.site.cam.unproject_position(Book.frame(_current(),nodes[i].t).p)
		if p.distance_to(pos)<=dist:
			nearest=i
			dist=p.distance_to(pos)
	return nearest

func tap(pos):
	if repeat_tool.active:return repeat_tool.tap(pos)
	if ramp.active:return ramp.tap(pos)
	if net_studio.active:return net_studio.tap(pos)
	if builder.active:return builder.tap(pos)
	lane_key=""
	if review.active():return
	if mainlines.ports.editing:return
	if mainlines.active:return mainlines.tap(pos)
	if curve.active():
		curve.tap(pos)
		return
	if page=="nodes" and app.selected!="":
		var i=_hit_node(pos)
		if i>=0:
			app.station=_nodes()[i].t
			sync()
			return
	var hits=[] if app.mode=="draw" and not snap else app._pick(pos)
	if page=="nodes":
		for p in hits:
			if p.id==app.selected:
				app.station=p.t
				sync()
				return
	if _block():return
	picks=hits
	if app.mode=="draw" and hits.is_empty():
		_choose(_free_at(pos,app.pen.y))
	elif not hits.is_empty():
		_choose(hits[0])
		if app.mode=="select" and page!="layers":page=""
	elif app.mode=="select":
		app.set_mode("select")
		page=""
	else:toast(t("请点选车道","Tap a lane to connect."),true)
	app.junction.link.replace_end=""
	_preview()
	sync()

func start_drag(pos):
	if repeat_tool.active:return repeat_tool.start_drag(pos)
	if ramp.active:return ramp.start_drag(pos)
	if net_studio.active:return net_studio.start_drag(pos)
	if builder.active:return builder.start_drag(pos)
	if review.active():return false
	if mainlines.active:return mainlines.start_drag(pos)
	if curve.active():return curve.start_drag(pos)
	if app.mode!="select":
		var key=_end_near(pos)
		if key.is_empty():return false
		lane_key=""
		app.junction.link.replace_end=""
		moving={"key":key,"prior":app.get(key),"picked":picked_end,"picks":picks,
			"finger":pos,"valid":true}
		picked_end=key
		note.hide()
		return true
	if page!="nodes" or app.selected=="":return false
	var i=_hit_node(pos)
	if i<0 and pos.distance_to(app.site.cam.unproject_position(Book.frame(_current(),app.station).p))>24:return false
	moving={"base":draft.duplicate(true),"station":app.station,"pos":pos,"finger":pos}
	if i>=0:app.station=_nodes()[i].t
	else:i=_ensure_node()
	if i<0:
		app.station=moving.station
		moving={}
		return false
	draft.nodes=_nodes().duplicate(true)
	moving.i=i
	moving.handle=draft.nodes[i].duplicate()
	moving.origin=Book.frame(_current(),app.station).p
	note.hide()
	return true

# Use a screen-space threshold so the guide behaves the same at all zooms.
# Only the drag can align. A tap still places a free point exactly under it.
func _align(p,other):
	if other.is_empty() or not snap:return
	var frame=app.book.anchor(other)
	var axes=[Vector3.RIGHT,Vector3.BACK]
	if not frame.d.is_zero_approx():axes.push_front(Vector3(frame.d.x,0,frame.d.z).normalized())
	var v=Vector3(p.x,p.y,p.z)
	var origin=Vector3(frame.p.x,v.y,frame.p.z)
	var best=6.0
	var cam=app.site.cam
	for axis in axes:
		if axis.is_zero_approx():continue
		var projection=origin+axis*(v-origin).dot(axis)
		var error=cam.unproject_position(v).distance_to(cam.unproject_position(projection))
		if error>=best:continue
		best=error
		p.x=projection.x
		p.z=projection.z
		moving.axis=axis*signf((v-origin).dot(axis))
		moving.origin=origin

func _drag_end_to(pos):
	var key=moving.key
	var other=app.last if key=="first" else app.first
	moving.erase("axis")
	var hits=app._pick(pos) if snap or app.mode=="link" else []
	var p={}
	if not hits.is_empty():p=_stable_pick(hits[0])
	elif app.mode=="draw":
		p=_free_at(pos,moving.prior.y if moving.prior.id=="" else app.pen.y)
		_align(p,other)
	moving.valid=not p.is_empty() and (other.is_empty() or app._separated(other,p))
	moving.error=t("请拖到车道上","Drag onto a lane") if p.is_empty() else t("间距至少 10 m","Keep 10 m apart")
	if moving.valid:
		picks=hits
		app.set(key,p.duplicate())
		_preview()
	else:
		moving.erase("axis")
		app.road_view.preview({})
		redraw()

func drag_to(pos):
	if repeat_tool.active:return repeat_tool.drag(pos)
	if ramp.active:return ramp.drag(pos)
	if net_studio.active:return net_studio.drag(pos)
	if builder.active:return builder.drag(pos)
	if mainlines.active:return mainlines.drag(pos)
	if curve.active():
		curve.drag(pos)
		return
	if moving.is_empty():return
	moving.finger=pos
	if moving.has("key"):
		_drag_end_to(pos)
		return
	var diff=app.site.ground_at(pos)-app.site.ground_at(moving.pos)
	var road=app.book.by_id[app.selected]
	var yaw=app.book.data.edits.get(app.selected,{}).get("pose",{}).get("yaw",0.0)
	if road.role in ["main","custom"] and yaw!=0:
		diff=diff.rotated(Vector3.UP,-deg_to_rad(yaw))
	for k in ["x","z"]:draft.nodes[moving.i][k]=clampf(moving.handle[k]+diff[k],-2000,2000)
	_preview()

func end_drag(cancelled):
	if repeat_tool.active:return repeat_tool.end_drag(cancelled)
	if ramp.active:return ramp.end_drag(cancelled)
	if net_studio.active:return net_studio.end_drag(cancelled)
	if builder.active:return builder.end_drag(cancelled)
	if mainlines.active:return mainlines.end_drag(cancelled)
	if curve.active():
		curve.end_drag(cancelled)
		return
	if moving.is_empty():return
	if moving.has("key"):
		if cancelled or not moving.valid:
			if not cancelled:toast(moving.error,true)
			app.set(moving.key,moving.prior)
			picked_end=moving.picked
			picks=moving.picks
		elif app.get(moving.key)!=moving.prior:correction={"key":moving.key,"prior":moving.prior}
	elif cancelled:
		draft=moving.base
		app.station=moving.station
	elif moving.base!=draft:
		node_undo={"draft":moving.base,"station":moving.station}
	moving={}
	_preview()
	sync()

func _point():
	if curve.active():return curve.point()
	if app.mode=="select":
		var road=_current()
		if not road.is_empty():return Book.frame(road,app.station,0 if _tool_page() in ["nodes","lift","parallel"] else _visible_lane()).p
	elif not app.first.is_empty():
		return app.book.anchor(app.get(active_end())).p
	return null

func _reveal(extend:=false):
	var p=_point()
	if p==null or not map_rect.has_area():return
	var pos=app.site.cam.unproject_position(p)
	var covered=not safe.grow(-18).has_point(pos)
	for r in blocks:
		if r.grow(18).has_point(pos):covered=true
	var room=map_rect.grow(-24)
	if extend and app.first.has("tail_v"):
		var tangent=Book.Tail.frame(app.book.by_id[app.first.id]).d
		var forward=pos.direction_to(app.site.cam.unproject_position(p+tangent*10.0))
		# Leave space ahead on explicit resume. Continuous builds keep the camera.
		var ahead=forward*room.size*0.40
		room=room.intersection(Rect2(room.position-ahead,room.size))
		covered=covered or not room.has_point(pos)
	if covered and room.has_area():
		var goal=pos.clamp(room.position,room.end)
		app.site.focus+=app.site.ground_at(pos,p.y)-app.site.ground_at(goal,p.y)
		app.site.update_camera()

func redraw():
	canvas.queue_redraw()

func guide_caption()->String:
	if review.tail.eligible():return review.tail.prompt()
	if not tail_error.is_empty():return app.Guard.message(tail_error)
	if lane_key!="":
		return t("从左到右选道，或点地图改位置","Choose a lane or tap the map to move") if not app.last.is_empty() and app.mode=="link" else t("按行车方向，从左到右选道","Choose left to right in travel direction")
	if app.mode=="draw" and flow.seed!="" and flow.idle():return t("沿切线继续，或点另起","Continue along tangent or tap New")
	if app.mode=="select":
		if app.selected=="":return ""
		var r=_current()
		var point=_point()
		if not moving.is_empty():
			return t("移动 %.1f m","Moved %.1f m")%point.distance_to(moving.origin)
		if _tool_page() in ["nodes","lift","parallel"]:return r.name+"   ·   %.1f m"%point.y
		return r.name+t("  ·  第 %d 道","  ·  Lane %d")%_visible_lane()
	if not moving.get("valid",true):return moving.error
	if app.first.is_empty():return t("点选起点","Pick start")
	var at=app.get(active_end())
	var lane=t("第 %d 道","Lane %d")%at.lane if at.lane>0 else ""
	if app.last.is_empty():return (lane+"  ·  " if lane else "")+t("点选终点","Pick end")
	if app.mode=="link" and moving.is_empty() and adjust.is_empty():
		var gate=app.junction.link
		if gate.current(app):
			if not gate.result.ok:return gate.message()
			if gate.result.get("grade_overridden",false):return t("保留 %.2f%% · 净空与接缝已复核","Keeping %.2f%% · Clearance and joints checked")%gate.result.grade
			return t("已检查 · %.1f m · 纵坡 %.2f%%","Checked · %.1f m · Grade %.2f%%")%[preview_length,gate.result.grade]
		return t("待检查","Check pending")
	var distance="%.1f m"%preview_length
	if app.mode=="draw" and not app.first.is_empty() and not app.last.is_empty():
		var ai:=_angle_info(app.first,app.last)
		if not ai.is_empty():distance=ai.label+"  ·  "+distance
	if absf(app.last.y-app.first.y)>0.05:distance+="  ·  Δh %+.1f m"%(app.last.y-app.first.y)
	if moving.has("axis"):lane=t("对齐","Aligned")
	if moving.has("key"):lane=(t("起点","Start") if picked_end=="first" else t("终点","End"))+" "+lane
	return ((lane+"  ·  ") if lane else "")+distance

func _box(rect:Rect2,color=BG,radius=11)->Panel:
	blocks.append(rect)
	var card=Panel.new()
	root.add_child(card)
	card.position=rect.position
	card.size=rect.size
	var style=Hud.skin(color,radius,Color("ffffff17"))
	style.shadow_size=5
	style.shadow_color=Color("07182238")
	card.add_theme_stylebox_override("panel",style)
	return card

func _button(parent,id:String,words:String,tone=0)->Button:
	var b=Button.new()
	b.name=id
	b.text=words
	b.accessibility_name=words
	b.focus_mode=Control.FOCUS_NONE
	b.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	b.custom_minimum_size=Vector2(H,H)
	b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	b.mouse_filter=Control.MOUSE_FILTER_PASS
	app.hud.decorate(b,tone)
	b.add_theme_font_size_override("font_size",14 if compact else 15)
	for state in ["normal","hover","pressed","disabled"]:
		var skin=b.get_theme_stylebox(state)
		skin.set_corner_radius_all(9)
		skin.content_margin_top=0
		skin.content_margin_bottom=0
		_inset(skin,4)
	if id in ["settings","open","fit","top","templates","help","cars","rise","lower","add","split","ramp","perspective","fast_build","fork_split","reverse_road","rp_open"]:
		b.icon=Icons.make(id,GOLD if tone==4 else ACC,icon_size)
		b.add_theme_constant_override("h_separation",3)
		b.texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	parent.add_child(b)
	if id not in ["rise","lower"] and not id.begins_with("param_") and not id.ends_with("_plus") and not id.ends_with("_minus"):
		b.pressed.connect(_press.bind(id))
	buttons[id]=b
	return b

# Inset only the paint. Control bounds, accessibility and map exclusion stay 48 dp.
func _inset(skin:StyleBoxFlat,x:float):
	skin.expand_margin_left=-x
	skin.expand_margin_right=-x
	skin.expand_margin_top=(face-H)*0.5
	skin.expand_margin_bottom=(face-H)*0.5

func _label(parent,s:String,color=MUTED,font=15):
	var l=Label.new()
	l.text=s
	l.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color",color)
	l.add_theme_font_size_override("font_size",font)
	l.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	l.mouse_filter=Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l

func _row():
	return app.hud.line(inner,GAP)

# Reserve the actual buttons including their transparent hit padding.
func _cluster(specs:Array,edge:Vector2,right=false):
	if specs.is_empty():return
	var width=0.0
	var card=_box(Rect2(edge,Vector2(1,H)),Color("0c2229f5"),11)
	_inset(card.get_theme_stylebox("panel"),(H-face)*0.5)
	for spec in specs:
		var id=spec[0]
		var name_text=spec[1]
		var caption=spec[2] if spec.size()>2 else ""
		var tone=spec[3] if spec.size()>3 else ("active" if page==id and not fold else "")
		var b=_button(card,id,caption)
		b.accessibility_name=name_text
		if caption!=name_text:b.tooltip_text=name_text
		var ink={"primary":BG,"active":ACC,"alert":GOLD,"danger":Color("ffc2b6")}.get(tone,INK)
		var fill={"primary":ACC,"active":Hud.TINT,"alert":Color("583a30"),"danger":Color("773e3a")}.get(tone,Color.TRANSPARENT)
		b.icon=Icons.make("check" if id=="ok" and tone=="alert" else id,ink,icon_size)
		b.texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		b.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER if caption.is_empty() else HORIZONTAL_ALIGNMENT_LEFT
		var pad=0 if caption.is_empty() else (14 if compact else 15)
		if safe.size.x<706 and not caption.is_empty():pad=7 if not compact else 8
		for style in ["normal","hover","pressed"]:
			var color=fill
			if style=="hover":color=fill.lightened(0.12) if fill.a else Color("284348")
			if style=="pressed":color=Color("82d9bb") if tone=="primary" else Color("275954")
			var box=Hud.skin(color,10)
			_inset(box,(H-face)*0.5 if caption.is_empty() else 6.0)
			box.content_margin_left=pad
			box.content_margin_right=pad
			b.add_theme_stylebox_override(style,box)
		for key in ["font_color","font_hover_color","font_pressed_color"]:b.add_theme_color_override(key,ink)
		b.add_theme_constant_override("h_separation",4)
		var w=ceilf(b.get_combined_minimum_size().x)+(4.0 if not caption.is_empty() else 0.0)
		b.position=Vector2(width,0)
		b.size=Vector2(w,H)
		width+=w
	card.size.x=width
	if right:card.position.x-=width
	blocks[-1]=card.get_rect()

func _modal():
	return page in ["save","open","confirm","number"]

func _pending():
	return net_studio.active or builder.active or review.active() or curve.active() or not draft.is_empty() or _tool_page()=="parallel" or app.mode!="select"

func _tool_page():
	return return_page if page in ["menu","settings","help","view","templates","template_guide"] else page

func _mini_bar(specs:Array, right:float, y_top:float, pad_x:int=6):
	if specs.is_empty():return
	var width=0.0
	var card=_box(Rect2(Vector2(right,y_top),Vector2(1,H)),Color("0c2229f7"),11)
	_inset(card.get_theme_stylebox("panel"),(H-face)*0.5)
	for spec in specs:
		var id:String=spec[0]
		var name_text:String=spec[1]
		var caption:String=spec[2] if spec.size()>2 else ""
		var tone:String=spec[3] if spec.size()>3 else ""
		var use_icon:bool=spec[4] if spec.size()>4 else false
		var b=_button(card,id,caption)
		b.accessibility_name=name_text
		if caption!=name_text:b.tooltip_text=name_text
		var ink={"primary":BG,"active":ACC,"alert":GOLD,"danger":Color("ffc2b6")}.get(tone,INK)
		var fill={"primary":ACC,"active":Hud.TINT,"alert":Color("583a30"),"danger":Color("773e3a")}.get(tone,Color.TRANSPARENT)
		if use_icon:
			b.icon=Icons.make(id,ink,icon_size)
			b.texture_filter=CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
			b.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER if caption.is_empty() else HORIZONTAL_ALIGNMENT_LEFT
		for style in ["normal","hover","pressed"]:
			var color=fill
			if style=="hover":color=fill.lightened(0.12) if fill.a else Color("284348")
			if style=="pressed":color=Color("82d9bb") if tone=="primary" else Color("275954")
			var box=Hud.skin(color,10)
			_inset(box,(H-face)*0.5 if caption.is_empty() else 6.0)
			box.content_margin_left=0 if caption.is_empty() else pad_x
			box.content_margin_right=0 if caption.is_empty() else pad_x
			b.add_theme_stylebox_override(style,box)
		for key in ["font_color","font_hover_color","font_pressed_color"]:b.add_theme_color_override(key,ink)
		b.add_theme_font_size_override("font_size",13)
		b.add_theme_constant_override("h_separation",3)
		var w=maxf(float(H),ceilf(b.get_combined_minimum_size().x)+(4.0 if not caption.is_empty() else 0.0))
		b.position=Vector2(width,0)
		b.size=Vector2(w,H)
		width+=w
	card.size.x=width
	card.position.x=right-width
	blocks[-1]=card.get_rect()

func _elev_badge()->String:
	if not app.first.is_empty() and not app.last.is_empty() and absf(app.first.y-app.last.y)>0.4:
		return "%d↗%d"%[roundi(app.first.y),roundi(app.last.y)]
	if not app.first.is_empty() and app.last.is_empty():
		return "%dm"%roundi(app.first.y)
	return "%dm"%roundi(app.pen.y)

func _apply_floor(h:float):
	app.pen.y=h
	if app.mode=="draw":
		var free_start:bool=app.first.is_empty() or (app.first.get("id","")=="" and not app.first.has("tail_v") and app.first.get("lane",0)==0)
		var free_end:bool=app.last.is_empty() or (app.last.get("id","")=="" and not app.last.has("tail_v") and app.last.get("lane",0)==0)
		if not app.first.is_empty() and app.last.is_empty():
			if free_start:
				app.first.y=h
		elif not app.first.is_empty() and not app.last.is_empty():
			if free_start and free_end:
				var cur_base:float=minf(float(app.first.y),float(app.last.y))
				var delta:float=h-cur_base
				if draft_lift.reason(self)=="":
					if absf(delta)>0.01:
						draft_lift.begin(self)
						draft_lift.change(self,draft_lift.offset+delta)
						draft_lift.finish(self,false)
				else:
					# Pair draft or free 2-point draft: lift the whole segment cleanly!
					app.first.y=maxf(0.0,float(app.first.y)+delta)
					app.last.y=maxf(0.0,float(app.last.y)+delta)
			elif free_end:
				app.last.y=h
			elif free_start:
				app.first.y=h
	_preview()

func _floating(left,top,right,bottom):
	if repeat_tool.active:return repeat_tool.floating(left,top,right,bottom)
	if ramp.active:return ramp.floating(left,top,right,bottom)
	if net_studio.active:return net_studio.floating(left,top,right,bottom)
	if builder.active:return builder.floating(left,top,right,bottom)
	if review.active():
		_cluster([["back",t("返回","Back")]],Vector2(left,bottom))
		var label=t("应用裁切","Apply trim")
		if review.grade!=null:label=t("应用匀坡","Apply grade")
		if review.tail.active():
			if review.tail.candidate.is_empty():
				_cluster([["cancel",t("取消","Cancel"),t("取消","Cancel")]],Vector2(right,bottom),true)
				return
			label=t("按建议建造","Build at this height")
		_cluster([["cancel",t("取消","Cancel"),t("取消","Cancel")],["ok",label,label,"primary"]],Vector2(right,bottom),true)
		return
	if mainlines.active:return mainlines.floating(left,top,right,bottom)
	if mainlines.ports.editing:return mainlines.ports.floating(left,top,right,bottom)
	if curve.active():
		curve.floating(left,top,right,bottom)
		return
	var n=app.report.issues.size()
	var menu=[["menu",t("工坊","Menu")],["view",t("视图","View")]]
	var status=[]
	if picks.size()>1 and draft.is_empty() and _tool_page()!="parallel":
		var count=str(picks.size()) if picks.size()<100 else "99+"
		var title=t("分层","Levels")+" "+count
		status.append(["layers",title,title])
	if n>0:
		var count=str(n) if n<100 else "99+"
		var danger=app.report.issues.any(func(item):return item.get("severity")!="advisory")
		status.append(["check",t("检查结果","Checks")+" "+count,count,"alert" if danger else "active"])
	if n==0 and not _pending() and mainlines.ports.shortcut():
		status.append(["check",t("检查出入口","Check ports"),t("检查","Check")])
	if page=="" and draft.is_empty() and repeat_tool.available() and app.selected=="":
		var copy_name=t("旋转复制","Spin copy")
		status.append(["rp_open",copy_name,copy_name])
	if app.mode=="draw":
		status.append(["snap",t("吸附","Snap"),"","active" if snap else ""])
		status.append(["pair",t("双线","Pair"),"","active" if app.pairing else ""])
	if not _pending():status.append(["save",t("保存蓝图","Save blueprint")])
	_cluster(menu,Vector2(left,top))
	_cluster(status,Vector2(right,top),true)
	var history=[]
	var actions=[]
	var editing=not draft.is_empty()
	if page!="" or app.selected!="" or app.mode!="select":
		history.append(["back",t("返回","Back")])
	var drawing=app.mode!="select"
	var idle=drawing and flow.idle()
	if idle:
		flow.history(history)
		if not flow.seed.is_empty():history.append(["new_start",t("另起","New"),t("另起","New")])
	elif editing or not app.first.is_empty() or (not _pending() and not app.book.past.is_empty()):
		history.append(["undo",t("撤回落点","Undo pick") if drawing else t("撤销","Undo")])
	if not _pending() and not app.book.future.is_empty():
		history.append(["redo",t("重做","Redo")])
	if app.mode!="select":
		var shape=t("线形","Shape")
		actions.append(["draw_settings",shape,"" if app.mode=="draw" else shape])
		if app.mode=="draw":
			if not app.pairing and idle:actions.push_front(["curve",t("曲线","Curve"),t("曲线","Curve")])
			if not app.pairing and app.first.is_empty():
				actions.push_front(["mainlines",t("双向主线","Divided mainline"),t("主线","Mainline"),"active"])
			if idle:actions.push_front(["builder",t("CS 快建","CS Build"),t("快建","Build"),"primary"])
			actions.append(["elev_pop",t("层高","Height"),_elev_badge(),"active" if popover=="elev" else ""])
		elif app.mode=="link":
			var ramp_busy=not app.last.is_empty()
			var gate=app.junction.link
			var link_blocked:bool=ramp_busy and gate.current(app) and not gate.result.get("ok",true) and gate.result.get("code","") in ["surface_gap","clearance","intersection","overlap"]
			var ramp_tone:String="primary" if (not ramp_busy or link_blocked) else "active"
			var ramp_label:String="" if (ramp_busy and safe.size.x<706 and not link_blocked) else t("匝道","Ramp")
			actions.push_front(["ramp",t("智能匝道","Smart ramp"),ramp_label,ramp_tone])
			if ramp_busy:
				actions[1][2]=""
				var offer=t("寻路","Find") if gate.proposal.is_empty() else t("采纳","Use")
				if gate.proposal.get("grade_override",false):offer=t("保留此坡度","Keep this grade")
				if gate.searching():offer=t("试算","Wait")
				var caption=offer
				if gate.proposal.get("grade_override",false) and safe.size.x<706:
					caption=t("保留坡度","Keep grade")
				actions.append(["auto_link",offer,caption,"primary" if not gate.proposal.is_empty() else ""])
	elif app.selected!="":
		if page=="" and not editing:
			if app.book.by_id[app.selected].role=="custom" and flow.tail_info(app.selected).ok:
				history.append(["extend",t("从整路末端续画","Continue from road end"),t("续画","Extend"),"primary"])
			history.append(["link",t("从选中车道连接","Connect from selected lane"),t("接道","Link")])
		var tools=[["lanes",t("车道","Lanes")],["lift",t("升降","Lift")],["nodes",t("节点","Nodes")],["more_pop",t("更多","More")]]
		if curve.editable():
			var road=app.book.by_id[app.selected]
			tools=[["curve_edit",t("改线","Reshape")],tools[0],tools[1],tools[3]]
			if road.get("source","")!="" or road.get("target","")!="":tools.remove_at(2)
		for item in tools:
			if editing and item[0]!=page:continue
			if page=="parallel" and item[0]!=page:continue
			var caption="" if item[0]=="more_pop" else (item[1] if not compact or editing or page==item[0] or item[0] in ["nodes","lanes","curve_edit","lift"] else "")
			var tone="active" if item[0]=="more_pop" and popover=="more" else ("active" if page==item[0] and not fold else "")
			actions.append([item[0],item[1],caption,tone])
	elif page not in ["menu","settings","templates","template_guide","help"]:
		actions=[["link",t("连接","Link"),t("连接","Link")],["draw",t("画路","Draw"),t("画路","Draw"),"primary"]]
	if idle:
		actions.append(flow.finish())
	elif _pending():
		actions.append(["cancel",t("取消本次","Cancel draft") if drawing else t("取消","Cancel")])
		if editing or _tool_page()=="parallel" or not app.last.is_empty():
			var ok=t("建造","Build") if app.mode!="select" else t("应用","Apply")
			if review.tail.eligible():
				actions.append(["ok",t("预览终点标高建议","Preview end height"),t("建议","Review"),"active"])
			elif app.mode=="link" and app.junction.link.result.get("code")=="grade":
				actions.append(["ok",t("查看坡度建议","Review grade"),t("建议","Review"),"active"])
			elif (app.mode=="link" and not app.junction.link.result.get("ok",true)) or not tail_error.is_empty():
				actions.append(["ok",t("有风险，查看原因","Blocked. Show reason"),t("受阻","Blocked"),"alert"])
			else:actions.append(["ok",ok,ok,"primary"])
	if drawing and not idle:
		draft_lift.history(self,history)
		_lane_actions(history,actions)
	_cluster(history,Vector2(left,bottom))
	_cluster(actions,Vector2(right,bottom),true)
	if popover=="elev" and app.mode=="draw":
		var chips:Array=[]
		for h in [0,9,18,27,36]:
			chips.append(["el_"+str(h),str(h)+"m",str(h)+"m","active" if is_equal_approx(app.pen.y,float(h)) else "",false])
		_mini_bar(chips,right,bottom-H-3,10)
	elif popover=="more" and app.mode=="select" and app.selected!="" and page=="" and not editing:
		var sel_road:Dictionary=app.book.by_id.get(app.selected,{})
		var rel:Array=[["parallel",t("并行","Pair"),t("并行","Pair"),"",true]]
		if sel_road.get("role","")=="custom":
			if sel_road.get("target","")=="":
				rel.append(["fork_split",t("分叉","Fork"),t("分叉","Fork"),"",true])
			if sel_road.get("source","")=="" and sel_road.get("target","")=="":
				rel.append(["reverse_road",t("反转","Rev"),t("反转","Rev"),"",true])
		if repeat_tool.available():
			rel.append(["rp_open",t("旋转复制","Copy ×4"),t("复制","Copy"),"",true])
		_mini_bar(rel,right,bottom-H-3,11)

func sync():
	if not visible or busy:return
	busy=true
	if not adjust.is_empty():_finish_adjust(true,false)
	draft_lift.sync(self)
	if scroll and is_instance_valid(scroll) and last_page==page:scroll_value=scroll.scroll_vertical
	elif last_page!=page:scroll_value=0
	last_page=page
	scroll=null
	buttons={}
	params={}
	blocks.clear()
	for child in root.get_children():
		root.remove_child(child)
		child.queue_free()
	if page not in ["save","number"] and input.visible:
		_hide_keyboard()
		input.hide()
	var left=safe.position.x+4
	var top=safe.position.y+3
	var right=safe.end.x-4
	var bottom=safe.end.y-H-3
	var before=app.site.mobile_rect
	panel_width=238 if compact else 266
	if page in ["menu","view"]:panel_width=216 if compact else 248
	if page=="templates":panel_width=252 if compact else 284
	if page=="template_guide":panel_width=minf(340.0 if compact else 372.0, safe.size.x*0.58)
	if page in ["check","help"]:panel_width+=18
	if _modal():
		map_rect=Rect2()
		_box(Rect2(Vector2.ZERO,get_viewport().get_visible_rect().size),Color("03151c97"),0)
		var inline_edit=page in ["save","number"] and safe.size.y<129
		if inline_edit:bottom=safe.position.y+3
		var modal_buttons=[["back",t("返回","Back")]]
		if page=="save":modal_buttons.append(["undo",t("撤销输入","Undo typing")])
		if page=="number" and LIMITS[number_key][0]<0:modal_buttons.append(["negate",t("正负号","Change sign")])
		if page!="open":
			modal_buttons.append(["cancel",t("取消","Cancel"),t("取消","Cancel")])
			var title=t("保存","Save") if page=="save" else t("确定","Confirm")
			modal_buttons.append(["ok",title,title,"danger" if page=="confirm" else "primary"])
		_cluster(modal_buttons,Vector2(right,bottom),true)
		if inline_edit:
			input.visible=true
			input.position=Vector2(left,bottom)
			input.size=Vector2(blocks[-1].position.x-left-8,H)
		else:_dialog()
	else:
		_floating(left,top,right,bottom)
		var area=Rect2(left,top+H+3,right-left,bottom-top-H-6)
		if popover!="" or (builder.active and builder.shape=="arc") or (net_studio.active and (net_studio.tool=="arc" or (net_studio.tool=="move" and net_studio.selected_node!=""))):area.size.y-=H+3
		map_rect=area
		if page!="" and not fold:
			_drawer(Rect2(area.position,Vector2(panel_width,area.size.y)))
			map_rect.position.x+=panel_width+5
			map_rect.size.x-=panel_width+5
		# Use a larger camera frame when the center above and below is free.
		# The conservative center rectangle still anchors handles and toasts.
		var camera_area=map_rect
		if page in ["","menu","settings","view","help","templates","template_guide"] or fold or (app.mode!="select" and not mainlines.active and not review.tail.active()):
			camera_area=Rect2(left,top+12,right-left,safe.size.y-36)
		app.site.mobile_rect=camera_area
	if before!=app.site.mobile_rect:app.site.update_camera()
	# Keep the camera fixed during input. When the drawer covers the selected
	# point, reveal just that point, including on a free draft.
	if not _modal() and not review.active() and (app.mode=="select" or mainlines.active or (page!="" and not fold)):_reveal()
	mainlines.ports.frame_ports()
	if curve.active() and map_rect.has_area() and not review.active():curve.reveal_handle()
	_note_position()
	redraw()
	busy=false

func _drawer(rect:Rect2):
	var card=_box(rect)
	scroll=ScrollContainer.new()
	card.add_child(scroll)
	scroll.position=Vector2(5,5)
	scroll.size=rect.size-Vector2(10,10)
	scroll.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode=ScrollContainer.SCROLL_MODE_AUTO
	scroll.scroll_deadzone=7
	inner=app.hud.stack(scroll,1 if compact else 3)
	inner.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	_content()
	# Label wrapping settles after the container has its final width.
	inner.minimum_size_changed.connect(_fit_drawer.bind(card,rect))
	_fit_drawer.call_deferred(card,rect)
	scroll.set_deferred("scroll_vertical",scroll_value)

func _fit_drawer(card,rect:Rect2):
	if not is_instance_valid(card) or not card.is_inside_tree() or not scroll or scroll.get_parent()!=card:return
	var h=minf(rect.size.y,ceilf(inner.get_combined_minimum_size().y)+10)
	if h==card.size.y:return
	card.size.y=h
	scroll.size.y=h-10
	if page in ["lanes","lift","nodes","parallel","draw_settings","curve_modes","curve_detail"]:card.position.y=rect.end.y-h
	blocks[-1]=card.get_rect()
	redraw()

func _dialog():
	var available=safe.size.y-BARS-10
	var w=minf(440,safe.size.x-20)
	var h=minf(165,available)
	var left=roundf(safe.get_center().x-w*0.5)
	var y=safe.position.y+maxf(2,(available-h)*0.5)
	if page=="open":
		_drawer(Rect2(left,safe.position.y+4,w,available-2))
		return
	var box=_box(Rect2(left,y,w,h))
	if page in ["save","number"]:
		input.visible=true
		input.size=Vector2(w-20,H)
		input.position=Vector2(left+10,y+maxf(0,(h-H)*0.5))
		if h>104:
			var title=_label(box,number_title if page=="number" else t("保存蓝图","Save blueprint"),ACC,18)
			title.position=Vector2(12,8)
			title.size.x=w-24
			var sub=_label(box,_range_label() if page=="number" else t("保存在此设备的工坊目录","Saved on this device in the plans folder"),MUTED)
			sub.position=Vector2(12,h-32)
			sub.size.x=w-24
	else:
		var label=_label(box,_warning(),GOLD,17)
		label.position=Vector2(15,10)
		label.size=Vector2(w-30,h-20)
		label.vertical_alignment=VERTICAL_ALIGNMENT_CENTER
		label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER

func _warning():
	if confirm_action=="delete":return t("移除选中道路及其绑定关系？","Remove this road and all dependent connections?")
	if confirm_action=="erase":return t("移除当前节点？","Remove the selected node?")
	if confirm_action=="overwrite":return t("覆盖同名蓝图？","Overwrite this blueprint?")+"\n"+chosen_file.get_file()
	if confirm_action=="split":return t("在光标处切成两段？","Split the road at the marker?")
	return t("切换方案会替换当前路网。可撤销。","Replace this network with the new layout? You can undo this.")

# Limits, single tap increment, unit. Typed distances allow tenths.
const LIMITS={
	"draft_shift":[-100,100,1," m"],
	"c_radius":[1,5000,2," m"], "c_turn":[1,359,5,"°"], "c_sway":[0.1,5000,1," m"],
	"c_height":[0,20000,0.5," m"], "c_lanes":[1,6,1,""], "c_run":[0.5,5000,5," m"],
	"height":[0,2000,1," m"], "shift":[-100,100,1," m"],
	"lanes":[1,6,1,""], "penlanes":[1,6,1,""], "copies":[2,6,1,""],
	"rp_angle":[-360,360,1,"°"],
	"station":[1,99,5,"%"], "gap":[0,40,0.5," m"], "step_y":[0.5,10,0.5," m"], "r_radius":[20,240,5," m"], "r_lanes":[1,3,1,""],
	"t_lanes":[2,5,1,""], "t_scale":[0.7,1.6,0.05,"×"], "t_height":[7,14,0.5," m"], "t_angle":[60,120,5,"°"],
	"bend":[-150,150,5," m"], "lift":[-42,42,1," m"], "y":[0,Hud.PEN_HEIGHT_MAX,1," m"]
}

func _step(id:String,title:String,value:String):
	var row=_row()
	var field=_button(row,"param_"+id,title+"\n"+value)
	field.add_theme_font_size_override("font_size",13)
	field.add_theme_color_override("font_color",ACC)
	field.accessibility_name=title+" "+value+t("，点按输入或左右拖动",", tap to type or slide")
	params[field.name]={"key":id,"title":title,"dir":0}
	for suffix in ["minus","plus"]:
		var name_key=id+"_"+suffix
		var vertical=id in ["height","shift","draft_shift"]
		if vertical:name_key="lower" if suffix=="minus" else "rise"
		var b=_button(row,name_key,"" if vertical else ("−" if suffix=="minus" else "+"))
		if vertical:b.icon_alignment=HORIZONTAL_ALIGNMENT_CENTER
		b.accessibility_name=title+"  "+value+"  "+(t("减少","Decrease") if suffix=="minus" else t("增加","Increase"))
		b.size_flags_horizontal=Control.SIZE_SHRINK_CENTER
		b.add_theme_font_size_override("font_size",21)
		params[b.name]={"key":id,"title":title,"dir":-1 if suffix=="minus" else 1}

func _value(key:String)->float:
	if key=="draft_shift":return draft_lift.offset
	if key=="rp_angle":return repeat_tool.degrees
	if key=="r_radius":return ramp.radius
	if key=="r_lanes":return float(ramp.lanes)
	if key=="t_lanes":return float(app.book.data.params.get("lanes",3))
	if key=="t_scale":return float(app.book.data.params.get("scale",1.0))
	if key=="t_height":return float(app.book.data.params.get("height",9.0))
	if key=="t_angle":return float(app.book.data.params.get("angle",90.0))
	if key.begins_with("c_"):return curve.value(key)
	match key:
		"height":return snappedf(Book.frame(_current(),app.station).p.y,0.1)
		"shift":return draft.get("dy",0.0)
		"lanes":return draft.get("lanes",_current().lanes)
		"penlanes":return app.pen.lanes
		"gap","copies","step_y":return app.tools[key]
		"station":return roundf(app.station*100)
		_:return app.pen[key]

func _tick(key:String)->float:
	return app.tools.step_y if key in ["height","shift","draft_shift"] else LIMITS[key][2]

func _lowest_shift()->float:
	var rd=app.book.by_id[app.selected]
	var low=rd.points[rd.points.size()>>1].y
	if rd.role=="main" or (rd.role=="custom" and rd.get("source","")=="" and rd.get("target","")==""):
		for point in rd.points:low=minf(low,point.y)
	return maxf(-low,-100)

func _set_value(key:String,n:float):
	if key=="draft_shift":return draft_lift.change(self,clampf(n,-100,100))
	if key=="rp_angle":return repeat_tool.set_degrees(n)
	if key=="r_radius":return ramp.set_radius(n)
	if key=="r_lanes":return ramp.set_lanes(n)
	if key in ["t_lanes","t_scale","t_height","t_angle"]:
		var pk:=key.trim_prefix("t_")
		var lim=LIMITS[key]
		var val:=clampf(n,lim[0],lim[1])
		var tx=app.Guard.new(app.book)
		tx.stage.data.params[pk]=int(val) if pk=="lanes" else snappedf(val,0.01)
		if app.accepted(tx.commit()):
			app.rebuild(true)
			sync()
		return
	var limit=LIMITS[key]
	n=clampf(n,limit[0],limit[1])
	if key=="shift":n=maxf(_lowest_shift(),n)
	if is_equal_approx(n,_value(key)) and key!="station":return
	if mainlines.active:mainlines.setting(key,n)
	if key.begins_with("c_"):
		curve.set_value(key,n)
		if not adjust.is_empty():buttons["param_"+key].text=adjust.title+"\n"+curve.formatted(key)
		return
	match key:
		"height":
			var i=_ensure_node()
			if i<0:
				toast(t("请在道路中段定位","Choose a point away from the ends."),true)
				return
			draft.nodes=_nodes().duplicate(true)
			var y=Book.frame(_current(),app.station).p.y
			draft.nodes[i].y=clampf(draft.nodes[i].y+n-y,-2000,2000)
		"shift":
			if is_zero_approx(n):draft.erase("dy")
			else:draft.dy=n
		"lanes":
			draft.lanes=int(n)
			app.lane_index=mini(app.lane_index,draft.lanes)
		"copies":app.tools.copies=int(n)
		"gap","step_y":app.tools[key]=n
		"station":app.station=n/100.0
		"penlanes":app.pen.lanes=int(n)
		"y":
			app.pen.y=n
			if not app.last.is_empty() and app.last.id=="":app.last.y=n
		_:app.pen[key]=n
	if not adjust.is_empty():
		var text=str(int(n)) if limit[3]!=" m" else "%.1f"%n
		buttons["param_"+key].text=adjust.title+"\n"+text+limit[3]
	_preview()
	redraw()

# Own the complete pointer sequence on step rows. A vertical swipe scrolls
# instead of entering a value. The map never inherits a partial drag.
func _input(ev):
	if not visible or app.benchmarking:return
	if ev.device==InputEvent.DEVICE_ID_EMULATION:
		if ev is InputEventMouse and (not adjust.is_empty() or app.gestures.tracking_map()):
			get_viewport().set_input_as_handled()
		return
	var mouse=ev is InputEventMouseButton or ev is InputEventMouseMotion
	var click=ev is InputEventMouseButton or ev is InputEventScreenTouch
	if not click and not (ev is InputEventScreenDrag or ev is InputEventMouseMotion):return
	if ev is InputEventMouseButton and ev.button_index!=MOUSE_BUTTON_LEFT:return
	var pointer=-1 if mouse else ev.index
	if not mouse:
		if click and ev.pressed:
			blocked_fingers.erase(pointer)
			if (app.gestures.tracking_map() and not accepts_map(ev.position)) or (not adjust.is_empty() and pointer!=adjust.pointer):
				blocked_fingers[pointer]=true
		if blocked_fingers.has(pointer):
			if click and not ev.pressed:blocked_fingers.erase(pointer)
			get_viewport().set_input_as_handled()
			return
	if adjust.is_empty():
		if not click or not ev.pressed or ev.canceled or params.is_empty():return
		if not scroll.get_global_rect().has_point(ev.position):return
		if app.gestures.tracking_map():
			get_viewport().set_input_as_handled()
			return
		for id in params:
			var rect=buttons[id].get_global_rect()
			if not rect.has_point(ev.position):continue
			var item=params[id]
			if item.key=="draft_shift":draft_lift.begin(self)
			adjust={"key":item.key,"dir":item.dir,"title":item.title,"rect":rect,
				"pointer":pointer,"start":ev.position,"value":_value(item.key),
				"mode":"tap","time":0.0,"scroll":scroll.scroll_vertical,
				"draft":draft.duplicate(true),"lane":app.lane_index,"station":app.station,
				"last":app.last.duplicate()}
			break
		if adjust.is_empty():return
	elif pointer!=adjust.pointer:
		# A second finger cannot submit or delete a draft during a scrub.
		get_viewport().set_input_as_handled()
		return
	else:
		# A quick flick can arrive as down/up with no intermediate drag.
		var diff:Vector2=ev.position-adjust.start
		if adjust.mode=="tap" and diff.length()>=7:
			adjust.mode="scroll" if absf(diff.y)>absf(diff.x) else ("slide" if adjust.dir==0 else "abort")
		match adjust.mode:
			"scroll":scroll.scroll_vertical=adjust.scroll-roundi(diff.y)
			"slide":
				var n=adjust.value+roundf(diff.x/11.0)*_tick(adjust.key)
				_set_value(adjust.key,n)
			"repeat":
				if not adjust.rect.has_point(ev.position):adjust.mode="done"
		if click:
			_finish_adjust(ev.canceled or (adjust.mode=="tap" and not adjust.rect.has_point(ev.position)))
	get_viewport().set_input_as_handled()

func _hold(dt):
	if adjust.is_empty() or adjust.dir==0 or not adjust.mode in ["tap","repeat"]:return
	adjust.time+=dt
	if adjust.time<(0.40 if adjust.mode=="tap" else 0.105):return
	adjust.mode="repeat"
	adjust.time=0.0
	_set_value(adjust.key,_value(adjust.key)+adjust.dir*_tick(adjust.key))

func _finish_adjust(cancelled:bool,refresh:=true):
	var state=adjust
	adjust={}
	if state.key=="draft_shift":
		if state.mode=="tap" and not cancelled:
			if state.dir==0:
				_edit_number(state)
				return
			_set_value(state.key,state.value+state.dir*_tick(state.key))
		draft_lift.finish(self,cancelled or state.mode in ["abort","scroll"])
		if refresh and state.mode not in ["abort","scroll"]:sync()
		return
	if state.mode in ["abort","scroll"]:return
	if cancelled or (state.mode=="slide" and is_equal_approx(_value(state.key),state.value)):
		if state.mode=="tap":return
		_set_value(state.key,state.value)
		app.last=state.last
		draft=state.draft
		app.lane_index=state.lane
		app.station=state.station
		_preview()
	elif state.mode=="tap":
		if state.dir==0:
			_edit_number(state)
			return
		_set_value(state.key,state.value+state.dir*_tick(state.key))
	if not cancelled and state.key=="height" and state.draft!=draft:
		node_undo={"draft":state.draft,"station":state.station}
	if refresh and app.mode=="link" and state.mode in ["repeat","slide","done"]:_preview()
	if refresh:sync()

func _notification(what):
	if what==NOTIFICATION_APPLICATION_FOCUS_OUT:
		blocked_fingers.clear()
		if not adjust.is_empty():_finish_adjust(true)

func _range_label():
	if number_key=="draft_shift":return draft_lift.range_text(self)
	var l=LIMITS[number_key]
	var low=snappedf(ceilf(_lowest_shift()*10)*0.1,0.1) if number_key=="shift" else l[0]
	return "%s – %s%s"%[low,l[1],l[3]]

func _edit_number(state):
	number_key=state.key
	number_title=state.title
	number_origin=page
	number_scroll=scroll.scroll_vertical if is_instance_valid(scroll) else 0
	page="number"
	input.virtual_keyboard_type=LineEdit.KEYBOARD_TYPE_NUMBER_DECIMAL
	input.text=str(state.value)
	input.placeholder_text=_range_label()
	input.max_length=10
	input_history.clear()
	sync()
	input.grab_focus()
	input.select_all()

func _close_number(apply:bool):
	var s=input.text.strip_edges().replace(",",".")
	var n=s.to_float()
	var limits=LIMITS[number_key]
	if apply:
		var precision=0.01 if number_key=="t_scale" else (0.1 if limits[3]==" m" or number_key=="rp_angle" else 1.0)
		var low=_lowest_shift() if number_key=="shift" else limits[0]
		if not s.is_valid_float() or not is_finite(n) or n<low or n>limits[1] or absf(snappedf(n,precision)-n)>0.000001:
			input.placeholder_text=_range_label()
			input.select_all()
			var rule=t("仅限整数","Whole numbers") if precision==1.0 else (t("最多两位小数","Two decimal places") if precision==0.01 else t("最多一位小数","One decimal place"))
			toast(rule+"  ·  "+_range_label(),true)
			return
	if number_key=="draft_shift":
		if apply and not draft_lift.change(self,snappedf(n,0.1)):
			input.select_all()
			return
		draft_lift.finish(self,not apply)
		apply=false
	_hide_keyboard()
	page=number_origin
	last_page=page
	scroll_value=number_scroll
	if apply:
		var prior={"draft":draft.duplicate(true),"station":app.station}
		_set_value(number_key,snappedf(n,0.01 if number_key=="t_scale" else 0.1))
		if number_key=="height" and prior.draft!=draft:node_undo=prior
	number_key=""
	input.max_length=44
	input.virtual_keyboard_type=LineEdit.KEYBOARD_TYPE_DEFAULT
	resize()

func _wide(parent,id,label,tone=0):
	var b=_button(parent,id,label,tone)
	b.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	b.alignment=HORIZONTAL_ALIGNMENT_LEFT
	return b

func _content():
	if repeat_tool.active and page!="view":return repeat_tool.content()
	if ramp.active and page!="view":return ramp.content()
	if page in ["sweep","trim","grade_preview","tail_review"]:return review.content()
	if page=="port_edit":return mainlines.ports.content()
	if mainlines.active and page=="draw_settings":return mainlines.content()
	if page.begins_with("curve_"):
		curve.content()
		return
	var road=app.book.by_id.get(app.selected,{})
	var id=app.selected
	match page:
		"menu":
			_label(inner,t("互通工坊","Interchange Studio"),ACC,17)
			if not _pending():
				var top_row=_row()
				_button(top_row,"templates",t("方案","Layouts"),2)
				_button(top_row,"template_guide",t("复用说明","Guide"))
				_button(inner,"net_studio",t("自由工坊（新引擎）","NetStudio (New)"),2)
				_button(inner,"builder",t("CS 快建","CS Quick Build"),2)
			if id!="" and not _pending():
				if road.get("role","")=="custom":
					var qrow=_row()
					if road.get("target","")=="":
						_button(qrow,"fork_split",t("末端分叉","Fork split"),2)
					if road.get("source","")=="" and road.get("target","")=="":
						_button(qrow,"reverse_road",t("反转方向","Reverse"))
				var mrow=_row()
				_button(mrow,"extend",t("延长","Extend"))
				_button(mrow,"link",t("连接","Link"))
				_button(inner,"inspect_lane",t("核验三车型","Check vehicles"))
			var row=_row()
			_button(row,"settings",t("设置","Settings"))
			_button(row,"help",t("手势说明","Help"))
			if not _pending():
				row=_row()
				_button(row,"open",t("打开","Open"))
				if app.report.issues.is_empty() and not mainlines.ports.shortcut():_button(row,"check",t("检查道路","Check roads"))
				if id!="":
					_button(inner,"draw",t("新建道路","Draw a road"))
					_button(inner,"delete",t("删除所选道路","Delete selected road"),4)
		"view":
			_label(inner,t("视图","View"),ACC,17)
			_button(inner,"perspective",t("3D 透视","3D Perspective") if not app.site.perspective else t("正交制图","Ortho Plan"),2 if app.site.perspective else 1)
			var row=_row()
			_button(row,"fit",t("全景","Fit"))
			_button(row,"top",t("俯视","Top"))
			_button(inner,"cars",t("车流","Traffic"),2 if app.cars.visible else 0)
			if OS.has_feature("android"):
				_button(inner,"rotate",t("切换横屏方向","Flip landscape"))
				_button(inner,"sensor",t("自动横屏","Auto landscape"),2 if previous_orientation==DisplayServer.SCREEN_SENSOR_LANDSCAPE else 0)
		"settings":
			_label(inner,t("设置   /   语言","Settings   /   Language"),ACC,16)
			var row=_row()
			_button(row,"lang","English" if Lang.code=="zh" else "简体中文")
			_button(row,"system",t("跟随系统","System"),2 if Lang.preference=="auto" else 0)
			row=_row()
			_button(row,"compact",t("紧凑","Compact"),2 if compact else 0)
			_button(row,"standard",t("标准","Standard"),0 if compact else 2)
			_button(inner,"fast_build",t("极速建造 · 已开启","Fast build · On") if ramp.session.fast_commit else t("极速建造 · 关闭","Fast build · Off"),2 if ramp.session.fast_commit else 0)
			if not _pending():
				if not OS.has_feature("mobile"):_button(inner,"desktop",t("桌面模式   F8","Desktop   F8"))
				_button(inner,"bench",t("分级性能测试","Performance test"))
			_label(inner,"Interchange Studio  ·  "+str(ProjectSettings.get_setting("application/config/version")),MUTED,14)
		"templates":
			_label(inner,t("切换方案","Choose a layout"),ACC,17)
			var act_row = _row()
			_button(act_row,"template_guide",t("游戏复用说明","Reuse guide"),1)
			_button(act_row,"perspective",t("3D","3D") if not app.site.perspective else t("正交","Ortho"),2 if app.site.perspective else 0)
			var tpl_keys := ["empty"]
			for k in Hud.NAMES:
				if k != "empty": tpl_keys.append(k)
			var grow
			for idx in tpl_keys.size():
				if idx % 2 == 0: grow = _row()
				var tk:String = tpl_keys[idx]
				var tb := _button(grow,"new_"+tk,Lang.tr_text(Hud.NAMES[tk]),2 if tk==app.book.data.kind else 0)
				tb.add_theme_font_size_override("font_size",13)
			if app.book.data.kind!="empty":
				var tp:Dictionary=app.book.data.params
				_label(inner,t("当前模板参数","Layout parameters"),ACC,15)
				_step("t_lanes",t("单向车道","Lanes each way"),str(int(tp.get("lanes",3))))
				_step("t_scale",t("平面尺度","Scale"),"%.2f×"%float(tp.get("scale",1.0)))
				_step("t_height",t("层间高度","Layer height"),"%.1f m"%float(tp.get("height",9.0)))
				_step("t_angle",t("道路交角","Angle"),"%d°"%roundi(float(tp.get("angle",90.0))))
		"template_guide":
			var gk:String = app.book.data.kind
			var guide:Dictionary = ReuseGuides.get_guide(gk, app.book.data.params)
			_label(inner, guide.title_zh if Lang.code=="zh" else guide.title_en, ACC, 16)
			_label(inner, guide.tag_zh if Lang.code=="zh" else guide.tag_en, GOLD, 13)
			_label(inner, t("占地参考","Footprint") + "：" + (guide.footprint_zh if Lang.code=="zh" else guide.footprint_en), INK, 13)
			_label(inner, t("层高建议","Layers") + "：" + (guide.levels_zh if Lang.code=="zh" else guide.levels_en), INK, 13)
			_label(inner, t("车道与半径","Lanes / R") + "：" + (guide.lanes_zh if Lang.code=="zh" else guide.lanes_en), INK, 13)
			_label(inner, t("游戏内搭建步骤","In-game build steps"), ACC, 14)
			var gsteps:Array = guide.steps_zh if Lang.code=="zh" else guide.steps_en
			for line_txt in gsteps:
				_label(inner, line_txt, INK, 13)
			_label(inner, t("交通与避坑","Traffic tips"), GOLD, 14)
			_label(inner, guide.tips_zh if Lang.code=="zh" else guide.tips_en, MUTED, 13)
			var grow2 = _row()
			_button(grow2,"templates",t("返回方案","Back to layouts"),2)
			_button(grow2,"perspective",t("3D 透视","3D view") if not app.site.perspective else t("正交俯视","Ortho"),2 if app.site.perspective else 0)
		"help":
			_label(inner,t("触控指南","Touch controls"),ACC,17)
			_label(inner,t("数值左右拖动可调节，点数值直接输入，按住加减连续调整。","Slide a value sideways, tap to type or hold + / − to repeat."))
			_label(inner,t("拖动端点可改选车道。金线表示方向，偏移准星显示落点。拖到按钮上松手可取消。撤销可还原上次改点。","Drag either end to change lanes. Gold marks the direction. The crosshair shows the target. Release over a button to cancel or undo the last move."))
			_label(inner,t("单指点路面选中，拖动空地平移。道路重叠时点「分层」，按标高和路名选择。","Tap a road to select it. Drag to pan. Use Levels to choose overlapping roads by height and name."))
			_label(inner,t("双指缩放、旋转，上下滑动改变视角。再次点当前工具可收起面板。","Pinch to zoom, twist to orbit or slide two fingers vertically to tilt. Tap the active tool to fold its panel."))
			_label(inner,t("画路时点起点和终点。可关闭吸附，在空地绘制。节点工具可定点、拖动和升降，点应用提交。","Draw by tapping both ends. Turn Snap off to draw freely. In Nodes, place a handle, drag or change height, then tap Apply."))
			_label(inner,t("建造后可继续画。自由末端自动顺接，点「另起」可画独立道路。连接工具可直接选下一对车道。× 取消本次，空闲时可撤建，点「完成」退出。","Build keeps the tool active. Extend a free end or tap New to start elsewhere. In Link, pick the next lane pair. Tap × to discard the draft, Undo to reverse a build while idle, or Done to exit."))
			_label(inner,t("检查仅供创作参考。车流演示行进方向。保存只写入已确认的道路。","Checks are estimates. Traffic shows direction. Save includes only committed roads."))
		"open":
			_label(inner,t("打开本机蓝图","Open a local blueprint"),ACC,17)
			var found=false
			if DirAccess.dir_exists_absolute(PLANS):
				for f in DirAccess.get_files_at(PLANS):
					if f.ends_with(".json"):
						found=true
						_wide(inner,"file_"+f,f)
			if not found:_label(inner,t("尚无本机蓝图","No local plans yet."))
		"layers":
			_label(inner,t("分层选择 · 标高/方位","Levels · Height / Dir"),ACC,17)
			if picks.is_empty():_label(inner,t("点地图上的道路交叠处。","Tap where roads overlap."))
			for i in picks.size():
				var p=picks[i]
				if not app.book.by_id.has(p.id):continue
				var rd_item:Dictionary=app.book.by_id[p.id]
				var s=road_tag(rd_item,p.y)
				if app.mode!="select":s+=t(" · %d道"," · L%d")%p.lane
				var active=app.get(active_end())
				var match_lane=p.id==id if app.mode=="select" else (p.id==active.get("id") and p.lane==active.get("lane"))
				_wide(inner,"layer_"+str(i),s,2 if match_lane else 0)
		"check":
			var grade_first=app.report.issues.any(func(issue):return issue.get("code")=="grade")
			if not grade_first and mainlines.ports.available():mainlines.ports.content()
			_label(inner,t("检查结果","Checks")+"   /   "+str(app.report.issues.size()),ACC,17)
			_label(inner,t("建议坡度 ≤10% · 高差 ≥6 m","Aim ≤10% · Gap ≥6 m"))
			if app.report.issues.is_empty() and not mainlines.ports.available():_label(inner,t("当前采样未发现冲突。","No conflicts in this sample."))
			for i in app.report.issues.size():
				var issue=app.report.issues[i]
				_wide(inner,"issue_"+str(i),issue.text,0 if issue.get("severity")=="advisory" else 4)
				if issue.get("code")=="grade" and not _pending():
					_button(inner,"grade_"+str(i),t("预览匀坡","Preview even grade"),2)
				if issue.has("detail"):
					review.describe(issue)
					if issue.detail.code=="uncut" and not _pending():
						_button(inner,"trim_"+str(i),t("预览接头裁切","Preview trim"),2)
			if grade_first and mainlines.ports.available():mainlines.ports.content()
		"parallel":
			_label(inner,t("并行道路","Parallel roads"),ACC,17)
			_step("gap",t("路缘间距","Edge spacing"),"%.1f m"%app.tools.gap)
			_step("copies",t("含原路总数","Roads in all"),str(int(app.tools.copies)))
			var row=_row()
			_button(row,"side",t("左侧","Left") if app.on_left else t("右侧","Right"),2)
			_button(row,"reverse",t("交替反向","Alternate") if app.alternating else t("同向","Same way"),2)
			_label(inner,t("间距从路缘算起。整组一次撤销。","Spacing is measured between road edges. Undo removes the whole group."))
		"lanes":
			if road.is_empty():return
			var count=int(draft.get("lanes",road.lanes))
			var max_count=maxi(count,app.book.data.edits.get(id,{}).get("taper",{}).get("lanes",1))
			var kinds=draft.get("kinds",road.get("kinds",{}))
			_step("lanes",t("整段车道数","Road lanes"),str(count))
			var row
			for i in range(1,max_count+1):
				if (i-1)%3==0:row=_row()
				var kind=kinds.get(str(i),"normal")
				var label=t("应急","Shldr") if kind=="shoulder" else Lang.tr_text(Section.KINDS[kind])
				var b=_button(row,"lane_"+str(i),str(i)+" "+label,1 if i==app.lane_index else 0)
				b.add_theme_font_size_override("font_size",13)
				if kind=="closed" and i!=app.lane_index:b.add_theme_color_override("font_color",GOLD)
			_label(inner,t("仅改第 %d 道用途","Use of lane %d only")%app.lane_index,ACC,15)
			row=_row()
			var short={"normal":t("普通","Open"),"bus":t("公交","Bus"),"shoulder":t("应急","SOS"),"closed":t("封闭","Off")}
			for key in short:
				var b=_button(row,key,short[key],2 if key==kinds.get(str(app.lane_index),"normal") else 0)
				b.accessibility_name=Lang.tr_text(Section.KINDS[key])
				b.tooltip_text=b.accessibility_name
			_label(inner,t("应急与封闭车道不参与通行。","Shoulder and closed lanes carry no traffic."))
		"nodes","lift":
			if road.is_empty():return
			var height=Book.frame(_current(),app.station).p.y
			var nodes=page=="nodes"
			_label(inner,(t("节点","Node") if nodes else t("整段升降","Road height"))+"   /   %.1f m"%height,ACC,17)
			if not nodes:
				var frow=_row()
				for fh in [0,9,18]:
					var fb=_button(frow,"lf_"+str(fh),str(fh)+"m",2 if is_equal_approx(height,float(fh)) else 0)
					fb.add_theme_font_size_override("font_size",12)
				var frow2=_row()
				for fh in [27,36]:
					var fb=_button(frow2,"lf_"+str(fh),str(fh)+"m",2 if is_equal_approx(height,float(fh)) else 0)
					fb.add_theme_font_size_override("font_size",12)
			if nodes:_step("height",t("节点标高","Height"),"%.1f m"%height)
			else:_step("shift",t("升降量","Shift"),"%+.1f m"%_value("shift"))
			if nodes:
				var row=_row()
				_button(row,"add",t("插入节点","Add node"))
				_button(row,"split",t("切割","Split"),4)
				_step("station",t("位置","Station"),"%d%%"%roundi(app.station*100))
			_step("step_y",t("升降步长","Step size"),"%.1f m"%app.tools.step_y)
			if nodes:
				_label(inner,t("点路面定位，拖动圆点以调整。仅普通自绘道路可切割。","Tap the road to position a handle. Drag the marker to reshape. Only plain custom roads can be split."))
				_button(inner,"erase",t("移除节点","Delete node"),4)
			else:_label(inner,t("预览选中路段，应用后更新衔接并重新检查。","Apply to update linked roads and recheck clearances."))
		"draw_settings":
			var lift_status=draft_lift.reason(self)
			if lift_status in ["bound","pair","invalid"]:draft_lift.row(self)
			else:_label(inner,t("画路线形","Road shape"),ACC,17)
			_step("penlanes",t("车道数量","Lane count"),str(app.pen.lanes))
			_step("bend",t("弯曲","Bend"),"%+.1f m"%app.pen.bend)
			var free=lift_status==""
			if free:
				draft_lift.row(self)
				_step("y",t("落点标高","End height"),"%.1f m"%app.pen.y)
			_step("lift",t("拱高","Crest"),"%+.1f m"%app.pen.lift)
			if app.mode=="draw":
				_button(inner,"angle_snap",t("角度对齐 90°/45° · 开","Angle snap 90°/45° · On") if angle_snap else t("角度对齐 90°/45° · 关","Angle snap 90°/45° · Off"),2 if angle_snap else 0)
				if not free:
					_step("y",t("落点标高","End height"),"%.1f m"%app.pen.y)
					if lift_status=="partial":draft_lift.row(self)
				if app.pairing:
					_step("gap",t("路缘间距","Edge spacing"),"%.1f m"%app.tools.gap)
					_step("copies",t("含原路总数","Roads in all"),str(int(app.tools.copies)))
					_button(inner,"side",t("左侧","Left") if app.on_left else t("右侧","Right"))
					_button(inner,"reverse",t("交替反向","Alternate") if app.alternating else t("同向","Same way"))

func road_tag(rd:Dictionary, y_override:float=-9999.0)->String:
	var pts:PackedVector3Array=rd.points
	var y_val:float=y_override if y_override>-9000.0 else (pts[pts.size()/2].y if not pts.is_empty() else 0.0)
	var floor_idx:int=maxi(1,roundi(y_val/9.0)+1)
	var arrow:="→"
	if pts.size()>=2:
		var a_px=app.site.cam.unproject_position(pts[0])
		var b_px=app.site.cam.unproject_position(pts[-1])
		arrow=["→","↘","↓","↙","←","↖","↑","↗"][posmod(roundi(a_px.direction_to(b_px).angle()*4.0/PI),8)]
	return "%dF %.0fm · %s %d%s · %s"%[floor_idx,y_val,arrow,int(rd.lanes),t("道","L"),rd.id]

func _current():
	return draft_road if not draft_road.is_empty() else app.book.by_id.get(app.selected,{})

func _visible_lane()->int:
	var r=_current()
	var count=floori(Section.count_at(r,roundi(app.station*(r.points.size()-1)))+0.001)
	if _tool_page()=="lanes":count=maxi(count,r.lanes)
	return clampi(app.lane_index,1,count)

func _nodes():
	return draft.get("nodes",app.book.data.edits.get(app.selected,{}).get("nodes",[]))

func _at_node():
	for i in _nodes().size():
		if absf(_nodes()[i].t-app.station)<0.0001:return i
	return -1

func _ensure_node():
	if _at_node()>=0:return _at_node()
	var temp=Book.new()
	temp.by_id=app.book.by_id
	temp.data.edits[app.selected]={"nodes":_nodes().duplicate(true)}
	app.station=clampf(app.station,0.001,0.999)
	var pts=app.book.by_id[app.selected].points
	app.station=clampf(roundf(app.station*(pts.size()-1)),1,pts.size()-2)/(pts.size()-1)
	if _at_node()>=0:return _at_node()
	if not Nodes.insert(temp,app.selected,app.station):return -1
	draft.nodes=temp.data.edits[app.selected].nodes
	return _at_node()

func _preview():
	if ramp.active or repeat_tool.active:return
	if mainlines.active:return mainlines.refresh()
	if curve.active():
		curve.refresh()
		return
	if app.mode!="select":
		# Build once per edit, using the exact generator and spec used by Apply.
		tail_error={}
		preview_length=0.0
		preview_points=PackedVector3Array()
		if not app.first.is_empty() and not app.last.is_empty():
			var rd=app.book.make_custom(app.link_spec(app.last))
			if rd.has("tail_error"):
				tail_error=rd.tail_error
				app.road_view.preview(rd,true)
				redraw()
				return
			if app.mode=="link":
				if moving.is_empty() and adjust.is_empty():app.junction.link.preview(app,rd)
				else:app.junction.link.reset()
			preview_points=rd.points
			for i in range(1,preview_points.size()):
				preview_length+=preview_points[i].distance_to(preview_points[i-1])
			if app.mode=="draw" and app.pairing:app.road_view.preview_network([rd]+app.parallels(rd,false))
			else:
				var gate=app.junction.link
				app.road_view.preview(rd,gate.current(app) and not gate.result.ok)
		else:
			app.junction.link.reset()
			app.road_view.preview({})
		redraw()
		return
	if app.selected=="":return
	if _tool_page()=="parallel":
		draft_road={}
		app.road_view.preview_network(app.parallels(app.book.by_id[app.selected],false))
		return
	draft_road={}
	if draft.is_empty() and _tool_page()!="lanes":
		app.road_view.preview({})
		return
	var r=app.book.by_id[app.selected]
	if _tool_page()=="lanes":
		var count=draft.get("lanes",r.lanes)
		var offset=3.6*(app.lane_index-(count+1.0)*0.5)
		var line=r.points.duplicate()
		for i in line.size():
			var dir=r.points[mini(line.size()-1,i+1)]-r.points[maxi(i-1,0)]
			line[i]+=dir.cross(Vector3.UP).normalized()*offset+Vector3.UP*0.13
		draft_road=r.duplicate()
		draft_road.lanes=count
		app.road_view.preview({"points":line,"lanes":1})
		return
	# For a hand-drawn road the network already has the raw spec by id.
	# Reapply the selected edit in blueprint order (nodes, pose, grade) without
	# touching committed data, child bindings, the spatial index or other roads.
	if r.role=="custom":
		var temp=Book.new()
		temp.by_id=app.book.by_id
		var edit=app.book.data.edits.get(app.selected,{}).duplicate()
		temp.data.edits[app.selected]=edit
		if draft.has("nodes"):
			edit.nodes=draft.nodes
			edit.erase("grade")
		if draft.has("dy"):
			var pose=edit.get("pose",{"dx":0,"dy":0,"dz":0,"yaw":0}).duplicate()
			pose.dy+=draft.dy
			edit.pose=pose
		var roads=app.network.preview(temp,[app.selected])
		if not roads.is_empty():
			draft_road=roads[0]
			app.road_view.preview(draft_road)
			redraw()
			return
	draft_road=r.duplicate()
	draft_road.lanes=draft.get("lanes",r.lanes)
	var pts=r.points.duplicate()
	if draft.has("nodes"):
		var original=app.book.data.edits.get(app.selected,{}).get("nodes",[])
		var flat=PackedVector3Array()
		flat.resize(pts.size())
		flat.fill(Vector3.UP*4000)
		var a=Nodes.deform(flat,original)
		var b=Nodes.deform(flat,draft.nodes)
		for i in pts.size():pts[i]+=b[i]-a[i]
	if draft.has("dy"):
		draft_road.points=pts
		Book.apply_pose(draft_road,{"dx":0,"dy":draft.dy,"dz":0,"yaw":0})
	else:draft_road.points=pts
	app.road_view.preview(draft_road)
	redraw()

func _clear():
	_reset_guides()
	popover=""
	draft={}
	draft_road={}
	moving={}
	app.tab="线形"
	app.road_view.preview({})

func _commit():
	if not draft.is_empty() and app.book.by_id.has(app.selected):
		var tx=app.Guard.new(app.book)
		if draft.has("dy"):tx.stage.transform_group([app.selected],Vector3.UP*draft.dy,0)
		for key in ["nodes","lanes","kinds"]:
			if draft.has(key):tx.stage.edit(app.selected)[key]=draft[key]
		if draft.has("nodes"):tx.stage.edit(app.selected).erase("grade")
		if not app.accepted(tx.commit(app.junction.validate.bind(app))):return
		_clear()
		app.rebuild()
		picks=[]
	elif page=="parallel":
		if not app.place_parallel():return
		picks=[]
		_clear()
	elif app.mode!="select":
		if app.last.is_empty():
			toast(t("请在地图上点选两个端点","Pick both endpoints on the map."))
			return
		var mode=app.mode
		var pair=app.pairing
		var pen=app.pen.duplicate()
		var free=mode=="draw" and app.last.id==""
		if not app.action("apply"):return
		var tail=app.selected if free else ""
		app.mode=mode
		app.pen=pen
		app.pairing=pair
		flow.record(tail)
		flow.ordinary(tail)
		app.show_selection()
		app.hud.sync()
	else:_clear()
	page=""
	fold=false


func _ask(key):
	origin=page
	confirm_action=key
	page="confirm"

func _confirm():
	page=origin
	match confirm_action:
		"overwrite":_save(true)
		"delete":
			if not app.action("delete"):return
			_clear()
			page=""
			picks=[]
		"erase":
			var n=_at_node()
			if n>=0:
				node_undo={"draft":draft.duplicate(true),"station":app.station}
				draft.nodes=_nodes().duplicate(true)
				draft.nodes.remove_at(n)
				_preview()
		"split":
			if not app.node_op("split"):return
			picks=[]
		_:
			if confirm_action.begins_with("new_"):
				_clear()
				app.template(confirm_action.trim_prefix("new_"))
				page=""
				picks=[]

func _save(overwrite=false):
	var file=input.text.strip_edges().trim_suffix(".json")
	if not file.is_valid_filename() or file.begins_with("."):
		toast(t("请输入有效的蓝图名称","Enter a valid plan name."),true)
		return
	chosen_file=PLANS+file+".json"
	if not overwrite and FileAccess.file_exists(chosen_file):
		_ask("overwrite")
		return
	DirAccess.make_dir_recursive_absolute(PLANS)
	app.file_mode="save"
	if app.file_selected(chosen_file):page=file_origin

func _block():
	if ramp.active or repeat_tool.active:return true
	if review.active():return true
	if draft.is_empty() and not curve.active() and not mainlines.active and not mainlines.ports.editing:return false
	toast(t("请先应用或取消当前调整","Apply or cancel the current edit first."),true)
	return true

func flow_press(id:String)->bool:
	if _modal() or app.mode=="select" or mainlines.active or mainlines.ports.editing or curve.active():return false
	match id:
		"undo","redo":
			if not flow.idle():return false
			flow.travel(id)
			flow.ordinary(flow.seed)
		"new_start","cancel":flow.ordinary()
		"done":
			flow.ordinary()
			app.set_mode("select")
		_:return false
	return true

func _press(id:String):
	if app.benchmarking:return
	app.gestures.reset()
	note.hide()
	if id=="back":back();return
	if page=="number":
		match id:
			"ok","cancel":_close_number(id=="ok")
			"negate":
				input.text=input.text.trim_prefix("-") if input.text.begins_with("-") else "-"+input.text
				input.caret_column=input.text.length()
		return
	if repeat_tool.press(id) or _lane_press(id):
		sync()
		return
	if review.press(id):
		sync()
		return
	if ramp.press(id):
		sync()
		return
	if net_studio.press(id):
		sync()
		return
	if builder.press(id):
		sync()
		return
	if id=="port_pairs" and app.mode!="select":
		toast(t("请先完成绘制，再修改配对","Finish drawing before changing pairs."),true)
		return
	if (not _modal() and id in ["undo","redo"] and draft_lift.travel(self,id)) or flow_press(id) or mainlines.press(id) or curve.press(id):
		sync()
		return
	if id.begins_with("lf_"):
		var target_h:float=float(id.trim_prefix("lf_"))
		var cur_r:Dictionary=app.book.by_id.get(app.selected,{})
		if not cur_r.is_empty():
			var base_y:float=Book.frame(cur_r,app.station).p.y
			_set_value("shift",target_h-base_y)
			_preview()
		sync()
		return
	if id.begins_with("el_"):
		popover=""
		var fh:float=float(id.trim_prefix("el_"))
		if mainlines.active:mainlines.press("ml_y_"+id.trim_prefix("el_"))
		elif curve.active():curve.set_floor(fh)
		else:_apply_floor(fh)
		sync()
		return
	if id=="elev_pop":
		popover="" if popover=="elev" else "elev"
		sync()
		return
	if id=="more_pop":
		popover="" if popover=="more" else "more"
		sync()
		return
	if id not in ["elev_pop","more_pop"] and popover!="":
		popover=""
	if id.begins_with("layer_"):
		var p=picks[int(id.trim_prefix("layer_"))]
		if not _block():
			_choose(p,true)
			page=""
			_preview()
	elif id.begins_with("lane_"):
		app.lane_index=int(id.trim_prefix("lane_"))
		_preview()
	elif id in Section.KINDS:
		if not draft.has("kinds"):draft.kinds=_current().get("kinds",{}).duplicate()
		draft.kinds[str(app.lane_index)]=id
	elif id.begins_with("new_"):_ask(id)
	elif id.begins_with("issue_"):
		var issue=app.report.issues[int(id.trim_prefix("issue_"))]
		if app.mode!="select":
			app.site.focus=issue.pos
			app.site.span=120
			app.site.update_camera()
		else:
			app.locate(issue.id,issue.pos)
			if app.selected!="":
				var pts=app.book.by_id[app.selected].points
				var dist=INF
				for i in pts.size():
					if pts[i].distance_to(issue.pos)<dist:
						dist=pts[i].distance_to(issue.pos)
						app.station=float(i)/(pts.size()-1)
			picks=[]
	elif id.begins_with("file_"):
		app.file_mode="open"
		if not app.file_selected(PLANS+id.trim_prefix("file_")):return
		_clear()
		page=""
		picks=[]
	else:
		match id:
			"compact","standard":
				compact=id=="compact"
				var cfg=ConfigFile.new()
				cfg.set_value("ui","compact",compact)
				if cfg.save(PREFS)!=OK:toast(t("密度仅本次生效","Density changed for this session only."),true)
			"menu","view":
				if page==id:
					if fold:fold=false
					else:_resume()
				else:
					if not page in ["menu","view","settings","templates","template_guide","help"]:
						return_page=page
						return_fold=fold
						return_scroll=scroll.scroll_vertical if scroll else 0
					page=id
					fold=false
			"settings","help":
				page=id
				fold=false
			"check","layers","lanes","lift","nodes","parallel","templates","template_guide","draw_settings":
				if id==page:fold=not fold
				else:
					if _block():return
					page=id
					fold=false
					if id=="lanes":app.lane_index=clampi(app.lane_index,1,_current().lanes)
					_preview()
			"ok":
				if page=="save":_save()
				elif page=="confirm":_confirm()
				elif page in ["menu","settings","help","view","templates","template_guide","layers","check"] and _pending():
					if page in ["menu","settings","help","view","templates","template_guide"]:_resume()
					_commit()
				elif page in ["open","menu","layers","help","templates","template_guide","check"]:page=""
				else:_commit()
			"cancel":
				if _modal():
					page=origin if page=="confirm" else file_origin
				else:
					var editing=app.mode=="select" and (page!="" or not draft.is_empty())
					_clear()
					page=""
					return_page=""
					fold=false
					if not editing:app.set_mode("select");picks=[]
					app.refresh_preview()
			"undo","redo":
				if page=="save":
					if not input_history.is_empty():
						input_previous=input_history.pop_back()
						input.text=input_previous
					else:input.undo()
					return
				if _modal():back();return
				if app.mode=="select" and not node_undo.is_empty() and draft.has("nodes"):
					draft=node_undo.draft
					app.station=node_undo.station
					node_undo={}
					_preview()
				elif app.mode!="select" and not correction.is_empty():
					app.set(correction.key,correction.prior)
					picked_end=correction.key
					correction={}
					_preview()
					picks=app._pick(app.site.cam.unproject_position(app.book.anchor(app.get(picked_end)).p))
					page=""
					sync()
					return
				elif not draft.is_empty() or app.mode!="select":
					if app.mode!="select":
						app.cancel()
						_preview()
					else:_clear()
					page=""
				else:
					app.action(id)
					page=""
				picks=[]
			"draw","link","extend":
				flow.enter()
				_clear()
				if id=="extend":
					if not flow.extend_selected():return
				elif id=="link" and app.selected!="":app.link_selected()
				else:app.set_mode(id)
				page=""
				picks=[]
				snap=true
				if id=="extend":note.hide()
				else:toast(t("点两端画路，拖圆点修改","Tap both ends. Drag a dot to adjust.") if app.mode=="draw" else t("点起点或终点编号换道","Tap From or To to change lane."))
			"auto_link":
				app.auto_link()
				_preview()
			"pair","side","reverse":
				app.toggle_pair(id)
				_preview()
			"angle_snap":
				angle_snap=not angle_snap
				if curve.active():curve.refresh()
				toast(t("已开启 90°/45°/平行对齐","Angle snap 90°/45°/parallel On") if angle_snap else t("已关闭角度对齐（自由角度）","Angle snap Off (free angle)"))
			"snap":
				if app.mode=="draw":
					snap=not snap
					picks=[]
					if page=="layers":page=""
					toast(t("新落点吸附车道或对齐","New points snap to lanes or guides") if snap else t("新落点自由定位","Place new points freely"))
				else:toast(t("连接需要吸附车道","Links need a lane at each end."))
			"lang","system":
				_resume()
				app.language("auto" if id=="system" else ("zh" if Lang.code=="en" else "en"))
				_preview()
			"add":
				var before={"draft":draft.duplicate(true),"station":app.station}
				if _ensure_node()<0:toast(t("请在道路中段定位","Choose a point away from the ends."),true)
				elif draft!=before.draft:node_undo=before
				_preview()
			"erase":
				if _at_node()>=0:_ask(id)
				else:toast(t("请先点选已有节点","Select a node first."),true)
			"split","delete":
				if not _block():_ask(id)
			"fit","top":
				_resume()
				sync()
				app.action(id)
			"perspective":
				app.site.toggle_perspective()
				_resume()
				app._cam_moved()
			"fast_build":
				ramp.session.fast_commit=not ramp.session.fast_commit
				toast(t("已开启极速建造（毫秒提交）","Fast build enabled") if ramp.session.fast_commit else t("已切回逐帧严格复核","Strict frame-by-frame verify enabled"))
			"fork_split":
				if not app.book.by_id.has(app.selected):return
				var rd_sel:Dictionary=app.book.by_id[app.selected]
				var left_n:int=0 if rd_sel.lanes==1 else maxi(1,rd_sel.lanes/2)
				var tx_f=app.Guard.new(app.book)
				tx_f.stage.split_tail(app.selected,left_n)
				if app.accepted(tx_f.commit()):
					_clear()
					page=""
					app.reset_pick()
					app.rebuild()
					toast(t("已生成末端 1+1 分叉，可分别延伸","Split end into 2 branches. Extend each freely."))
			"reverse_road":
				if not app.book.by_id.has(app.selected):return
				var tx_r=app.Guard.new(app.book)
				if not tx_r.stage.reverse_road(app.selected):
					toast(t("仅支持反转独立自绘道路","Only standalone custom roads can be reversed."),true)
				elif app.accepted(tx_r.commit()):
					_clear()
					page=""
					app.rebuild()
					toast(t("已反转道路行驶方向","Road direction reversed."))
			"cars":app.action(id)
			"rotate","sensor":
				var left_cut=safe.position.x>get_viewport().get_visible_rect().size.x-safe.end.x
				if absf(safe.position.x+safe.end.x-get_viewport().get_visible_rect().size.x)<4.0:
					left_cut=previous_orientation!=DisplayServer.SCREEN_REVERSE_LANDSCAPE
				previous_orientation=DisplayServer.SCREEN_REVERSE_LANDSCAPE if left_cut else DisplayServer.SCREEN_LANDSCAPE
				if id=="sensor":previous_orientation=DisplayServer.SCREEN_SENSOR_LANDSCAPE
				DisplayServer.screen_set_orientation(previous_orientation)
				_resume()
				resize.call_deferred()
			"save","open":
				if _block():return
				file_origin=page
				page=id
				if id=="save":
					input.text="Plan-"+Time.get_datetime_string_from_system().replace(":","").replace("T","-")
					input_previous=input.text
					input_history.clear()
					input.placeholder_text=t("蓝图名称","Blueprint name")
			"desktop":app.toggle_mobile();return
			"bench":_benchmark();return
	sync()

func _benchmark():
	app.benchmarking=true
	page=""
	sync()
	toast(t("性能测试中，完成后自动恢复蓝图…","Measuring performance. Your plan will be restored…"))
	note_time=600
	var b=Benchmark.new()
	app.add_child(b)
	var result=await b.run(app)
	b.queue_free()
	app.benchmarking=false
	sync()
	toast(t("测试完成","Test complete")+"  ·  "+result.get("file",""),result.has("error"))

func _resume():
	page=return_page
	fold=return_fold
	scroll_value=return_scroll
	last_page=page
	scroll=null
	return_page=""

func back():
	app.gestures.reset()
	if repeat_tool.back() or ramp.back() or net_studio.back() or builder.back():
		sync()
		return
	if _lane_press("back"):
		sync()
		return
	if review.active():
		review.finish(false)
		sync()
		return
	if mainlines.back() or mainlines.ports.back() or (curve.active() and curve.back()):
		sync()
		return
	if page in ["save","number"] and input.has_focus():
		_hide_keyboard()
		return
	if page=="number":
		_close_number(false)
		return
	if _modal():page=origin if page=="confirm" else file_origin
	elif page in ["settings","help","templates"]:page="menu";fold=false
	elif page!="" and not fold:fold=true
	elif page in ["view","menu"]:_resume()
	elif not draft.is_empty():fold=false
	elif page!="":page="";_preview()
	elif app.mode!="select" and flow.idle():
		flow.ordinary()
		app.set_mode("select")
	elif app.mode!="select" or app.selected!="":
		app.cancel()
		correction={}
		picks=[]
		_preview()
	else:page="menu";fold=false
	sync()
