extends CanvasLayer

const Diagram = preload("res://ui/diagram.gd")
const Lang = preload("res://core/i18n.gd")
const ReuseGuides = preload("res://core/reuse_guides.gd")
# Ordinary drawing controls share a range. Existing blueprint elevations and
# the curve editor retain their own limits.
const PEN_HEIGHT_MAX := 100.0
const BG = Color("102429f7")
const INK = Color("edfaf7")
const DIM = Color("a1b7bc")
const ACC = Color("60e8bb")
const TINT = Color("224d48")
const SOFT = Color("20363d")
const WARN = Color("ffbd75")
const NAMES = {"clover":"苜蓿叶","stack":"定向式","turbine":"涡轮式","panlong":"盘龙五层","trumpet":"喇叭形","cross":"跨线桥","empty":"空白"}
var app
var root := Control.new()
var panel:VBoxContainer
var bottom:HBoxContainer
var tip:Label
var note:Label
var nameplate:Label
var actions := {}
var diagrams := {}
var time_left=0.0
var native:FileDialog
var popup:AcceptDialog
var marker:Control
var marker_point := Vector2.ZERO
var end_point := Vector2.ZERO
var mark_a:=false
var mark_b:=false
var marker_text:=""
var compass:Control
var right_tools:VBoxContainer
var locale_popup:PopupMenu
var title:Label
var last_code := ""
const LOCALES := ["auto", "zh", "en"]

static func skin(color:Color, radius:int=8, border:Color=Color.TRANSPARENT, pad:int=0) -> StyleBoxFlat:
	var s=StyleBoxFlat.new()
	s.bg_color=color
	s.set_corner_radius_all(radius)
	s.set_content_margin_all(pad)
	if border.a>0:
		s.border_color=border
		s.set_border_width_all(1)
	return s

func card(parent:Control, rect:Rect2, color:Color=BG) -> Panel:
	var p=Panel.new()
	parent.add_child(p)
	p.position=rect.position
	p.size=rect.size
	var box=skin(color,13,Color("ffffff16"))
	box.shadow_color=Color("0a151e45")
	box.shadow_size=9
	box.shadow_offset=Vector2(0,3)
	p.add_theme_stylebox_override("panel",box)
	return p

func line(parent:Control, gap:int=8) -> HBoxContainer:
	var h=HBoxContainer.new()
	parent.add_child(h)
	h.add_theme_constant_override("separation",gap)
	return h

func stack(parent:Control, gap:int=8) -> VBoxContainer:
	var h=VBoxContainer.new()
	parent.add_child(h)
	h.add_theme_constant_override("separation",gap)
	return h

func caption(parent:Control, words:String, font_size:int=15, color:Color=INK, stretch:=false) -> Label:
	var l=Label.new()
	parent.add_child(l)
	l.text=Lang.tr_text(words)
	l.add_theme_font_size_override("font_size",font_size)
	l.add_theme_color_override("font_color",color)
	l.mouse_filter=Control.MOUSE_FILTER_IGNORE
	if parent==panel:
		l.autowrap_mode=TextServer.AUTOWRAP_WORD_SMART
	if stretch:l.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	return l

func btn(parent:Control, words:String, action:Callable, mode:int=0, w:float=0, h:float=36, tooltip:String="") -> Button:
	var b=Button.new()
	parent.add_child(b)
	b.text=Lang.tr_text(words)
	b.focus_mode=Control.FOCUS_NONE
	b.mouse_default_cursor_shape=Control.CURSOR_POINTING_HAND
	b.custom_minimum_size=Vector2(w,h)
	if w==0:b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	b.tooltip_text=Lang.tr_text(tooltip)
	b.set_meta("source_text",words)
	b.set_meta("source_hint",tooltip)
	decorate(b,mode)
	b.pressed.connect(action)
	return b

func decorate(b:Button, mode:int):
	var color= [SOFT,ACC,TINT,Color.TRANSPARENT,Color("52393a")][mode]
	var fg = [INK,BG,ACC,INK,Color("ffb4ab")][mode]
	b.add_theme_stylebox_override("normal",skin(color,7,ACC if mode==2 else Color.TRANSPARENT,4))
	b.add_theme_stylebox_override("disabled",skin(color,7,Color.TRANSPARENT,4))
	b.add_theme_stylebox_override("hover",skin(Color("a4ffdb") if mode==1 else Color("355159"),7,Color.TRANSPARENT,4))
	b.add_theme_stylebox_override("pressed",skin(Color("3bba9a") if mode==1 else TINT,7,Color.TRANSPARENT,4))
	b.add_theme_font_size_override("font_size",15)
	for key in ["font_color","font_hover_color","font_pressed_color"]:
		b.add_theme_color_override(key,fg)
	b.add_theme_color_override("font_disabled_color",Color("617175"))

