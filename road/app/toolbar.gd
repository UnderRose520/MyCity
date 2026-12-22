extends Control
## 底部工具栏：两行，横向可滚动。
## 第一行为工具（画路/环岛/移动/节点/模板/升级/拆除）与当前工具的上下文控件；
## 第二行为撤点/撤销/重做/更多与道路资源卡片。见 docs/road/04 §7。

const Catalog = preload("res://road/core/catalog.gd")
const NetSegment = preload("res://road/core/net_segment.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")

signal tool_selected(name: String)
signal profile_selected(id: StringName)
signal mode_selected(mode: int)
signal elev_mode_selected(mode: StringName)
signal toggled_option(name: String, on: bool)
signal parallel_gap_selected(gap: float)
signal elevation_step(direction: int)
signal step_selected(step: float)
signal radius_step(direction: int)
signal move_action(name: String)
signal node_action(name: String)
signal lane_action(name: String)
signal template_selected(id: String)
signal template_action(name: String)
signal action(name: String)

const BTN := Vector2(48, 48)
const SNAP_LABELS := {"geometry": "旧路", "angle": "角度", "length": "长度", "guides": "导向线", "grid": "网格"}
const MORE := ["save", "load", "new", "lang", "classic"]
const ELEV_LABELS := {"auto": "自动", "ground": "地面", "elevated": "高架", "bridge": "桥梁", "slope": "坡道", "tunnel": "隧道"}

var panel := PanelContainer.new()
var rows := VBoxContainer.new()
var row_main := HBoxContainer.new()
var row_profiles := HBoxContainer.new()
var buttons: Dictionary = {}
var elevation_label := Label.new()
var radius_label := Label.new()
var node_offset_label := Label.new()
var node_corner_label := Label.new()
var _groups: Dictionary = {}
var _road_only: Array = []
var _round_only: Array = []
var _move_only: Array = []
var _node_only: Array = []
var _lane_only: Array = []
var _template_only: Array = []
var _elev_controls: Array = []
var _mode_snap_controls: Array = []
var _anarchy_controls: Array = []
var _template_ids: PackedStringArray = PackedStringArray()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.11, 0.14, 0.17, 0.94)
	style.content_margin_left = 6
	style.content_margin_right = 6
	style.content_margin_top = 5
	style.content_margin_bottom = 5
	panel.add_theme_stylebox_override("panel", style)
	add_child(panel)
	rows.add_theme_constant_override("separation", 4)
	panel.add_child(rows)
	for row in [row_main, row_profiles]:
		var scroll := ScrollContainer.new()
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
		scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		scroll.custom_minimum_size = Vector2(0, BTN.y)
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", 4)
		scroll.add_child(row)
		rows.add_child(scroll)
	_build()


func _button(row: HBoxContainer, id: String, text: String, group := "", toggle := false) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = BTN
	b.focus_mode = Control.FOCUS_NONE
	b.toggle_mode = toggle or group != ""
	b.name = id
	if group != "":
		if not _groups.has(group):
			_groups[group] = ButtonGroup.new()
		b.button_group = _groups[group]
	buttons[id] = b
	row.add_child(b)
	return b


func _label(row: HBoxContainer, lbl: Label, width := 56.0) -> Label:
	lbl.custom_minimum_size = Vector2(width, 44)
	lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 12)
	row.add_child(lbl)
	return lbl


func _sep(row: HBoxContainer) -> VSeparator:
	var s := VSeparator.new()
	s.custom_minimum_size = Vector2(4, 40)
	row.add_child(s)
	return s


