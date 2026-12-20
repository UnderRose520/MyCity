extends SceneTree
## Desktop rendering replay for the compact touch editor. Requires isolated APPDATA.
## -- --quick captures the narrow pair only. Default runs every logical size.
const Lang = preload("res://core/i18n.gd")
const Book = preload("res://core/blueprint.gd")
const OUT := "res://.local/qa/p1i/release/ui/sizes/"
const SIZES := [Vector2i(640,360),Vector2i(780,360),Vector2i(844,390),Vector2i(915,412)]
var app
var ui
var passed := 0
var failed := 0
var screenshots := 0
var tag := ""
var screen := Vector2i.ZERO
var errors := []
var measures := []
var minimum := Vector2(999,999)
var clicks := 0
var actions := {}
var events := []


func _initialize():
	call_deferred("run")


func check(ok:bool,label:String):
	if ok:
		passed += 1
	else:
		failed += 1
		var detail := tag+" "+label
		errors.append(detail)
		if errors.size()<=32:
			print("FAIL ",detail)


func frames(count:=2):
	for i in count:
		await process_frame


func mouse(pos:Vector2):
	for down in [true,false]:
		var ev := InputEventMouseButton.new()
		ev.position = pos
		ev.global_position = pos
		ev.pressed = down
		ev.button_index = MOUSE_BUTTON_LEFT
		root.push_input(ev,true)
	await process_frame


func press(id:String):
	if not ui.buttons.has(id):
		check(false,"Missing "+id+" page="+str(ui.page)+" selected="+str(app.selected))
		return
	var button:Button = ui.buttons[id]
	if ui.scroll and ui.scroll.is_ancestor_of(button):
		ui.scroll.ensure_control_visible(button)
		await frames()
		# A pending locale/layout refresh can replace the controls while
		# scrolling. Resolve the same action on the current drawer.
		if not is_instance_valid(button) or button!=ui.buttons.get(id):
			if not ui.buttons.has(id):
				check(false,"Lost "+id+" after scroll on "+ui.page)
				return
			button=ui.buttons[id]
	var rect := button.get_global_rect()
	var clip:Rect2 = ui.safe
	if ui.scroll and ui.scroll.is_ancestor_of(button):
		clip = clip.intersection(ui.scroll.get_global_rect())
	check(clip.grow(1.0).encloses(rect),id+" unreachable "+str(rect)+" within "+str(clip))
	check(not ui.accepts_map(rect.get_center()),id+" press reaches map")
	clicks += 1
	events.append([tag,ui.page,id,rect.get_center().x,rect.get_center().y,app.network.revision])
	actions[id]=actions.get(id,0)+1
	await mouse(rect.get_center())
	await frames()


func finger(pos:Vector2,state:bool,index:=0):
	var ev := InputEventScreenTouch.new()
	ev.position = pos
	ev.index = index
	ev.pressed = state
	root.push_input(ev,true)


func motion(pos:Vector2,index:int):
	var ev := InputEventScreenDrag.new()
	ev.position = pos
	ev.index = index
	root.push_input(ev,true)


func tap(pos:Vector2):
	check(ui.accepts_map(pos),"Map tap inside "+str(pos))
	# Keep a synthetic short tap shorter than TAP_LIMIT_MS even if rendering
	# stalls. The curve replay and gesture tests separately span real frames.
	finger(pos,true)
	finger(pos,false)
	await frames(3)


func expect(shown:Array,hidden:Array,label:String):
	for key in shown:
		check(ui.buttons.has(key),label+" missing "+key)
	for key in hidden:
		check(not ui.buttons.has(key),label+" unexpected "+key)


func settings_switch():
	var original:String=Lang.code
	var original_page:String=ui.page
	var draft:Dictionary=ui.draft.duplicate(true)
	var original_selection:String=app.selected
	await press("menu")
	await press("settings")
	check(ui.page=="settings","Settings opened")
	expect(["lang","system"],[],"Settings")
	await pinch(ui.map_rect.get_center())
	check(ui.page=="settings" and not ui.fold,"Map gesture retained settings")
	await shot("settings" if draft.is_empty() else "edit_settings")
	await press("back")
	check(ui.page=="menu" and not ui.fold,"Back from Settings returns to Menu")
	await press("settings")
	await press("lang")
	check(Lang.code!=original,"Changed language")
	check(ui.page==original_page,"Returned from settings to "+original_page)
	check(ui.draft==draft and app.selected==original_selection,"Keep draft across language switch")
	await press("menu")
	await press("settings")
	await press("lang")
	check(Lang.code==original and ui.page==original_page,"Restored language and page")


func pinch(center:Vector2):
	var revision:int=app.network.revision
	var before:float=app.site.span
	var selected:String=app.selected
	var content:Dictionary=app.book.data.duplicate(true)
	var draft:Dictionary=ui.draft.duplicate(true)
	var start:Dictionary=app.first.duplicate(true)
	var end:Dictionary=app.last.duplicate(true)
	finger(center-Vector2(45,0),true)
	finger(center+Vector2(45,0),true,1)
	motion(center+Vector2(85,20),1)
	finger(center-Vector2(45,0),false)
	finger(center+Vector2(85,20),false,1)
	await frames()
	check(app.site.span<before and app.selected==selected,"Pinch zoom, no selection changes")
	check(app.book.data==content and ui.draft==draft,"Pinch keeps road and edit draft")
	check(app.first==start and app.last==end,"No extra point during pinch")
	check(app.network.revision==revision,"Pinch does not rebuild geometry")


