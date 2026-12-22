extends Node3D
## 新道路引擎入口：组装路网、表现、工具、镜头与界面，并路由键鼠/触控输入。
## 见 docs/road/01、docs/road/04。

const Network = preload("res://road/core/network.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")
const Lang = preload("res://core/i18n.gd")
const NetView = preload("res://road/view/net_view.gd")
const Snapper = preload("res://road/tools/snapper.gd")
const RoadTool = preload("res://road/tools/road_tool.gd")
const RoundaboutTool = preload("res://road/tools/roundabout_tool.gd")
const MoveTool = preload("res://road/tools/move_tool.gd")
const NodeTool = preload("res://road/tools/node_tool.gd")
const LaneTool = preload("res://road/tools/lane_tool.gd")
const Traffic = preload("res://road/sim/traffic.gd")
const TrafficView = preload("res://road/view/traffic_view.gd")
const TemplateTool = preload("res://road/tools/template_tool.gd")
const UpgradeTool = preload("res://road/tools/upgrade_tool.gd")
const BulldozeTool = preload("res://road/tools/bulldoze_tool.gd")
const Template = preload("res://road/build/template.gd")
const MoveOps = preload("res://road/build/move_ops.gd")
const Mesher = preload("res://road/view/mesher.gd")
const NetSegment = preload("res://road/core/net_segment.gd")
const CameraRig = preload("res://road/app/camera_rig.gd")
const Toolbar = preload("res://road/app/toolbar.gd")
const Overlay = preload("res://road/app/overlay.gd")

const SAVE_DIR := "user://road_plans"
const QUICK_SAVE := "user://road_plans/quick.json"

var net := Network.new()
var traffic := Traffic.new()
var traffic_view := TrafficView.new()
var view := NetView.new()
var rig := CameraRig.new()
var ui_layer := CanvasLayer.new()
var toolbar: Control
var overlay := Overlay.new()
var snapper: Snapper
var tools: Dictionary = {}
var current = null
var current_name := ""

var _mouse_down := false
var _orbit := false
var _pan := false
var _touches: Dictionary = {}
var _multi := false
var _ground: MeshInstance3D
var _mat_ground: ShaderMaterial
var _mat_ground_under: ShaderMaterial
var _underground_forced := false


func _ready() -> void:
	Lang.init()
	_setup_scaling()
	_build_world()
	add_child(rig)
	rig.view_changed.connect(overlay.queue_redraw)
	view.name = "NetView"
	add_child(view)
	view.bind(net)
	traffic.bind(net)
	add_child(traffic_view)
	traffic_view.bind(net, traffic)
	snapper = Snapper.new(net, rig.cam)
	var road := RoadTool.new()
	var roundabout := RoundaboutTool.new()
	var move := MoveTool.new()
	var node_ctrl := NodeTool.new()
	var tpl := TemplateTool.new()
	var upgrade := UpgradeTool.new()
	var bulldoze := BulldozeTool.new()
	for pair in [
		["road", road],
		["roundabout", roundabout],
		["move", move],
		["node", node_ctrl],
		["lane", LaneTool.new()],
		["template", tpl],
		["upgrade", upgrade],
		["bulldoze", bulldoze],
	]:
		pair[1].setup(net, view, snapper)
		tools[pair[0]] = pair[1]
	move.status_changed.connect(_sync_ui)
	node_ctrl.selection_changed.connect(_sync_ui)
	tools.lane.selection_changed.connect(_sync_ui)
	net.changed.connect(_on_net_changed)
	net.history_changed.connect(_on_history)
	add_child(ui_layer)
	_build_ui()
	set_tool("road")
	set_profile(&"road_small")
	set_mode(0)
	get_window().title = Text.t("道路工坊（新引擎）")
	overlay.show_toast(Text.t("左键放点 · 右键撤点 · PgUp/PgDn 标高 · WASD/QE/RF 镜头 · 滚轮缩放"))