func _build() -> void:
	var r := row_main
	_button(r, "tool_road", Text.t("画路"), "tool").pressed.connect(func(): tool_selected.emit("road"))
	_button(r, "tool_roundabout", Text.t("环岛"), "tool").pressed.connect(func(): tool_selected.emit("roundabout"))
	_button(r, "tool_move", Text.t("移动"), "tool").pressed.connect(func(): tool_selected.emit("move"))
	_button(r, "tool_node", Text.t("节点"), "tool").pressed.connect(func(): tool_selected.emit("node"))
	_button(r, "tool_lane", Text.t("车道"), "tool").pressed.connect(func(): tool_selected.emit("lane"))
	_button(r, "tool_template", Text.t("模板"), "tool").pressed.connect(func(): tool_selected.emit("template"))
	_button(r, "tool_upgrade", Text.t("升级"), "tool").pressed.connect(func(): tool_selected.emit("upgrade"))
	_button(r, "tool_bulldoze", Text.t("拆除"), "tool").pressed.connect(func(): tool_selected.emit("bulldoze"))
	_sep(r)

	# 画路上下文
	var b_s := _button(r, "mode_straight", Text.t("直线"), "mode")
	b_s.pressed.connect(func(): mode_selected.emit(0))
	var b_c := _button(r, "mode_curve", Text.t("曲线"), "mode")
	b_c.pressed.connect(func(): mode_selected.emit(1))
	var b_f := _button(r, "mode_free", Text.t("自由"), "mode")
	b_f.pressed.connect(func(): mode_selected.emit(2))
	var complex_curve := _button(r, "mode_complex", Text.t("四点"), "mode")
	complex_curve.pressed.connect(func(): mode_selected.emit(3))
	var arc := _button(r, "mode_arc", Text.t("锁圆"), "mode")
	arc.pressed.connect(func(): mode_selected.emit(4))
	var sep_r := _sep(r)
	var b_par := _button(r, "opt_parallel", Text.t("平行"), "", true)
	b_par.toggled.connect(func(on): toggled_option.emit("parallel", on))
	var gap_opt := OptionButton.new()
	gap_opt.name = "opt_gap"
	gap_opt.custom_minimum_size = Vector2(62, 48)
	gap_opt.focus_mode = Control.FOCUS_NONE
	for g in Tuning.PARALLEL_GAPS:
		gap_opt.add_item("+%d m" % int(g))
	gap_opt.select(Tuning.PARALLEL_GAPS.find(Tuning.PARALLEL_GAP_DEFAULT))
	gap_opt.item_selected.connect(func(i): parallel_gap_selected.emit(Tuning.PARALLEL_GAPS[i]))
	buttons["opt_gap"] = gap_opt
	r.add_child(gap_opt)
	_road_only = [b_s, b_c, b_f, complex_curve, arc, sep_r, b_par, gap_opt]

	# 环岛上下文
	var b_rd := _button(r, "rad_down", "R−")
	b_rd.pressed.connect(func(): radius_step.emit(-1))
	_label(r, radius_label, 56.0)
	var b_ru := _button(r, "rad_up", "R+")
	b_ru.pressed.connect(func(): radius_step.emit(1))
	_round_only = [b_rd, radius_label, b_ru]

	# Move It 上下文
	var b_mrl := _button(r, "move_rot_l", "⟲")
	b_mrl.pressed.connect(func(): move_action.emit("rot_l"))
	var b_mrr := _button(r, "move_rot_r", "⟳")
	b_mrr.pressed.connect(func(): move_action.emit("rot_r"))
	var b_mh := _button(r, "move_height", Text.t("等高"))
	b_mh.pressed.connect(func(): move_action.emit("align_height"))
	var b_ms := _button(r, "move_slope", Text.t("顺坡"))
	b_ms.pressed.connect(func(): move_action.emit("align_slope"))
	var b_mc := _button(r, "move_copy", Text.t("复制"))
	b_mc.pressed.connect(func(): move_action.emit("copy"))
	var b_mp := _button(r, "move_paste", Text.t("粘贴"))
	b_mp.pressed.connect(func(): move_action.emit("paste"))
	var b_mm := _button(r, "move_mirror", Text.t("镜像"))
	b_mm.pressed.connect(func(): move_action.emit("mirror"))
	var b_mt := _button(r, "move_save_tpl", Text.t("存模板"))
	b_mt.pressed.connect(func(): move_action.emit("save_tpl"))
	_move_only = [b_mrl, b_mrr, b_mh, b_ms, b_mc, b_mp, b_mm, b_mt]

	# Node Controller 上下文
	var b_no_d := _button(r, "node_off_down", "O−")
	b_no_d.pressed.connect(func(): node_action.emit("off_down"))
	_label(r, node_offset_label, 58.0)
	var b_no_u := _button(r, "node_off_up", "O+")
	b_no_u.pressed.connect(func(): node_action.emit("off_up"))
	var b_nc_d := _button(r, "node_cor_down", "C−")
	b_nc_d.pressed.connect(func(): node_action.emit("cor_down"))
	_label(r, node_corner_label, 58.0)
	var b_nc_u := _button(r, "node_cor_up", "C+")
	b_nc_u.pressed.connect(func(): node_action.emit("cor_up"))
	var b_na := _button(r, "node_align", Text.t("对齐"))
	b_na.pressed.connect(func(): node_action.emit("align"))
	var b_nt := _button(r, "node_type", Text.t("类型"))
	b_nt.pressed.connect(func(): node_action.emit("type"))
	var b_nf := _button(r, "node_flat", Text.t("压平"), "", true)
	b_nf.pressed.connect(func(): node_action.emit("flat"))
	var b_nr := _button(r, "node_reset", Text.t("重置"))
	b_nr.pressed.connect(func(): node_action.emit("reset"))
	_node_only = [b_no_d, node_offset_label, b_no_u, b_nc_d, node_corner_label, b_nc_u, b_na, b_nt, b_nf, b_nr]
	var labels := {"control": "管制", "priority": "优先", "guides": "引导线", "crosswalks": "斑马线", "filler": "填充", "clear": "清连线", "reset": "重置"}
	for key: String in labels:
		var lane_button := _button(r, "lane_" + key, Text.t(labels[key]), "", key == "guides")
		lane_button.add_theme_font_size_override("font_size", 14)
		lane_button.pressed.connect(lane_action.emit.bind(key))
		_lane_only.append(lane_button)

	# 立交模板上下文
	var tpl_opt := OptionButton.new()
	tpl_opt.name = "tpl_select"
	tpl_opt.custom_minimum_size = Vector2(104, 48)
	tpl_opt.focus_mode = Control.FOCUS_NONE
	tpl_opt.item_selected.connect(func(i):
		if i >= 0 and i < _template_ids.size():
			template_selected.emit(_template_ids[i])
	)
	buttons["tpl_select"] = tpl_opt
	r.add_child(tpl_opt)
	var b_trl := _button(r, "tpl_rot_l", "⟲")
	b_trl.pressed.connect(func(): template_action.emit("rot_l"))
	var b_trr := _button(r, "tpl_rot_r", "⟳")
	b_trr.pressed.connect(func(): template_action.emit("rot_r"))
	var b_tm := _button(r, "tpl_mirror", Text.t("镜像"))
	b_tm.pressed.connect(func(): template_action.emit("mirror"))
	_template_only = [tpl_opt, b_trl, b_trr, b_tm]

	var sep_opt := _sep(r)
	var snap := _button(r, "opt_snap", Text.t("吸附"), "", true)
	snap.button_pressed = true
	snap.toggled.connect(func(on): toggled_option.emit("snap", on))
	for option in SNAP_LABELS:
		var toggle := _button(r, "snap_" + option, Text.t(SNAP_LABELS[option]), "", true)
		toggle.toggled.connect(func(on): toggled_option.emit(option, on))
		_road_only.append(toggle)
	var anar := _button(r, "opt_anarchy", Text.t("无政府"), "", true)
	anar.toggled.connect(func(on): toggled_option.emit("anarchy", on))
	var sep_m := _sep(r)
	var emode := OptionButton.new()
	emode.name = "elev_mode"
	emode.custom_minimum_size = Vector2(72, 48)
	emode.focus_mode = Control.FOCUS_NONE
	for m in NetSegment.MODES:
		emode.add_item(Text.t(ELEV_LABELS.get(String(m), String(m))))
	emode.select(0)
	emode.item_selected.connect(func(i): elev_mode_selected.emit(NetSegment.MODES[i]))
	buttons["elev_mode"] = emode
	r.add_child(emode)
	_mode_snap_controls = [snap, emode]
	_anarchy_controls = [sep_opt, anar, sep_m]

	var b_ed := _button(r, "elev_down", "▼")
	b_ed.pressed.connect(func(): elevation_step.emit(-1))
	_label(r, elevation_label, 56.0)
	var b_eu := _button(r, "elev_up", "▲")
	b_eu.pressed.connect(func(): elevation_step.emit(1))
	var steps := OptionButton.new()
	steps.name = "elev_step"
	steps.custom_minimum_size = Vector2(64, 48)
	steps.focus_mode = Control.FOCUS_NONE
	for s in Tuning.ELEVATION_STEPS:
		steps.add_item("%d m" % int(s))
	steps.select(Tuning.ELEVATION_STEPS.find(Tuning.ELEVATION_STEP_DEFAULT))
	steps.item_selected.connect(func(i): step_selected.emit(Tuning.ELEVATION_STEPS[i]))
	buttons["elev_step"] = steps
	r.add_child(steps)
	_elev_controls = [b_ed, elevation_label, b_eu, steps]

	r = row_profiles
	_button(r, "act_back", Text.t("撤点")).pressed.connect(func(): action.emit("back"))
	_button(r, "act_undo", Text.t("撤销")).pressed.connect(func(): action.emit("undo"))
	_button(r, "act_redo", Text.t("重做")).pressed.connect(func(): action.emit("redo"))
	var more := MenuButton.new()
	more.name = "act_more"
	more.text = "⋯"
	more.custom_minimum_size = BTN
	more.focus_mode = Control.FOCUS_NONE
	var popup := more.get_popup()
	for i in MORE.size():
		popup.add_item({"save": Text.t("保存"), "load": Text.t("读取"), "new": Text.t("新建"), "lang": "中文 / English", "classic": Text.t("经典模式")}[MORE[i]], i)
	popup.id_pressed.connect(func(id): action.emit(MORE[id]))
	buttons["act_more"] = more
	r.add_child(more)
	var traffic := _button(r, "opt_traffic", Text.t("车流"), "", true)
	traffic.toggled.connect(func(on: bool): toggled_option.emit("traffic", on))
	var heat := _button(r, "opt_heat", Text.t("拥堵"), "", true)
	heat.toggled.connect(func(on: bool): toggled_option.emit("heat", on))
	_sep(r)
	for prof in Catalog.all():
		var id: StringName = prof.id
		var b := _button(row_profiles, "profile_" + String(id), Text.t(prof.name), "profile")
		b.pressed.connect(func(): profile_selected.emit(id))

	set_tool_context("road")