func audit(page:String):
	if ui.ramp.active and ui.page=="" and not ui.ramp.locked():
		var session=ui.ramp.session
		var moves=session.failure.get("moves",[])
		if not moves.is_empty() and moves[session.move_index].has("estimated_grade"):
			var offer=moves[session.move_index]
			var caption=ui.ramp._caption()
			expect(["take_move","undo","cancel"],["ok"],page)
			check(caption.contains("%.2f%%"%session.failure.actual) and caption.contains("%.2f%%"%offer.estimated_grade),page+" Both grades")
			for i in 2:
				var label=ui.ramp._which(i)+" %+.1f m"%offer.after[i].along
				check(caption.contains(label)==(absf(offer.after[i].along)>0.001),page+" Affected ends")
		if not ui.ramp.move_undo.is_empty():
			expect(["undo"],[],page)
			check(ui.buttons.get("undo")!=null and ui.buttons.undo.text==ui.t("撤回移点","Undo shift"),page+" Explicit shift undo")
	var fixed := []
	var safe:Rect2 = ui.safe
	var touched := 0
	if ui.map_rect.has_area():
		check(ui.accepts_map(ui.map_rect.get_center()),page+" map center blocked")
		check(safe.grow(1).encloses(ui.map_rect),page+" invalid map bounds")
	else:
		check(not ui.accepts_map(safe.get_center()),page+" modal tap leaked to map")
	for id in ui.buttons:
		var b:Button = ui.buttons[id]
		var r := b.get_global_rect()
		var in_scroll:bool = ui.scroll!=null and ui.scroll.is_ancestor_of(b)
		minimum = minimum.min(r.size)
		var key := page+"/"+str(id)
		check(r.size.x>=48 and r.size.y>=48,key+" undersized "+str(r.size))
		check(not b.accessibility_name.strip_edges().is_empty(),key+" missing accessible name")
		if b.text.is_empty():check(b.icon!=null,key+" missing icon")
		check(b.get_minimum_size().x<=r.size.x+0.5 and b.get_minimum_size().y<=r.size.y+0.5,key+" clipped text "+str(r))
		if in_scroll:
			var sc:Rect2 = ui.scroll.get_global_rect()
			check(r.position.x>=sc.position.x-0.5 and r.end.x<=sc.end.x+0.5,key+" horizontal overflow "+str(r)+" "+str(sc))
			r = r.intersection(sc)
		if not r.has_area(): continue
		touched += 1
		check(safe.grow(1).encloses(r),key+" outside safe region "+str(r))
		check(not ui.map_rect.intersects(r),key+" overlaps central map")
		check(not ui.accepts_map(r.get_center()),key+" interactive area leaks to map")
		for other in fixed:
			# A partly scrolled button may expose only a 1 px strip.
			# Check such slivers without shrinking into a negative rectangle.
			var hit=r if minf(r.size.x,r.size.y)<=1.02 else r.grow(-0.51)
			if hit.intersects(other[0]):
				check(false,key+" overlaps "+other[1])
		fixed.append([r,key])
	if ui.scroll:
		var sc:Rect2 = ui.scroll.get_global_rect()
		for label in ui.scroll.find_children("*","Label",true,false):
			var bounds:Rect2 = label.get_global_rect()
			check(bounds.end.x<=sc.end.x+1.0 and bounds.position.x>=sc.position.x-1.0,page+" label overflow "+label.text)
	if ui.input.visible:
		check(safe.grow(1).encloses(ui.input.get_global_rect()),page+" input clipped")
		check(ui.input.size.y>=48,page+" input too short")
		for other in fixed:
			check(not ui.input.get_global_rect().intersects(other[0]),page+" input overlaps "+other[1])
	var covered:=0
	var samples:=0
	for y in range(int(safe.position.y)+4,int(safe.end.y),8):
		for x in range(int(safe.position.x)+4,int(safe.end.x),8):
			samples+=1
			if not ui.accepts_map(Vector2(x,y)):covered+=1
	measures.append({"case":tag,"page":page,"visible_buttons":touched,
		"map":str(ui.map_rect),"safe":str(ui.safe),"blocks":ui.blocks.size(),
		"active_map_fraction":1.0-float(covered)/maxi(samples,1)})


func shot(page:String):
	await frames(2)
	audit(page)
	if DisplayServer.get_name()=="headless":return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image.get_size()==screen,page+" image size "+str(image.get_size()))
	var result := image.save_png(OUT+tag+"_"+page+".png")
	check(result==OK,page+" screenshot saved")
	screenshots += int(result==OK)


func anchor(x:float,y:float,z:float):
	return {"x":x,"y":y,"z":z,"id":"","lane":0,"t":0.0}


func fixture(kind:String):
	app.reset_pick()
	app.book.data = Book.fresh("empty" if kind!="overview" else "clover")
	if kind=="single":
		app.book.add_link({"a":anchor(-110,0,0),"b":anchor(110,0,0),"lanes":1,"lift":8,"bend":24})
	elif kind not in ["overview","empty"]:
		app.book.add_link({"a":anchor(-110,0,0),"b":anchor(110,0,0),"lanes":6,"lift":0,"bend":0})
	if kind in ["layers","conflict"]:
		var y := 10 if kind=="layers" else 3
		app.book.add_link({"a":anchor(0,y,-100),"b":anchor(0,y,100),"lanes":2,"lift":0,"bend":0})
	app.book.past.clear()
	app.book.future.clear()
	app.tools.copies=2
	app.tools.gap=3.0
	app.tools.step_y=1.0
	app.alternating=true
	app.on_left=true
	ui.activate()
	app.rebuild(true)
	ui.note.hide()
	ui.sync()
	if kind!="overview":
		app.site.fit(app.book.roads,deg_to_rad(89.5),0)
	await frames()


