extends "res://road/tools/tool.gd"
## 节点控制工具（Node Controller）：调整路口裁切偏移、转角半径、过渡对齐、节点类型与压平开关。
## 见 docs/road/04 §6.2（NC-01）。

const Junction = preload("res://road/core/junction.gd")
const Mat = preload("res://road/view/materials.gd")
const Text = preload("res://road/core/text.gd")

const WHITE := Color("f4f6f8")
const CYAN := Color("6fd3ff")
const YELLOW := Color("ffd166")

const ALIGNS := ["center", "left", "right"]
const TYPES := ["auto", "junction", "bend", "middle"]

signal selection_changed()

var selected := 0
var _hover := 0


func deactivate() -> void:
	selected = 0
	_hover = 0
	super.deactivate()


func _validate_selected() -> void:
	if selected != 0 and not net.nodes.has(selected):
		selected = 0
		selection_changed.emit()


func refresh() -> void:
	_validate_selected()
	_sync_visuals()


func _sync_visuals() -> void:
	markers = []
	guides = []
	if view == null:
		return
	view.clear_ghost()
	if selected != 0 and net.nodes.has(selected):
		view.show_highlight(PackedInt32Array([selected]), PackedInt32Array(), Mat.HIGHLIGHT_UP)
		markers.append([net.nodes[selected].pos, "node"])
	elif _hover != 0 and net.nodes.has(_hover):
		view.show_highlight(PackedInt32Array([_hover]), PackedInt32Array(), Mat.HIGHLIGHT_UP)
		markers.append([net.nodes[_hover].pos, "placed"])
	else:
		view.clear_highlight()
	_update_info()


func _update_info() -> void:
	info = []
	if selected == 0 or not net.nodes.has(selected):
		info.append([Text.t("点击节点调整偏移/转角/对齐"), WHITE])
		return
	var ov: Dictionary = net.nodes[selected].overrides
	var sh = net.shape(selected)
	var kind_names := {
		Junction.Kind.END: "端头",
		Junction.Kind.MIDDLE: "中间",
		Junction.Kind.TRANSITION: "过渡",
		Junction.Kind.BEND: "弯折",
		Junction.Kind.JUNCTION: "路口",
		Junction.Kind.FORK: "分流",
		Junction.Kind.MERGE: "合流",
	}
	info.append(["#%d · %s" % [selected, Text.t(kind_names.get(sh.kind, "节点"))], YELLOW])
	var off: float = float(ov.get("offset", 0.0))
	var cor: float = float(ov.get("corner", -1.0))
	var cor_txt := "%.0f m" % cor if cor >= 0.0 else Text.t("自动")
	info.append(["%s +%.0f m · %s %s" % [Text.t("偏移"), off, Text.t("转角"), cor_txt], WHITE])
	var align_txt: String = Text.t({"left": "左对齐", "center": "居中", "right": "右对齐"}.get(str(ov.get("align", "center")), "居中"))
	var type_txt: String = Text.t({"auto": "自动", "junction": "路口", "bend": "弯折", "middle": "平顺"}.get(str(ov.get("type", "auto")), "自动"))
	var flat_txt: String = (" · " + Text.t("压平")) if bool(ov.get("flat", false)) else ""
	info.append(["%s · %s%s" % [align_txt, type_txt, flat_txt], CYAN])


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, _pressed: bool) -> void:
	var hit: Vector2i = snapper.pick(origin, dir, mouse)
	_hover = hit.y if hit.x == 0 else 0
	_sync_visuals()


func release(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	var hit: Vector2i = snapper.pick(origin, dir, mouse)
	if hit.x == 0 and net.nodes.has(hit.y):
		selected = hit.y
		_sync_visuals()
		selection_changed.emit()


func secondary(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> bool:
	if selected != 0:
		selected = 0
		_sync_visuals()
		selection_changed.emit()
		return true
	return false


# ---------------------------------------------------------------- 节点参数调整（每步可撤销）

func current_offset() -> float:
	if selected == 0 or not net.nodes.has(selected):
		return 0.0
	return float(net.nodes[selected].overrides.get("offset", 0.0))


func current_corner() -> float:
	if selected == 0 or not net.nodes.has(selected):
		return -1.0
	return float(net.nodes[selected].overrides.get("corner", -1.0))


func current_align() -> String:
	if selected == 0 or not net.nodes.has(selected):
		return "center"
	return str(net.nodes[selected].overrides.get("align", "center"))


func current_type() -> String:
	if selected == 0 or not net.nodes.has(selected):
		return "auto"
	return str(net.nodes[selected].overrides.get("type", "auto"))


func current_flat() -> bool:
	if selected == 0 or not net.nodes.has(selected):
		return false
	return bool(net.nodes[selected].overrides.get("flat", false))


func step_offset(direction: int) -> bool:
	_validate_selected()
	if selected == 0:
		return false
	var nxt := clampf(snappedf(current_offset() + direction * 2.0, 0.01), 0.0, 24.0)
	net.begin(Text.t("节点偏移"))
	var changed: bool = net.set_node_override(selected, "offset", null if nxt <= 0.01 else nxt)
	if not changed:
		net.rollback()
		return false
	net.commit()
	_sync_visuals()
	selection_changed.emit()
	return true


func step_corner(direction: int) -> bool:
	_validate_selected()
	if selected == 0:
		return false
	var cur := current_corner()
	var val: Variant
	if cur >= 0.0 and cur + direction * 2.0 < -0.01:
		val = null
	else:
		var base := 8.0 if cur < 0.0 else cur
		val = clampf(snappedf(base + direction * 2.0, 0.01), 0.0, 24.0)
	net.begin(Text.t("节点转角"))
	var changed: bool = net.set_node_override(selected, "corner", val)
	if not changed:
		net.rollback()
		return false
	net.commit()
	_sync_visuals()
	selection_changed.emit()
	return true


func cycle_align() -> bool:
	_validate_selected()
	if selected == 0:
		return false
	var idx := ALIGNS.find(current_align())
	var nxt: String = ALIGNS[(idx + 1) % ALIGNS.size()]
	net.begin(Text.t("过渡对齐"))
	var changed: bool = net.set_node_override(selected, "align", null if nxt == "center" else nxt)
	if not changed:
		net.rollback()
		return false
	net.commit()
	_sync_visuals()
	selection_changed.emit()
	return true


func cycle_type() -> bool:
	_validate_selected()
	if selected == 0:
		return false
	var idx := TYPES.find(current_type())
	var nxt: String = TYPES[(idx + 1) % TYPES.size()]
	net.begin(Text.t("节点类型"))
	var changed: bool = net.set_node_override(selected, "type", null if nxt == "auto" else nxt)
	if not changed:
		net.rollback()
		return false
	net.commit()
	_sync_visuals()
	selection_changed.emit()
	return true


func toggle_flat() -> bool:
	_validate_selected()
	if selected == 0:
		return false
	var nxt := not current_flat()
	net.begin(Text.t("路口压平"))
	var changed: bool = net.set_node_override(selected, "flat", true if nxt else null)
	if not changed:
		net.rollback()
		return false
	net.commit()
	_sync_visuals()
	selection_changed.emit()
	return true


func reset_node() -> bool:
	_validate_selected()
	if selected == 0:
		return false
	var keys: Array = net.nodes[selected].overrides.keys()
	if keys.is_empty():
		return false
	net.begin(Text.t("重置节点"))
	for k in keys:
		net.set_node_override(selected, str(k), null)
	net.commit()
	_sync_visuals()
	selection_changed.emit()
	return true
