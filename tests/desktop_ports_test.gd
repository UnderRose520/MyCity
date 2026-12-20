extends "res://tests/mainlines_test.gd"
## Switch from the public mobile tool to the desktop keyboard and route dialog.
func switch_view():
	for down in [true,false]:
		var ev=InputEventKey.new()
		ev.keycode=KEY_F8
		ev.pressed=down
		Input.parse_input_event(ev)
		Input.flush_buffered_events()
		await frames(2)
	await frames(4)

func click_in(parent:Node,caption:String):
	var options=[]
	for b in parent.find_children("*","Button",true,false):
		if not b.is_visible_in_tree():continue
		options.append(b.text)
		if b.text!=caption:continue
		var box=b.get_global_rect()
		var at=box.get_center()
		if b.get_viewport()!=root:at+=Vector2(b.get_window().position)
		# Enter the embedded dialog before clicking. A click at a new
		# coordinate alone does not replay the mouse crossing its boundary.
		var motion_event=InputEventMouseMotion.new()
		motion_event.position=at
		motion_event.global_position=at
		Input.parse_input_event(motion_event)
		Input.flush_buffered_events()
		check(b.get_viewport().gui_get_hovered_control()==b,"Hover "+caption)
		print(tag," click ",caption," ",at)
		for down in [true,false]:
			var ev=InputEventMouseButton.new()
			ev.position=at
			ev.global_position=at
			ev.pressed=down
			ev.button_index=MOUSE_BUTTON_LEFT
			Input.parse_input_event(ev)
			Input.flush_buffered_events()
			# Keep the synthetic click together, without OS cursor updates
			# between down and up on the isolated Windows desktop.
			if down:check(b.button_pressed,"Down "+caption)
		await frames(4)
		return true
	check(false,"No button "+caption+" in "+str(options))
	return false

func photograph(page:String):
	await RenderingServer.frame_post_draw
	check(root.get_texture().get_image().save_png(out_dir+tag+"_"+page+".png")==OK,"PNG "+page)

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	out_dir=ProjectSettings.globalize_path("res://.local/qa/p1i/release/ui/desktop/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:await switch_view()
	root.size=Vector2i(844,390)
	await frames(6)
	ui=app.mobile
	pen=ui.mainlines
	tag="input"
	await blank()
	await press("draw")
	await press("mainlines")
	var c=ui.map_rect.get_center()
	var d=Vector2(ui.map_rect.size.y*0.28,0).rotated(0.25)
	await drag(c-d,c+d,"ground")
	await press("ml_level")
	d=d.rotated(1.27)
	await drag(c-d,c+d,"elevated")
	await press("ok")
	verify_ports("desktop fixture")
	var stable=app.book.data.duplicate(true)
	await switch_view()
	root.size=Vector2i(1440,900)
	await frames(6)
	check(not app.mobile_enabled,"F8 to keyboard")
	print("mobile replay ",steps)
	for lang in ["zh","en"]:
		tag=lang
		app.language(lang)
		await frames(5)
		if not await click_in(app.hud.panel,Lang.tr_text("转向一览")):break
		check(app.menu.visible,"Open dialog")
		await photograph("entries")
		var entry=app.report.ports[0]
		var title=pen.ports._short(entry)
		if not await click_in(app.list_panel,title):break
		await photograph("targets")
		if not await click_in(app.list_panel,ui.t("全部入口","All entries")):break
		if not await click_in(app.list_panel,title):break
		var dest=app.report.ports.filter(func(x):return x.exit==entry.entry)[0]
		var text=ui.t("入 %s → 出 %s","In %s → Out %s")%[entry.entry,dest.exit]
		if not await click_in(app.list_panel,text+"  ·  "+ui.t("可达","Open")):break
		check(app.selected==entry.entry and not app.menu.visible and app.verifier.stats.queries==1,"Inspect requested route")
		await photograph("route")
		check(app.book.data==stable,"No writes on inspect")
		await switch_view()
		check(app.mobile_enabled,"F8 back")
		await switch_view()
		check(not app.mobile_enabled and app.book.data==stable,"F8 round trip")
	print("desktop_ports_test passed=",passed," failed=",failed)
	quit(mini(failed,1))