func test_edit():
	await fixture("six")
	await tap(ui.map_rect.get_center())
	check(app.selected=="C1","Tap six lane road")
	expect(["lanes","lift","nodes","more_pop"],["layers","cancel","ok","check"],"Selected one road")
	await shot("selected")
	await press("extend")
	check(ui.flow.idle() and app.first.lane==0 and app.first.t==1.0 and app.pen.lanes==6,"Extend full section at free end")
	expect(["curve","new_start","done"],["repick_start"],"Whole road")
	await shot("extend_tail")
	await press("curve")
	await press("via_smooth")
	check(ui.curve.bindings[0].id=="C1" and ui.curve.bindings[0].lane==0 and ui.curve.draft.lanes==6,"Spline keeps whole tail")
	await press("new_start")
	check(ui.curve.bindings.is_empty() and ui.curve.draft.knots.is_empty(),"New clears only the seed")
	await press("done")
	await tap(app.site.cam.unproject_position(Book.frame(app.book.by_id.C1,0.5,2).p))
	await press("link")
	var station=app.first.t
	await press("repick_start")
	await shot("lane_six")
	await press("choose_6")
	check(app.first.lane==6 and app.first.t==station and app.last.is_empty(),"Choose lane six without moving")
	await press("undo")
	check(app.first.lane==2 and app.first.t==station and app.book.past.is_empty(),"Undo one lane change")
	await press("cancel")
	await press("done")
	await tap(app.site.cam.unproject_position(Book.frame(app.book.by_id.C1,0.5,2).p))
	await press("lanes")
	expect(["lane_1","lane_6"],["ok","cancel"],"No lane edit yet")
	await press("menu")
	await press("settings")
	await pinch(ui.map_rect.get_center())
	check(ui.draft.is_empty() and ui.page=="settings","Settings do not consume map gestures in an unedited tool")
	await press("back")
	await press("back")
	await press("back")
	check(ui.page=="lanes" and not ui.fold and app.selected=="C1","Back restores the unedited tool")
	await press("lane_6")
	check(app.lane_index==6,"Choose lane six")
	await shot("lanes")
	await press("bus")
	check(ui.draft.get("kinds",{}).get("6")=="bus","Bus pending")
	expect(["ok","cancel"],[],"Lane draft")
	await pinch(ui.map_rect.get_center())
	await settings_switch()
	var alternate := SIZES[3] if screen.x<800 else SIZES[0]
	root.size=alternate
	await frames(6)
	check(root.get_visible_rect().size==Vector2(alternate),"Resolution switched")
	check(ui.page=="lanes" and app.selected=="C1" and app.lane_index==6,"Selection survived resize")
	check(ui.draft.get("kinds",{}).get("6")=="bus" and not app.book.by_id.C1.kinds.has("6"),"Draft still unapplied after resize")
	audit("resize")
	root.size=screen
	await frames(6)
	check(root.get_visible_rect().size==Vector2(screen),"Resolution restored")
	check(ui.draft.get("kinds",{}).get("6")=="bus","Draft survived restore")
	await press("ok")
	check(app.book.by_id.C1.kinds.get("6")=="bus","Bus committed")
	expect(["undo"],["redo","ok","cancel"],"Lane committed")
	await press("lift")
	await press("rise")
	await shot("lift")
	await press("cancel")
	check(app.book.by_id.C1.points[0].y==0,"Discard raise")
	await fixture("single")
	var original:PackedVector3Array=app.book.by_id.C1.points.duplicate()
	await tap(app.site.cam.unproject_position(original[original.size()>>1]))
	check(app.selected=="C1" and app.book.by_id.C1.lanes==1,"Select a single-lane road")
	var has_curve:=false
	var has_profile:=false
	for point in original:
		if Geometry2D.get_closest_point_to_segment(Vector2(point.x,point.z),Vector2(original[0].x,original[0].z),Vector2(original[-1].x,original[-1].z)).distance_to(Vector2(point.x,point.z))>1.0:has_curve=true
		if point.y>0.1:has_profile=true
	check(has_curve and has_profile,"Single-lane road has curved and raised geometry")
	await press("lift")
	await press("rise")
	check(is_equal_approx(ui.draft.get("dy",0.0),1.0),"Raise whole single-lane road draft")
	await press("ok")
	var lifted:Dictionary=app.book.by_id.C1
	var all_lifted:bool=lifted.points.size()==original.size()
	for i in lifted.points.size():all_lifted=all_lifted and lifted.points[i].distance_to(original[i]+Vector3.UP)<0.0001
	check(all_lifted,"Lift every point of the single-lane road")
	await press("undo")
	var all_restored:bool=app.book.by_id.C1.points==original
	check(all_restored,"Undo single-lane whole-road lift")
	await press("redo")
	all_lifted=app.book.by_id.C1.points.size()==original.size()
	for i in app.book.by_id.C1.points.size():all_lifted=all_lifted and app.book.by_id.C1.points[i].distance_to(original[i]+Vector3.UP)<0.0001
	check(all_lifted,"Redo single-lane whole-road lift")
	await fixture("six")
	await tap(ui.map_rect.get_center())
	await press("nodes")
	await press("add")
	await press("rise")
	check(ui.draft.get("nodes",[]).size()==1,"Insert node")
	var pin:Vector2 = app.site.cam.unproject_position(Book.frame(ui.draft_road,app.station).p)
	finger(pin,true)
	motion(pin+Vector2(2,-26),0)
	finger(pin+Vector2(2,-26),false)
	await frames()
	check(absf(ui.draft.get("nodes",[{"z":0}])[0].z)>1.0,"Node finger drag")
	await shot("nodes")
	await press("ok")
	check(app.book.data.edits.get("C1",{}).get("nodes",[]).size()==1,"Node committed")
	await press("nodes")
	await press("split")
	check(ui.page=="confirm","Confirm split")
	await shot("confirm")
	await press("ok")
	check(app.book.roads.size()==2,"Road split")
	await press("undo")
	check(app.book.roads.size()==1,"Undo split")
	expect(["redo"],[],"Redo available")
	await press("redo")
	check(app.book.roads.size()==2,"Redo split")
	expect(["undo"],["redo"],"Redo complete")
	await fixture("six")
	await tap(ui.map_rect.get_center())
	await press("more_pop")
	await press("parallel")
	for key in ["gap_plus","copies_plus","side","reverse"]:
		await press(key)
	await press("menu")
	await press("settings")
	expect(["ok","cancel","lang"],["save","open"],"Keep parallel actions while in settings")
	await press("lang")
	check(ui.page=="parallel" and app.tools.gap==3.5,"Parallel draft after settings")
	await press("menu")
	await press("settings")
	await press("lang")
	check(app.tools.gap==3.5 and app.tools.copies==3 and not app.on_left and not app.alternating,"Parallel draft")
	await shot("parallel")
	await press("ok")
	check(app.book.roads.size()==3,"Confirm parallel")
	await press("undo")
	check(app.book.roads.size()==1,"Undo parallel group")


