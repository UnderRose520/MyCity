extends RefCounted
## Gesture ownership is fixed on press. Touch coordinates already use the
## viewport's logical units, including when previewing mobile UI on desktop.
const SLOP := 7.0
const TAP_LIMIT_MS := 550
const LEFT := -10
const RIGHT := -11
const MIDDLE := -12

var _points := {}
var _start := Vector2.ZERO
var _started := 0
var _mode := ""
var _drag_owner: WeakRef
var _pair := []
var _center := Vector2.ZERO
var _axis := Vector2.ZERO
var _ground := Vector3.ZERO
var _span := 0.0
var _yaw := 0.0
var _pitch := 0.0

func tracking_map() -> bool:
	return not _points.is_empty()

func _stop_edit(cancelled: bool) -> void:
	if _drag_owner:
		var app = _drag_owner.get_ref()
		_drag_owner = null
		if app:
			app.mobile_drag_end(cancelled)

func reset() -> void:
	_points.clear()
	_pair.clear()
	_mode = ""
	_stop_edit(true)

func handle(app, event: InputEvent, visible_rect: Rect2, hit_test:=Callable()) -> bool:
	# Godot gives duplicate emulated touch/mouse events the reserved id -1.
	# Leave them alone so native GUI controls still receive synthesized clicks.
	if event.device == InputEvent.DEVICE_ID_EMULATION:
		return false
	# Only the initial and final hit are gated. A pan crossing a floating
	# button keeps its finger until release, without triggering the button.
	if hit_test.is_valid() and (event is InputEventScreenTouch or event is InputEventMouseButton):
		if not hit_test.call(event.position):visible_rect=Rect2()
	if event is InputEventScreenTouch:
		if event.pressed and not event.canceled:
			return _down(app,event.index,event.position,visible_rect)
		return _up(app,event.index,event.position,event.canceled,visible_rect)
	if event is InputEventScreenDrag:
		return _move(app,event.index,event.position)
	if event is InputEventMouseButton:
		var key: int
		match event.button_index:
			MOUSE_BUTTON_LEFT: key = LEFT
			MOUSE_BUTTON_RIGHT: key = RIGHT
			MOUSE_BUTTON_MIDDLE: key = MIDDLE
			MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
				if not visible_rect.has_point(event.position) or not _points.is_empty():
					return false
				if event.pressed:
					var factor := 0.85 if event.button_index==MOUSE_BUTTON_WHEEL_UP else 1.0/0.85
					app.site.zoom(pow(factor,maxf(0.1,event.factor)),event.position)
					app._cam_moved()
				return true
			_: return false
		if event.pressed and not event.canceled:
			return _down(app,key,event.position,visible_rect)
		return _up(app,key,event.position,event.canceled,visible_rect)
	if event is InputEventMouseMotion:
		for key in [LEFT,RIGHT,MIDDLE]:
			if _points.has(key):
				return _move(app,key,event.position)
	return false

func _down(app, key: int, pos: Vector2, rect: Rect2) -> bool:
	if not rect.has_point(pos):
		return false
	if _points.has(key):
		return true
	if not _points.is_empty() and (key<0 or _points.keys()[0]<0):
		return false
	_points[key] = pos
	if _points.size()==1:
		_started = Time.get_ticks_msec()
		_start = pos
		_mode = "rotate" if key==RIGHT else ("pan" if key==MIDDLE else "tap")
	elif _points.size()==2:
		_stop_edit(true)
		_begin_pair(app.site)
	return true

func _begin_pair(site) -> void:
	_mode = "pair"
	_pair = _points.keys().slice(0,2)
	_center = (_points[_pair[0]]+_points[_pair[1]])*0.5
	_axis = _points[_pair[1]]-_points[_pair[0]]
	_ground = site.ground_at(_center)
	_span = site.span
	_yaw = site.yaw
	_pitch = site.pitch

func _transform_pair(site) -> void:
	var p: Vector2 = _points[_pair[0]]
	var q: Vector2 = _points[_pair[1]]
	var mid := (p+q)*0.5
	var axis := q-p
	if _axis.length()<12.0:
		if axis.length()>=12.0:
			_begin_pair(site)
		return
	if axis.length()<10.0:
		return
	site.span = clampf(_span*_axis.length()/axis.length(),24.0,site.zoom_limit())
	site.yaw = _yaw+_axis.angle_to(axis)
	var dy := mid.y-_center.y
	site.pitch = clampf(_pitch+signf(dy)*maxf(0.0,absf(dy)-SLOP)*0.006,0.22,PI*0.4997)
	site.update_camera()
	site.focus += _ground-site.ground_at(mid)

func _move(app, key: int, pos: Vector2) -> bool:
	if not _points.has(key):
		return false
	var old: Vector2 = _points[key]
	_points[key] = pos
	if _mode=="tap":
		if pos.distance_to(_start)<SLOP:
			return true
		old = _start
		if app.mobile_drag_begin(_start):
			_drag_owner=weakref(app)
			_mode="edit"
		else:
			_mode="pan"
	var site = app.site
	match _mode:
		"edit":
			app.mobile_drag(pos)
			return true
		"pan":
			site.focus += site.ground_at(old)-site.ground_at(pos)
		"rotate":
			site.yaw -= (pos.x-old.x)*0.008
			site.pitch = clampf(site.pitch+(pos.y-old.y)*0.006,0.22,PI*0.4997)
		"pair":
			if not _pair.has(key):
				return true
			_transform_pair(site)
	app._cam_moved()
	return true

func _up(app, key: int, pos: Vector2, cancelled: bool, rect: Rect2) -> bool:
	if not _points.has(key):
		return false
	var final_motion:bool=pos!=_points[key]
	_points.erase(key)
	if _points.size()>=2:
		if _pair.has(key):
			_begin_pair(app.site)
	elif _points.size()==1:
		# The remaining finger may pan but cannot select or move a node.
		_pair.clear()
		_mode = "pan"
	else:
		var mode := _mode
		_mode = ""
		if mode=="edit":
			# Releasing over a tool/cutout cancels the edit. Some devices
			# coalesce the final position into up instead of sending a drag.
			cancelled=cancelled or not rect.has_point(pos)
			if not cancelled and final_motion:app.mobile_drag(pos)
			_stop_edit(cancelled)
		elif mode=="tap" and not cancelled and rect.has_point(pos):
			if pos.distance_to(_start)<SLOP and Time.get_ticks_msec()-_started<=TAP_LIMIT_MS:
				app.mobile_tap(pos)
	return true