func section(parent:Control, label:String, extra:String=""):
	var row = line(parent)
	row.custom_minimum_size.y=30
	caption(row,label,17,INK,true)
	caption(row,extra,13,DIM)

func _horizontal() -> void:
	var sep=HSeparator.new()
	sep.add_theme_stylebox_override("separator",skin(Color("35474e")))
	sep.custom_minimum_size.y=2
	panel.add_child(sep)

func _ready():
	app=get_parent()
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter=Control.MOUSE_FILTER_IGNORE
	var font=SystemFont.new()
	font.font_names=PackedStringArray(["Microsoft YaHei UI","Microsoft YaHei","Noto Sans CJK SC","Noto Sans SC","MiSans","PingFang SC","Droid Sans Fallback","sans-serif","Arial"])
	font.allow_system_fallback=true
	var th=Theme.new()
	th.default_font=font
	th.default_font_size=15
	root.theme=th
	marker=Control.new()
	root.add_child(marker)
	marker.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	marker.mouse_filter=Control.MOUSE_FILTER_IGNORE
	marker.draw.connect(_draw_marks)
	var top=card(root,Rect2(16,14,1408,60))
	top.anchor_right=1
	top.offset_right=-16
	var row=line(top,7)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left=13
	row.offset_right=-11
	row.offset_top=10
	row.offset_bottom=-10
	var logo=TextureRect.new()
	logo.texture=preload("res://ui/mark.svg")
	logo.expand_mode=TextureRect.EXPAND_IGNORE_SIZE
	logo.custom_minimum_size=Vector2(40,40)
	row.add_child(logo)
	title = caption(row,"互通工坊",22)
	title.custom_minimum_size.x=112
	nameplate=caption(row,"INTERCHANGE   /   01",13,DIM,true)
	for m in [["select","选择调整   V"],["link","智能连接   C"],["draw","自由道路   D"]]:
		actions[m[0]]=btn(row,m[1],func():app.set_mode(m[0]),0,121)
	var space=Control.new()
	space.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	row.add_child(space)
	for m in [["undo","撤销","Ctrl + Z"],["redo","重做","Ctrl + Y"],["open","打开","Ctrl + O"],["save","保存","Ctrl + S"],["help","帮助","F1"],["export","导出 GLB","仅导出道路与桥体"]]:
		actions[m[0]]=btn(row,m[1],func():app.action(m[0]),1 if m[0]=="export" else 3,93 if m[0]=="export" else 54,36,m[2])
	var dock=card(root,Rect2(16,87,294,735))
	dock.anchor_bottom=1
	dock.offset_bottom=-76
	var scroller = ScrollContainer.new()
	dock.add_child(scroller)
	scroller.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroller.offset_left=16
	scroller.offset_right=-12
	scroller.offset_top=12
	scroller.offset_bottom=-15
	scroller.horizontal_scroll_mode=ScrollContainer.SCROLL_MODE_DISABLED
	panel=stack(scroller,7)
	panel.size_flags_horizontal=Control.SIZE_EXPAND_FILL
	var tail=card(root,Rect2(16,838,1408,48))
	tail.anchor_top=1
	tail.anchor_bottom=1
	tail.anchor_right=1
	tail.offset_top=-62
	tail.offset_bottom=-14
	tail.offset_right=-16
	bottom=line(tail,16)
	bottom.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bottom.offset_left=17
	bottom.offset_right=-12
	bottom.offset_top=6
	bottom.offset_bottom=-6
	var tools=card(root,Rect2(1348,87,76,418))
	tools.anchor_left=1
	tools.anchor_right=1
	tools.offset_left=-92
	tools.offset_right=-16
	right_tools=stack(tools,5)
	right_tools.position=Vector2(7,8)
	compass=Control.new()
	right_tools.add_child(compass)
	compass.custom_minimum_size=Vector2(62,59)
	compass.draw.connect(_draw_compass)
	for m in [["fit","全景","F"],["top","俯视","T"],["perspective","透视","P 切换 3D 透视与正交视角"],["trees","场地","切换网格和树木"],["cars","车流","开关行驶示意"],["clean","净览","H 隐藏或恢复面板"]]:
		actions[m[0]]=btn(right_tools,m[1],func():app.action(m[0]),0,62,37,m[2])
	actions.mobile=btn(right_tools,"手机预览",func():app.toggle_mobile(),0,62,37)
	actions.mobile.add_theme_font_size_override("font_size",13)
	actions.language=btn(right_tools,"语言",_show_locales,2,62,37)
	locale_popup=PopupMenu.new()
	root.add_child(locale_popup)
	locale_popup.id_pressed.connect(func(i):app.language(LOCALES[i]))
	tip=caption(root,"",15)
	tip.anchor_left=0.5
	tip.anchor_right=0.5
	tip.anchor_top=1
	tip.anchor_bottom=1
	tip.offset_top=-120
	tip.offset_bottom=-81
	tip.offset_left=-255
	tip.offset_right=510
	tip.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	tip.add_theme_stylebox_override("normal",skin(Color("102429e3"),10,Color("ffffff22"),9))
	note=caption(root,"",16,ACC)
	note.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
	note.anchor_left=0.5
	note.anchor_right=0.5
	note.offset_left=-184
	note.offset_right=432
	note.offset_top=94
	note.offset_bottom=134
	note.add_theme_stylebox_override("normal",skin(BG,10,Color.TRANSPARENT,8))
	note.hide()
	native=FileDialog.new()
	native.access=FileDialog.ACCESS_FILESYSTEM
	native.use_native_dialog=true
	root.add_child(native)
	native.file_selected.connect(func(path):app.file_selected(path))
	popup=AcceptDialog.new()
	root.add_child(popup)
	popup.ok_button_text="知道了"
	popup.get_label().add_theme_font_size_override("font_size",17)
	popup.get_label().add_theme_constant_override("line_spacing",8)

