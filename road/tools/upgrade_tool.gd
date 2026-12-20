extends "res://road/tools/tool.gd"
## 升级工具：点击或拖过路段换成当前道路资源；次键反转单行路方向。见 docs/road/04 §4。

const Mat = preload("res://road/view/materials.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Validator = preload("res://road/build/validator.gd")
const Text = preload("res://road/core/text.gd")

var profile: StringName = &"road_small"
var elev_mode: StringName = &"auto"
var anarchy := false
var _target := 0
var _dragging := false


func deactivate() -> void:
	if _dragging:
		_finish()
	super.deactivate()


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, pressed: bool) -> void:
	var hit: Vector2i = snapper.pick(origin, dir, mouse)
	_target = hit.y if hit.x == 1 else 0
	if _dragging and pressed and _target != 0:
		_upgrade(_target)
	view.clear_highlight()
	info = []
	if _target != 0 and net.segments.has(_target):
		var same_prof: bool = net.segments[_target].profile == profile
		var same_mode: bool = elev_mode == &"auto" or net.segments[_target].mode == elev_mode
		var errs := [] if same_prof else Validator.check_upgrade(net, _target, profile, anarchy)
		var tint := Mat.HIGHLIGHT_DEL if not errs.is_empty() else Mat.HIGHLIGHT_UP
		view.show_highlight(PackedInt32Array(), PackedInt32Array([_target]), tint)
		for code in errs:
			info.append([Validator.message(code), Color("ff6b5e")])
		var name := Text.t(Catalog.get_profile(profile).name)
		info.append([(Text.t("已是") + " " if same_prof and same_mode else Text.t("升级为") + " ") + name, Color("8ef0a8")])
		if net.profile_of(_target).oneway:
			info.append([Text.t("右键反向"), Color("f4f6f8")])


func _upgrade(sid: int) -> void:
	if not net.segments.has(sid):
		return
	var seg = net.segments[sid]
	var change_prof: bool = seg.profile != profile
	var change_mode: bool = elev_mode != &"auto" and seg.mode != elev_mode
	if not change_prof and not change_mode:
		return
	if change_prof and not Validator.check_upgrade(net, sid, profile, anarchy).is_empty():
		return
	net.begin(Text.t("升级"))
	if change_prof:
		net.set_profile(sid, profile)
	if change_mode:
		net.set_mode(sid, elev_mode)
	net.commit()


func press(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	_dragging = true
	net.begin_group()
	pointer(origin, dir, mouse, true)


func release(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> void:
	_finish()


func cancel_press() -> void:
	_finish()


func _finish() -> void:
	if _dragging:
		_dragging = false
		net.end_group(Text.t("升级"))


func secondary(origin: Vector3, dir: Vector3, mouse: Vector2) -> bool:
	var hit: Vector2i = snapper.pick(origin, dir, mouse)
	if hit.x != 1 or not net.profile_of(hit.y).oneway:
		return false
	net.begin(Text.t("反向"))
	net.reverse_segment(hit.y)
	net.commit()
	return true
