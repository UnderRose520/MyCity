extends Control
## 屏幕叠加：吸附标记、导向线、光标信息框。见 docs/road/04 §3.4。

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
		for g in tool.guides:
			if cam.is_position_behind(g[0]) or cam.is_position_behind(g[1]):
				continue
			_dashed(cam.unproject_position(g[0]), cam.unproject_position(g[1]), Color(1, 1, 1, 0.85))
		for m in tool.markers:
			var p: Vector3 = m[0]
			if cam.is_position_behind(p):
				continue
			var s := cam.unproject_position(p)
			var color := Color("6fd3ff")
			match m[1]:
				"node":
					color = Color("ffe066")
				"segment":
					color = Color("9cff8f")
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


func _dashed(a: Vector2, b: Vector2, color: Color) -> void:
	var length := a.distance_to(b)
	if length < 1.0:
		return
	var d := (b - a) / length
	var s := 0.0
	while s < length:
		draw_line(a + d * s, a + d * minf(s + 8.0, length), color, 1.5)
		s += 14.0
