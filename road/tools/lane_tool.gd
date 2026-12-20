extends "res://road/tools/tool.gd"

const Lanes = preload("res://road/core/lanes.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Text = preload("res://road/core/text.gd")
const CYAN := Color("43d7ff")
const GREEN := Color("69ed95")
const YELLOW := Color("ffda47")

signal selection_changed()

var selected := 0
var _src_seg := 0
var _src_lane := -1
var _cuts: Array[Vector3i] = []


func activate() -> void:
	refresh()


func deactivate() -> void:
	selected = 0
	_clear_source()
	_cuts.clear()
	super.deactivate()


func _clear_source() -> void:
	_src_seg = 0
	_src_lane = -1


func refresh() -> void:
	_cuts.clear()
	lane_dots.clear()
	lane_arcs.clear()
	markers.clear()
	if not net.nodes.has(selected):
		selected = 0
		_clear_source()
		info = [[Text.t("点击路口编辑车道"), CYAN]]
		return
	var colors := {}
	for arm in net.shape(selected).ends:
		for incoming: bool in [true, false]:
			for lane: int in Lanes.end_lanes(net, arm.seg, selected, incoming):
				var pos: Vector3 = Lanes.lane_cut(net, arm.seg, lane, selected, incoming)[0]
				var active: bool = incoming and arm.seg == _src_seg and lane == _src_lane
				_cuts.append(Vector3i(arm.seg, lane, int(incoming)))
				lane_dots.append([pos, YELLOW if active else (CYAN if incoming else GREEN), active])
				if incoming:
					colors[Vector2i(arm.seg, lane)] = Color.from_hsv(fmod(colors.size() * 0.618 + 0.52, 1.0), 0.72, 1.0, 0.92)
	if Vector3i(_src_seg, _src_lane, 1) not in _cuts:
		_clear_source()
	for edge: Lanes.Conn in Lanes.connect_node(net, selected):
		var points := PackedVector3Array()
		for idx: int in 25:
			points.append(Bezier.point(edge.p0, edge.p1, edge.p2, edge.p3, idx / 24.0))
		var color: Color = colors[Vector2i(edge.in_seg, edge.in_lane)]
		if _src_seg != 0 and (edge.in_seg != _src_seg or edge.in_lane != _src_lane):
			color.a = 0.23
		lane_arcs.append([points, color])
	info = [[Text.t("选择驶入车道"), CYAN]] if _src_seg == 0 else [[Text.t("点击驶出车道切换连线"), GREEN]]


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, _pressed: bool) -> void:
	if selected == 0:
		var hit: Vector2i = snapper.pick(origin, dir, mouse)
		markers = [[net.nodes[hit.y].pos, "placed"]] if hit.x == 0 and net.nodes.has(hit.y) else []


func release(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	var best := 16.0
	var choice := -1
	for idx: int in lane_dots.size():
		var pos: Vector3 = lane_dots[idx][0]
		if snapper.cam.is_position_behind(pos):
			continue
		var distance: float = snapper.cam.unproject_position(pos).distance_to(mouse)
		if distance < best or (is_equal_approx(distance, best) and _src_seg != 0 and _cuts[idx].z == 0):
			choice = idx
			best = distance
	if choice >= 0:
		var cut := _cuts[choice]
		if cut.z == 1:
			_src_seg = cut.x
			_src_lane = cut.y
		elif _src_seg != 0:
			_toggle_link(cut.x, cut.y)
	else:
		var hit: Vector2i = snapper.pick(origin, dir, mouse)
		if hit.x != 0 or not net.nodes.has(hit.y):
			return
		selected = hit.y
		_clear_source()
	refresh()
	selection_changed.emit()


func secondary(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> bool:
	if _src_seg != 0:
		_clear_source()
	elif selected != 0:
		selected = 0
	else:
		return false
	refresh()
	selection_changed.emit()
	return true


func _apply(changes: Dictionary) -> bool:
	if not net.nodes.has(selected):
		return false
	net.begin(Text.t("车道"))
	for key: String in changes:
		net.set_node_override(selected, key, changes[key])
	var changed: bool = net.commit()
	refresh()
	selection_changed.emit()
	return changed


func _toggle_link(sid: int, lane: int) -> void:
	var links: Array = []
	var removed := false
	for item in net.nodes[selected].overrides.get("lane_links", []):
		if not item is Array or item.size() != 4:
			continue
		if item[0] == _src_seg and item[1] == _src_lane and item[2] == sid and item[3] == lane:
			removed = true
		elif Vector3i(item[0], item[1], 1) in _cuts and Vector3i(item[2], item[3], 0) in _cuts:
			links.append(item)
	if not removed:
		links.append([float(_src_seg), float(_src_lane), float(sid), float(lane)])
	_apply({"lane_links": null if links.is_empty() else links})


func _cycle(group: String, key: String, values: Array) -> bool:
	if not net.nodes.has(selected):
		return false
	var raw = net.nodes[selected].overrides.get(group, {})
	var options: Dictionary = raw.duplicate(true) if raw is Dictionary else {}
	var idx := (values.find(options.get(key, values[0])) + 1) % values.size()
	if idx == 0:
		options.erase(key)
	else:
		options[key] = values[idx]
	return _apply({group: null if options.is_empty() else options})


func cycle_control() -> bool:
	return _cycle("traffic", "control", ["auto", "yield", "lights"])


func cycle_priority() -> bool:
	if not net.nodes.has(selected):
		return false
	var arms := Lanes.cycle_yield_priority(net, selected)
	if arms.is_empty():
		return false
	var raw = net.nodes[selected].overrides.get("traffic", {})
	var traffic: Dictionary = raw.duplicate(true) if raw is Dictionary else {}
	traffic.control = "yield"
	traffic.yield_segs = arms
	return _apply({"traffic": traffic})


func toggle_guides() -> bool:
	return _cycle("imt", "guide_lines", [false, true])


func cycle_crosswalks() -> bool:
	return _cycle("imt", "crosswalks", ["auto", "all", "none"])


func cycle_filler() -> bool:
	return _cycle("imt", "filler", ["none", "chevron", "solid"])


func clear_lane_links() -> bool:
	_clear_source()
	return _apply({"lane_links": null})


func reset_lane_node() -> bool:
	_clear_source()
	return _apply({"lane_links": null, "traffic": null, "imt": null})
