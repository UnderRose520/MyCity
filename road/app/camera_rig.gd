extends Node3D
## CS 式镜头：焦点 + 朝向 + 俯仰 + 距离。见 docs/road/04 §2（CS-001 – CS-006）。

signal view_changed

const PITCH_MIN := deg_to_rad(20.0)
const PITCH_MAX := deg_to_rad(85.0)
const DIST_MIN := 15.0
const DIST_MAX := 4000.0

var cam := Camera3D.new()
var focus := Vector3.ZERO
var yaw := deg_to_rad(-30.0)
var pitch := deg_to_rad(50.0)
var distance := 420.0
## 键盘输入是否生效（界面有焦点输入框时关闭）
var keyboard := true


func _ready() -> void:
	cam.fov = 50.0
	cam.far = 12000.0
	cam.current = true
	add_child(cam)
	apply()


func apply() -> void:
	pitch = clampf(pitch, PITCH_MIN, PITCH_MAX)
	distance = clampf(distance, DIST_MIN, DIST_MAX)
	cam.near = maxf(0.5, distance * 0.02)
	var offset := Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch)) * distance
	cam.global_transform = Transform3D(Basis.IDENTITY, focus + offset).looking_at(focus, Vector3.UP)
	view_changed.emit()


func ray(screen: Vector2) -> Array:
	return [cam.project_ray_origin(screen), cam.project_ray_normal(screen)]


func ground_at(screen: Vector2, y := 0.0) -> Variant:
	var o := cam.project_ray_origin(screen)
	var d := cam.project_ray_normal(screen)
	if absf(d.y) < 1e-6:
		return null
	var t := (y - o.y) / d.y
	return o + d * t if t > 0.0 else null


## 屏幕平移（像素），保持光标下地面点跟手。
func pan_pixels(delta: Vector2) -> void:
	var vp := get_viewport().get_visible_rect().size
	var a = ground_at(vp * 0.5)
	var b = ground_at(vp * 0.5 - delta)
	if a == null or b == null:
		return
	focus += Vector3(b.x - a.x, 0.0, b.z - a.z)
	apply()


## 以屏幕点为中心缩放（factor < 1 拉近）。
func zoom_at(screen: Vector2, factor: float) -> void:
	var before = ground_at(screen)
	distance = clampf(distance * factor, DIST_MIN, DIST_MAX)
	apply()
	var after = ground_at(screen)
	if before != null and after != null:
		focus += Vector3(before.x - after.x, 0.0, before.z - after.z)
		apply()


func rotate_by(radians: float) -> void:
	yaw += radians
	apply()


func tilt_by(radians: float) -> void:
	pitch += radians
	apply()


func _process(delta: float) -> void:
	if not keyboard:
		return
	var move := Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		move.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		move.y += 1.0
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		move.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		move.x += 1.0
	var changed := false
	if move != Vector2.ZERO:
		var speed := distance * 1.2 * delta
		var fwd := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var right := Vector3(cos(yaw), 0.0, -sin(yaw))
		focus += (right * move.x + fwd * -move.y).normalized() * speed
		changed = true
	if Input.is_physical_key_pressed(KEY_Q):
		yaw += 1.6 * delta
		changed = true
	if Input.is_physical_key_pressed(KEY_E):
		yaw -= 1.6 * delta
		changed = true
	if Input.is_physical_key_pressed(KEY_R):
		pitch += 1.0 * delta
		changed = true
	if Input.is_physical_key_pressed(KEY_F):
		pitch -= 1.0 * delta
		changed = true
	if changed:
		apply()