## 界面按物理尺寸缩放，而不是把 1440×900 的布局整体缩小：手机上按钮保持约 48 dp。
## 见 docs/road/04 §7。
func _setup_scaling() -> void:
	if DisplayServer.get_name() == "headless":
		return   # 无头测试保留工程默认的 1440×900 画布
	var win := get_window()
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	var factor := 1.0
	if OS.has_feature("mobile"):
		factor = clampf(DisplayServer.screen_get_dpi() / 160.0, 1.0, 3.5)
	else:
		factor = clampf(DisplayServer.screen_get_scale(), 1.0, 3.0)
	win.content_scale_factor = factor


func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color("a9c8d6")
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("d4e4f2")
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.fog_enabled = true
	env.fog_light_color = Color("b9d2de")
	env.fog_density = 0.00018
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.light_color = Color("fff1d8")
	sun.light_energy = 1.1
	sun.rotation_degrees = Vector3(-52, -35, 0)
	sun.shadow_enabled = true
	sun.shadow_bias = 0.125
	sun.shadow_normal_bias = 1.8
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
	sun.directional_shadow_max_distance = 1500.0
	add_child(sun)
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var plane := PlaneMesh.new()
	plane.size = Vector2(16000, 16000)
	ground.mesh = plane
	var shader := Shader.new()
	shader.code = """
shader_type spatial;
render_mode cull_disabled;
uniform int u_cut_count = 0;
uniform vec4 u_cut_pos[32];
uniform vec4 u_cut_size[32];
varying vec3 world;
void vertex() { world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
float grid(vec2 p, float cell, float width) {
	vec2 g = abs(fract(p / cell - 0.5) - 0.5) * cell;
	vec2 fw = fwidth(p) * width;
	vec2 l = 1.0 - smoothstep(vec2(0.0), fw, g);
	return max(l.x, l.y);
}
void fragment() {
	for (int i = 0; i < u_cut_count; i++) {
		vec2 rel = world.xz - u_cut_pos[i].xy;
		vec2 fwd = u_cut_pos[i].zw;
		vec2 right = vec2(-fwd.y, fwd.x);
		if (abs(dot(rel, fwd)) <= u_cut_size[i].x && abs(dot(rel, right)) <= u_cut_size[i].y) {
			discard;
		}
	}
	vec3 grass = vec3(0.42, 0.52, 0.33);
	float n = fract(sin(dot(floor(world.xz / 24.0), vec2(12.9898, 78.233))) * 43758.5453);
	grass *= 0.94 + 0.08 * n;
	float g8 = grid(world.xz, 8.0, 1.0) * 0.10;
	float g64 = grid(world.xz, 64.0, 1.5) * 0.18;
	vec3 c = mix(grass, vec3(0.62, 0.68, 0.55), max(g8, g64));
	ALBEDO = pow(c, vec3(2.2));
	ROUGHNESS = 1.0;
}
"""
	_mat_ground = ShaderMaterial.new()
	_mat_ground.shader = shader
	var under_shader := Shader.new()
	under_shader.code = """
shader_type spatial;
render_mode cull_disabled, depth_draw_never;
varying vec3 world;
void vertex() { world = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
float grid(vec2 p, float cell, float width) {
	vec2 g = abs(fract(p / cell - 0.5) - 0.5) * cell;
	vec2 fw = fwidth(p) * width;
	vec2 l = 1.0 - smoothstep(vec2(0.0), fw, g);
	return max(l.x, l.y);
}
void fragment() {
	float g8 = grid(world.xz, 8.0, 1.0) * 0.16;
	float g64 = grid(world.xz, 64.0, 1.6) * 0.30;
	ALBEDO = mix(vec3(0.14, 0.22, 0.28), vec3(0.45, 0.72, 0.85), max(g8, g64));
	ALPHA = 0.28;
	ROUGHNESS = 1.0;
}
"""
	_mat_ground_under = ShaderMaterial.new()
	_mat_ground_under.shader = under_shader
	ground.material_override = _mat_ground
	ground.position.y = -0.02
	_ground = ground
	add_child(ground)


