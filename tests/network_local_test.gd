extends SceneTree
## Controller-level invariants. Never load a user's plans or write outside the isolated profile.
const Book = preload("res://core/blueprint.gd")
const Inspect = preload("res://core/inspect.gd")
const Roads = preload("res://view/roads.gd")
const Cars = preload("res://view/cars.gd")
var app
var reference := Roads.new()
var fleet := Cars.new()
var passed := 0
var failures := 0
var comparisons := 0
var height := 2.0

func _initialize():
	call_deferred("_run")

func check(ok:bool,label:String):
	if ok:passed+=1
	else:
		failures+=1
		push_error(label)

func _anchor(point:Vector3):
	return {"id":"","t":0.0,"lane":0,"x":point.x,"y":point.y,"z":point.z}

func _add(a:Vector3,b:Vector3):
	return app.book.add_link({"a":_anchor(a),"b":_anchor(b),"lanes":2,"lift":0.0,"bend":0.0})

func _vehicles(cars):
	var result:={}
	for id in cars._by_road:
		var counts:={}
		for lane in cars._by_road[id]:
			var group=cars._by_road[id][lane]
			counts[lane]=[group.size(),group[0].route.length]
		result[id]=counts
	return result

func _compare(label:String):
	var b:=Book.new()
	b.data=app.book.data.duplicate(true)
	b.generate()
	check(app.book.roads==b.roads,label+" generation / road order")
	check(app.report==Inspect.analyze(b.roads),label+" full report")
	reference.terrain=app.terrain
	reference.rebuild(b.roads)
	var count:=0
	for mesh in app.road_view.get_children():
		if mesh.name in ["Highlight","Draft","Preview"]:continue
		var other=reference.get_node_or_null(NodePath(mesh.name))
		check(other!=null and other.mesh.surface_get_arrays(0)==mesh.mesh.surface_get_arrays(0),label+" mesh "+str(mesh.name))
		count+=1
	check(count==reference.get_child_count(),label+" mesh count")
	fleet.rebuild(b.roads)
	check(_vehicles(fleet)==_vehicles(app.cars),label+" vehicle routes and counts")
	comparisons+=1
	print("checked ",label," ",app.last_update.mode," dirty=",app.last_update.dirty_count," issues=",app.report.issues.size())

func _conflict(id:String,other:String):
	for issue in app.report.issues:
		if [id,other].has(issue.id) and issue.get("other","") in [id,other]:
			return true
	return false

func _terrain(p:Vector2):
	return height if p.x>=100 and p.x<=200 and absf(p.y)<=6 else 0.0

