extends SceneTree
## Main-controller regression. Run in an isolated project profile under .local/qa/.
## Only the fixture and negative-save corruption use direct document writes.
const Book = preload("res://core/blueprint.gd")
const Draft = preload("res://core/road_draft.gd")
const Guard = preload("res://core/road_guard.gd")

var app
var passed := 0
var failed := 0
var groups := 0


func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		printerr("Isolated user:// under .local/qa/ required")
		quit(2)
		return
	call_deferred("_run")


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)


func _line(book, z: float) -> void:
	var a := {"id":"","lane":0,"t":0.0,"x":0.0,"y":0.0,"z":z}
	var b := a.duplicate()
	b.x = 120.0
	book.add_link({"a":a,"b":b,"lanes":2,"bend":0.0,"lift":0.0})


func fixture(with_node := false) -> bool:
	var book := Book.new()
	book.data = Book.fresh("empty")
	# This controller fixture intentionally pins an overlapping older child.
	# Restore it as saved data. New strokes must fail before publication.
	var archived := preload("res://tests/mouth_archive.gd").restore(book,"fixed")
	if not archived.ok:return false
	book.data.extra[1].path.grade_limit=10.0
	book.generate()
	if with_node:
		if not Book.Nodes.insert(book,"C1",0.5):
			return false
		book.edit("C1").grade = true
		book.generate()
	var pick := {"id":"C1","lane":2,"t":0.5}
	var start: Vector3 = book.anchor(pick).p
	var d := Draft.new()
	d.grade_limit = 10.0
	# Keep the far end fixed: moving sideways breaks the tangent and lifting
	# by 16 m over a 50 m run exceeds the configured maximum grade.
	if not d.add_point(start).ok or not d.bind_end(book,true,pick).ok:
		return false
	if not d.add_point(start+Vector3.RIGHT*50.0,"line").ok:return false
	var plan:=d.preview(book)
	var denied:=d.commit(book)
	if not plan.ok or plan.points!=book.by_id.C2.points or denied.ok or denied.code!="mouth_run":return false
	_line(book,90)
	book.generate()
	book.checkpoint()
	book.edit("C3").lanes = 3
	if not book.undo():
		return false
	app.reset_pick()
	app.book = book
	app.rebuild(true,true)
	app.set_group(["C1"])
	return book.roads.size()==3 and book.by_id.has("C2") and not book.past.is_empty() \
			and book.future.size()==1 and Guard.encode(book).ok


func snapshot() -> Dictionary:
	var b = app.book
	return {"data":b.data.duplicate(true),"past":b.past.duplicate(true),"future":b.future.duplicate(true),
		"roads":b.roads.duplicate(true),"by_id":b.by_id.duplicate(true),"selected":app.selected,
		"multi":app.multi.duplicate(),"report":app.report.duplicate(true),"revision":app.network.revision}


func intact(prior: Dictionary, label: String) -> void:
	var b = app.book
	check(b.data==prior.data,label+" data including serial, edits and controls")
	check(b.past==prior.past and b.future==prior.future,label+" both histories")
	check(b.roads==prior.roads and b.by_id==prior.by_id,label+" geometry and lookup")
	check(app.report==prior.report and app.network.revision==prior.revision,label+" no published rebuild")
	check(app.selected==prior.selected and app.multi==prior.multi,label+" selection retained")


func commands() -> void:
	if not fixture():
		check(false,"mixed fixture")
		return
	var before := snapshot()
	app.pose(Vector3(0,0,12))
	intact(before,"sideways")
	app.pose(Vector3.UP*16)
	intact(before,"grade limit")
	app.pose(Vector3.ZERO,35)
	intact(before,"rotation")
	app.lane_index = 2
	app.set_lane("closed")
	intact(before,"closed departure")
	app.change("edits","lanes",1.0)
	intact(before,"lane slider preview")
	app.commit_changes()
	intact(before,"lane slider release")
	app.change("edits","lift",16.0)
	intact(before,"lift slider preview")
	app.commit_changes()
	intact(before,"lift slider release")
	app.set_group(["C3","C1"])
	before = snapshot()
	app.pose(Vector3(0,0,12))
	intact(before,"batch including unrelated road")
	app.set_group(["C2"])
	before = snapshot()
	app.pose(Vector3.RIGHT)
	intact(before,"anchored path pose")
	app.station = 0.5
	app.change("edits","lanes",2.0)
	app.commit_changes()
	intact(before,"legacy lane count cannot break a numbered point joint")
	app.node_op("add")
	intact(before,"anchored path legacy node")
	app.node_op("split")
	intact(before,"no interior control to cut")
	groups += 1


func drag_node() -> void:
	if not fixture(true):
		check(false,"node fixture")
		return
	app.switch_tab("节点")
	app.action("top")
	var station: float = app.book.data.edits.C1.nodes[0].t
	var p: Vector3 = Book.frame(app.book.by_id.C1,station).p
	var pos: Vector2 = app.site.cam.unproject_position(p)
	app.click(pos)
	check(app.drag.has("node"),"exact node picked")
	var before := snapshot()
	var delta := 16.0*root.get_visible_rect().size.y/float(app.site.span)
	app.move_point(pos-Vector2(0,delta),true)
	check(not app.drag.get("move",{}).is_empty(),"node drag reached preview")
	intact(before,"unreleased node drag preserves grade")
	app.finish_drag()
	intact(before,"node drag rollback including grade")
	groups += 1