func _show_locales():
	locale_popup.clear()
	var labels=[Lang.tr_text("跟随系统"),"简体中文","English"]
	for i in LOCALES.size():
		locale_popup.add_radio_check_item(labels[i],i)
		locale_popup.set_item_checked(i,Lang.preference==LOCALES[i])
	var corner=actions.language.global_position if get_viewport().gui_embed_subwindows else actions.language.get_screen_position()
	locale_popup.popup(Rect2i(int(corner.x)-135,int(corner.y)-36,126,0))

func _sync_locale():
	if last_code==Lang.code:return
	last_code=Lang.code
	note.hide()
	marker_text=""
	title.text=Lang.tr_text("互通工坊")
	title.add_theme_font_size_override("font_size",19 if Lang.code=="en" else 22)
	for b in actions.values():
		b.text=Lang.tr_text(b.get_meta("source_text"))
		b.tooltip_text=Lang.tr_text(b.get_meta("source_hint"))
	actions.language.text="EN / 中" if Lang.code=="en" else "中 / EN"
	actions.language.tooltip_text=Lang.tr_text("语言")
	actions.language.add_theme_font_size_override("font_size",13)
	popup.ok_button_text=Lang.tr_text("知道了")

func _draw_compass():
	var c=Vector2(31,32)
	var d=Vector2.UP.rotated(-app.site.yaw)
	compass.draw_arc(c,19,0,TAU,48,Color("628688"),1.4,true)
	compass.draw_colored_polygon([c+d*16,c+d.orthogonal()*6,c-d.orthogonal()*6],ACC)
	compass.draw_colored_polygon([c-d*16,c+d.orthogonal()*6,c-d.orthogonal()*6],DIM)
	compass.draw_string(root.get_theme_default_font(),c+d*24+Vector2(-5,5),"N",HORIZONTAL_ALIGNMENT_LEFT,-1,12,INK)

