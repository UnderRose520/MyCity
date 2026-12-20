extends Control
## Screen-space guides. No picking or geometry mutation in the draw pass.
const Book=preload("res://core/blueprint.gd")
const Hud=preload("res://ui/hud.gd")
const DARK=Color("0a212af0")
const MINT=Color("79ffdb")
const GOLD=Color("ffcb74")
const WHITE=Color("f4ffff")
const WARN=Color("ff877a")
const LENS_RADIUS=34.0
var ui
var cam:Camera3D
var points:=PackedVector3Array()
var control=null
var tangent:=Vector3.ZERO
var lens:=Rect2()
var label_rect:=Rect2()
var badges:Array[Rect2]=[]
var caption:=""
var lane_path:=PackedVector2Array()
var trace_px:=PackedVector2Array()
var target_px:=Vector2.ZERO
var target_axis:=Vector2.ZERO

func _ready():
	ui=get_parent()
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

func set_preview(samples:PackedVector3Array,handle=null,direction:=Vector3.ZERO):
	points=samples
	control=handle
	tangent=direction
	queue_redraw()

func _open(rect:Rect2)->bool:
	if not ui.safe.encloses(rect):return false
	for block in ui.blocks:
		if block.intersects(rect):return false
	return true

func _dot(world:Vector3,color:Color,r:float):
	var p=cam.unproject_position(world)
	if not _open(Rect2(p-Vector2.ONE*(r+2),Vector2.ONE*(2*r+4))):return
	draw_circle(p,r+2,DARK,true,-1,true)
	draw_circle(p,r,color,true,-1,true)
	draw_circle(p,maxf(2,r*0.43),DARK,true,-1,true)

func _line(a:Vector2,b:Vector2,color:Color):
	if a.distance_to(b)<2:return
	draw_dashed_line(a,b,DARK,3.4,6.0,true,true)
	draw_dashed_line(a,b,color,1.6,6.0,true,true)

func _arrow(p:Vector2,axis:Vector2,color:Color):
	if axis.is_zero_approx():return
	var tip=p+axis*25
	var wing=p+axis*15
	var w=axis.orthogonal()*5
	draw_polyline(PackedVector2Array([wing+w,tip,wing-w]),DARK,6,true)
	draw_polyline(PackedVector2Array([wing+w,tip,wing-w]),color,3,true)

func _direction(world:Vector3,d:Vector3,color:Color):
	target_px=cam.unproject_position(world)
	target_axis=target_px.direction_to(cam.unproject_position(world+d))
	if target_axis.is_zero_approx():return
	_line(target_px-target_axis*57,target_px+target_axis*82,color)
	_arrow(target_px,target_axis,color)

# Only the selected station and its immediate neighbors are sampled.
func _lane(road:Dictionary,station:float,lane:int,color:Color):
	var center=Book.Tail.frame(road) if lane==0 and station==1 and road.role=="custom" else Book.frame(road,station,lane)
	var at=cam.unproject_position(center.p)
	var count=road.points.size()-1
	var step=1.0/maxi(1,count)
	var delta=clampf(6.0/maxf(0.001,at.distance_to(cam.unproject_position(
		Book.frame(road,station+step if station<0.5 else station-step,lane).p))),0.05,8.0)*step
	for i in range(-14,15):
		var s=station+delta*i
		if s<0 or s>1:continue
		lane_path.append(cam.unproject_position(Book.frame(road,s,lane).p))
	if lane_path.size()>1:
		draw_polyline(lane_path,DARK,6.0,true)
		draw_polyline(lane_path,color,3.0,true)
	_direction(center.p,center.d,color)

func _trace(path:PackedVector3Array,ink:=WHITE):
	if path.size()<2:return
	var screen:=PackedVector2Array()
	# Bound overlay work independently of the new tool's sampling rate.
	var stride=maxi(1,ceili(float(path.size()-1)/384.0))
	for i in range(0,path.size()-1,stride):screen.append(cam.unproject_position(path[i]))
	screen.append(cam.unproject_position(path[-1]))
	trace_px.append_array(screen)
	draw_polyline(screen,DARK,3.5,true)
	draw_polyline(screen,ink,1.5,true)

