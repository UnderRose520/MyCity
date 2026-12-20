extends SceneTree
var app
func _initialize():
	call_deferred("start")
func shot(path):
	for frame in range(4):
		await process_frame
	await RenderingServer.frame_post_draw
	var result=root.get_texture().get_image().save_png("res://.local/qa/"+path+".png")
	print("shot ",path," ",result," ",app.report.issues)
func start():
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await shot("overview")
	app.action("routes")
	await shot("routes")
	app.menu.hide()
	app.action("compare")
	await shot("compare")
	app.menu.hide()
	app.template("stack")
	app.hud.note.hide()
	await shot("stack")
	app.site.span=241
	app.site.pitch=0.42
	app.site.focus.y=7
	app._cam_moved()
	await shot("close")
	app.action("top")
	app.site.span=420
	app._cam_moved()
	app.locate("W_N")
	await shot("pick")
	app.set_mode("link")
	await shot("link")
	app.template("trumpet")
	app.hud.note.hide()
	await shot("trumpet")
	app.template("turbine")
	app.hud.note.hide()
	await shot("turbine")
	app.template("cross")
	app.action("top")
	app.hud.note.hide()
	app.set_mode("link")
	var b=app.book
	app.click(app.site.cam.unproject_position(b.frame(b.by_id.W_E,0.17,3).p))
	app.click(app.site.cam.unproject_position(b.frame(b.by_id.N_S,0.83,3).p))
	await shot("draft")
	quit()