func _run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		printerr("Requires isolated APPDATA")
		quit(2)
		return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	root.add_child(reference)
	root.add_child(fleet)
	app.template("empty")
	_add(Vector3(-145,0,0),Vector3(145,0,0))
	_add(Vector3(365,0,0),Vector3(655,0,0))
	_add(Vector3(0,0,-140),Vector3(0,0,140))
	_add(Vector3(0,15,-140),Vector3(0,15,140))
	_add(Vector3(-178,9,0),Vector3(220,9,0))
	_add(Vector3(-100,0,700),Vector3(100,0,700))
	app.rebuild(true)
	check(_conflict("C1","C3") and not _conflict("C2","C3"),"old crossing")
	_compare("stacked crossing")
	app.site.pitch=PI*0.4997
	app.site.span=320
	app._cam_moved()
	var ids=app._pick(app.site.cam.unproject_position(Vector3.ZERO)).map(func(h):return h.id)
	check(ids.size()==4,"four pickable layers "+str(ids))
	var retained=app.book.by_id.C6
	app.set_group(["C3"])
	app.pose(Vector3(510,0,0))
	check(app.last_update.dirty==["C3"] and app.last_update.pick.rebuilt==1,"local projection")
	check(is_same(retained,app.book.by_id.C6),"remote road retained")
	check(not _conflict("C1","C3") and _conflict("C2","C3"),"remove old collision and find new")
	_compare("move across two blocks")
	app.action("delete")
	check(not _conflict("C2","C3") and not app.index.ids_in_rect(Rect2(508,64,4,36)).has("C3"),"no deleted pickup or conflict")
	_compare("delete across blocks")
	app.action("undo")
	check(_conflict("C2","C3"),"restore collision")
	_compare("undo delete")
	app.action("redo")
	_compare("redo delete")
	app.action("undo")
	app.action("undo")
	_compare("undo move")
	app.set_group(["C2"])
	app.tools.copies=3
	app.place_parallel()
	app.set_group(["C7"])
	app.split_tail(1)
	app.set_group(["C2"])
	app.pose(Vector3(2,6,2))
	check(app.last_update.dirty_count==5,"base and parallel plus two dependent forks")
	_compare("transitive dependents")
	app.set_lane("closed")
	_compare("closed outer lane")
	app.action("delete")
	check(not app.book.by_id.has("C10"),"remove child of parallel")
	_compare("cascade delete")
	app.action("undo")
	_compare("undo cascade")
	app.set_group(["C6"])
	app.node_op("add")
	app.change("edits","lift",7.0)
	var stale=app._preview_ticket
	app.change("edits","lift",12.0)
	app._preview_change(stale,"edits")
	check(not app.road_view.has_node("Preview"),"older slider task rejected")
	app._preview_change(app._preview_ticket,"edits")
	check(app.road_view.has_node("Preview"),"latest task rendered")
	app.commit_changes()
	await process_frame
	await process_frame
	check(not app.road_view.has_node("Preview"),"no stale preview after commit")
	_compare("coalesced edit")
	app.node_op("split")
	_compare("split")
	var revision=app.network.revision
	var mesh=app.road_view.get_child(0).mesh
	app.language("en")
	app._cam_moved()
	check(app.network.revision==revision and mesh==app.road_view.get_child(0).mesh,"locale and pan reuse geometry")
	_compare("English report")
	app.file_mode="save"
	app.file_selected("user://network-old-format.json")
	var json=FileAccess.get_file_as_string("user://network-old-format.json")
	check(JSON.parse_string(json).format==1,"format 1, no terrain required")
	app.template("empty")
	app.language("zh")
	app.file_mode="open"
	app.file_selected("user://network-old-format.json")
	check(app.last_update.reason=="forced" and app.book.roads.size()>6,"document load resets caches")
	_compare("reopen format 1 in Chinese")
	app.terrain.source=_terrain
	var rect:=Rect2(100,-6,100,12)
	var dirty=app.invalidate_terrain(rect)
	check(dirty.has("C5") and not dirty.has("C6"),"cross-block terrain range")
	check(app.terrain.height_at(Vector2(135,0))==2 and app.terrain.height_at(Vector2(150,0))==2,"terrain query")
	height=3
	app.invalidate_terrain(rect)
	check(app.terrain.height_at(Vector2(135,0))==3 and app.terrain.height_at(Vector2(150,0))==3,"terrain invalidation")
	_compare("nonzero terrain across block")
	app.terrain.source=Callable()
	app.invalidate_terrain(rect)
	_compare("flat again")
	app.template("stack")
	app.set_group(["W_E"])
	app.pose(Vector3(0,3,2))
	check(app.last_update.dirty_count>1 and app.last_update.dirty_count<app.book.roads.size(),"implicit dependent ramps")
	_compare("template host")
	app.set_group(["W_N"])
	app.swap_ramp("clover")
	_compare("swap variant")
	app.change("params","angle",97)
	app.commit_changes()
	check(app.last_update.reason=="parameters","global parameters fallback")
	_compare("parameter full")
	var report=app.report.duplicate(true)
	app.rebuild(false,true)
	check(app.last_update.mode=="full" and report==app.report,"explicit full")
	_compare("forced full")
	print("network_local_test comparisons=",comparisons," passed=",passed," failed=",failures)
	quit(int(failures>0))
