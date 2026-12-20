extends SceneTree
var app
var passed=0
var errors=0
var shots=false
func _initialize():
	call_deferred("run")

func check(ok:bool, label:String):
	if ok:passed+=1
	else:
		errors+=1
		push_error(label)

func shot(s):
	if not shots:return
	app.hud.note.hide()
	for i in 4:await process_frame
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute("res://.local/qa/p1i/release/ui/desktop")
	check(root.get_texture().get_image().save_png("res://.local/qa/p1i/release/ui/desktop/"+s+".png")==OK,"capture "+s)

func tap(pos:Vector2,ctrl=false):
	for pressed in [true,false]:
		var click=InputEventMouseButton.new()
		click.position=pos
		click.button_index=MOUSE_BUTTON_LEFT
		click.ctrl_pressed=ctrl
		click.pressed=pressed
		root.push_input(click,true)
		await process_frame

func press(text):
	for i in 6:await process_frame
	for button in app.hud.panel.find_children("*","Button",true,false):
		if button.text==text:
			print("press ",text," ",button.get_global_rect())
			await tap(button.get_global_rect().get_center())
			return
	check(false,"Missing button "+text)

func run():
	shots="--shots" in OS.get_cmdline_user_args()
	# The off-screen test window can still receive desktop shortcuts. Only
	# the explicit root.push_input events below belong to the recorded edit.
	if DisplayServer.get_name()!="headless":
		DisplayServer.window_set_input_event_callback(Callable(),root.get_window_id())
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	var book=app.book
	app.template("empty")
	app.action("top")
	app.set_mode("draw")
	app.pen.lanes=3
	app.pen.y=7.0
	app.pen.bend=28.0
	app.tools.copies=3
	app.tools.gap=5.0
	await press("并行绘制    ·    关闭")
	check(app.pairing,"toggle pair")
	await tap(Vector2(515,560))
	await tap(Vector2(1125,428))
	check(app.pen.lanes==3 and app.pen.bend==28.0 and app.pen.y==7.0,
		"parallel preview retained configured pen "+str(app.pen))
	await shot("pair")
	app.action("apply")
	check(book.roads.size()==3,"three parallel")
	if book.roads.size()<3:quit(1);return
	check(absf(book.roads[1].points[-1].distance_to(book.roads[0].points[0])-17.8)<0.01,"edge spacing")
	check(book.roads[2].points[0].x<book.roads[2].points[-1].x,"alternate direction")
	app.action("undo")
	check(book.roads.is_empty(),"one undo")
	app.action("redo")
	app.set_group(["C1"])
	await press("变换")
	await press("抬升  PgUp")
	check(is_equal_approx(book.by_id.C1.points[0].y,8),"elevation")
	check(is_equal_approx(book.by_id.C2.points[0].y,8),"follow elevation")
	await tap(app.site.cam.unproject_position(book.frame(book.by_id.C2,0.5).p),true)
	check(app.targets().size()==2,"ctrl group")
	app.pose(Vector3.UP*3)
	check(is_equal_approx(book.by_id.C2.points[0].y,11),"no double transform")
	await shot("transform")
	var before=book.by_id.C1.points[0]
	app.pose(Vector3(5,0,0),20)
	check(before.distance_to(book.by_id.C1.points[0])>5,"rigid pose")
	app.action("undo")
	check(before.distance_to(book.by_id.C1.points[0])<0.001,"undo pose")
	app.set_group(["C1"])
	app.switch_tab("车道")
	await press("局部拓宽 / 缩窄")
	check(book.by_id.C1.has("widths"),"enable taper")
	app.change("taper","start",20)
	app.change("taper","end",80)
	app.change("taper","fade",24)
	app.commit_changes()
	await press("1\n普通")
	await press("公交")
	check(app.Section.kind(book.by_id.C1,1)=="bus","bus")
	await press("4\n普通")
	await press("应急")
	check(app.Section.kind(book.by_id.C1,4)=="shoulder","shoulder")
	app.site.span=154
	app.site.yaw=0.2
	app.site.pitch=1.05
	app.site.focus=book.frame(book.by_id.C1,0.5).p
	app._cam_moved()
	await shot("section")
	app.lane_index=2
	app.set_lane("closed")
	check(app.Section.kind(book.by_id.C1,2)=="closed","closed")
	var loaded=app.Book.new()
	check(loaded.load_json(JSON.stringify(book.data)),"blueprint")
	loaded.generate()
	check(app.Section.count_at(loaded.by_id.C1,loaded.by_id.C1.points.size()>>1)==4,"restore taper")
	check(loaded.by_id.C1.points[0].distance_to(book.by_id.C1.points[0])<0.001,"restore pose")
	app.template("empty")
	app.set_mode("draw")
	app.pen.lanes=2
	await tap(Vector2(410,510))
	app.change("pen","y",8)
	await tap(Vector2(1170,505))
	app.action("apply")
	app.switch_tab("节点")
	app.station=0.25
	await press("插入   N")
	app.station=0.75
	app.node_op("add")
	check(book.edit("C1").nodes.size()==2,"nodes")
	var knot=book.edit("C1").nodes[0].t
	var orig=book.frame(book.by_id.C1,knot).p
	app.click(app.site.cam.unproject_position(orig))
	app.move_point(app.site.cam.unproject_position(orig)+Vector2(5,-36),false)
	app.finish_drag()
	check(orig.distance_to(book.frame(book.by_id.C1,knot).p)>5,"drag handle")
	await shot("nodes")
	app.station=0.50
	app.node_op("split")
	check(book.roads.size()==2 and app.selected=="C2","split")
	app.set_group(["C1"])
	app.action("delete")
	check(book.roads.size()==1 and book.by_id.has("C2"),"delete head preserves tail")
	app.action("undo")
	app.set_group(["C1"])
	app.smooth_profile()
	check(book.edit("C1").grade,"even grade")
	app.template("clover")
	var before_pose={}
	for rd in book.roads:before_pose[rd.id]=rd.points.duplicate()
	app.set_group(book.by_id.keys())
	app.pose(Vector3.UP*7.0)
	var diff=0.0
	for rd in book.roads:
		for j in rd.points.size():
			diff=maxf(diff,absf(rd.points[j].y-before_pose[rd.id][j].y-7.0))
	check(diff<0.005 and app.report.reachable==12,"all lift once")
	app.pose(Vector3(6,0,0),15)
	check(app.report.reachable==12 and app.report.issues.is_empty(),"whole interchange rotation")
	app.action("undo")
	app.action("undo")
	app.set_group(["W_E"])
	app.pose(Vector3.UP*1.0)
	check(app.report.reachable==12,"ramp joints")
	app.pose(Vector3.DOWN*10.0)
	check(is_zero_approx(book.by_id.W_E.points[0].y),"ground limit")
	app.switch_tab("并行")
	var amount=book.roads.size()
	app.place_parallel()
	check(book.roads.size()==amount+2,"duplicate selected")
	print("edit_test passed=",passed," failures=",errors)
	quit(1 if errors else 0)