func _draw_marks():
	if app.mode=="select" and app.book.by_id.has(app.selected) and app.tab=="节点":
		var rd=app.book.by_id[app.selected] if app._node_preview.is_empty() else app._node_preview
		var focus=app.site.cam.unproject_position(app.Book.frame(rd,app.station).p)
		marker.draw_arc(focus,13,0,TAU,32,WARN,3,true)
		for n in app.book.data.edits.get(app.selected,{}).get("nodes",[]):
			var at=app.site.cam.unproject_position(app.Book.frame(rd,n.t).p)
			marker.draw_circle(at,9,BG)
			marker.draw_circle(at,6,ACC)
	if mark_a:
		marker.draw_circle(marker_point,9,BG)
		marker.draw_circle(marker_point,6,ACC)
	if mark_b:
		marker.draw_circle(end_point,9,BG)
		marker.draw_circle(end_point,6,WARN)
		if app.junction.link.current(app) and not app.junction.link.result.ok:
			marker.draw_circle(app.site.cam.unproject_position(app.junction.link.result.pos),11,WARN,false,3,true)
		if marker_text!="":
			var at=end_point+Vector2(18,-42)
			var f=root.get_theme_default_font()
			var w=f.get_string_size(marker_text,HORIZONTAL_ALIGNMENT_LEFT,-1,15).x+20
			if at.x+w>root.size.x:at.x=end_point.x-w-20
			marker.draw_style_box(skin(BG,6),Rect2(at,Vector2(w,32)))
			marker.draw_string(f,at+Vector2(10,22),marker_text,HORIZONTAL_ALIGNMENT_LEFT,-1,15,INK)

func toast(words:String,warning:=false):
	if app.get("mobile_enabled") and app.mobile.is_inside_tree():
		app.mobile.toast(Lang.tr_text(words),warning)
		return
	note.text=Lang.tr_text(words)
	note.add_theme_color_override("font_color",WARN if warning else ACC)
	note.show()
	time_left=3.2

func _process(dt):
	if time_left>0:
		time_left-=dt
		if time_left<=0:note.hide()

func clear_children(node:Control):
	for c in node.get_children():
		node.remove_child(c)
		c.queue_free()

func _value_text(fmt:String, units:String, n:float)->String:
	if Lang.code=="en" and is_equal_approx(n,1.0) and units in [" 道"," 车道"]:
		return "1 lane"
	return fmt%n

func knob(label:String,key:String,v:float,lo:float,hi:float,step:float,units:String,scope:String):
	var col=stack(panel,0)
	var row=line(col)
	caption(row,label,15,DIM,true)
	var value=caption(row,"",15,ACC)
	var fmt = ("%.2f" if step<0.1 else ("%.1f" if step<1 else "%.0f")) + Lang.tr_text(units)
	value.text=_value_text(fmt,units,v)
	var slider = HSlider.new()
	col.add_child(slider)
	slider.custom_minimum_size.y=24
	slider.min_value=lo
	slider.max_value=hi
	slider.step=step
	slider.value=v
	slider.focus_mode=Control.FOCUS_NONE
	slider.add_theme_stylebox_override("slider",skin(Color("3d525a"),3,Color.TRANSPARENT,2))
	for k in ["grabber_area","grabber_area_highlight"]:
		slider.add_theme_stylebox_override(k,skin(ACC,3,Color.TRANSPARENT,2))
	slider.value_changed.connect(func(n):
		value.text=_value_text(fmt,units,n)
		app.change(scope,key,n)
	)
	if scope=="pen" and app.mode=="link":
		slider.drag_started.connect(func():app.adjusting_link=true)
		slider.drag_ended.connect(func(_changed):
			app.adjusting_link=false
			app.refresh_preview()
			sync()
		)
		slider.tree_exiting.connect(func():app.adjusting_link=false)
	else:
		slider.drag_ended.connect(func(_changed):app.commit_changes())