func test_merge_warning():
	await fixture("empty")
	var c:Vector2=ui.map_rect.get_center()
	await press("draw")
	await press("draw_settings")
	var endpoint_height_note:bool=ui.inner.find_children("*","Label",true,false).any(func(item):return item is Label and (item.text.contains("落点标高只调自由端") or item.text.contains("End height moves the free end.")))
	check(endpoint_height_note,"Explain end-height versus whole-road lift")
	await press("penlanes_plus")
	await press("penlanes_plus")
	await press("draw_settings")
	await tap(c-Vector2(165,0))
	await tap(c+Vector2(165,0))
	await press("ok")
	await press("done")
	var host:Dictionary=app.book.roads[0]
	check(host.lanes==3,"Three-lane host")
	await press("draw")
	await press("curve")
	await press("via_smooth")
	var end:Vector3=Book.frame(host,0.6,2).p
	await tap(c+Vector2(-94,84))
	await tap(app.site.cam.unproject_position(end))
	var curve=ui.curve
	check(curve.bindings.get(1,{}).get("lane")==2,"Middle lane snapped")
	if not curve.result.has("trim_detail"):
		check(false,"Missing pending mouth "+str(curve.result.get("code")))
		return
	var before:Array=[app.book.data,app.book.past,app.book.future,curve.draft.knots,curve.bindings].duplicate(true)
	var at:float=curve.bindings[1].t
	check(curve.result.ok and not curve.result.verified and curve.conflict_point().distance_to(end)<0.01,"Blocked position on target")
	await press("ok")
	check(before==[app.book.data,app.book.past,app.book.future,curve.draft.knots,curve.bindings],"No publication or lost draft")
	check(ui.note.visible and ui.note.text.begins_with("终点" if Lang.code=="zh" else "End"),"Localized target warning")
	check(ui.note.size.y<=48 and ui.map_rect.encloses(ui.note.get_rect()),"One-line merge warning")
	check(not ui.note.get_rect().grow(12).has_point(app.site.cam.unproject_position(end)),"Pin visible below warning")
	await shot("merge_blocked")
	await press("repick_end")
	await press("choose_3")
	check(curve.bindings[1].t==at and curve.result.get("mouths",[]).size()==1,"One-tap correction keeps station")
	await shot("merge_corrected")
	await press("undo")
	check(curve.bindings==before[-1] and curve.result.has("trim_failure"),"Undo only lane choice")
	await press("cancel")
	await press("done")
	check(app.book.roads.size()==1,"No unsafe road added")


func test_draw():
	await press("menu")
	await press("templates")
	await press("new_empty")
	await press("ok")
	await press("draw")
	await press("curve")
	await press("via_three")
	var center_curve:Vector2=ui.map_rect.get_center()
	for offset in [Vector2(-95,19),Vector2(0,-42),Vector2(95,19)]:
		var count=ui.curve.controls.size()
		var ground:Vector3=app.site.ground_at(center_curve+offset)
		if ground.y<0:print("Ray rounding ",tag," ",ground.y)
		await tap(center_curve+offset)
		check(ui.curve.controls.size()==count+1 and ui.curve.controls[-1].y==0.0,"Curve tap on ground "+str(offset))
	check(ui.curve.result.ok and ui.curve.controls.size()==3,"Three curve points from empty")
	await shot("three_point_curve")
	await press("curve_detail")
	await press("rise")
	check(ui.curve.draft.knots.all(func(k):return k.y==app.tools.step_y),"Whole draft curve raised")
	await shot("free_curve_shift")
	await press("undo")
	check(ui.curve.draft.knots.size()==3 and ui.curve.draft.knots.all(func(k):return k.y==0),"Undo shift without removing any point")
	await press("curve_detail")
	await press("ok")
	check(ui.curve.idle() and ui.buttons.has("done"),"Three-point tool retained")
	await press("done")
	await tap(app.site.cam.unproject_position(Book.frame(app.book.roads[0],0.5).p))
	check(app.book.roads.size()==1 and ui.buttons.has("curve_edit"),"Curve edit available")
	var original=app.book.roads[0].points.duplicate()
	var knots=app.book.data.extra[0].path.knots.duplicate(true)
	check(ui.buttons.has("lift") and app.book.roads[0].lanes==1,"Lift available for a free one-lane curve")
	await shot("curve_selected")
	await press("lift")
	await press("rise")
	check(app.book.roads[0].points==original and not ui.draft_road.is_empty(),"Curve lift preview keeps document intact")
	var preview=ui.draft_road.get("points",PackedVector3Array()).duplicate()
	await shot("curve_lift")
	await press("ok")
	var raised=app.book.roads[0].points.duplicate()
	var translated=raised.size()==original.size() and preview.size()==original.size()
	if translated:
		for i in original.size():
			translated=translated and raised[i].distance_to(original[i]+Vector3.UP)<0.0001 and raised[i].distance_to(preview[i])<0.0001
	check(translated,"Every curve sample moves by one metre as previewed")
	for i in knots.size():
		check(is_equal_approx(app.book.data.extra[0].path.knots[i].y,knots[i].y+1.0),"Lift preserves editable knot "+str(i))
	var encoded=preload("res://core/road_guard.gd").encode(app.book)
	var reopened=Book.new()
	var loaded=encoded.ok and reopened.load_json(encoded.text)
	if loaded:reopened.generate()
	check(loaded and reopened.roads[0].has("path_tangents") and reopened.roads[0].points==raised and reopened.data.extra[0].path.knots.size()==knots.size(),"Reopen translated curve with its controls")
	await press("undo")
	check(app.book.roads[0].points==original,"Undo editable curve lift")
	await press("redo")
	check(app.book.roads[0].points==raised,"Redo editable curve lift")
	await tap(app.site.cam.unproject_position(Book.frame(app.book.roads[0],0.5).p))
	await press("curve_edit")
	check(ui.curve.active(),"Raised curve still editable")
	await press("cancel")
	await fixture("empty")
	await press("draw")
	check(app.mode=="draw","Enter draw")
	expect(["done"],["cancel","ok","undo","redo"],"No drawing endpoints")
	var p:Vector2=ui.map_rect.get_center()
	await tap(p+Vector2(-95,-23))
	expect(["cancel"],["ok"],"One drawing endpoint")
	await pinch(ui.map_rect.get_center())
	var button_center:Vector2=ui.buttons.cancel.get_global_rect().get_center()
	var focus:Vector3=app.site.focus
	finger(button_center,true,3)
	motion(p,3)
	finger(p,false,3)
	await frames()
	check(app.mode=="draw" and not app.first.is_empty() and app.last.is_empty(),"Drawer drag can't add points")
	check(app.site.focus.is_equal_approx(focus),"Toolbar drag can't pan")
	await tap(p+Vector2(95,23))
	expect(["ok","cancel"],[],"Two drawing endpoints")
	check(app.first.y==0.0 and app.last.y==0.0,"Free picks retain exact ground height")
	await press("draw_settings")
	await press("rise")
	check(app.first.y==app.tools.step_y and app.last.y==app.tools.step_y,"Both draft ends raised")
	await shot("free_road_shift")
	await press("undo")
	check(app.first.y==0 and app.last.y==0,"Both draft ends restored")
	await press("penlanes_plus")
	await shot("draw")
	await press("param_bend")
	check(ui.page=="number" and ui.input.visible,"Edit bend by keyboard")
	ui.input.text="-12.5"
	await shot("bend_number")
	await press("ok")
	check(ui.page=="draw_settings" and app.pen.bend==-12.5,"Exact bend entered")
	await press("draw_settings")
	var end:Vector2=app.site.cam.unproject_position(app.book.anchor(app.last).p)
	var previous:Dictionary=app.last.duplicate()
	finger(end,true)
	motion(end-Vector2(14,38),0)
	await shot("adjust_end")
	finger(end-Vector2(14,38),false)
	await frames()
	await press("undo")
	check(app.last==previous and app.pen.bend==-12.5,"Undo drag only")
	await press("ok")
	check(app.book.roads.size()==1 and app.book.roads[0].lanes==2,"Built 2-lane road")
	await fixture("empty")
	await press("draw")
	await press("pair")
	check(app.pairing and ui.page=="","Pair toggles inline without blocking drawer")
	await press("draw_settings")
	await press("copies_plus")
	await press("side")
	await press("reverse")
	var center:Vector2 = ui.map_rect.get_center()
	await tap(center-Vector2(105,0))
	await tap(center+Vector2(105,0))
	await shot("pair")
	await press("ok")
	check(app.book.roads.size()==3,"Free-draw triple")
	await press("undo")
	check(app.book.roads.size()==0,"Undo triple")
	expect(["redo"],["undo"],"Redo triple available")
	await press("redo")
	check(app.book.roads.size()==3,"Redo triple")


