extends SceneTree
const Site = preload("res://view/site.gd")
const Gestures = preload("res://ui/touch_map.gd")
const RECT = Rect2(40,60,570,280)
var site := Site.new()
var gestures := Gestures.new()
var passed := 0
var failed := 0
var taps := 0
var edits := 0
var ended := 0
var aborted := 0
var edit_enabled := false

func _initialize():
	call_deferred("_run")

func check(ok: bool, description: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(description)

func _cam_moved():
	site.update_camera()

func mobile_tap(_pos):
	taps += 1

func mobile_drag_begin(_pos):
	return edit_enabled

func mobile_drag(_pos):
	edits += 1

func mobile_drag_end(cancelled: bool):
	if cancelled:
		aborted += 1
	else:
		ended += 1

func touch(id: int, p: Vector2, pressed: bool, cancelled := false) -> bool:
	var ev := InputEventScreenTouch.new()
	ev.index = id
	ev.position = p
	ev.pressed = pressed
	ev.canceled = cancelled
	return gestures.handle(self,ev,RECT)

func move(id: int, p: Vector2) -> bool:
	var ev := InputEventScreenDrag.new()
	ev.index = id
	ev.position = p
	return gestures.handle(self,ev,RECT)

func mouse(btn: int,p: Vector2,pressed: bool,emulated := false) -> bool:
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.position = p
	ev.pressed = pressed
	if emulated:
		ev.device = InputEvent.DEVICE_ID_EMULATION
	return gestures.handle(self,ev,RECT)

func motion(p: Vector2) -> bool:
	var ev := InputEventMouseMotion.new()
	ev.position = p
	return gestures.handle(self,ev,RECT)

func _run():
	root.add_child(site)
	await process_frame
	site.mobile_rect = RECT
	var points := PackedVector3Array([Vector3(-140,0,7),Vector3(57,7,-123),Vector3(99,5,60)])
	site.fit([{"points":points}])
	var bounds := Rect2(RECT.position+RECT.size*0.10,RECT.size*0.80).grow(0.05)
	for p in points:
		check(bounds.has_point(site.cam.unproject_position(p)),"camera fit with 10 percent margins")
	check(site.cam.unproject_position(site.focus).distance_to(RECT.get_center())<0.02,"mobile viewport centered")
	var start := site.focus
	site.reveal(points[1])
	check(site.focus == start,"visible point does not move")
	var outside := site.ground_at(Vector2(639,198),8.0)
	site.reveal(outside)
	var px := site.cam.unproject_position(outside)
	check(RECT.has_point(px) and px.x>560,"hidden point moved just inside side")
	var a := Vector2(150,144)
	var b := Vector2(300,144)
	var menu := Vector2(120,351)
	check(not touch(0,menu,true),"outside press passes through")
	check(not move(0,a) and not touch(0,a,false),"UI drag crossing map ignored")
	check(touch(2,a,true) and touch(2,a+Vector2.ONE,false),"single tap")
	mouse(MOUSE_BUTTON_LEFT,a,true,true)
	mouse(MOUSE_BUTTON_LEFT,a,false,true)
	check(taps==1,"no duplicate emulated mouse tap")
	touch(2,a,true)
	touch(2,a,false,true)
	check(taps==1,"cancelled touch")
	var pin := site.ground_at(a)
	touch(2,a,true)
	check(move(2,b) and move(2,menu) and touch(2,menu,false),"map pan owns drag over UI")
	check(site.cam.unproject_position(pin).distance_to(menu)<0.1 and taps==1,"pan under finger")
	edit_enabled=true
	touch(2,a,true)
	move(2,b)
	check(edits==1,"node drag")
	var span := site.span
	var yaw := site.yaw
	var pitch := site.pitch
	pin = site.ground_at((a+b)*0.5)
	touch(7,a,true)
	check(aborted==1,"second touch cancels node drag")
	var more := Vector2(407,216)
	move(2,more)
	check(site.span<span and site.pitch>pitch and site.yaw!=yaw,"pinch rotate pitch")
	check(site.cam.unproject_position(pin).distance_to((more+a)*0.5)<0.2,"pair keeps centroid")
	touch(7,a,false)
	move(2,a)
	touch(2,a,false)
	check(taps==1 and edits==1 and ended==0,"release cannot select")
	touch(2,a,true)
	move(2,b)
	gestures.reset()
	check(aborted==2 and not touch(2,b,false),"focus loss cancels edit")
	check(mouse(MOUSE_BUTTON_LEFT,a,true) and motion(b) and mouse(MOUSE_BUTTON_LEFT,b,false),"mouse edit")
	check(ended==1 and edits==3,"mouse edit committed")
	mouse(MOUSE_BUTTON_LEFT,a,true)
	mouse(MOUSE_BUTTON_LEFT,a,false)
	check(taps==2,"mouse click")
	yaw=site.yaw
	mouse(MOUSE_BUTTON_RIGHT,a,true)
	motion(b)
	mouse(MOUSE_BUTTON_RIGHT,b,false)
	check(site.yaw!=yaw and taps==2,"right mouse rotates")
	span=site.span
	check(not mouse(MOUSE_BUTTON_WHEEL_UP,menu,true) and site.span==span,"wheel over UI")
	mouse(MOUSE_BUTTON_WHEEL_UP,a,true)
	check(site.span<span,"mouse wheel zoom")
	print("touch_map_test passed=",passed," failed=",failed)
	quit(mini(1,failed))
