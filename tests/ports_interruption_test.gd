extends "res://tests/curve_ui_test.gd"

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	render=DisplayServer.get_name()!="headless"
	out_dir="res://.local/qa/p1f/ports_interruption/"+("render/" if render else "logic/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	screen=Vector2i(640,360)
	root.size=screen
	await frames(5)
	for lang in ["zh","en"]:
		tag=lang+"_640"
		app.language(lang)
		ui.resize()
		await frames(4)
		checkpoint("interruption")
		await blank()
		await press("draw")
		await press("snap")
		var c=ui.map_rect.get_center()
		for d in [Vector2(145,0), Vector2(0,109)]:
			await tap(c-d)
			await tap(c+d)
			await press("ok")
			await press("new_start")
		await tap(c+Vector2(-116,25))
		var last=app.first.duplicate()
		var n=app.book.past.size()
		check(ui.buttons.has("check") and not last.is_empty(),"Draft on a crossing with a conflict")
		await press("check")
		await press("port_pairs")
		if ui.mainlines.ports.editing:await press("cancel")
		check(not ui.mainlines.ports.editing and ui.page=="check","No stranded pairing editor")
		check(app.first==last and app.book.past.size()==n and app.mode=="draw","Do not cancel a pending drawing")
		if failed:break
		await shot("interrupted")
		await press("check")
		await press("cancel")
		check(app.mode=="draw" and app.first.is_empty(),"Explicit cancellation")
		await press("undo")
		check(app.book.roads.size()==1,"Undo only the latest build")
		await press("redo")
		check(app.book.roads.size()==2,"Restore latest build")
		await press("done")
		await press("check")
		await press("port_pairs")
		check(ui.mainlines.ports.editing,"Review after leaving pencil")
		await press("cancel")
		check(not ui.mainlines.ports.editing and ui.page=="check","Cancel pairing returns to review")
		await press("back")
		await press("back")
		checkpoint("")
	var report=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	report.store_string(JSON.stringify({"events":trace,"actions":steps,"failed":failed,"errors":errors,"pages":measures},"\t"))
	report.close()
	print("ports_interruption_test passed=",passed," failed=",failed)
	quit(mini(failed,1))