func set_tool_context(tool_name: String) -> void:
	var is_road := tool_name == "road" or tool_name == "upgrade" or tool_name == "bulldoze" or tool_name == ""
	var is_round := tool_name == "roundabout"
	var is_move := tool_name == "move"
	var is_node := tool_name == "node"
	var is_lane := tool_name == "lane"
	var is_tpl := tool_name == "template"
	for ctrl in _road_only:
		ctrl.visible = is_road
	for ctrl in _round_only:
		ctrl.visible = is_round
	for ctrl in _move_only:
		ctrl.visible = is_move
	for ctrl in _node_only:
		ctrl.visible = is_node
	for ctrl in _lane_only:
		ctrl.visible = is_lane
	for ctrl in _template_only:
		ctrl.visible = is_tpl
	for ctrl in _mode_snap_controls:
		ctrl.visible = is_road or is_round
	for ctrl in _anarchy_controls:
		ctrl.visible = not is_node and not is_lane
	for ctrl in _elev_controls:
		ctrl.visible = not is_node and not is_lane


func set_lane_status(has_node: bool, overrides: Dictionary) -> void:
	var raw = overrides.get("imt", {})
	var imt: Dictionary = raw if raw is Dictionary else {}
	var traffic = overrides.get("traffic", {})
	var control: String = traffic.get("control", "auto") if traffic is Dictionary else "auto"
	var names := {"auto": "自动", "yield": "让行", "lights": "红绿灯", "none": "无", "all": "全部", "chevron": "斜纹", "solid": "实心"}
	buttons.lane_control.text = Text.t("管制") + "\n" + Text.t(names.get(control, "自动"))
	buttons.lane_crosswalks.text = Text.t("斑马线") + "\n" + Text.t(names.get(imt.get("crosswalks", "auto"), "自动"))
	buttons.lane_filler.text = Text.t("填充") + "\n" + Text.t(names.get(imt.get("filler", "none"), "无"))
	buttons.lane_guides.set_pressed_no_signal(imt.get("guide_lines", false))
	for ctrl: Button in _lane_only:
		ctrl.disabled = not has_node
	buttons.lane_priority.disabled = not has_node or control != "yield"