func sync():
	if app.mobile_enabled:return
	_sync_locale()
	for k in ["select","draw","link"]:
		decorate(actions[k],1 if app.mode==k else 0)
	actions.undo.disabled=app.book.past.is_empty()
	actions.redo.disabled=app.book.future.is_empty()
	actions.export.disabled=app.book.roads.is_empty()
	decorate(actions.cars,2 if app.cars.visible else 0)
	decorate(actions.trees,2 if app.site.landscape else 0)
	decorate(actions.perspective,2 if app.site.perspective else 0)
	nameplate.text="  /   "+Lang.tr_text(NAMES[app.book.data.kind])+Lang.tr_text("    •    %d 段")%app.book.roads.size()
	clear_children(panel)
	var data:Dictionary=app.book.data
	if app.mode!="select":
		_draw_panel()
	elif app.selected!="" and app.book.by_id.has(app.selected):
		_pick_panel()
	else:
		section(panel,"立交方案","选择以切换")
		var grid=GridContainer.new()
		panel.add_child(grid)
		grid.columns=3
		grid.add_theme_constant_override("h_separation",6)
		grid.add_theme_constant_override("v_separation",6)
		for kind in NAMES:
			var b=btn(grid,NAMES[kind],func():app.template(kind),2 if data.kind==kind else 0,81,89)
			b.text=""
			var label=caption(b,NAMES[kind],13 if Lang.code=="en" else 14,ACC if data.kind==kind else INK)
			label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
			label.offset_top=-29
			label.offset_bottom=-6
			label.horizontal_alignment=HORIZONTAL_ALIGNMENT_CENTER
			b.add_theme_font_size_override("font_size",14)
			b.size_flags_horizontal=Control.SIZE_EXPAND_FILL
			var shape=Diagram.new()
			b.add_child(shape)
			shape.position=Vector2(11,5)
			shape.size=Vector2(60,54)
			if not diagrams.has(kind): diagrams[kind]=app.icon_roads(kind)
			shape.configure(diagrams[kind],data.kind==kind)
		_horizontal()
		if data.kind!="empty":
			section(panel,"整体参数","调整后自动重算")
			var p=data.params
			knob("单向主线","lanes",p.lanes,2,5,1," 车道","params")
			knob("平面尺度","scale",p.scale,0.7,1.6,0.01," ×","params")
			knob("层间高度","height",p.height,7,14,0.5," m","params")
			knob("道路交角","angle",p.angle,60,120,1,"°","params")
			knob("整体旋转","rotation",p.rotation,-180,180,1,"°","params")
			var row=line(panel)
			btn(row,"自动尺寸",func():app.action("auto_scale"),0,0,36,"保持已选高度与角度，搜索较紧凑的合规尺寸")
			btn(row,"方案比选",func():app.action("compare"),2)
			btn(panel,"游戏复用说明",func():show_reuse_guide(data.kind,data.params),2)
		else:
			caption(panel,"选择自由道路，点两处空地起步。",15,DIM)
			btn(panel,"开始画路   D",func():app.set_mode("draw"),1)
			btn(panel,"游戏复用说明",func():show_reuse_guide(data.kind,data.params),2)
		tip.text=Lang.tr_text("左键选路与拖动调整      右键旋转      中键平移      滚轮缩放")
	_shared()

func show_reuse_guide(kind:String, params:Dictionary={}):
	var g := ReuseGuides.get_guide(kind, params)
	var is_zh := Lang.code=="zh"
	popup.title = g.title_zh if is_zh else g.title_en
	var lines:PackedStringArray = [
		(g.tag_zh if is_zh else g.tag_en),
		"",
		(Lang.tr_text("占地参考：") if is_zh else "Footprint: ") + (g.footprint_zh if is_zh else g.footprint_en),
		(Lang.tr_text("层高建议：") if is_zh else "Levels: ") + (g.levels_zh if is_zh else g.levels_en),
		(Lang.tr_text("车道/半径：") if is_zh else "Lanes/R: ") + (g.lanes_zh if is_zh else g.lanes_en),
		"",
		"【游戏内搭建步骤】" if is_zh else "[In-game Build Steps]",
	]
	for s in (g.steps_zh if is_zh else g.steps_en):
		lines.append(s)
	lines.append("")
	lines.append(("【交通与避坑】" if is_zh else "[Traffic Tips]") + "\n" + (g.tips_zh if is_zh else g.tips_en))
	popup.dialog_text = "\n".join(lines)
	popup.popup_centered(Vector2i(560, 460))

func _shared():
	_horizontal()
	section(panel,"道路检查","10%  /  6 m")
	var report:Dictionary=app.report
	var n=report.issues.size()
	var row=line(panel)
	btn(row,(Lang.tr_text("查看 %d 项提示")%n) if n else "检查明细",func():app.action("check"),4 if n else 0)
	btn(row,"转向一览",func():app.action("routes"))
	clear_children(bottom)
	caption(bottom,"●  "+(Lang.tr_text("发现 %d 项提示")%n if n else Lang.tr_text("未发现冲突")),15,WARN if n else ACC)
	for pair in [["道路总长","%.2f km"%(report.length/1000)],["最大纵坡","%.1f %%"%report.grade],["最小跨越高差","%.1f m"%report.clearance if report.clearance>=0 else "—"],["直达转向","%d / %d"%[report.reachable,report.required] if report.required>0 else "—"]]:
		caption(bottom,"    "+Lang.tr_text(pair[0]),14,DIM)
		caption(bottom,pair[1],16,INK)
	caption(bottom,"",15,DIM,true)
	caption(bottom,"F  全景     T  俯视     H  隐藏界面",14,DIM)

