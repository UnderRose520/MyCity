extends "res://road/tools/tool.gd"
## 画路工具：直线、曲线、自由曲线、连续画、标高。见 docs/road/04 §3。

const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
const Validator = preload("res://road/build/validator.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")

const RED := Color("ff6b5e")
const YELLOW := Color("ffd166")
const WHITE := Color("f4f6f8")

signal built(plan)

var mode := Plan.Mode.STRAIGHT
var profile: StringName = &"road_small"
var elev_mode: StringName = &"auto"
var elevation := 0.0
var step := Tuning.ELEVATION_STEP_DEFAULT
var anarchy := false
var parallel := false
var parallel_gap := Tuning.PARALLEL_GAP_DEFAULT
var parallel_reverse := true
var parallel_dy := 0.0
## 已放的点：[起点] 或 [起点, 折点]
var points: Array = []
var start_dir := Vector3.ZERO
var companion_start: Anchor
var hover: Anchor
var plan: Plan
var _building := false
var _last := [Vector3.ZERO, Vector3.FORWARD, Vector2.ZERO]


func deactivate() -> void:
	points = []
	start_dir = Vector3.ZERO
	companion_start = null
	hover = null
	plan = null
	super.deactivate()


func _straight_phase() -> bool:
	return mode == Plan.Mode.STRAIGHT or (mode == Plan.Mode.CURVE and points.size() == 1)


func _start_dir() -> Vector3:
	if start_dir.length_squared() > 1e-8:
		return start_dir
	if not points.is_empty():
		var s: Anchor = points[0]
		if s.kind == Anchor.Kind.NODE and net.nodes.has(s.node) and net.nodes[s.node].segments.size() == 1:
			return -net.end_dir(net.nodes[s.node].segments[0], s.node)
		if s.kind == Anchor.Kind.SEGMENT:
			return Vector3.ZERO
	return Vector3.ZERO


func make_plan(end: Anchor) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.elev_mode = elev_mode
	p.anarchy = anarchy
	p.parallel = parallel
	p.parallel_gap = parallel_gap
	p.parallel_reverse = parallel_reverse
	p.parallel_dy = parallel_dy
	p.companion_start = companion_start
	p.start = points[0]
	p.end = end
	if mode == Plan.Mode.CURVE and points.size() == 2:
		p.mode = Plan.Mode.CURVE
		p.elbow = points[1].pos
		p.has_elbow = true
	elif mode == Plan.Mode.FREEFORM:
		p.mode = Plan.Mode.FREEFORM
		p.start_dir = _start_dir()
	return p


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, _pressed: bool) -> void:
	_last = [origin, dir, mouse]
	var pivot: Anchor = null
	var ref_dir := Vector3.ZERO
	var straight := _straight_phase()
	var equal_len := 0.0
	if mode == Plan.Mode.CURVE and points.size() == 2:
		pivot = points[1]
		var leg := Vector3(points[1].pos.x - points[0].pos.x, 0.0, points[1].pos.z - points[0].pos.z)
		equal_len = leg.length()
		if equal_len > 1e-4:
			ref_dir = leg / equal_len
		straight = true
	elif not points.is_empty():
		pivot = points[0]
		ref_dir = _start_dir()
	hover = snapper.snap(origin, dir, mouse, elevation, pivot, ref_dir, straight, equal_len)
	markers = []
	guides = []
	if hover == null:
		view.clear_ghost()
		info = []
		return
	markers.append([hover.pos, hover.hint])
	guides = hover.guides.duplicate()
	for p in points:
		markers.append([p.pos, "placed"])
	if points.is_empty():
		view.clear_ghost()
		plan = null
		_info_idle()
		return
	if mode == Plan.Mode.CURVE and points.size() == 1:
		# CS-011 曲线第一步：只画起点到折点的切线虚线，不生成误导性的直路幽灵或折点重叠报错
		view.clear_ghost()
		plan = null
		guides.append([points[0].pos, hover.pos])
		_info_curve_elbow()
		return
	if mode == Plan.Mode.CURVE and points.size() == 2:
		guides.append([points[0].pos, points[1].pos])
		guides.append([points[1].pos, hover.pos])
	plan = make_plan(hover)
	Planner.preview(net, plan, _ghost)
	_info_plan()


## 幽灵只画新路段及其两端节点（含拆分后的路口形状）。见 04 CS-042。
func _ghost(p: Plan) -> void:
	var nodes := {}
	for sid in p.new_segments:
		nodes[net.segments[sid].a] = true
		nodes[net.segments[sid].b] = true
	view.show_ghost(PackedInt32Array(nodes.keys()), p.new_segments, p.ok)