func legal() -> void:
	if not fixture():
		check(false,"legal move fixture")
		return
	var b = app.book
	var before := snapshot()
	app.pose(Vector3.RIGHT*4.0)
	check(b.past.size()==before.past.size()+1 and b.future.is_empty(),"one checkpoint for a valid move")
	check(app.network.revision==before.revision+1,"one published rebuild")
	if not b.by_id.has("C2"):
		check(false,"dependent disappeared")
		return
	check(b.by_id.C1.points[0].is_equal_approx(Vector3.RIGHT*4.0),"host translated")
	check(b.by_id.C2.points[0]==b.anchor(b.data.extra[1].a).p,"child follows source")
	check(b.by_id.C2.points[-1]==before.by_id.C2.points[-1],"fixed end untouched")
	check(b.by_id.C3==before.by_id.C3,"unrelated road unchanged")
	var after := snapshot()
	app.action("undo")
	check(b.data==before.data and b.roads==before.roads and b.by_id==before.by_id,"undo host and dependent")
	app.action("redo")
	check(b.data==after.data and b.roads==after.roads and b.by_id==after.by_id,"redo host and dependent")
	app.set_group(["C1"])
	app.action("delete")
	check(b.roads.size()==1 and b.by_id.has("C3"),"explicit dependent deletion")
	app.action("undo")
	check(b.data==after.data and b.roads==after.roads,"undo cascade")
	groups += 1


func mobile_edit() -> void:
	if not fixture():
		check(false,"mobile fixture")
		return
	if not app.mobile_enabled:
		app.toggle_mobile()
	var ui = app.mobile
	ui._press("lift")
	ui._set_value("shift",16.0)
	ui.sync()
	var before := snapshot()
	var draft: Dictionary = ui.draft.duplicate(true)
	var preview: Dictionary = ui.draft_road.duplicate(true)
	check(draft.get("dy")==16.0 and not preview.is_empty(),"mobile lift preview")
	ui._press("ok")
	intact(before,"mobile invalid lift")
	check(ui.page=="lift" and ui.draft==draft and ui.draft_road==preview,"mobile draft and preview kept")
	if ui.page=="lift" and not ui.draft.is_empty():
		ui._set_value("shift",1.0)
		ui._press("ok")
		check(ui.draft.is_empty() and app.book.past.size()==before.past.size()+1,"mobile correction commits once")
		check(app.book.by_id.has("C2") and app.book.by_id.C2.points[0].y>0.9,"corrected child follows height")
		ui._press("undo")
		check(app.book.data==before.data and app.book.roads==before.roads,"mobile undo corrected lift")
	ui._clear()
	ui.page = ""
	if app.mobile_enabled:
		app.toggle_mobile()
	groups += 1


func save_gate() -> void:
	if not fixture():
		check(false,"save fixture")
		return
	var b = app.book
	check(not app.mobile_enabled,"desktop save starts outside mobile mode")
	var directory := "user://plans/"
	var stem := "guard-test-%d"%Time.get_ticks_usec()
	var path := directory+stem+".json"
	if DirAccess.make_dir_recursive_absolute(directory)!=OK or FileAccess.file_exists(path):
		check(false,"fresh isolated save location")
		return
	var clean := snapshot()
	app.file_mode = "save"
	app.file_selected(path)
	if not FileAccess.file_exists(path):
		check(false,"valid save")
		return
	var bytes := FileAccess.get_file_as_bytes(path)
	var reopened := Book.new()
	check(not bytes.is_empty() and reopened.load_json(bytes.get_string_from_utf8()),"saved blueprint reloads")
	reopened.generate()
	check(reopened.roads==clean.roads,"saved geometry round trip")
	intact(clean,"valid save")
	# Simulate pre-existing corruption from a controller that bypassed Guard.
	# Verify against actual bytes, not a toast or a boolean return value.
	b.transform_group(["C1"],Vector3(0,0,12),0.0)
	var bad := snapshot()
	check(not Guard.encode(b).ok,"save fixture really invalid")
	app.file_selected(path)
	check(FileAccess.get_file_as_bytes(path)==bytes,"desktop controller preserves existing contents")
	intact(bad,"invalid save")
	if not app.mobile_enabled:
		app.toggle_mobile()
	var ui = app.mobile
	bad = snapshot()
	ui._press("save")
	ui.input.text = stem
	ui._press("ok")
	check(ui.page=="confirm" and ui.confirm_action=="overwrite","mobile overwrite prompt")
	ui._press("ok")
	check(FileAccess.get_file_as_bytes(path)==bytes,"mobile preserves existing contents")
	check(ui.page in ["save","confirm"] and ui.input.text==stem,"mobile can correct a failed save")
	intact(bad,"mobile invalid save")
	b.data = clean.data.duplicate(true)
	app.rebuild(false,true)
	check(Guard.encode(b).ok,"restore fixture")
	groups += 1


func _run() -> void:
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	for i in 3:
		await process_frame
	commands()
	drag_node()
	legal()
	mobile_edit()
	save_gate()
	check(groups==5,"all scenarios reached end")
	await process_frame
	print("controller_guard_test groups=",groups," passed=",passed," failed=",failed)
	quit(int(failed!=0))