# Offset detail view uses the *same* projected lane and snapped position.
# The small hollow dot is the finger before snapping. Nothing here can be hit.
func _detail(finger:Vector2,color:Color):
	var p=target_px
	for offset in [Vector2(0,-73),Vector2(76,-34),Vector2(-76,-34),Vector2(0,74),Vector2(76,34),Vector2(-76,34)]:
		if ui.mainlines.active and absf(offset.normalized().dot(target_axis))>0.75:continue
		var c=p+offset
		var rect=Rect2(c-Vector2.ONE*37,Vector2.ONE*74)
		if not _open(rect) or c.distance_to(finger)<56:continue
		if _covers_end(rect):continue
		lens=rect
		draw_line(p,c,DARK,3,true)
		draw_line(p,c,color,1,true)
		draw_circle(c,LENS_RADIUS+2,color,true,-1,true)
		draw_circle(c,LENS_RADIUS,DARK,true,-1,true)
		var detail:=PackedVector2Array()
		for q in lane_path:
			var diff=(q-p)*2.5
			if diff.length()<=31:detail.append(c+diff)
		if detail.size()>1:draw_polyline(detail,color,5,true)
		if not target_axis.is_zero_approx():
			draw_line(c-target_axis*29,c+target_axis*29,color,1.5,true)
			_arrow(c,target_axis,color)
		var raw=c+((finger-p)*2.5).limit_length(27)
		if raw.distance_to(c)>5:draw_circle(raw,4,WHITE,false,1.5,true)
		for axis in [Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT]:
			draw_line(c+axis*6,c+axis*12,WHITE,2,true)
		draw_circle(c,4,color,true,-1,true)
		return

func _covers_end(rect:Rect2)->bool:
	if ui.repeat_tool.active:return ui.repeat_tool.covers(rect)
	if ui.ramp.active and not ui.ramp.session.failure.get("moves",[]).is_empty():
		var session=ui.ramp.session
		for line in session.failure.moves[session.move_index].lines:
			if not line.is_empty() and rect.grow(14).has_point(cam.unproject_position(line[-1])):return true
	if ui.curve.active():
		for point in ui.curve.controls:
			if rect.grow(12).has_point(cam.unproject_position(point)):return true
		if rect.size.y>40:
			for pos in trace_px:
				if rect.grow(4).has_point(pos):return true
	var anchors=ui.ramp.points if ui.ramp.active else [ui.app.first,ui.app.last]
	for anchor in anchors:
		if not anchor.is_empty() and rect.grow(12).has_point(cam.unproject_position(ui.app.book.anchor(anchor).p)):
			return true
	return false

func _label():
	if caption.is_empty() or ui.note.visible:return
	var gate=ui.app.junction.link
	var alert=not ui.ramp.active and not ui.repeat_tool.active and gate.current(ui.app) and not gate.result.ok
	var risk=ui.curve.conflict_point() if ui.curve.active() else null
	var font=ui.root.theme.default_font
	var width=font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x+22
	var box:Rect2=ui.map_rect
	var font_size:=14
	if ui.curve.active():
		while width>box.size.x and font_size>11:
			font_size-=1
			width=font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x+22
	if width>box.size.x:return
	var x=roundf(box.get_center().x-width/2)
	var slots=[Vector2(x,box.position.y+3),Vector2(x,box.end.y-31)]
	var avoid_path=ui.curve.active() or ui.mainlines.active or ui.ramp.active or ui.repeat_tool.active
	if not avoid_path:slots.append_array([Vector2(box.end.x-width,box.position.y+3),Vector2(box.position.x,box.position.y+3)])
	if avoid_path:
		for left in [box.end.x-width-4,box.position.x+4]:
			slots.append(Vector2(left,box.position.y+3))
			slots.append(Vector2(left,box.end.y-31))
	if ui.curve.active():
		for y in [box.position.y+35,box.end.y-63]:
			for left in [x,box.position.x+2,box.end.x-width-2]:slots.append(Vector2(left,y))
	if alert:
		for y in [ui.safe.position.y+10,box.position.y+35,box.end.y-63]:
			slots.append(Vector2(x,y))
	for slot in slots:
		var rect=Rect2(slot,Vector2(width,28))
		if ui.curve.active() and (not box.encloses(rect) or badges.any(func(badge):return rect.intersects(badge))):continue
		if not _open(rect) or rect.grow(13).has_point(target_px) or rect.intersects(lens):continue
		if alert and rect.grow(11).has_point(cam.unproject_position(gate.result.pos)):continue
		if risk!=null and rect.grow(14).has_point(cam.unproject_position(risk)):continue
		if avoid_path:
			if rect.grow(8).has_point(target_px+target_axis*23):continue
			var intersects=false
			for p in trace_px:
				if rect.grow(6).has_point(p):
					intersects=true
					break
			if intersects:continue
		if not ui.moving.is_empty() and rect.grow(20).has_point(ui.moving.finger):continue
		if _covers_end(rect):continue
		label_rect=rect
		draw_style_box(Hud.skin(Color("502922fa") if risk!=null or (alert and gate.proposal.is_empty()) else DARK,9),rect)
		draw_string(font,rect.position+Vector2(11,19),caption,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size,WHITE)
		return

