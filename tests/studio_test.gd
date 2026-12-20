extends SceneTree
var app
var passed=0
var failures=0

func check(ok:bool,title:String):
	if ok:passed+=1
	else:
		failures+=1
		printerr("FAIL  ",title)

func _initialize():
	call_deferred("run")

func tap(pos):
	for state in [true,false]:
		var ev=InputEventMouseButton.new()
		ev.position=pos
		ev.pressed=state
		ev.button_index=MOUSE_BUTTON_LEFT
		root.push_input(ev,true)
		await process_frame

func run():
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	for j in 4:await process_frame
	check(app.report.reachable==12,"start")
	await tap(app.hud.actions.draw.get_global_rect().get_center())
	check(app.mode=="draw","toolbar press")
	await tap(app.hud.actions.select.get_global_rect().get_center())
	check(app.mode=="select","return to select")
	var grid=app.hud.panel.get_child(1)
	await tap(grid.get_child(4).get_global_rect().get_center())
	check(app.book.data.kind=="trumpet" and app.report.reachable==6,"template button")
	var slider=app.hud.panel.find_children("*","HSlider",true,false)[0]
	await tap(slider.global_position+slider.size*Vector2(0.98,0.5))
	check(app.book.data.params.lanes==5 and not app.pending,"slider applied")
	await tap(app.hud.actions.undo.get_global_rect().get_center())
	check(app.book.data.params.lanes==3,"undo from button")
	app.template("cross")
	app.action("top")
	app.set_mode("link")
	var b=app.book
	var a=app.site.cam.unproject_position(b.frame(b.by_id.W_E,0.17,3).p)
	var z=app.site.cam.unproject_position(b.frame(b.by_id.N_S,0.83,3).p)
	await tap(a)
	await tap(z)
	check(app.first.get("id")=="W_E" and app.first.get("lane")==3,"start lane "+str(app.first))
	check(app.last.get("id")=="N_S" and app.last.get("lane")==3,"end lane "+str(app.last))
	var gate=app.junction.link
	print("Initial: ",gate.result)
	var pen=app.pen.duplicate()
	app.action("auto_link")
	for frame in 60:
		if not gate.searching():break
		await process_frame
	check(app.pen==pen,"Find cannot change the pen")
	if not gate.result.ok:
		print("Proposed: ",gate.proposal)
		check(not gate.proposal.is_empty(),"Alternative exists")
		app.action("auto_link")
	check(gate.result.ok,"Reviewed connection")
	app.action("apply")
	print("custom ",app.report)
	check(app.report.reachable==5 and app.report.issues.is_empty(),"custom link")
	check(b.by_id.has("C1"),"generated link")
	app.action("undo")
	check(app.report.reachable==4,"undo")
	app.action("redo")
	check(app.report.reachable==5,"redo")
	app.change("params","rotation",30)
	app.commit_changes()
	check(app.report.reachable==5,"anchor after rotate")
	var dir="user://qa/"
	DirAccess.make_dir_recursive_absolute(dir)
	app.file_mode="save"
	var path=dir+"样例.json"
	app.file_selected(path)
	app.template("empty")
	check(app.report.length==0,"clear")
	app.file_mode="open"
	app.file_selected(path)
	check(app.report.reachable==5 and b.data.extra.size()==1,"reload")
	app.file_mode="export"
	app.file_selected(dir+"road.glb")
	var doc=GLTFDocument.new()
	var state=GLTFState.new()
	check(doc.append_from_file(dir+"road.glb",state)==OK and state.get_meshes().size()>=3,"GLB import")
	check(not b.load_json("[]") and not b.load_json('{"kind":"fake","format":1}'),"invalid file")
	app.template("empty")
	app.set_mode("draw")
	await tap(Vector2(525,420))
	app.change("pen","y",9)
	await tap(Vector2(1160,576))
	app.action("apply")
	check(b.roads.size()==1,"free drawing")
	if not b.roads.is_empty():
		check(b.roads[0].points[0].y==0 and b.roads[0].points[-1].y==9,"separate start and finish heights")
		app.action("parallel")
		check(b.roads.size()==2 and b.roads[1].points[0].y==9,"reverse parallel")
		app.file_mode="save"
		app.file_selected(path)
		app.file_mode="open"
		app.file_selected(path)
		check(b.roads.size()==2 and b.roads[1].points[0].y==9,"reload parallel")
		app.selected="C1"
		app.action("extend")
		check(app.first.get("id")=="C1" and app.first.t==1.0,"extend")
		app.set_mode("select")
		var p=app.site.cam.unproject_position(b.frame(b.roads[0],0.5).p)
		app.click(p)
		app.move_point(p+Vector2(40,-5),false)
		app.finish_drag()
		check(b.data.edits.has("C1"),"move it")
		app.action("restore")
		check(b.data.edits.is_empty(),"reset segment")
		app.action("delete")
		check(b.roads.is_empty(),"remove")
	app.set_mode("draw")
	app.pen.lanes=4
	await tap(Vector2(468,420))
	await tap(Vector2(815,510))
	app.action("apply")
	app.split_tail(2)
	check(b.roads.size()==3 and b.roads[1].lanes==2 and b.roads[2].lanes==2,"split 2+2")
	check(app.report.issues.is_empty(),"fork contacts "+str(app.report.issues))
	app.action("undo")
	check(b.roads.size()==1,"undo whole fork")
	app.action("redo")
	check(b.roads.size()==3,"redo whole fork")
	check(b.load_json(JSON.stringify(b.data)),"persist fork")
	app.template("stack")
	app.locate("W_N")
	app.swap_ramp("clover")
	check(b.by_id.W_N.role=="loop" and b.by_id.S_W.role=="ramp","local swap")
	check(b.can_swap(b.by_id.W_N),"restore loop by selection")
	app.action("undo")
	app.change("params","scale",0.7)
	app.commit_changes()
	app.action("auto_scale")
	check(app.report.issues.is_empty(),"auto fit")
	app.template("clover")
	app.selected="W_E"
	app.change("edits","lift",1.0)
	app.commit_changes()
	check(app.report.reachable==12,"follow road")
	app.action("check")
	await process_frame
	app.menu.hide()
	app.action("routes")
	await process_frame
	await process_frame
	app.menu.hide()
	app.action("compare")
	await process_frame
	app.menu.hide()
	app.action("help")
	await process_frame
	app.hud.popup.hide()
	print("studio_test passed=",passed," failed=",failures)
	quit(mini(1,failures))
