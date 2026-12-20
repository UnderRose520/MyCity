extends "res://road/tools/tool.gd"
## Move It 编辑工具：单选/加选/框选、拖动移动、旋转、升降、路段弯曲柄、复制镜像粘贴、等高与顺坡对齐。
## 见 docs/road/04 §6.1（MI-01 – MI-05）。

const MoveOps = preload("res://road/build/move_ops.gd")
const Validator = preload("res://road/build/validator.gd")
const Mat = preload("res://road/view/materials.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")

const RED := Color("ff6b5e")
const YELLOW := Color("ffd166")
const GREEN := Color("8ef0a8")
const WHITE := Color("f4f6f8")
const CYAN := Color("6fd3ff")

enum State { IDLE, DRAG_MOVE, DRAG_HANDLE, MARQUEE, PICK_HEIGHT, PASTE }

signal status_changed()

var state := State.IDLE
var sel_nodes: PackedInt32Array = PackedInt32Array()
var sel_segs: PackedInt32Array = PackedInt32Array()
var clipboard: Dictionary = {}
var step := Tuning.ELEVATION_STEP_DEFAULT
var anarchy := false
var paste_yaw := 0.0
var paste_mirror := false
var paste_dy := 0.0
var paste_plan = null

var _press_mouse := Vector2.ZERO
var _press_hit := Vector2i(-1, 0)
var _drag_plane_y := 0.0
var _drag_last_world := Vector3.ZERO
var _drag_moved := false
var _dragging_edit := false
var _handle_seg := 0
var _hover := Vector2i(-1, 0)
var _hover_handle := 0
var _last := [Vector3.ZERO, Vector3.DOWN, Vector2.ZERO]


func deactivate() -> void:
	_finish_drag()
	state = State.IDLE
	paste_plan = null
	super.deactivate()


func has_selection() -> bool:
	_prune()
	return not sel_nodes.is_empty() or not sel_segs.is_empty()


func clear_selection() -> void:
	sel_nodes = PackedInt32Array()
	sel_segs = PackedInt32Array()
	state = State.IDLE
	marquee = Rect2()
	paste_plan = null
	_sync_visuals()
	status_changed.emit()


func _prune() -> void:
	var nn := PackedInt32Array()
	for nid in sel_nodes:
		if net.nodes.has(nid) and not nn.has(nid):
			nn.append(nid)
	sel_nodes = nn
	var ns := PackedInt32Array()
	for sid in sel_segs:
		if net.segments.has(sid) and not ns.has(sid):
			ns.append(sid)
	sel_segs = ns


func selected_nodes_all() -> PackedInt32Array:
	_prune()
	return MoveOps.collect_nodes(net, sel_nodes, sel_segs)


func _plane_hit(origin: Vector3, dir: Vector3, y: float) -> Variant:
	if absf(dir.y) < 1e-6:
		return null
	var t := (y - origin.y) / dir.y
	return origin + dir * t if t > 0.0 else null


func _pick_handle(mouse: Vector2) -> int:
	if snapper == null or snapper.cam == null:
		return 0
	var cam: Camera3D = snapper.cam
	var best_sid := 0
	var best_d := 22.0
	for sid in sel_segs:
		if not net.segments.has(sid):
			continue
		var mid: Vector3 = net.lut(sid).at_t(0.5)
		if cam.is_position_behind(mid):
			continue
		var d := cam.unproject_position(mid).distance_to(mouse)
		if d < best_d:
			best_d = d
			best_sid = sid
	return best_sid


func _sync_visuals() -> void:
	_prune()
	markers = []
	guides = []
	if view == null:
		return
	if state == State.PASTE:
		view.clear_highlight()
		return
	view.clear_ghost()
	if sel_nodes.is_empty() and sel_segs.is_empty():
		view.clear_highlight()
	else:
		view.show_highlight(sel_nodes, sel_segs, Mat.HIGHLIGHT_UP)
	for nid in sel_nodes:
		markers.append([net.nodes[nid].pos, "node"])
	for sid in sel_segs:
		var mid: Vector3 = net.lut(sid).at_t(0.5)
		markers.append([mid, "handle"])
	if _hover.x == 0 and net.nodes.has(_hover.y) and not sel_nodes.has(_hover.y):
		markers.append([net.nodes[_hover.y].pos, "placed"])
	_update_info()


