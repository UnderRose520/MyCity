extends Control
## 屏幕叠加：吸附标记、导向线（近平面裁切）、三维标高投影线、光标信息框。见 docs/road/04 §3.4。

const Terrain = preload("res://road/core/terrain.gd")

var cam: Camera3D
var tool
var toolbar
var cursor := Vector2.ZERO
var touch := false
var toast := ""
var _toast_until := 0


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func show_toast(text: String) -> void:
	toast = text
	_toast_until = Time.get_ticks_msec() + 1800
	queue_redraw()


func _process(_delta: float) -> void:
	if toast != "" and Time.get_ticks_msec() > _toast_until:
		toast = ""
		queue_redraw()


func _draw() -> void:
	var font := get_theme_default_font()
	if tool != null and cam != null:
		_draw_lanes()
		if tool.marquee.has_area():
			draw_rect(tool.marquee, Color(0.35, 0.78, 1.0, 0.16), true)
			draw_rect(tool.marquee, Color(0.45, 0.85, 1.0, 0.9), false, 1.5)
		for g in tool.guides:
			var seg := _project_segment(g[0], g[1])
			if seg.size() == 2:
				_dashed(seg[0], seg[1], Color(1, 1, 1, 0.85))
		for m in tool.markers:
			var p: Vector3 = m[0]
			var gy := Terrain.height_at(p)
			if absf(p.y - gy) > 0.5:
				var gp := Vector3(p.x, gy, p.z)
				var drop := _project_segment(p, gp)
				if drop.size() == 2:
					var dc := Color("6fd3ff") if p.y > gy else Color("58b4d1")
					dc.a = 0.75
					_dashed(drop[0], drop[1], dc)
				if not cam.is_position_behind(gp):
					var gs := cam.unproject_position(gp)
					draw_arc(gs, 5.0, 0.0, TAU, 16, Color(0, 0, 0, 0.45), 3.0)
					draw_arc(gs, 5.0, 0.0, TAU, 16, Color(0.55, 0.88, 1.0, 0.85), 1.5)
					draw_line(gs - Vector2(7, 0), gs + Vector2(7, 0), Color(0.55, 0.88, 1.0, 0.7), 1.2)
					draw_line(gs - Vector2(0, 7), gs + Vector2(0, 7), Color(0.55, 0.88, 1.0, 0.7), 1.2)
			if cam.is_position_behind(p):
				continue
			var s := cam.unproject_position(p)
			if m[1] == "handle":
				var r := 7.5
				var pts := PackedVector2Array([
					s + Vector2(0, -r), s + Vector2(r, 0), s + Vector2(0, r), s + Vector2(-r, 0), s + Vector2(0, -r),
				])
				draw_colored_polygon(pts.slice(0, 4), Color(1.0, 0.65, 0.2, 0.9))
				draw_polyline(pts, Color(0.08, 0.1, 0.12, 0.95), 2.0)
				continue
			var color := Color("6fd3ff")
			match m[1]:
				"invalid":
					color = Color("ff6b5e")
				"center":
					color = Color("ffd166")
					draw_string(font, s + Vector2(10, -10), "C", HORIZONTAL_ALIGNMENT_LEFT, -1, 17, color)
				"junction":
					draw_arc(s, 14.0, 0.0, TAU, 32, Color("ffd166"), 3.0, true)
					continue
				"node":
					color = Color("ffe066")
				"segment":
					color = Color("9cff8f")
				"equal":
					color = Color("8ef0a8")
				"placed":
					color = Color("ffffff")
			draw_arc(s, 9.0, 0.0, TAU, 24, Color(0, 0, 0, 0.5), 4.0)
			draw_arc(s, 9.0, 0.0, TAU, 24, color, 2.0)
			draw_circle(s, 2.5, color)
		if not tool.info.is_empty():
			var at := cursor + (Vector2(18, -96) if touch else Vector2(20, 20))
			var lines: Array = tool.info
			var w := 0.0
			for l in lines:
				w = maxf(w, font.get_string_size(l[0], HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x)
			var box := Rect2(at, Vector2(w + 16, lines.size() * 20 + 10))
			var bottom := size.y
			if toolbar != null and is_instance_valid(toolbar):
				bottom = minf(bottom, toolbar.blocking_rect().position.y)
			box.position = box.position.clamp(Vector2.ZERO, Vector2(size.x, bottom) - box.size)
			draw_rect(box, Color(0.08, 0.1, 0.12, 0.86))
			for i in lines.size():
				draw_string(font, box.position + Vector2(8, 22 + i * 20), lines[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, 15, lines[i][1])
	if toast != "":
		var tw := font.get_string_size(toast, HORIZONTAL_ALIGNMENT_LEFT, -1, 17).x
		var r := Rect2(Vector2(size.x * 0.5 - tw * 0.5 - 14, 48), Vector2(tw + 28, 34))
		draw_rect(r, Color(0.08, 0.1, 0.12, 0.88))
		draw_string(font, r.position + Vector2(14, 23), toast, HORIZONTAL_ALIGNMENT_LEFT, -1, 17, Color.WHITE)


func _draw_lanes() -> void:
	for arc: Array in tool.lane_arcs:
		var points: PackedVector3Array = arc[0]
		var color: Color = arc[1]
		for idx: int in range(1, points.size()):
			var line := _project_segment(points[idx - 1], points[idx])
			if line.size() != 2:
				continue
			draw_line(line[0], line[1], color, 2.5, true)
			if idx == floori(points.size() * 0.76):
				var direction: Vector2 = (line[1] - line[0]).normalized()
				var side := direction.orthogonal() * 4.5
				var base: Vector2 = line[1] - direction * 5.0
				if not direction.is_zero_approx():
					draw_colored_polygon(PackedVector2Array([base + side, base - side, base + direction * 10.0]), color)
	for dot: Array in tool.lane_dots:
		if cam.is_position_behind(dot[0]):
			continue
		var center := cam.unproject_position(dot[0])
		draw_circle(center, 7.0, dot[1], true, -1.0, true)
		draw_arc(center, 7.0, 0.0, TAU, 24, Color("14232e"), 1.8, true)
		if dot[2]:
			draw_arc(center, 10.0, 0.0, TAU, 32, Color.WHITE, 2.0, true)


func _project_segment(a: Vector3, b: Vector3) -> Array:
	var inv := cam.global_transform.affine_inverse()
	var la := inv * a
	var lb := inv * b
	var z_near := -(cam.near + 0.1)
	if la.z > z_near and lb.z > z_near:
		return []
	var wa := a
	var wb := b
	if la.z > z_near:
		var t := (z_near - la.z) / (lb.z - la.z)
		wa = a.lerp(b, t)
	elif lb.z > z_near:
		var t := (z_near - lb.z) / (la.z - lb.z)
		wb = b.lerp(a, t)
	return [cam.unproject_position(wa), cam.unproject_position(wb)]


func _dashed(a: Vector2, b: Vector2, color: Color) -> void:
	var length := a.distance_to(b)
	if length < 1.0:
		return
	var d := (b - a) / length
	var s := 0.0
	while s < length:
		draw_line(a + d * s, a + d * minf(s + 8.0, length), color, 1.5)
		s += 14.0