func test_layers():
	await fixture("layers")
	expect([],["layers","check"],"Unselected clear crossing")
	await tap(ui.map_rect.get_center())
	expect(["layers"],["check"],"Multiple stacked choices")
	await press("layers")
	await shot("layers")
	check(ui.picks.size()>=2,"Picking stacked roads")
	if ui.buttons.has("layer_0"):
		check(ui.buttons.layer_0.text.contains("F ") and ui.buttons.layer_0.text.contains("m"),"Readable floor tag in layers")
	if ui.picks.size()>=2:
		var id:String = ui.picks[1].id
		await press("layer_1")
		check(app.selected==id,"Select second level")
	await fixture("conflict")
	expect(["check"],["layers"],"Conflict badge")
	await press("check")
	check(app.report.issues.size()>0,"Clearance conflict")
	await shot("check")
	await press("issue_0")
	check(app.selected!="","Locate issue")


func test_link():
	await fixture("empty")
	app.book.data=Book.fresh("cross")
	app.rebuild(true)
	app.site.fit(app.book.roads,deg_to_rad(89.5),0)
	ui.sync()
	await frames()
	await press("link")
	for spec in [["W_E",0.17],["N_S",0.83]]:
		var p := Book.frame(app.book.by_id[spec[0]],spec[1],3)
		await tap(app.site.cam.unproject_position(p.p))
	check(app.first.get("id")=="W_E" and app.last.get("id")=="N_S","Select two ramp anchors")
	var original_pair=[app.first,app.last].duplicate(true)
	var history=app.book.past.duplicate(true)
	await press("repick_start")
	await press("choose_1")
	check(app.first.lane==1 and app.first.t==original_pair[0].t and app.last==original_pair[1],"Switch start only")
	check(app.junction.link.current(app) and app.junction.link.proposal.is_empty(),"New preview after lane change")
	await press("undo")
	await press("repick_end")
	await shot("switch_target")
	await press("choose_2")
	check(app.last.lane==2 and app.last.t==original_pair[1].t and app.first==original_pair[0],"Switch end only")
	await press("undo")
	check([app.first,app.last]==original_pair and app.book.past==history,"Lane changes are draft only")
	await press("layers")
	check(ui.picks.size()>=3,"Lane choices by level")
	await shot("choices")
	await press("layer_0")
	var gate=app.junction.link
	var original=app.pen.duplicate()
	await press("auto_link")
	for count in 60:
		if not gate.searching():break
		await frames()
	check(app.pen==original,"No silent pen change")
	if not gate.result.ok:
		check(not gate.proposal.is_empty(),"Suggested alternate shape")
		await shot("suggestion")
		await press("auto_link")
	check(gate.result.ok and gate.result.verified,"Selected link checked before build")
	await shot("link")
	await press("ok")
	check(app.report.reachable==5 and app.report.issues.is_empty(),"New directed ramp")