func _build_ui() -> void:
	if toolbar != null:
		toolbar.queue_free()
	toolbar = Toolbar.new()
	toolbar.name = "Toolbar"
	ui_layer.add_child(toolbar)
	if overlay.get_parent() == null:
		ui_layer.add_child(overlay)
	overlay.cam = rig.cam
	overlay.toolbar = toolbar
	toolbar.tool_selected.connect(set_tool)
	toolbar.profile_selected.connect(set_profile)
	toolbar.mode_selected.connect(set_mode)
	toolbar.elev_mode_selected.connect(set_elev_mode)
	toolbar.toggled_option.connect(_on_option)
	toolbar.parallel_gap_selected.connect(_on_parallel_gap)
	toolbar.elevation_step.connect(_on_elevation_step)
	toolbar.step_selected.connect(_on_step_selected)
	toolbar.radius_step.connect(_on_radius_step)
	toolbar.move_action.connect(_on_move_action)
	toolbar.node_action.connect(_on_node_action)
	toolbar.lane_action.connect(_on_lane_action)
	toolbar.template_selected.connect(_on_template_selected)
	toolbar.template_action.connect(_on_template_action)
	toolbar.action.connect(do_action)
	ui_layer.move_child(overlay, 0)
	_refresh_templates()
	_sync_ui()


func _refresh_templates() -> void:
	if toolbar == null:
		return
	toolbar.set_templates(Template.list_all(), tools.template.template_id)


func _on_net_changed(_dn: PackedInt32Array, _ds: PackedInt32Array) -> void:
	if tools.has("move") and tools.move._dragging_edit:
		return
	_update_cutouts()


func _update_cutouts() -> void:
	if _mat_ground == null:
		return
	var cuts := Mesher.collect_cutouts(net, 32)
	var pos_arr: Array[Vector4] = cuts[0]
	var size_arr: Array[Vector4] = cuts[1]
	_mat_ground.set_shader_parameter("u_cut_count", pos_arr.size())
	if not pos_arr.is_empty():
		var p_pad := PackedVector4Array()
		var s_pad := PackedVector4Array()
		p_pad.resize(32)
		s_pad.resize(32)
		for i in pos_arr.size():
			p_pad[i] = pos_arr[i]
			s_pad[i] = size_arr[i]
		_mat_ground.set_shader_parameter("u_cut_pos", p_pad)
		_mat_ground.set_shader_parameter("u_cut_size", s_pad)


func _sync_ui() -> void:
	if toolbar == null:
		return
	toolbar.set_tool_context(current_name)
	if current_name == "":
		toolbar.clear_group("tool")
	else:
		toolbar.select("tool_" + current_name)
	var active_prof: StringName = tools.roundabout.profile if current_name == "roundabout" else tools.road.profile
	toolbar.select("profile_" + String(active_prof))
	toolbar.select(["mode_straight", "mode_curve", "mode_free", "mode_complex", "mode_arc"][tools.road.mode])
	var active_elev: float = tools.road.elevation
	if current_name == "roundabout":
		active_elev = tools.roundabout.elevation
	elif current_name == "template":
		active_elev = tools.template.elevation
	elif current_name == "move":
		var mt = tools.move
		if mt.state == mt.State.PASTE:
			active_elev = mt.paste_dy
		elif mt.has_selection():
			active_elev = MoveOps.centroid(net, mt.selected_nodes_all()).y
		else:
			active_elev = 0.0
	toolbar.set_elevation(active_elev)
	toolbar.set_radius(tools.roundabout.radius)
	var nt = tools.node
	var has_n: bool = nt.selected != 0 and net.nodes.has(nt.selected)
	toolbar.set_node_status(has_n, nt.current_offset(), nt.current_corner(), nt.current_align(), nt.current_type(), nt.current_flat())
	toolbar.set_history(net.can_undo(), net.can_redo())
	var nid: int = tools.lane.selected
	toolbar.set_lane_status(net.nodes.has(nid), net.nodes[nid].overrides if net.nodes.has(nid) else {})
	toolbar.buttons.opt_traffic.set_pressed_no_signal(traffic.enabled)
	toolbar.buttons.opt_heat.set_pressed_no_signal(traffic_view.show_congestion)
	toolbar.buttons.opt_anarchy.set_pressed_no_signal(tools.road.anarchy)
	toolbar.buttons.opt_snap.set_pressed_no_signal(snapper.snapping)
	for option in snapper.options:
		var toggle: Button = toolbar.buttons["snap_" + option]
		toggle.set_pressed_no_signal(snapper.options[option])
		toggle.disabled = option != "geometry" and not snapper.snapping
	toolbar.buttons.opt_parallel.set_pressed_no_signal(tools.road.parallel)
	var gap_idx := Tuning.PARALLEL_GAPS.find(tools.road.parallel_gap)
	if gap_idx >= 0:
		toolbar.buttons.opt_gap.select(gap_idx)
	var step_idx := Tuning.ELEVATION_STEPS.find(tools.road.step)
	if step_idx >= 0:
		toolbar.buttons.elev_step.select(step_idx)
	var em_idx := NetSegment.MODES.find(tools.road.elev_mode)
	if em_idx >= 0:
		toolbar.buttons.elev_mode.select(em_idx)
	_update_underground(active_elev)


