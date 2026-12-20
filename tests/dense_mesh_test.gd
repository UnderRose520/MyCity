extends "res://tests/p1b_benchmark.gd"
## Repeat the benchmark gestures in a separate process. Full mesh readback,
## history and disk checks must not contaminate the benchmark timings.
const Roads = preload("res://view/roads.gd")
const Inspect = preload("res://core/inspect.gd")
const Guard = preload("res://core/road_guard.gd")
var results := []

func compare_dense(label: String) -> void:
	var live = app.road_view
	var book := Book.new()
	var payload := Guard.encode(app.book)
	check(payload.ok,label+" save")
	if not payload.ok: return
	check(book.load_json(payload.text),label+" load")
	book.generate()
	check(book.roads==app.book.roads,label+" restored roads")
	check(Inspect.analyze(book.roads)==app.report,label+" full inspection")
	var ref := Roads.new()
	ref.terrain = app.terrain
	ref.rebuild(book.roads)
	var snapshot = live.support_snapshot()
	var full := ref.support_snapshot()
	check(snapshot.complete and full.complete and snapshot.items==full.items and snapshot.beams==full.beams,label+" support records")
	var count := 0
	for node in live.get_children():
		if node.name in ["Highlight","Draft","Preview"]: continue
		var other := ref.get_node_or_null(NodePath(node.name)) as MeshInstance3D
		check(other!=null and other.cast_shadow==node.cast_shadow and other.mesh.surface_get_arrays(0)==node.mesh.surface_get_arrays(0),label+" "+str(node.name))
		count += 1
	check(count==ref.get_child_count() and count>0,label+" mesh count")
	check(live.stats.neighbors_reused>0 and live.stats.probes_replayed>0,label+" exercised real reuse")
	check(app.cars.stats.cars==2*book.roads.size(),label+" cars")
	results.append({"label":label,"stats":live.stats.duplicate(),"affected":snapshot.affected,
		"items":snapshot.items.size(),"beams":snapshot.beams.size(),"meshes":count,
		"cars":app.cars.stats.cars,"plan_sha256":payload.text.sha256_text()})
	var file := FileAccess.open("user://"+label+".json",FileAccess.WRITE)
	file.store_string(payload.text)
	file.close()
	check(FileAccess.get_file_as_string("user://"+label+".json")==payload.text,label+" readback")
	ref.free()

func _run() -> void:
	if DisplayServer.get_name()=="headless" or not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	root.unfocusable = true
	DisplayServer.window_set_input_event_callback(Callable(),root.get_window_id())
	app = load("res://main.tscn").instantiate()
	root.add_child(app)
	if not app.mobile_enabled: app.toggle_mobile()
	ui = app.mobile
	site = app.site
	local_api = true
	await _draws(12)
	var row := await _tier(-48)
	check(row.moving==96 and row.commits.size()==RUNS,"all benchmark gestures")
	for trial in row.commits:
		check(trial.update.mesh.neighbors_reused>0 and trial.issues==0,"checked local edit")
	var edited: Dictionary = app.book.data.duplicate(true)
	compare_dense("dragged")
	app.action("undo")
	check(app.book.data!=edited,"one step back")
	compare_dense("undone")
	app.action("redo")
	check(app.book.data==edited,"restore drag")
	compare_dense("redone")
	check(results.size()==3 and results[0].plan_sha256==results[2].plan_sha256,"restored plan")
	print("dense_mesh_test comparisons=",results.size()," failures=",errors.size()," ",JSON.stringify(results))
	quit(int(not errors.is_empty()))