func _pick_panel():
	var r=app.book.by_id[app.selected]
	var e=app.book.data.edits.get(app.selected,{})
	btn(panel,"‹  返回立交方案",func():app.set_mode("select"))
	var multi=app.targets().size()>1
	section(panel,(Lang.tr_text("批量编辑  ·  %d 段")%app.targets().size()) if multi else r.name,r.id)
	var len_m=0.0
	for i in range(1,r.points.size()):
		len_m+=r.points[i].distance_to(r.points[i-1])
	var width="%.1f m"%(r.lanes*3.6+2)
	if e.has("taper"):width+=" → %.1f m"%(e.taper.lanes*3.6+2)
	caption(panel,Lang.tr_text("全长 %.0f m   ·   宽 %s")%[len_m,width],14,DIM)
	var tabs=line(panel,3)
	var modes=["线形","变换","车道"] if multi else ["线形","变换","车道","并行","节点"]
	if not app.tab in modes:app.tab="线形"
	for page in modes:
		var tab_button=btn(tabs,page,func():app.switch_tab(page),1 if app.tab==page else 0,0,34)
		if Lang.code=="en":tab_button.add_theme_font_size_override("font_size",13)
	_horizontal()
	tip.text=Lang.tr_text("Ctrl + 单击多选     PgUp / PgDn 升降     Shift + 拖动调高     Esc 返回")
	if app.tab=="变换":
		_transform_panel(r)
		return
	if app.tab=="车道":
		_lane_panel(r,e)
		return
	if app.tab=="并行":
		_parallel_panel(true)
		return
	if app.tab=="节点":
		_node_panel(r,e)
		return
	knob("道路宽度","lanes",r.lanes,1,6,1," 车道","edits")
	knob("横向弯曲","bend",e.get("bend",0),-75,75,1," m","edits")
	knob("中段抬升","lift",e.get("lift",0),-16,28,0.5," m","edits")
	var row=line(panel)
	btn(row,"重置选段",func():app.action("restore"))
	btn(row,"移除路段",func():app.action("delete"),4)
	if multi:return
	if app.book.can_swap(r):
		var mix=line(panel)
		for k in ["stack","turbine","clover"]:
			btn(mix,{"clover":"环道","stack":"飞跨","turbine":"涡轮"}[k],func():app.swap_ramp(k),2 if e.get("variant",app.book.data.kind)==k else 0)
	_horizontal()
	section(panel,"顺接与分流")
	var next=line(panel)
	btn(next,"从此连接   C",func():app.link_selected(),2)
	btn(next,"从末端延长",func():app.action("extend"))
	if r.role=="custom":
		var pair=line(panel)
		btn(pair,"补反向双幅",func():app.action("parallel"))
		btn(pair,"右侧平行复制",func():app.action("along"))
		if r.lanes>=1 and app.book.dependents(r.id).size()==1 and r.get("target","")=="":
			section(panel,"末端分流","左 + 右")
			var group=line(panel,5)
			if r.lanes==1:
				btn(group,"1+1 空中分叉",func():app.split_tail(1),2)
			else:
				for i in range(1,r.lanes):
					btn(group,"%d+%d"%[i,r.lanes-i],func():app.split_tail(i))
		if r.get("source","")=="" and r.get("target","")=="":
			btn(panel,"反转方向",func():app.action("reverse"))
		if r.has("path_tangents") and r.lanes==1:
			btn(panel,"四象限复制 ×4",func():app.action("quad_copy"),2)
	caption(panel,"拖动路面改变走向，Shift 拖动调高。\n修改中段时两端接点保持固定。",14,DIM)
	tip.text=Lang.tr_text("Ctrl + 单击多选     Shift + 拖动调高     Tab 换目标     PageUp / PageDown 升降")