func refresh() -> void:
	pointer(_last[0], _last[1], _last[2], false)


func release(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	pointer(origin, dir, mouse, false)
	if hover == null:
		return
	if points.is_empty():
		points = [hover.copy()]
		start_dir = Vector3.ZERO
		companion_start = null
		refresh()
		return
	if mode == Plan.Mode.CURVE and points.size() == 1:
		if hover.same_place(points[0]):
			return
		var elbow := hover.copy()
		points.append(elbow)
		refresh()
		return
	var built_plan := make_plan(hover)
	plan = built_plan
	_building = true
	var ok := Planner.build(net, built_plan, Text.t("画路"))
	_building = false
	if ok:
		var a := Anchor.new()
		a.kind = Anchor.Kind.NODE
		a.node = built_plan.end_node
		a.pos = net.nodes[built_plan.end_node].pos
		points = [a]
		start_dir = built_plan.end_dir
		if built_plan.parallel and built_plan.companion_end_node != 0 and net.nodes.has(built_plan.companion_end_node):
			var ca := Anchor.new()
			ca.kind = Anchor.Kind.NODE
			ca.node = built_plan.companion_end_node
			ca.pos = net.nodes[built_plan.companion_end_node].pos
			companion_start = ca
		else:
			companion_start = null
		built.emit(built_plan)
	refresh()


func secondary(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> bool:
	if points.is_empty():
		return false
	points.pop_back()
	if points.is_empty():
		start_dir = Vector3.ZERO
		companion_start = null
		view.clear_ghost()
	refresh()
	return true


func change_elevation(direction: int) -> void:
	elevation = clampf(snappedf(elevation + direction * step, 0.01), Tuning.ELEVATION_MIN, Tuning.ELEVATION_MAX)
	refresh()


func _fmt_len(m: float) -> String:
	return "%.1f m · %.1f u" % [m, m / Tuning.UNIT]


const MODE_LABELS := {
	&"auto": "自动",
	&"ground": "地面",
	&"elevated": "高架",
	&"bridge": "桥梁",
	&"slope": "坡道",
	&"tunnel": "隧道",
}


func _info_idle() -> void:
	var line := "%s %.0f m · %s" % [Text.t("标高"), elevation, Text.t(MODE_LABELS.get(elev_mode, "自动"))]
	if parallel:
		line += " · " + Text.t("平行")
	info = [[line, WHITE]]
	if hover != null and hover.hint != "":
		info.append([Text.t({"node": "吸附节点", "segment": "吸附道路", "angle": "角度吸附", "length": "长度吸附", "equal": "等长圆弧", "guide": "导向线", "guide2": "导向线交点"}.get(hover.hint, "")), WHITE])


func _info_curve_elbow() -> void:
	var a: Vector3 = points[0].pos
	var b: Vector3 = hover.pos
	var span := Vector3(b.x - a.x, 0.0, b.z - a.z)
	var leg_len := span.length()
	info = [[Text.t("点选折点 · 再点终点"), Color("6fd3ff")]]
	info.append([_fmt_len(leg_len), WHITE])
	if leg_len > 0.1 and points[0].kind == Anchor.Kind.NODE and net.nodes.has(points[0].node):
		var d0 := span / leg_len
		var min_ang := -1.0
		for sid in net.nodes[points[0].node].segments:
			var ang := rad_to_deg(acos(clampf(d0.dot(net.end_dir(sid, points[0].node)), -1.0, 1.0)))
			min_ang = ang if min_ang < 0.0 else minf(min_ang, ang)
		if min_ang >= 0.0:
			info.append([Text.t("角度") + " %.0f°" % min_ang, WHITE])
	var h := b.y - Terrain.height_at(b)
	info.append([Text.t("标高") + " %.0f m" % h, WHITE])


func _info_plan() -> void:
	info = []
	for code in plan.errors:
		info.append([Validator.message(code), RED])
	for code in plan.warnings:
		info.append([Validator.message(code) + " · " + Text.t("无政府"), YELLOW])
	info.append([_fmt_len(plan.length), WHITE])
	if hover != null and hover.hint == "equal":
		info.append([Text.t("等长圆弧"), Color("8ef0a8")])
	if plan.start_angle >= 0.0:
		info.append([Text.t("角度") + " %.0f°" % plan.start_angle, WHITE])
	var h := plan.p3.y - Terrain.height_at(plan.p3)
	info.append([Text.t("坡度") + " %.1f%%" % (plan.max_grade * 100.0) + "   " + Text.t("标高") + " %.0f m" % h, WHITE])