func _update_info() -> void:
	info = []
	if state == State.PASTE:
		if paste_plan != null:
			for code in paste_plan.errors:
				info.append([Validator.message(code), RED])
			for code in paste_plan.warnings:
				info.append([Validator.message(code) + " · " + Text.t("无政府"), YELLOW])
		var mode_s := "%s · %.0f°%s · %s %.0f m" % [
			Text.t("粘贴预览"),
			rad_to_deg(paste_yaw),
			(" · " + Text.t("镜像")) if paste_mirror else "",
			Text.t("标高"),
			paste_dy,
		]
		info.append([mode_s, CYAN])
		return
	if state == State.PICK_HEIGHT:
		info.append([Text.t("点击目标节点以对齐高度"), CYAN])
		return
	var all_n := selected_nodes_all()
	if all_n.is_empty():
		info.append([Text.t("点选或拖框选择节点/路段"), WHITE])
	else:
		var c := MoveOps.centroid(net, all_n)
		info.append(["%s %d %s / %d %s" % [Text.t("已选"), sel_nodes.size(), Text.t("节点"), sel_segs.size(), Text.t("路段")], WHITE])
		info.append(["%s %.1f m" % [Text.t("均高"), c.y], WHITE])
		if _hover_handle != 0 or state == State.DRAG_HANDLE:
			info.append([Text.t("拖动调整路段弯曲"), GREEN])


func refresh() -> void:
	_prune()
	if state == State.PASTE:
		pointer(_last[0], _last[1], _last[2], false)
	else:
		_sync_visuals()


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, pressed: bool) -> void:
	_last = [origin, dir, mouse]
	if state == State.PASTE:
		var h = _plane_hit(origin, dir, paste_dy)
		if h == null:
			view.clear_ghost()
			paste_plan = null
			_update_info()
			return
		var pos: Vector3 = h
		markers = [[Vector3(pos.x, paste_dy, pos.z), "placed"]]
		guides = []
		paste_plan = MoveOps.preview_paste(net, clipboard, pos, paste_yaw, paste_mirror, paste_dy, anarchy, _ghost_paste)
		_update_info()
		return
	if state == State.DRAG_HANDLE and pressed:
		var h = _plane_hit(origin, dir, _drag_plane_y)
		if h != null and net.segments.has(_handle_seg):
			_dragging_edit = true
			net.begin(Text.t("弯折"))
			if MoveOps.apply_bend_segment(net, _handle_seg, h):
				net.commit()
				_drag_moved = true
			else:
				net.rollback()
			_dragging_edit = false
		_sync_visuals()
		return
	if state == State.DRAG_MOVE and pressed:
		var h = _plane_hit(origin, dir, _drag_plane_y)
		if h != null and h.distance_to(_drag_last_world) <= 2000.0:
			var delta := Vector3(h.x - _drag_last_world.x, 0.0, h.z - _drag_last_world.z)
			if delta.length_squared() > 1e-4:
				var all_n := selected_nodes_all()
				_dragging_edit = true
				net.begin(Text.t("移动"))
				if MoveOps.apply_translate(net, all_n, delta):
					net.commit()
					_drag_last_world = h
					_drag_moved = true
				else:
					net.rollback()
				_dragging_edit = false
		_sync_visuals()
		return
	if state == State.MARQUEE and pressed:
		marquee = Rect2(_press_mouse, mouse - _press_mouse).abs()
		_sync_visuals()
		return
	_hover_handle = _pick_handle(mouse)
	_hover = Vector2i(-1, 0) if _hover_handle != 0 else snapper.pick(origin, dir, mouse)
	_sync_visuals()


func _ghost_paste(p) -> void:
	var ns := {}
	for sid in p.new_segments:
		if net.segments.has(sid):
			ns[net.segments[sid].a] = true
			ns[net.segments[sid].b] = true
	view.show_ghost(PackedInt32Array(ns.keys()), p.new_segments, p.ok)


