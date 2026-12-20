extends "res://road/tools/tool.gd"
## 一键环岛工具：空地建环，或悬停已有路口节点改建为环岛。见 docs/road/04 §3.8（E-06）。

const Roundabout = preload("res://road/build/roundabout.gd")
const Validator = preload("res://road/build/validator.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")

const RED := Color("ff6b5e")
const YELLOW := Color("ffd166")
const WHITE := Color("f4f6f8")

signal built(plan)

var profile: StringName = &"oneway_small"
var elev_mode: StringName = &"auto"
var elevation := 0.0
var step := Tuning.ELEVATION_STEP_DEFAULT
var radius := Tuning.ROUNDABOUT_DEFAULT
var anarchy := false
var spec: Roundabout.Spec
var plan
var _last := [Vector3.ZERO, Vector3.DOWN, Vector2.ZERO]


func deactivate() -> void:
	spec = null
	plan = null
	super.deactivate()


func _make_spec(origin: Vector3, dir: Vector3, mouse: Vector2) -> Roundabout.Spec:
	var s := Roundabout.Spec.new()
	s.profile = profile
	s.elev_mode = elev_mode
	s.radius = radius
	s.anarchy = anarchy
	var out := {}
	var hit: Vector2i = snapper.pick(origin, dir, mouse, out)
	if hit.x == 0 and net.nodes.has(hit.y) and net.nodes[hit.y].segments.size() >= 2:
		s.target_node = hit.y
		s.center = net.nodes[hit.y].pos
		return s
	if absf(dir.y) < 1e-6:
		return null
	var t := (elevation - origin.y) / dir.y
	if t <= 0.0:
		return null
	var p := origin + dir * t
	p.y = Terrain.height_at(p) + elevation
	s.center = p
	return s


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, _pressed: bool) -> void:
	_last = [origin, dir, mouse]
	spec = _make_spec(origin, dir, mouse)
	markers = []
	guides = []
	if spec == null:
		view.clear_ghost()
		info = []
		return
	markers.append([spec.center, "node" if spec.target_node != 0 else "placed"])
	plan = Roundabout.preview(net, spec, _ghost)
	_update_info()


func _ghost(p) -> void:
	var ns := {}
	for sid in p.new_segments:
		if net.segments.has(sid):
			ns[net.segments[sid].a] = true
			ns[net.segments[sid].b] = true
	view.show_ghost(PackedInt32Array(ns.keys()), p.new_segments, p.ok)


func refresh() -> void:
	pointer(_last[0], _last[1], _last[2], false)


func release(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	pointer(origin, dir, mouse, false)
	if spec == null:
		return
	plan = Roundabout.build(net, spec, Text.t("环岛"))
	if plan.ok:
		built.emit(plan)
	refresh()


func change_radius(direction: int) -> void:
	radius = clampf(snappedf(radius + direction * Tuning.ROUNDABOUT_STEP, 0.1), Tuning.ROUNDABOUT_MIN, Tuning.ROUNDABOUT_MAX)
	refresh()


func change_elevation(direction: int) -> void:
	elevation = clampf(snappedf(elevation + direction * step, 0.01), Tuning.ELEVATION_MIN, Tuning.ELEVATION_MAX)
	refresh()


func _update_info() -> void:
	info = []
	for code in plan.errors:
		info.append([Validator.message(code), RED])
	for code in plan.warnings:
		info.append([Validator.message(code) + " · " + Text.t("无政府"), YELLOW])
	info.append([Text.t("改造路口为环岛") if spec.target_node != 0 else Text.t("空地建环岛"), WHITE])
	var h := spec.center.y - Terrain.height_at(spec.center)
	info.append(["%s %.0f m   %s %.0f m" % [Text.t("半径"), radius, Text.t("标高"), h], WHITE])