func _draw_panel():
	var linking=app.mode=="link"
	section(panel,"智能连接" if linking else "自由道路","单向")
	var status="①  选起点" if app.first.is_empty() else ("②  选终点" if app.last.is_empty() else "③  调整后确认")
	caption(panel,status,18,ACC)
	var submit=line(panel,5)
	submit.custom_minimum_size.y=40
	var confirm=btn(submit,"确认建造   Enter",func():app.action("apply"),1,0,40)
	confirm.disabled=app.last.is_empty()
	btn(submit,"取消   Esc",func():app.cancel(),0,90,40)
	if app.last.is_empty():
		caption(panel,"指向车道自动吸附，Tab 切换目标。" if linking else "点空地自由绘制，靠近车道自动吸附。",14,DIM)
		caption(panel,"按住 Alt 临时关闭吸附。" if not linking else "沿箭头方向从起点接入终点。",14,DIM)
	for s in [app.first,app.last]:
		if not s.is_empty():caption(panel,app.anchor_label(s),14,ACC)
	if not app.last.is_empty():
		var gate=app.junction.link
		if linking and gate.current(app) and not gate.result.ok:
			caption(panel,gate.message(),15,WARN)
			var ends=line(panel)
			btn(ends,Lang.tr_text("改选起点","Change start"),func():gate.choose_end("first");app.refresh_preview();sync())
			btn(ends,Lang.tr_text("改选终点","Change end"),func():gate.choose_end("last");app.refresh_preview();sync())
		if linking and gate.current(app) and gate.result.get("grade_overridden",false):
			caption(panel,Lang.tr_text("已确认保留 %.2f%% 纵坡；净空、碰撞和接缝已复核。","Keeping %.2f%% by choice. Clearance, collisions and joints were rechecked.")%[gate.result.grade],15,WARN)
		var offer=Lang.tr_text("采纳建议","Use suggestion") if linking and not gate.proposal.is_empty() else "自动试算弯度和高度"
		if linking and gate.proposal.get("grade_override",false):offer=Lang.tr_text("仍保留当前坡度","Keep current grade")
		btn(panel,offer,func():app.action("auto_link"),2)
		if linking and app.first.get("lane",0)>0 and app.last.get("lane",0)>0:
			section(panel,"智能匝道求解")
			var ramps=line(panel,4)
			for pair in [["direct","直转"],["loop","环道"],["turbine","涡轮"],["flyover","飞跨"]]:
				var rb=btn(ramps,pair[1],func():app.solve_desktop_ramp(pair[0]),2,0,34)
				if Lang.code=="en":rb.add_theme_font_size_override("font_size",12)
	if not linking:
		btn(panel,Lang.tr_text("并行绘制    ·    ")+Lang.tr_text("已开启" if app.pairing else "关闭"),func():app.toggle_pair("pair"),2 if app.pairing else 0)
		if app.pairing:_parallel_panel(false)
	_horizontal()
	knob("车道数量","lanes",app.pen.lanes,1,6,1," 车道","pen")
	knob("绕行偏移","bend",app.pen.bend,-150,150,1," m","pen")
	knob("中段抬升","lift",app.pen.lift,0,36,0.5," m","pen")
	if not linking:
		knob("落点高度","y",app.pen.y,0,PEN_HEIGHT_MAX,0.5," m","pen")
		section(panel,"快捷层高")
		var floors=line(panel,4)
		for h in [0,9,18,27,36]:
			var fb=btn(floors,str(h)+"m",func():app.change("pen","y",float(h));sync(),2 if is_equal_approx(app.pen.y,float(h)) else 0,0,32)
			fb.add_theme_font_size_override("font_size",12)
	var row=line(panel)
	btn(row,"向左绕",func():app.action("left"))
	btn(row,"顺接",func():app.action("straight"))
	btn(row,"向右绕",func():app.action("right"))
	tip.text=Lang.tr_text("点选两端生成预览      Tab 换目标      [  ] 调整弯度      Enter 建造      Esc 取消")

func _parallel_panel(existing:bool):
	if existing:section(panel,"并行道路","含原路")
	var row=line(panel)
	btn(row,"左侧" if app.on_left else "右侧",func():app.toggle_pair("side"),2)
	btn(row,"交替反向" if app.alternating else "全部同向",func():app.toggle_pair("reverse"),2)
	knob("总数","copies",app.tools.copies,2,5,1," 条","tools")
	knob("边缘净距","gap",app.tools.gap,0,45,0.5," m","tools")
	if existing:
		caption(panel,"方向以原路行驶方向为准。\n新增道路会跟随原路线形。",14,DIM)
		btn(panel,"创建平行道路",func():app.place_parallel(),1,0,42)
		btn(panel,"取消预览",func():app.switch_tab("线形"))