func test_grade_override():
	await fixture("empty")
	var a=app.book.add_link({"a":anchor(-100,0,0),"b":anchor(-6,0,0),"lanes":1,"lift":0,"bend":0})
	var b=app.book.add_link({"a":anchor(6,1.4,0),"b":anchor(100,1.4,0),"lanes":1,"lift":0,"bend":0})
	app.book.past.clear()
	app.book.future.clear()
	app.rebuild(true)
	app.site.fit(app.book.roads,deg_to_rad(89.5),0)
	ui.sync()
	await frames()
	await press("link")
	var pa=Book.frame(app.book.by_id[a],1.0,1).p
	var pb=Book.frame(app.book.by_id[b],0.0,1).p
	await tap(app.site.cam.unproject_position(pa))
	await tap(app.site.cam.unproject_position(pb))
	check(app.first.get("id")==a and app.last.get("id")==b,"Pick both ends of short climb on map")
	var gate=app.junction.link
	check(gate.result.get("code","")=="grade" and not gate.result.get("ok",false),"Excess grade requests a choice")
	var before=[app.first,app.last,app.pen,app.book.data,app.book.past].duplicate(true)
	await press("auto_link")
	for count in 60:
		if not gate.searching():break
		await frames()
	check(before==[app.first,app.last,app.pen,app.book.data,app.book.past],"Search leaves endpoints, pen and history intact")
	check(gate.proposal.get("grade_override",false) and gate.proposal.get("attempts",0)>0,"Real search offers measured grade")
	if not gate.proposal.get("grade_override",false):return
	var accessible="Keep this grade" if Lang.code=="en" else "保留此坡度"
	var expected=("Keep grade" if Lang.code=="en" else "保留坡度") if ui.safe.size.x<706 else accessible
	check(ui.buttons.has("auto_link") and ui.buttons.auto_link.text==expected and ui.buttons.auto_link.accessibility_name==accessible,"Expose explicit grade choice in "+Lang.code)
	await shot("grade_choice")
	check(ui.canvas.label_rect.has_area() and ui.canvas.caption.contains("%.2f%%"%gate.proposal.grade),"Measured grade visible before choice")
	await press("auto_link")
	check(gate.result.get("ok",false) and gate.result.get("grade_overridden",false) and gate.result.get("verified",false),"Accept grade while keeping physical checks")
	await shot("grade_accepted")
	check(ui.canvas.label_rect.has_area() and ui.canvas.caption.contains("%.2f%%"%gate.result.grade),"Measured grade visible after choice")
	await press("ok")
	check(app.book.data.extra.back().get("grade_override",false),"Commit explicit grade marker")
	check(app.report.issues.any(func(issue):return issue.id==app.book.data.extra.back().id and issue.get("code")=="grade" and issue.get("severity")=="advisory" and issue.get("grade_override",false)),"Keep advisory visible in inspection")
	var encoded=preload("res://core/road_guard.gd").encode(app.book)
	var reopened=Book.new()
	var loaded=encoded.ok and reopened.load_json(encoded.text)
	if loaded:reopened.generate()
	check(loaded and reopened.by_id.get(app.book.data.extra.back().id,{}).get("grade_override",false),"Reload explicit grade marker")
	await press("undo")
	check(not app.book.data.extra.any(func(spec):return spec.get("grade_override",false)),"Undo explicit grade marker")
	await press("redo")
	check(app.book.data.extra.back().get("grade_override",false),"Redo explicit grade marker")
	await press("check")
	check(app.report.issues.any(func(issue):return issue.get("code")=="grade" and issue.get("grade_override",false)),"Restore marked grade in review")
	await shot("grade_review")
	check(not ui.buttons.has("grade_0"),"Do not replace a continuous drawing session with a repair")
	await press("done")
	await press("check")
	await press("grade_0")
	check(ui.note.visible and not ui.review.active() and app.book.data.extra.back().get("grade_override",false),"Fixed high climb is not silently flattened")
	await shot("grade_fixed")

func test_grade_repair():
	await fixture("single")
	var original=app.book.by_id.C1.points.duplicate()
	var before=[app.book.data,app.book.past,app.book.future].duplicate(true)
	check(app.report.grade>10 and app.report.issues.size()==1,"Steep existing crest")
	await press("check")
	await shot("grade_inspect")
	await press("grade_0")
	check(ui.review.grade!=null and ui.page=="grade_preview","Review proposed profile")
	if ui.review.grade==null:return
	await shot("grade_preview")
	var choice=ui.review.grade.candidate.points.duplicate()
	check(app.book.by_id.C1.points==original and [app.book.data,app.book.past,app.book.future]==before,"Repair preview never modifies the committed road")
	await pinch(ui.map_rect.get_center())
	await press("cancel")
	check(ui.page=="check" and [app.book.data,app.book.past,app.book.future]==before and ui.canvas.points.is_empty(),"Cancel repair with no history")
	await press("grade_0")
	await press("ok")
	check(app.selected=="C1" and app.book.by_id.C1.points==choice and app.report.issues.is_empty(),"Publish only the previewed grade")
	check(choice[0]==original[0] and choice[-1]==original[-1] and choice!=original,"Repair preserves both endpoints")
	check(app.book.past.size()==1 and preload("res://core/road_guard.gd").encode(app.book).ok,"Single undo and valid reload after repair")
	await press("undo")
	check(app.book.by_id.C1.points==original and app.report.grade>10,"Undo restores crest and recommendation")
	await press("redo")
	check(app.book.by_id.C1.points==choice and app.report.issues.is_empty(),"Redo restores even grade")


