extends "res://tests/branch_touch_test.gd"
## Open a historical public drawing via the file picker, then exercise only UI.
func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	render=DisplayServer.get_name()!="headless"
	out_dir=ProjectSettings.globalize_path("res://.local/qa/p1f/review/")+("render/" if render else "logic/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	DirAccess.make_dir_recursive_absolute("user://plans")
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	for i in CASES.size():
		var size=CASES[i]
		screen=Vector2i(size[0],size[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,size[0],size[2]]
			app.language(lang)
			ui.sim_insets=Vector4(size[2],3 if size[2] else 0,size[3],9 if size[2] else 0)
			ui.resize()
			await frames(5)
			var name=tag+"_plan.json"
			var source="res://.local/qa/p1f/touch/previous/.local/qa/p1f/touch/render/previous/"+name
			if not FileAccess.file_exists(source):source="res://build/P1F/previous/"+name
			var file="user://plans/"+name
			if DirAccess.copy_absolute(ProjectSettings.globalize_path(source),ProjectSettings.globalize_path(file))!=OK:
				await abort("Missing historical replay")
			var hash=FileAccess.get_sha256(file)
			checkpoint("old")
			await press("menu")
			await press("open")
			await press("file_"+name)
			var original=app.book.data.duplicate(true)
			var history=app.book.past.size()
			check(app.report.issues.size()==1 and app.report.issues[0].detail.code=="uncut","Retained overlap")
			await press("check")
			await shot("issue")
			await press("trim_0")
			if not is_instance_valid(ui.review.preview):await abort("No preview")
			check(app.book.data==original and app.book.past.size()==history,"Private trim")
			await shot("preview")
			await press("cancel")
			check(app.road_view.visible and app.book.data==original and app.book.past.size()==history,"Discard")
			await press("check")
			await press("trim_0")
			await press("ok")
			check(app.report.issues.is_empty() and app.book.past.size()==history+1,"One commit")
			await press("undo")
			check(app.book.data==original,"Undo exact")
			await press("redo")
			check(app.report.issues.is_empty() and FileAccess.get_sha256(file)==hash,"Redo without overwriting")
			await shot("after")
			checkpoint("vehicles")
			var branch=app.book.roads[-1]
			await tap(world(Book.frame(branch,0.72).p))
			if app.selected!=branch.id:await abort("Wrong branch pick")
			await press("menu")
			await press("inspect_lane")
			for j in 240:
				if ui.review.ticket.is_empty():break
				await process_frame
			var checks=ui.review.results
			check(checks.size()==3 and checks.all(func(r):return r.ok and r.verified and r.path.size()==2),"Three real cross-seam vehicle sweeps")
			coverage.append({"case":tag,"branch":branch.id,"checks":checks.duplicate(true)})
			await shot("verified")
			await press("back")
			await press("back")
			checkpoint("")
			completed.append(tag)
			if "--quick" in OS.get_cmdline_user_args():break
		if "--quick" in OS.get_cmdline_user_args():break
	dump()
	print("junction_ui_test passed=",passed," failed=",failed," cases=",completed.size()," minimum=",minimum)
	quit(int(failed>0))