func press(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	_last = [origin, dir, mouse]
	_press_mouse = mouse
	_press_hit = Vector2i(-1, 0)
	_drag_moved = false
	if state == State.PASTE or state == State.PICK_HEIGHT:
		return
	var shift := Input.is_key_pressed(KEY_SHIFT)
	var h_seg := _pick_handle(mouse)
	if h_seg != 0 and not shift:
		_handle_seg = h_seg
		var mid: Vector3 = net.lut(h_seg).at_t(0.5)
		_drag_plane_y = mid.y
		state = State.DRAG_HANDLE
		net.begin_group()
		_sync_visuals()
		return
	var hit: Vector2i = snapper.pick(origin, dir, mouse)
	_press_hit = hit
	if hit.x == -1:
		if not shift:
			sel_nodes = PackedInt32Array()
			sel_segs = PackedInt32Array()
		state = State.MARQUEE
		marquee = Rect2(mouse, Vector2.ZERO)
		_sync_visuals()
		status_changed.emit()
		return
	var already := (hit.x == 0 and sel_nodes.has(hit.y)) or (hit.x == 1 and sel_segs.has(hit.y))
	if shift:
		if hit.x == 0:
			var idx := sel_nodes.find(hit.y)
			if idx >= 0:
				sel_nodes.remove_at(idx)
			else:
				sel_nodes.append(hit.y)
		else:
			var idx := sel_segs.find(hit.y)
			if idx >= 0:
				sel_segs.remove_at(idx)
			else:
				sel_segs.append(hit.y)
		_sync_visuals()
		status_changed.emit()
		return
	if not already:
		sel_nodes = PackedInt32Array([hit.y]) if hit.x == 0 else PackedInt32Array()
		sel_segs = PackedInt32Array([hit.y]) if hit.x == 1 else PackedInt32Array()
	var all_n := selected_nodes_all()
	_drag_plane_y = MoveOps.centroid(net, all_n).y
	var wh = _plane_hit(origin, dir, _drag_plane_y)
	if wh != null:
		_drag_last_world = wh
		state = State.DRAG_MOVE
		net.begin_group()
	_sync_visuals()
	status_changed.emit()


func release(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	_last = [origin, dir, mouse]
	if state == State.PICK_HEIGHT:
		var info_hit := {}
		var hit: Vector2i = snapper.pick(origin, dir, mouse, info_hit)
		var target_y := NAN
		if hit.x == 0 and net.nodes.has(hit.y):
			target_y = net.nodes[hit.y].pos.y
		elif hit.x == 1 and info_hit.has("pos"):
			target_y = float(info_hit.pos.y)
		if not is_nan(target_y):
			MoveOps.align_height(net, selected_nodes_all(), target_y, Text.t("等高对齐"))
		state = State.IDLE
		_sync_visuals()
		status_changed.emit()
		return
	if state == State.PASTE:
		var h = _plane_hit(origin, dir, paste_dy)
		if h != null:
			paste_plan = MoveOps.build_paste(net, clipboard, h, paste_yaw, paste_mirror, paste_dy, anarchy, Text.t("粘贴"))
			if paste_plan.ok:
				sel_nodes = paste_plan.new_nodes.duplicate()
				sel_segs = paste_plan.new_segments.duplicate()
				state = State.IDLE
				view.clear_ghost()
				status_changed.emit()
		_sync_visuals()
		return
	if state == State.MARQUEE:
		marquee = Rect2(_press_mouse, mouse - _press_mouse).abs()
		if marquee.size.x >= 4.0 or marquee.size.y >= 4.0:
			_apply_marquee(marquee, Input.is_key_pressed(KEY_SHIFT))
		marquee = Rect2()
		state = State.IDLE
		_sync_visuals()
		status_changed.emit()
		return
	var was_move := state == State.DRAG_MOVE
	_finish_drag()
	if was_move and not _drag_moved and _press_hit.x >= 0 and (sel_nodes.size() + sel_segs.size() > 1) and not Input.is_key_pressed(KEY_SHIFT):
		sel_nodes = PackedInt32Array([_press_hit.y]) if _press_hit.x == 0 else PackedInt32Array()
		sel_segs = PackedInt32Array([_press_hit.y]) if _press_hit.x == 1 else PackedInt32Array()
		status_changed.emit()
	_sync_visuals()


func cancel_press() -> void:
	marquee = Rect2()
	_finish_drag()
	_sync_visuals()


func _finish_drag() -> void:
	if state == State.DRAG_MOVE:
		net.end_group(Text.t("移动"))
		state = State.IDLE
	elif state == State.DRAG_HANDLE:
		net.end_group(Text.t("弯折"))
		_handle_seg = 0
		state = State.IDLE
	elif state == State.MARQUEE:
		marquee = Rect2()
		state = State.IDLE


func _apply_marquee(rect: Rect2, additive: bool) -> void:
	if snapper == null or snapper.cam == null:
		return
	var cam: Camera3D = snapper.cam
	if not additive:
		sel_nodes = PackedInt32Array()
		sel_segs = PackedInt32Array()
	for nid in net.nodes:
		var p: Vector3 = net.nodes[nid].pos
		if not snapper.underground and p.y < Terrain.height_at(p) - 0.5:
			continue
		if cam.is_position_behind(p):
			continue
		if rect.has_point(cam.unproject_position(p)) and not sel_nodes.has(nid):
			sel_nodes.append(nid)
	for sid in net.segments:
		var s = net.segments[sid]
		if sel_nodes.has(s.a) and sel_nodes.has(s.b):
			if not sel_segs.has(sid):
				sel_segs.append(sid)
		else:
			var mid: Vector3 = net.lut(sid).at_t(0.5)
			if not snapper.underground and mid.y < Terrain.height_at(mid) - 0.5:
				continue
			if not cam.is_position_behind(mid) and rect.has_point(cam.unproject_position(mid)) and not sel_segs.has(sid):
				sel_segs.append(sid)


func secondary(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> bool:
	if state == State.PASTE:
		state = State.IDLE
		paste_plan = null
		view.clear_ghost()
		_sync_visuals()
		status_changed.emit()
		return true
	if state == State.PICK_HEIGHT:
		state = State.IDLE
		_sync_visuals()
		status_changed.emit()
		return true
	if has_selection():
		clear_selection()
		return true
	return false


# ---------------------------------------------------------------- 动作命令

func change_elevation(direction: int) -> void:
	if state == State.PASTE:
		paste_dy = clampf(snappedf(paste_dy + direction * step, 0.01), Tuning.ELEVATION_MIN, Tuning.ELEVATION_MAX)
		refresh()
		return
	var all_n := selected_nodes_all()
	if all_n.is_empty():
		return
	MoveOps.translate(net, all_n, Vector3(0.0, direction * step, 0.0), Text.t("升降"))
	_sync_visuals()


func rotate_selection(direction: int) -> void:
	var rad := deg_to_rad(15.0 * direction)
	if state == State.PASTE:
		paste_yaw = fmod(paste_yaw + rad, TAU)
		refresh()
		return
	var all_n := selected_nodes_all()
	if all_n.is_empty():
		return
	MoveOps.rotate(net, all_n, rad, Vector3(INF, 0, 0), Text.t("旋转"))
	_sync_visuals()


func toggle_mirror() -> void:
	if state == State.PASTE:
		paste_mirror = not paste_mirror
		refresh()


func copy_selection() -> bool:
	var snip := MoveOps.extract_snippet(net, sel_nodes, sel_segs, "clipboard")
	if snip.is_empty():
		return false
	clipboard = snip
	status_changed.emit()
	return true


func start_paste() -> bool:
	if clipboard.is_empty():
		if not copy_selection():
			return false
	state = State.PASTE
	paste_yaw = 0.0
	paste_mirror = false
	paste_dy = 0.0
	refresh()
	status_changed.emit()
	return true


func start_align_height() -> bool:
	if selected_nodes_all().is_empty():
		return false
	state = State.PICK_HEIGHT
	_sync_visuals()
	status_changed.emit()
	return true


func align_slope_selection() -> bool:
	var all_n := selected_nodes_all()
	if all_n.size() < 3:
		return false
	var ok := MoveOps.align_slope(net, all_n, 0, 0, Text.t("坡度对齐"))
	_sync_visuals()
	return ok