func _update_underground(elev: float) -> void:
	var tunnel_tool: bool = current_name in ["road", "roundabout", "upgrade", ""] and tools.road.elev_mode == &"tunnel"
	var under: bool = _underground_forced or elev < -0.01 or tunnel_tool
	if snapper != null:
		snapper.underground = under
	if _ground == null:
		return
	_ground.material_override = _mat_ground_under if under else _mat_ground


# ---------------------------------------------------------------- 命令

func set_tool(name: String) -> void:
	if current != null:
		current.deactivate()
	current_name = name
	current = tools.get(name)
	overlay.tool = current
	if current != null:
		current.activate()
	_sync_ui()
	overlay.queue_redraw()


func set_profile(id: StringName) -> void:
	if current_name == "roundabout":
		tools.roundabout.profile = id
	else:
		tools.road.profile = id
		tools.upgrade.profile = id
	if current_name in ["bulldoze", "move", "node", "lane", "template", ""]:
		set_tool("road")
	elif current != null:
		current.refresh()
	_sync_ui()


func set_mode(mode: int) -> void:
	tools.road.mode = mode
	tools.road.points = tools.road.points.slice(0, 1)
	if current_name != "road":
		set_tool("road")
	tools.road.refresh()
	_sync_ui()


func set_elev_mode(mode: StringName) -> void:
	tools.road.elev_mode = mode
	tools.roundabout.elev_mode = mode
	tools.upgrade.elev_mode = mode
	if current != null:
		current.refresh()
	_sync_ui()


func _on_elevation_step(direction: int) -> void:
	if current_name == "roundabout":
		tools.roundabout.change_elevation(direction)
	elif current_name == "move":
		tools.move.change_elevation(direction)
	elif current_name == "template":
		tools.template.change_elevation(direction)
	else:
		tools.road.change_elevation(direction)
		tools.roundabout.elevation = tools.road.elevation
		tools.template.elevation = tools.road.elevation
	_sync_ui()


func _on_step_selected(s: float) -> void:
	tools.road.step = s
	tools.roundabout.step = s
	tools.move.step = s
	tools.template.step = s


func _on_radius_step(direction: int) -> void:
	tools.roundabout.change_radius(direction)
	_sync_ui()


func _on_move_action(name: String) -> void:
	var m = tools.move
	match name:
		"rot_l":
			m.rotate_selection(-1)
		"rot_r":
			m.rotate_selection(1)
		"align_height":
			m.start_align_height()
		"align_slope":
			if not m.align_slope_selection():
				overlay.show_toast(Text.t("无可顺坡链"))
		"copy":
			if m.copy_selection():
				overlay.show_toast(Text.t("已复制"))
		"paste":
			m.start_paste()
		"mirror":
			m.toggle_mirror()
		"save_tpl":
			save_current_template()
	_sync_ui()
	overlay.queue_redraw()


func _on_node_action(name: String) -> void:
	var nt = tools.node
	match name:
		"off_down":
			nt.step_offset(-1)
		"off_up":
			nt.step_offset(1)
		"cor_down":
			nt.step_corner(-1)
		"cor_up":
			nt.step_corner(1)
		"align":
			nt.cycle_align()
		"type":
			nt.cycle_type()
		"flat":
			nt.toggle_flat()
		"reset":
			nt.reset_node()
	_sync_ui()
	overlay.queue_redraw()