func set_templates(items: Array, active_id: String) -> void:
	var opt: OptionButton = buttons["tpl_select"]
	opt.clear()
	_template_ids = PackedStringArray()
	var sel_idx := 0
	for i in items.size():
		var item: Dictionary = items[i]
		_template_ids.append(str(item.id))
		opt.add_item(Text.t(str(item.name)))
		if str(item.id) == active_id:
			sel_idx = i
	if opt.item_count > 0:
		opt.select(sel_idx)


func set_node_status(has_node: bool, offset_val: float, corner_val: float, align_val: String, type_val: String, flat_val: bool) -> void:
	node_offset_label.text = "%s\n+%.0f m" % [Text.t("偏移"), offset_val] if has_node else Text.t("偏移") + "\n—"
	node_corner_label.text = ("%s\n%.0f m" % [Text.t("转角"), corner_val]) if (has_node and corner_val >= 0.0) else (Text.t("转角") + "\n" + Text.t("自动"))
	buttons.node_align.text = Text.t({"left": "左对齐", "center": "居中", "right": "右对齐"}.get(align_val, "居中"))
	buttons.node_type.text = Text.t({"auto": "自动", "junction": "路口", "bend": "弯折", "middle": "平顺"}.get(type_val, "自动"))
	buttons.node_flat.set_pressed_no_signal(flat_val)
	for id in ["node_off_down", "node_off_up", "node_cor_down", "node_cor_up", "node_align", "node_type", "node_flat", "node_reset"]:
		buttons[id].disabled = not has_node


func clear_group(group: String) -> void:
	if not _groups.has(group):
		return
	for b in _groups[group].get_buttons():
		b.set_pressed_no_signal(false)


func select(id: String) -> void:
	if not buttons.has(id):
		return
	var b: Control = buttons[id]
	if b is BaseButton and b.button_group != null:
		for other in b.button_group.get_buttons():
			other.set_pressed_no_signal(other == b)
	elif b is BaseButton:
		b.set_pressed_no_signal(true)


func set_elevation(meters: float) -> void:
	elevation_label.text = "%s\n%.0f m" % [Text.t("标高"), meters]


func set_radius(meters: float) -> void:
	radius_label.text = "%s\n%.0f m" % [Text.t("半径"), meters]


func set_history(can_undo: bool, can_redo: bool) -> void:
	buttons.act_undo.disabled = not can_undo
	buttons.act_redo.disabled = not can_redo


func blocking_rect() -> Rect2:
	return panel.get_global_rect()