func test_v040():
	# 1. Perspective camera toggle in View drawer
	await fixture("overview")
	await press("view")
	expect(["fit","top","perspective"],[],"View with perspective")
	await press("perspective")
	check(app.site.perspective and app.site.cam.projection==Camera3D.PROJECTION_PERSPECTIVE,"Perspective camera active")
	await shot("perspective")
	await press("view")
	await press("perspective")
	check(not app.site.perspective and app.site.cam.projection==Camera3D.PROJECTION_ORTHOGONAL,"Orthogonal camera restored")
	# 2. Fast build toggle in Settings
	await press("menu")
	await press("settings")
	expect(["fast_build"],[],"Fast build toggle")
	await press("fast_build")
	check(ui.ramp.session.fast_commit,"Fast build enabled")
	await press("fast_build")
	check(not ui.ramp.session.fast_commit,"Fast build restored")
	await press("back")
	await press("templates")
	expect(["new_panlong","template_guide","t_lanes_plus","t_scale_plus","t_height_plus","t_angle_plus"],[],"Template grid, panlong & guide")
	await press("template_guide")
	check(ui.page=="template_guide","Template reuse guide opened")
	await shot("template_guide")
	await press("templates")
	await press("new_panlong")
	await press("ok")
	check(app.book.data.kind=="panlong" and app.book.roads.size()==14,"Panlong 5-tier template loaded")
	await shot("panlong_tpl")
	await press("menu")
	await press("templates")
	var base_lanes:int=int(app.book.data.params.get("lanes",3))
	await press("t_lanes_plus")
	check(int(app.book.data.params.get("lanes",3))==mini(5,base_lanes+1),"Template lanes updated")
	await press("t_lanes_minus")
	check(int(app.book.data.params.get("lanes",3))==base_lanes,"Template lanes restored")
	await press("back")
	await press("back")
	await press("back")
	# 3. Mainlines 1-tap floor elevation chips (0m..36m)
	await fixture("empty")
	await press("draw")
	await press("mainlines")
	await press("draw_settings")
	expect(["ml_y_0","ml_y_9","ml_y_18","ml_y_27","ml_y_36"],[],"Mainline floor chips")
	await shot("ml_floors")
	await press("ml_y_18")
	check(ui.page=="" and is_equal_approx(ui.mainlines.level,18.0) and is_equal_approx(ui.mainlines.upper,18.0),"Floor chip 18m")
	await press("draw_settings")
	await press("ml_y_0")
	check(ui.page=="" and is_equal_approx(ui.mainlines.level,0.0),"Floor chip 0m")
	await press("ok")
	# 4. Smart Ramp styles (auto + turbine) and lane stepper (r_lanes)
	await press("link")
	await press("ramp")
	expect(["auto","direct","loop","turbine","flyover"],[],"Smart ramp styles")
	await shot("ramp_styles")
	await press("turbine")
	check(ui.ramp.style=="turbine","Turbine style selected")
	await press("draw_settings")
	expect(["r_lanes_minus","r_lanes_plus"],[],"Ramp lane stepper")
	await press("r_lanes_plus")
	check(ui.ramp.lanes==2,"Ramp 2 lanes")
	await shot("ramp_options")
	await press("r_lanes_minus")
	check(ui.ramp.lanes==1,"Ramp 1 lane restored")
	await press("draw_settings")
	await press("done")
	# 6. v0.6.0 Icon-first mini popovers: elev_pop (0..36m) & more_pop (relations)
	await fixture("empty")
	await press("draw")
	expect(["snap","pair","elev_pop"],[],"Top-right snap/pair icons and bottom elev_pop pill")
	await press("elev_pop")
	expect(["el_0","el_9","el_18","el_27","el_36"],[],"Elevation mini popover chips")
	await shot("elev_pop")
	await press("el_18")
	check(ui.popover=="" and is_equal_approx(app.pen.y,18.0),"Floor chip sets pen.y to 18m and auto-closes")
	await tap(ui.map_rect.get_center()-Vector2(90,0))
	check(is_equal_approx(app.first.y,18.0),"New road starts directly at 18m!")
	await press("elev_pop")
	await press("el_9")
	check(is_equal_approx(app.first.y,9.0) and is_equal_approx(app.pen.y,9.0),"Half-started free draft shifts directly to 9m")
	await tap(ui.map_rect.get_center()+Vector2(90,0))
	await press("elev_pop")
	await press("el_18")
	check(is_equal_approx(app.first.y,18.0) and is_equal_approx(app.last.y,18.0),"Free 2-point single draft lifts whole segment to 18m")
	await press("pair")
	await press("elev_pop")
	await press("el_27")
	check(is_equal_approx(app.first.y,27.0) and is_equal_approx(app.last.y,27.0),"Free 2-point pair draft lifts whole segment to 27m")
	await press("pair")
	await press("cancel")
	await fixture("single")
	await tap(app.site.cam.unproject_position(app.book.by_id.C1.points[app.book.by_id.C1.points.size()>>1]))
	expect(["more_pop"],[],"Selected road exposes more_pop")
	await press("more_pop")
	expect(["parallel","fork_split","reverse_road"],[],"Road-relations mini popover")
	await shot("more_pop")
	await press("more_pop")
	check(ui.popover=="","More popover toggles closed")
	# 5. Reverse road & 1->1+1 mid-air Y-fork in Menu
	await fixture("single")
	var orig_p0:Vector3=app.book.by_id.C1.points[0]
	await tap(app.site.cam.unproject_position(app.book.by_id.C1.points[app.book.by_id.C1.points.size()>>1]))
	check(app.selected=="C1","Select standalone custom road")
	await press("menu")
	expect(["fork_split","reverse_road"],[],"Custom road menu actions")
	await shot("road_menu")
	await press("reverse_road")
	check(app.book.by_id.C1.points[0].distance_to(orig_p0)>10.0,"Road direction reversed")
	await press("undo")
	check(app.book.by_id.C1.points[0].distance_to(orig_p0)<0.01,"Undo road reverse")
	await tap(app.site.cam.unproject_position(app.book.by_id.C1.points[app.book.by_id.C1.points.size()>>1]))
	await press("menu")
	await press("fork_split")
	check(app.book.roads.size()==3,"1->1+1 Y-fork built")
	await shot("fork_split")
	await press("undo")
	check(app.book.roads.size()==1,"Undo Y-fork")


func test_keyboard():
	await fixture("conflict")
	await press("save")
	check(ui.page=="save" and ui.input.visible,"Save plan")
	await mouse(ui.input.get_global_rect().get_center())
	ui.input.text=tag+"_QA"
	ui.sim_keyboard=162.0
	await frames(4)
	check(ui.keyboard>=162 and ui.safe.end.y<=screen.y-161,"Keyboard inset")
	await shot("keyboard")
	ui.sim_keyboard=float(screen.y-99)
	await frames(4)
	check(ui.safe.end.y<=99 and ui.input.text==tag+"_QA","Keyboard leaves only 99 dp")
	check(ui.buttons.has("ok") and ui.buttons.has("cancel"),"Keyboard controls accessible")
	await shot("keyboard99")
	ui.sim_keyboard=0
	await frames(4)
	await press("ok")
	if ui.page=="confirm":
		await press("ok")
	check(FileAccess.file_exists("user://plans/"+tag+"_QA.json"),"Plan saved")
	await press("menu")
	await press("open")
	await shot("open")
	await press("file_"+tag+"_QA.json")
	check(app.book.roads.size()==2,"Plan opened")


