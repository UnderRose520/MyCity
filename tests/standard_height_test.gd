extends "res://tests/mobile_test.gd"

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(OUT)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	for spec in [[640,360,0,0],[821,369,8,52],[821,369,52,8]]:
		screen=Vector2i(spec[0],spec[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,spec[0],spec[2]]
			app.language(lang)
			ui.sim_insets=Vector4(spec[2],3 if spec[2] else 0,spec[3],9 if spec[2] else 0)
			ui.resize()
			await fixture("empty")
			if ui.compact:
				await press("menu")
				await press("settings")
				await press("standard")
				await press("back")
				await press("menu")
			check(not ui.compact,"Standard UI")
			await test_grade_override()
			await test_grade_repair()
			await fixture("empty")
			await test_draw()
	var f=FileAccess.open(OUT+"standard.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"errors":errors,"passed":passed,"failed":failed,"screenshots":screenshots,"events":events,"pages":measures}))
	f.close()
	print("standard_height_test passed=",passed," failed=",failed," screenshots=",screenshots," minimum=",minimum)
	quit(int(failed>0))