func _on_template_selected(id: String) -> void:
	tools.template.select_template(id)
	_sync_ui()
	overlay.queue_redraw()


func _on_template_action(name: String) -> void:
	var t = tools.template
	match name:
		"rot_l":
			t.rotate_step(-1)
		"rot_r":
			t.rotate_step(1)
		"mirror":
			t.toggle_mirror()
	_sync_ui()
	overlay.queue_redraw()


func save_current_template(custom_name := "") -> String:
	var snip := {}
	if current_name == "move" and tools.move.has_selection():
		snip = MoveOps.extract_snippet(net, tools.move.sel_nodes, tools.move.sel_segs, custom_name if custom_name != "" else "custom")
	elif not net.segments.is_empty():
		snip = MoveOps.extract_snippet(net, PackedInt32Array(net.nodes.keys()), PackedInt32Array(net.segments.keys()), custom_name if custom_name != "" else "custom")
	if snip.is_empty():
		overlay.show_toast(Text.t("无可选内容"))
		return ""
	var label := custom_name if custom_name != "" else "IC_%d" % (Template.list_all().size() + 1)
	var saved_id := Template.save_snippet(label, snip)
	if saved_id != "":
		tools.template.select_template(saved_id)
		_refresh_templates()
		overlay.show_toast(Text.t("已保存模板") + " " + label)
	return saved_id


func _on_parallel_gap(gap: float) -> void:
	tools.road.parallel_gap = gap
	if current_name == "road":
		tools.road.refresh()


func _on_lane_action(name: String) -> void:
	if current_name != "lane":
		return
	match name:
		"control": current.cycle_control()
		"priority": current.cycle_priority()
		"guides": current.toggle_guides()
		"crosswalks": current.cycle_crosswalks()
		"filler": current.cycle_filler()
		"clear": current.clear_lane_links()
		"reset": current.reset_lane_node()


func _process(delta: float) -> void:
	if traffic.enabled:
		traffic.tick(delta)
		traffic_view.sync()
	if current_name == "lane" and tools.lane.selected != 0:
		overlay.queue_redraw()


func set_traffic(on: bool) -> void:
	traffic.enabled = on
	if not on:
		traffic_view.show_congestion = false
	traffic_view.sync()
	_sync_ui()


func set_congestion_view(on: bool) -> void:
	traffic_view.show_congestion = on
	if on and not traffic.enabled:
		set_traffic(true)
	else:
		traffic_view.sync()
		_sync_ui()


func _on_option(name: String, on: bool) -> void:
	if name == "traffic":
		set_traffic(on)
		return
	if name == "heat":
		set_congestion_view(on)
		return
	if name == "snap":
		snapper.snapping = on
	elif snapper.options.has(name):
		snapper.options[name] = on
	elif name == "anarchy":
		tools.road.anarchy = on
		tools.roundabout.anarchy = on
		tools.move.anarchy = on
		tools.template.anarchy = on
		tools.upgrade.anarchy = on
	elif name == "parallel":
		tools.road.parallel = on
		tools.road.companion_start = null
	if current != null:
		current.refresh()
	_sync_ui()


func do_action(name: String) -> void:
	match name:
		"back":
			if current != null and not current.secondary(Vector3.ZERO, Vector3.DOWN, Vector2(-9999, -9999)):
				set_tool("")
		"undo":
			if net.undo():
				overlay.show_toast(Text.t("已撤销"))
		"redo":
			if net.redo():
				overlay.show_toast(Text.t("已重做"))
		"save":
			save_quick()
		"load":
			load_quick()
		"new":
			if current != null:
				current.deactivate()
			net.clear()
			traffic.clear()
			traffic_view.sync()
			set_tool("road")
		"lang":
			Lang.set_language("en" if Lang.code == "zh" else "zh")
			_build_ui()
		"classic":
			get_tree().change_scene_to_file("res://main.tscn")
	overlay.queue_redraw()


