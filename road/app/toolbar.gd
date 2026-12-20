extends Control
## 底部工具栏：两行。第一行为工具、画法/环岛半径、平行/吸附/无政府、形态与标高；
## 第二行为撤点/撤销/重做/更多与道路资源卡片。每行可横向滚动。见 docs/road/04 §7。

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
signal action(name: String)

const BTN := Vector2(48, 48)
const MORE := ["save", "load", "new", "lang"]
const ELEV_LABELS := {"auto": "自动", "ground": "地面", "elevated": "高架", "bridge": "桥梁", "slope": "坡道", "tunnel": "隧道"}

var panel := PanelContainer.new()
var rows := VBoxContainer.new()
var row_main := HBoxContainer.new()
var row_profiles := HBoxContainer.new()
var buttons: Dictionary = {}
var elevation_label := Label.new()
var radius_label := Label.new()
var _groups: Dictionary = {}
var _road_only: Array = []
var _round_only: Array = []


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


func _sep(row: HBoxContainer) -> VSeparator:
	var s := VSeparator.new()
	s.custom_minimum_size = Vector2(4, 40)
	row.add_child(s)
	return s


func _build() -> void:
	var r := row_main
	_button(r, "tool_road", Text.t("画路"), "tool").pressed.connect(func(): tool_selected.emit("road"))
	_button(r, "tool_roundabout", Text.t("环岛"), "tool").pressed.connect(func(): tool_selected.emit("roundabout"))
	_button(r, "tool_upgrade", Text.t("升级"), "tool").pressed.connect(func(): tool_selected.emit("upgrade"))
	_button(r, "tool_bulldoze", Text.t("拆除"), "tool").pressed.connect(func(): tool_selected.emit("bulldoze"))
	_sep(r)
	var b_s := _button(r, "mode_straight", Text.t("直线"), "mode")
	b_s.pressed.connect(func(): mode_selected.emit(0))
	var b_c := _button(r, "mode_curve", Text.t("曲线"), "mode")
	b_c.pressed.connect(func(): mode_selected.emit(1))
	var b_f := _button(r, "mode_free", Text.t("自由"), "mode")
	b_f.pressed.connect(func(): mode_selected.emit(2))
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
	_road_only = [b_s, b_c, b_f, sep_r, b_par, gap_opt]

	var b_rd := _button(r, "rad_down", "R−")
	b_rd.pressed.connect(func(): radius_step.emit(-1))
	radius_label.custom_minimum_size = Vector2(56, 44)
	radius_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	radius_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	radius_label.add_theme_font_size_override("font_size", 13)
	r.add_child(radius_label)
	var b_ru := _button(r, "rad_up", "R+")
	b_ru.pressed.connect(func(): radius_step.emit(1))
	_round_only = [b_rd, radius_label, b_ru]
	for ctrl in _round_only:
		ctrl.visible = false

	_sep(r)
	var snap := _button(r, "opt_snap", Text.t("吸附"), "", true)
	snap.button_pressed = true
	snap.toggled.connect(func(on): toggled_option.emit("snap", on))
	_button(r, "opt_anarchy", Text.t("无政府"), "", true).toggled.connect(func(on): toggled_option.emit("anarchy", on))
	_sep(r)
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
	_button(r, "elev_down", "▼").pressed.connect(func(): elevation_step.emit(-1))
	elevation_label.custom_minimum_size = Vector2(56, 44)
	elevation_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	elevation_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	elevation_label.add_theme_font_size_override("font_size", 13)
	r.add_child(elevation_label)
	_button(r, "elev_up", "▲").pressed.connect(func(): elevation_step.emit(1))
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
		popup.add_item({"save": Text.t("保存"), "load": Text.t("读取"), "new": Text.t("新建"), "lang": "中文 / English"}[MORE[i]], i)
	popup.id_pressed.connect(func(id): action.emit(MORE[id]))
	buttons["act_more"] = more
	r.add_child(more)
	_sep(r)
	for prof in Catalog.all():
		var id: StringName = prof.id
		var b := _button(row_profiles, "profile_" + String(id), Text.t(prof.name), "profile")
		b.pressed.connect(func(): profile_selected.emit(id))


func set_tool_context(tool_name: String) -> void:
	for ctrl in _road_only:
		ctrl.visible = tool_name != "roundabout"
	for ctrl in _round_only:
		ctrl.visible = tool_name == "roundabout"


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