func _node_panel(r,e):
	section(panel,"编辑节点",Lang.tr_text("已有 %d 个")%e.get("nodes",[]).size())
	knob("沿路位置","station",app.station*100,1,99,1,"%%","station")
	var row=line(panel)
	btn(row,"插入   N",func():app.node_op("add"),2)
	btn(row,"删除最近点",func():app.node_op("erase")).disabled=e.get("nodes",[]).is_empty()
	caption(panel,"橙圈标出插入或切割位置。\n拖动绿点可改变相邻区段。\n按住 Shift 拖动节点调整高度。",14,DIM)
	_horizontal()
	var can=r.role=="custom" and not e.has("taper")
	btn(panel,"从此处切割   X",func():app.node_op("split"),1).disabled=not can
	caption(panel,"只切割普通自绘道路。预设、渐变、\n派生分支与平行组暂不支持。",14,DIM)

func _lane_panel(r,e):
	var count=maxi(r.lanes,e.get("taper",{}).get("lanes",1))
	app.lane_index=clampi(app.lane_index,1,count)
	section(panel,"逐道替换","行车方向左 → 右")
	var row=line(panel,4)
	for i in range(1,count+1):
		var label=app.Section.KINDS[app.Section.kind(r,i)]
		var word=Lang.tr_text(label)
		if count>=4 and Lang.code=="en":word={"普通":"Gen","公交":"Bus","应急":"SOS","封闭":"Off"}[label]
		var b=btn(row,str(i)+"\n"+word,func():app.lane_index=i;sync(),2 if app.lane_index==i else 0,0,48,label)
		b.add_theme_font_size_override("font_size",12 if count>=5 else 13)
	var kinds=line(panel,4)
	for k in app.Section.KINDS:
		var type_button=btn(kinds,app.Section.KINDS[k],func():app.set_lane(k),1 if k==app.Section.kind(r,app.lane_index) else 0)
		if Lang.code=="en":type_button.add_theme_font_size_override("font_size",13)
	caption(panel,"应急与封闭车道不参与通行。",14,DIM)
	_horizontal()
	var active=e.has("taper")
	btn(panel,"取消渐变" if active else "局部拓宽 / 缩窄",func():app.toggle_taper(),2 if active else 1)
	if active:
		var t=e.taper
		knob("区间车道数","lanes",t.lanes,1,6,1," 道","taper")
		knob("起始位置","start",t.start,0,95,1,"%%","taper")
		knob("结束位置","end",t.end,5,100,1,"%%","taper")
		knob("单端过渡长","fade",t.fade,5,120,5," m","taper")
		caption(panel,"左侧固定，区间过短时自动压缩过渡。",13,DIM)

func _transform_panel(r):
	section(panel,"整体升降",Lang.tr_text("起 %.1f  →  末 %.1f m")%[r.points[0].y,r.points[-1].y])
	knob("升降步长","step_y",app.tools.step_y,0.5,12,0.5," m","tools")
	var row=line(panel)
	btn(row,"降低  PgDn",func():app.pose(Vector3.DOWN*app.tools.step_y))
	btn(row,"抬升  PgUp",func():app.pose(Vector3.UP*app.tools.step_y),2)
	btn(panel,"按两端标高自动匀坡",func():app.smooth_profile())
	_horizontal()
	knob("平移步长","step",app.tools.step,0.5,30,0.5," m","tools")
	var move=line(panel,4)
	for k in ["西","北","南","东"]:
		btn(move,k,func():app.pose({"西":Vector3.LEFT,"北":Vector3.FORWARD,"东":Vector3.RIGHT,"南":Vector3.BACK}[k]*app.tools.step))
	knob("旋转步长","turn",app.tools.turn,1,90,1,"°","tools")
	var angle=line(panel)
	btn(angle,"左旋",func():app.pose(Vector3.ZERO,app.tools.turn))
	btn(angle,"右旋",func():app.pose(Vector3.ZERO,-app.tools.turn))
	caption(panel,"已连接的端点保持吸附，邻段缓接。\nCtrl + 左键多选，Ctrl + A 全选。",14,DIM)
	btn(panel,"重置变换",func():app.clear_pose())
