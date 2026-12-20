extends SceneTree
## Render an identical cloverleaf through two mobile interfaces. The launcher
## passes a dedicated comparison directory and a build label after "--".
const Book = preload("res://core/blueprint.gd")
const Lang = preload("res://core/i18n.gd")
const SIZES := [Vector2i(640,360),Vector2i(780,360),Vector2i(844,390),Vector2i(915,412)]
var app
var ui
var release := ""
var out := ""
var modern := false
var rows := []
var errors := []
var checks := 0
var tag := ""

func _initialize():
	call_deferred("_run")

func verify(ok: bool, name: String) -> void:
	checks+=1
	if not ok:
		errors.append(tag+" "+name)
		print("FAIL ",tag," ",name)

func wait_frames(n:=2):
	for i in n:
		await process_frame

func rect_numbers(rect: Rect2) -> Array:
	return [rect.position.x,rect.position.y,rect.size.x,rect.size.y]

func legacy_label() -> Rect2:
	# Mirror the P1 canvas draw condition and live font metrics. The overlay
	# is not a Control, so its draw rect is not in the widget tree.
	var point = ui._point()
	var caption: String = ui.t("点选道路","Tap a road")
	if not app.selected.is_empty():
		caption = ui._current().name + "   ·   %.1f m"%point.y
	var width: float = ui.root.theme.default_font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,14).x+26
	if width>ui.map_rect.size.x:
		return Rect2()
	var label := Rect2(ui.map_rect.position.x+4,ui.map_rect.end.y-34,width,30)
	if point!=null and label.grow(12).has_point(app.site.cam.unproject_position(point)):
		return Rect2()
	return label

func accepted(pos: Vector2) -> bool:
	return ui.accepts_map(pos) if modern else ui.map_rect.has_point(pos)

func fit_common(size: Vector2i) -> void:
	# Remove UI-specific focus displacement only from the projection. Keep
	# controls, hit regions, selection logic and label drawing untouched.
	var site = app.site
	var before: Rect2 = site.mobile_rect
	site.mobile_rect = Rect2(Vector2.ZERO,Vector2(size))
	site.focus = Vector3.ZERO
	site.span = 620.0
	site.yaw = deg_to_rad(27.0)
	site.pitch = deg_to_rad(54.0)
	site.update_camera()
	site.mobile_rect = before
	ui.redraw()

func record(size: Vector2i, lang: String, state: String, tap_position: Vector2):
	ui.note.hide()
	fit_common(size)
	await wait_frames(3)
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	verify(image.get_size()==size,"window size")
	var path := tag+"_"+state+".png"
	verify(image.save_png(out.path_join(path))==OK,"screenshot")
	var blocks := []
	var label: Rect2
	if modern:
		blocks = ui.blocks.duplicate()
		label = ui.label_rect
	else:
		for node in ui.root.get_children():
			if node is Panel and node.visible:
				blocks.append(node.get_global_rect())
		verify(blocks.size()==2,"expected P1 top and bottom panels")
		label = legacy_label()
	var safe: Rect2 = ui.safe
	var occluders := blocks.duplicate()
	if label.has_area():
		occluders.append(label)
	var total := 0
	var interactive := 0
	var clear := 0
	var both := 0
	for y in size.y:
		for x in size.x:
			var p := Vector2(x+0.5,y+0.5)
			if not safe.has_point(p):
				continue
			total+=1
			var usable := accepted(p)
			interactive += int(usable)
			var obscured := false
			for rect: Rect2 in occluders:
				if rect.has_point(p):
					obscured = true
					break
			if not obscured:
				clear+=1
				both+=int(usable)
	verify(total>0 and interactive>0 and clear>0,"measurable safe area")
	var camera := app.site.cam as Camera3D
	var c := camera.unproject_position(Vector3.ZERO)
	verify(c.distance_to(Vector2(size)*0.5)<0.03,"fixed center")
	var hit: Vector2 = camera.unproject_position(Book.frame(app.book.by_id.W_E,0.32,2).p)
	verify(hit.distance_to(tap_position)<0.03,"fixed tap point")
	var keys := []
	for id in ui.buttons:
		if ui.buttons[id].is_visible_in_tree():
			keys.append(id)
	var row := {"version":release,"width":size.x,"height":size.y,"lang":lang,"state":state,
		"safe":rect_numbers(safe),"blocks":blocks.map(rect_numbers),"label":rect_numbers(label),
		"total":total,"interactive":interactive,"clear":clear,"both":both,"buttons":keys,
		"selected":app.selected,"lane":app.lane_index,"tap":[hit.x,hit.y],"image":path,
		"position":[camera.position.x,camera.position.y,camera.position.z],
		"focus":[app.site.focus.x,app.site.focus.y,app.site.focus.z],
		"span":app.site.span,"yaw":app.site.yaw,"pitch":app.site.pitch}
	rows.append(row)
	print(tag," ",state," active=",interactive," clear=",clear," total=",total)

