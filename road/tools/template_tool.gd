extends "res://road/tools/tool.gd"
## 立交模板摆放工具：选择内置/自定义立交模板，支持旋转、镜像、升降、实时幽灵与一键落盘。
## 见 docs/road/04 §6.3（T-01）。

const Template = preload("res://road/build/template.gd")
const MoveOps = preload("res://road/build/move_ops.gd")
const Validator = preload("res://road/build/validator.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")

const RED := Color("ff6b5e")
const YELLOW := Color("ffd166")
const WHITE := Color("f4f6f8")
const CYAN := Color("6fd3ff")

signal built(plan)

var template_id := "builtin_trumpet"
var snippet: Dictionary = {}
var yaw := 0.0
var mirror := false
var elevation := 0.0
var step := Tuning.ELEVATION_STEP_DEFAULT
var anarchy := false
var plan = null
var _last := [Vector3.ZERO, Vector3.DOWN, Vector2.ZERO]


func activate() -> void:
	if snippet.is_empty():
		select_template(template_id)


func deactivate() -> void:
	plan = null
	super.deactivate()


func select_template(id: String) -> bool:
	var s := Template.get_snippet(id)
	if s.is_empty():
		return false
	template_id = id
	snippet = s
	refresh()
	return true


func _plane_hit(origin: Vector3, dir: Vector3) -> Variant:
	if absf(dir.y) < 1e-6:
		return null
	var t := (elevation - origin.y) / dir.y
	return origin + dir * t if t > 0.0 else null


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, _pressed: bool) -> void:
	_last = [origin, dir, mouse]
	if snippet.is_empty():
		activate()
	var h = _plane_hit(origin, dir)
	markers = []
	guides = []
	if h == null or snippet.is_empty():
		view.clear_ghost()
		plan = null
		info = []
		return
	var pos: Vector3 = h
	markers.append([Vector3(pos.x, elevation, pos.z), "placed"])
	plan = MoveOps.preview_paste(net, snippet, pos, yaw, mirror, elevation, anarchy, _ghost)
	_update_info()


func _ghost(p) -> void:
	var ns := {}
	for sid in p.new_segments:
		if net.segments.has(sid):
			ns[net.segments[sid].a] = true
			ns[net.segments[sid].b] = true
	view.show_ghost(PackedInt32Array(ns.keys()), p.new_segments, p.ok)


func refresh() -> void:
	if _last[1] != Vector3.DOWN or _last[0] != Vector3.ZERO:
		pointer(_last[0], _last[1], _last[2], false)


func release(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	pointer(origin, dir, mouse, false)
	var h = _plane_hit(origin, dir)
	if h == null or snippet.is_empty():
		return
	plan = MoveOps.build_paste(net, snippet, h, yaw, mirror, elevation, anarchy, Text.t("摆放模板"))
	if plan.ok:
		built.emit(plan)
	refresh()


func rotate_step(direction: int) -> void:
	yaw = fmod(yaw + deg_to_rad(15.0 * direction), TAU)
	refresh()


func toggle_mirror() -> void:
	mirror = not mirror
	refresh()


func change_elevation(direction: int) -> void:
	elevation = clampf(snappedf(elevation + direction * step, 0.01), Tuning.ELEVATION_MIN, Tuning.ELEVATION_MAX)
	refresh()


func _update_info() -> void:
	info = []
	if plan != null:
		for code in plan.errors:
			info.append([Validator.message(code), RED])
		for code in plan.warnings:
			info.append([Validator.message(code) + " · " + Text.t("无政府"), YELLOW])
	var deg := int(roundf(rad_to_deg(yaw)))
	var mir := (" · " + Text.t("镜像")) if mirror else ""
	info.append(["%s · %d°%s" % [Text.t("摆放模板"), deg, mir], CYAN])
	info.append(["%s %.0f m" % [Text.t("标高"), elevation], WHITE])