func _draw():
	label_rect=Rect2()
	badges.clear()
	lens=Rect2()
	lane_path.clear()
	trace_px.clear()
	caption=""
	target_px=Vector2(-100,-100)
	target_axis=Vector2.ZERO
	var app=ui.app
	if not ui.visible or not ui.map_rect.has_area() or app.benchmarking:return
	cam=app.site.cam
	if ui.repeat_tool.active:return ui.repeat_tool.draw(self)
	if ui.ramp.active:return ui.ramp.draw(self)
	if ui.net_studio.active:return ui.net_studio.draw(self)
	if ui.builder.active:return ui.builder.draw(self)
	if ui.review.tail.active():
		var road=ui.review.tail.candidate
		if not road.is_empty():
			_trace(road.points)
			_dot(road.points[-1],MINT,7)
		return
	if ui.mainlines.active:return ui.mainlines.draw(self)
	if ui.mainlines.ports.showing():return ui.mainlines.ports.draw(self)
	if ui.curve.active():
		ui.curve.draw(self)
		return
	if control!=null or not points.is_empty():
		_trace(points)
		if control!=null:
			_direction(control,tangent,GOLD)
			_dot(control,GOLD,7)
		return
	if app.mode=="select":
		if app.selected.is_empty():return
		var road=ui._current()
		if road.is_empty():return
		var editing=ui._tool_page() in ["nodes","lift","parallel"]
		var frame=Book.frame(road,app.station,0 if editing else ui._visible_lane())
		if ui._tool_page()=="nodes":
			for k in ui._nodes():_dot(Book.frame(road,k.t).p,WHITE,4)
		if not editing:_lane(road,app.station,ui._visible_lane(),GOLD)
		elif not ui.moving.is_empty():
			_direction(frame.p,frame.d,GOLD)
			var start=cam.unproject_position(ui.moving.origin)
			_line(start,target_px,WHITE)
			_trace(road.points)
		target_px=cam.unproject_position(frame.p)
		_dot(frame.p,GOLD,7)
	else:
		if app.mode=="link":
			if app.last.is_empty():ui.flow.traffic(self,app.first.get("id",""))
			var gate=app.junction.link
			if gate.current(app) and not gate.result.ok:
				var risk=cam.unproject_position(gate.result.pos)
				if _open(Rect2(risk-Vector2.ONE*12,Vector2.ONE*24)):
					draw_circle(risk,10,DARK,false,5,true)
					draw_circle(risk,10,WARN,false,2.5,true)
					draw_line(risk-Vector2(4,4),risk+Vector2(4,4),WARN,2,true)
					draw_line(risk-Vector2(-4,4),risk+Vector2(-4,4),WARN,2,true)
		var active=ui.active_end()
		var current=app.get(active)
		var color=MINT if ui.moving.get("valid",true) else WARN
		if not current.is_empty() and ui.moving.get("valid",true):
			if app.book.by_id.has(current.id):_lane(app.book.by_id[current.id],current.t,current.lane,GOLD)
			target_px=cam.unproject_position(app.book.anchor(current).p)
		elif not ui.moving.is_empty():target_px=ui.moving.finger
		for key in ["first","last"]:
			var end=app.get(key)
			if not end.is_empty():_dot(app.book.anchor(end).p,color if key==active else WHITE,7 if key==active else 5)
		if not ui.moving.is_empty():
			if ui.moving.has("axis"):
				var origin=cam.unproject_position(ui.moving.origin)
				var dir=origin.direction_to(cam.unproject_position(ui.moving.origin+ui.moving.axis))
				_line(origin-dir*28,origin+dir*(origin.distance_to(target_px)+44),GOLD)
			if not ui.moving.valid:draw_circle(target_px,9,WARN,false,2,true)
	if not ui.moving.is_empty():_detail(ui.moving.finger,GOLD if ui.moving.get("valid",true) else WARN)
	caption=ui.guide_caption()
	_label()