func tap(p: Vector2):
	verify(accepted(p),"map accepts road tap")
	for pressed in [true,false]:
		var ev := InputEventScreenTouch.new()
		ev.index = 0
		ev.position = p
		ev.pressed = pressed
		root.push_input(ev,true)
		await process_frame
	await wait_frames(2)

func press(key: String):
	if not ui.buttons.has(key):
		verify(false,"missing action "+key)
		return
	var button: Button = ui.buttons[key]
	var point := button.get_global_rect().get_center()
	verify(not accepted(point),"button outside map "+key)
	for down in [true,false]:
		var click := InputEventMouseButton.new()
		click.position = point
		click.global_position = point
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		root.push_input(click,true)
		await process_frame
	await wait_frames(2)

func _run():
	var args := OS.get_cmdline_user_args()
	if args.size()!=2 or args[0] not in ["old","new"]:
		push_error("Expected -- old|new ABSOLUTE_OUTPUT_PATH")
		quit(1)
		return
	release = args[0]
	out = args[1]
	DirAccess.make_dir_recursive_absolute(out)
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	await wait_frames(4)
	if not app.mobile_enabled:
		app.toggle_mobile()
	ui=app.mobile
	modern = ui.has_method("accepts_map")
	verify(modern==(release=="new"),"correct comparison interface")
	app.cars.set_process(false)
	await wait_frames(3)
	for size in SIZES:
		root.size=size
		await wait_frames(8)
		for lang in ["zh","en"]:
			tag="%s_%s_%d_%d"%[release,lang,size.x,size.y]
			app.reset_pick()
			app.language(lang)
			app.book.data=Book.fresh("clover")
			app.book.past.clear()
			app.book.future.clear()
			ui.activate()
			app.rebuild(true)
			ui.sync()
			await wait_frames(3)
			fit_common(size)
			verify(root.size==size and root.get_visible_rect().size==Vector2(size),"logical viewport")
			verify(Lang.code==lang,"locale")
			var pos: Vector2 = app.site.cam.unproject_position(Book.frame(app.book.by_id.W_E,0.32,2).p)
			await record(size,lang,"browse",pos)
			await tap(pos)
			verify(app.selected=="W_E" and app.lane_index==2,"select west to east lane 2")
			await record(size,lang,"selected",pos)
			await press("lanes")
			verify(ui.page=="lanes" and app.selected=="W_E","open selected road lane controls")
			rows.back()["lane_steps"] = 2 if ui.page=="lanes" and app.selected=="W_E" else -1
	var file := FileAccess.open(out.path_join(release+".json"),FileAccess.WRITE)
	file.store_string(JSON.stringify({"engine":Engine.get_version_info().string,
		"checks":checks,"errors":errors,"rows":rows},"  "))
	file.close()
	print("ux_compare ",release," rows=",rows.size()," checks=",checks," failed=",errors.size())
	quit(mini(1,errors.size()))