func save_quick() -> bool:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var f := FileAccess.open(QUICK_SAVE, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(net.to_json())
	f.close()
	overlay.show_toast(Text.t("已保存"))
	return true


func load_quick() -> bool:
	if not FileAccess.file_exists(QUICK_SAVE):
		overlay.show_toast(Text.t("没有存档"))
		return false
	if current != null:
		current.deactivate()
	var err := net.load_json(FileAccess.get_file_as_string(QUICK_SAVE))
	if err == "":
		traffic.clear()
		traffic_view.sync()
	overlay.show_toast(Text.t("已读取") if err == "" else Text.t("读取失败") + " " + err)
	set_tool(current_name if current_name != "" else "road")
	return err == ""


func _on_history() -> void:
	var road = tools.road
	if road._building or tools.move._dragging_edit:
		_sync_ui()
		return
	_update_cutouts()
	for i in road.points.size():
		var pt = road.points[i]
		var stale: bool = (pt.kind == pt.Kind.NODE and not net.nodes.has(pt.node)) or (pt.kind == pt.Kind.SEGMENT and not net.segments.has(pt.seg))
		if stale:
			road.points = road.points.slice(0, i)
			if i == 0:
				road.start_dir = Vector3.ZERO
				road.companion_start = null
			break
	if road.companion_start != null and road.companion_start.kind == road.companion_start.Kind.NODE and not net.nodes.has(road.companion_start.node):
		road.companion_start = null
	if current != null:
		current.refresh()
	_sync_ui()


# ---------------------------------------------------------------- 输入

func _ray(screen: Vector2) -> Array:
	return rig.ray(screen)


func pointer_at(screen: Vector2, pressed := false) -> void:
	overlay.cursor = screen
	if current != null:
		snapper.fine = Input.is_key_pressed(KEY_SHIFT)
		var r := _ray(screen)
		current.pointer(r[0], r[1], screen, pressed)
	overlay.queue_redraw()


func press_at(screen: Vector2) -> void:
	_mouse_down = true
	if current != null:
		var r := _ray(screen)
		current.press(r[0], r[1], screen)
	overlay.queue_redraw()


func release_at(screen: Vector2) -> void:
	if not _mouse_down:
		return
	_mouse_down = false
	if current != null:
		var r := _ray(screen)
		current.release(r[0], r[1], screen)
	_sync_ui()
	overlay.queue_redraw()


## 完整点击（测试与触控共用）。
func click_at(screen: Vector2) -> void:
	pointer_at(screen)
	press_at(screen)
	release_at(screen)


func secondary_at(screen: Vector2) -> void:
	if current != null:
		var r := _ray(screen)
		current.secondary(r[0], r[1], screen)
	overlay.queue_redraw()


func _input(event: InputEvent) -> void:
	if event is InputEventMouseButton and not event.pressed:
		if event.button_index == MOUSE_BUTTON_MIDDLE and _orbit:
			_orbit = false
		elif event.button_index == MOUSE_BUTTON_LEFT and (_mouse_down or _pan):
			if toolbar != null and is_instance_valid(toolbar) and toolbar.blocking_rect().has_point(event.position):
				_pan = false
				if _mouse_down:
					_mouse_down = false
					if current != null:
						current.cancel_press()
					_sync_ui()
					overlay.queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventScreenTouch:
		if event.pressed:
			_touches[event.index] = event.position
		else:
			_touches.erase(event.index)
		if _touches.size() >= 2 and not _multi:
			_multi = true
			if _mouse_down:
				_mouse_down = false
				if current != null:
					current.cancel_press()
		if _touches.is_empty():
			_multi = false
		return
	if event is InputEventScreenDrag:
		if _touches.size() >= 2 and _touches.has(event.index):
			_two_finger(event)
		return
	if event is InputEventMouseButton:
		if _multi:
			return
		overlay.touch = event.device == InputEvent.DEVICE_ID_EMULATION
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				if current == null:
					_pan = event.pressed
				elif event.pressed:
					pointer_at(event.position, true)
					press_at(event.position)
				else:
					release_at(event.position)
			MOUSE_BUTTON_RIGHT:
				if event.pressed:
					secondary_at(event.position)
			MOUSE_BUTTON_MIDDLE:
				_orbit = event.pressed
			MOUSE_BUTTON_WHEEL_UP:
				if event.pressed:
					rig.zoom_at(event.position, 0.85)
					pointer_at(event.position, _mouse_down)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.pressed:
					rig.zoom_at(event.position, 1.0 / 0.85)
					pointer_at(event.position, _mouse_down)
		return
	if event is InputEventMouseMotion:
		if _multi:
			return
		if _orbit:
			if Input.is_key_pressed(KEY_SHIFT):
				rig.pan_pixels(event.relative)
			else:
				rig.rotate_by(-event.relative.x * 0.006)
				rig.tilt_by(event.relative.y * 0.004)
			return
		elif _pan:
			rig.pan_pixels(event.relative)
			return
		pointer_at(event.position, _mouse_down)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		_key(event)


func _two_finger(event: InputEventScreenDrag) -> void:
	var ids := _touches.keys()
	var other_id: int = ids[0] if ids[0] != event.index else ids[1]
	var a_old: Vector2 = _touches[event.index]
	var b: Vector2 = _touches[other_id]
	var a_new: Vector2 = event.position
	var mid_old := (a_old + b) * 0.5
	var mid_new := (a_new + b) * 0.5
	rig.pan_pixels(mid_new - mid_old)
	var d_old := a_old.distance_to(b)
	var d_new := a_new.distance_to(b)
	if d_old > 8.0 and d_new > 8.0:
		rig.zoom_at(mid_new, d_old / d_new)
	rig.rotate_by((a_new - b).angle_to(a_old - b))
	_touches[event.index] = a_new


func _key(event: InputEventKey) -> void:
	var ctrl := event.ctrl_pressed or event.meta_pressed
	match event.keycode:
		KEY_T:
			if not ctrl and not event.echo:
				set_traffic(not traffic.enabled)
		KEY_ESCAPE:
			if current_name == "road" and not tools.road.points.is_empty():
				tools.road.points = []
				tools.road.start_dir = Vector3.ZERO
				tools.road.companion_start = null
				tools.road.refresh()
			elif current != null and current.secondary(Vector3.ZERO, Vector3.DOWN, Vector2(-9999, -9999)):
				_sync_ui()
			else:
				set_tool("")
		KEY_PAGEUP:
			_on_elevation_step(1)
		KEY_PAGEDOWN:
			_on_elevation_step(-1)
		KEY_BRACKETLEFT:
			if current_name == "roundabout":
				_on_radius_step(-1)
			elif current_name == "move":
				_on_move_action("rot_l")
			elif current_name == "template":
				_on_template_action("rot_l")
			elif current_name == "node":
				_on_node_action("off_down")
		KEY_BRACKETRIGHT:
			if current_name == "roundabout":
				_on_radius_step(1)
			elif current_name == "move":
				_on_move_action("rot_r")
			elif current_name == "template":
				_on_template_action("rot_r")
			elif current_name == "node":
				_on_node_action("off_up")
		KEY_M:
			if not ctrl:
				if current_name == "move":
					_on_move_action("mirror")
				elif current_name == "template":
					_on_template_action("mirror")
		KEY_C:
			if ctrl and current_name == "move":
				_on_move_action("copy")
		KEY_V:
			if ctrl and current_name == "move":
				_on_move_action("paste")
		KEY_DELETE, KEY_BACKSPACE:
			if current_name == "move" and tools.move.has_selection():
				tools.move.cancel_press()
				net.begin(Text.t("拆除"))
				for sid in tools.move.sel_segs.duplicate():
					net.remove_segment(sid)
				for nid in tools.move.sel_nodes.duplicate():
					net.remove_node(nid)
				net.commit()
				tools.move.clear_selection()
				_sync_ui()
		KEY_P:
			if not ctrl:
				_on_option("parallel", not tools.road.parallel)
		KEY_U:
			if not ctrl:
				_underground_forced = not _underground_forced
				_sync_ui()
		KEY_Z:
			if ctrl:
				do_action("redo" if event.shift_pressed else "undo")
		KEY_Y:
			if ctrl:
				do_action("redo")
		KEY_S:
			if ctrl:
				save_quick()
		KEY_O:
			if ctrl:
				load_quick()
	overlay.queue_redraw()