func test_map():
	await fixture("overview")
	expect(["menu","view","draw","link","save"],["undo","redo","cancel","ok","fit","top","templates","lang","system","check","layers"],"Clean overview")
	await shot("overview")
	# The bare area between tools is reachable even at the top edge.
	var clear_spot=Vector2(ui.safe.get_center().x,ui.safe.position.y+30)
	check(ui.accepts_map(clear_spot),"Top gap available")
	var before_pan:Vector3=app.site.focus
	finger(clear_spot,true)
	motion(clear_spot+Vector2(24,0),0)
	finger(clear_spot+Vector2(24,0),false)
	check(before_pan.distance_to(app.site.focus)>0.1,"Top gap actually pans")
	await settings_switch()
	await press("menu")
	await press("settings")
	await press("standard")
	await shot("standard")
	await press("compact")
	await press("menu")
	check(ui.page=="menu" and not ui.fold,"Menu opened")
	expect(["open","templates","settings"],["lang","system"],"Menu grouping")
	await shot("menu")
	await press("back")
	check(ui.fold,"Back folds panel")
	await press("back")
	check(ui.page=="","Back exits folded panel")
	await press("menu")
	await press("templates")
	check(ui.page=="templates" and not ui.fold,"Templates in workshop menu")
	await shot("templates")
	await press("new_cross")
	check(ui.page=="confirm" and app.book.data.kind=="clover","Changing layout needs confirmation")
	await press("cancel")
	check(app.book.data.kind=="clover" and app.book.past.is_empty(),"Canceled layout change")
	await fixture("overview")
	await pinch(ui.map_rect.get_center())
	await press("view")
	expect(["fit","top"],[],"View controls")
	await shot("view")
	await press("fit")
	if ui.page=="view" and not ui.fold:await press("back")
	if ui.page=="view":await press("back")
	await press("view")
	await press("top")
	check(app.site.pitch>deg_to_rad(86),"Top-down view")
	if ui.page=="view" and not ui.fold:await press("back")
	if ui.page=="view":await press("back")
	await press("link")
	check(app.mode=="link","Enter link")
	expect(["done"],["ok","cancel"],"No pending connection")
	await press("done")
	check(app.mode=="select","Exit link")


func test_reference():
	screen=Vector2i(821,369)
	root.size=screen
	await frames(8)
	for lang in ["zh","en"]:
		app.language(lang)
		tag=lang+"_821"
		ui.sim_insets=Vector4(52,3,8,9)
		await fixture("overview")
		await shot("left")
		await tap(ui.map_rect.get_center())
		await press("more_pop")
		await press("parallel")
		await press("gap_plus")
		var road=app.selected
		await shot("left_edit")
		ui.sim_insets=Vector4(8,3,52,9)
		ui.resize()
		await frames(6)
		await shot("right_edit")
		check(ui.page=="parallel" and app.selected==road and app.tools.gap==3.5,"Mirror cutout with preview")
		check(ui.accepts_map(app.site.cam.unproject_position(ui._point())),"Selected point available in reversed landscape")
		await press("cancel")
		await press("back")
		await shot("right")
		await press("save")
		ui.sim_keyboard=270
		await frames(5)
		await shot("right_ime")
		ui.sim_keyboard=0
		await frames(5)
		await press("cancel")
		ui.sim_insets=Vector4.ZERO
		ui.resize()
	await fixture("overview")
	for i in 20:await process_frame
	var frames_ms=[]
	var start=Time.get_ticks_usec()
	var previous=start
	for i in 120:
		await process_frame
		var now=Time.get_ticks_usec()
		frames_ms.append((now-previous)*0.001)
		previous=now
	frames_ms.sort()
	print("WINDOWS PREVIEW ONLY 821x369 browse frames=120 p50_ms=",frames_ms[59]," p95_ms=",frames_ms[113]," max_ms=",frames_ms[-1])

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		printerr("Run with an isolated profile under .local/qa/")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(OUT)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:
		app.toggle_mobile()
	ui=app.mobile
	await frames(3)
	for size in SIZES:
		if "--quick" in OS.get_cmdline_user_args() and size.x!=640:continue
		screen=size
		root.size=size
		await frames(8)
		for lang in ["zh","en"]:
			tag=lang+"_"+str(size.x)
			app.language(lang)
			await frames(3)
			print("Testing ",tag," ",root.get_visible_rect().size)
			check(root.size==screen and root.get_visible_rect().size==Vector2(size),"Logical resolution")
			check(Lang.code==lang,"Language selected")
			await test_map()
			await test_edit()
			await test_merge_warning()
			await test_draw()
			await test_link()
			await test_grade_override()
			await test_grade_repair()
			await test_layers()
			await test_v040()
			await test_keyboard()
			ui.sim_insets=Vector4(24,4,12,10)
			ui.resize()
			await fixture("six")
			await tap(ui.map_rect.get_center())
			await press("lanes")
			await shot("safe")
			await press("lane_6")
			await press("bus")
			var draft:Dictionary=ui.draft.duplicate(true)
			ui.sim_insets=Vector4(12,4,24,10)
			ui.resize()
			await frames(4)
			await shot("safe_reverse")
			var pin:Vector2=app.site.cam.unproject_position(ui._point())
			check(ui.accepts_map(pin) and ui.draft==draft,"Visible selection after reversing insets")
			await press("cancel")
			await press("lanes")
			await press("back")
			check(ui.fold and ui.page=="lanes","First Back collapses selected tool")
			await press("back")
			check(ui.page=="" and app.selected=="C1","Second Back retains selected road")
			ui.sim_insets=Vector4.ZERO
			ui.resize()
	if "--quick" not in OS.get_cmdline_user_args():await test_reference()
	var summary={"passed":passed,"failed":failed,"screenshots":screenshots,"minimum":str(minimum),"failures":errors,"pages":measures,"clicks":clicks,"actions":actions}
	var out:=FileAccess.open(OUT+"mobile-report.json",FileAccess.WRITE)
	summary.button_events=events
	out.store_string(JSON.stringify(summary,"\t"))
	out.close()
	print("mobile_test passed=",passed," failed=",failed," screenshots=",screenshots," minimum=",minimum)
	quit(mini(failed,1))
