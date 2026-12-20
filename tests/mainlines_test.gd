extends "res://tests/curve_ui_test.gd"
## Only the device layout, language and gesture positions are supplied.
## Read-only assertions and projection use the actual scene after each action.
const Ports=preload("res://core/custom_ports.gd")
const Passage=preload("res://core/custom_passage.gd")
const Inspect=preload("res://core/inspect.gd")
var pen
var evidence:=[]
var short_run:=false
var axes:=[]
var old_lines:=[]

func press(id:String):
	if render and id in ["menu","check","ok","templates"]:await frames(2)
	# Pair selection replaces the entire scroll list. Let layout settle
	# before locating the next public hit target.
	if render and id.begins_with("port_"):await frames(3)
	var opening=id=="menu" and ui.page!="menu"
	var previous=ui.buttons.get(id)
	var observed=[false]
	if previous and not ui.params.has(id):
		previous.pressed.connect(func():observed[0]=true,CONNECT_ONE_SHOT)
	await super.press(id)
	if is_instance_valid(previous) and not ui.params.has(id) and not observed[0]:
		print("No pressed signal ",tag," ",phase," ",id," at ",previous.get_global_rect()," ",ui.page)
	if opening:check(ui.page=="menu","Menu after "+phase)

func capture(state:String):
	await frames(3)
	audit(state)
	check(ui.canvas.mouse_filter==Control.MOUSE_FILTER_IGNORE,"Overlay does not block")
	if not render:return
	await RenderingServer.frame_post_draw
	if state in ["standard_built","built"]:check("°" in ui.canvas.caption and ui.canvas.label_rect.has_area(),"Temporary angle after release")
	if state=="new_preview":check(ui.canvas.label_rect.has_area(),"Visible angle hint")
	if state in ["audit","reload","recovered","recovered_reload"]:
		check(pen.ports.tags.size()==4,state+" all external labels visible "+str(pen.ports.tags))
	if state=="choices":check(pen.ports.tags.size()==5,"Entry and four exit labels "+str(pen.ports.tags))
	var img=root.get_texture().get_image()
	check(img.get_size()==screen and img.save_png(out_dir+tag+"_"+state+".png")==OK,"Screenshot "+state)
	screenshots+=1

func number_slide(key:String,amount:float):
	var p=ui.buttons["param_"+key].get_global_rect().get_center()
	await drag(p,p+Vector2(amount*11,0),"adjust "+key)

func _directions(idx:int):
	var c=ui.map_rect.get_center()
	var size=minf(ui.map_rect.size.y*0.35,ui.map_rect.size.x*0.20)
	var theta=deg_to_rad([0,18,147,223,39,333][idx])
	var slope=deg_to_rad([90,73,90,115,90,56][idx])
	axes=[]
	for j in 2:
		var delta=Vector2.RIGHT.rotated(theta+slope*j)*size*(1.14 if j==0 else 1.0)
		var h=j*9.0
		axes.append([app.site.ground_at(c-delta,h),app.site.ground_at(c+delta,h)])

func verify_pair(index:int,h:float,count:int,gap:float,left:bool):
	var one=app.book.roads[index*2]
	var two=app.book.roads[index*2+1]
	var spec=app.book.data.extra[index*2]
	var mate=app.book.data.extra[index*2+1]
	check(spec.a.id=="" and spec.b.id=="" and spec.a.y==h and spec.b.y==h,"Free endpoints at layer")
	check(mate.parallel==spec.id and mate.reverse and (mate.offset<0)==left,"Reverse linked partner")
	check(is_equal_approx(absf(mate.offset),count*3.6+2+gap),"Edge gap")
	check(one.lanes==count and two.lanes==count,"Lanes")
	var d=one.points[-1]-one.points[0]
	var f=two.points[-1]-two.points[0]
	check(d.normalized().dot(f.normalized())< -0.99999,"Opposite travel")
	for r in [one,two]:
		var error=0.0
		for p in r.points:error=maxf(error,absf(p.y-h))
		check(error<0.001,"Level retained throughout")

func verify_ports(label:String,minimum_height:=8.9):
	var config=app.book.data.get("passage",{})
	var resolved=Ports.resolve(app.book.by_id,config)
	var pass_report=Passage.analyze(app.book.roads,config)
	var full=Inspect.analyze(app.book.roads,config)
	check(Ports.valid(config) and resolved.ports==pass_report.ports and resolved.problems.is_empty(),label+" ports")
	check(pass_report.ports.size()==4 and pass_report.reachable==4 and pass_report.required==12,label+" 4/12")
	check(pass_report.failures.size()==8 and not pass_report.complete,label+" eight missing turns")
	check(full.issues.is_empty() and full.clearance>minimum_height,label+" separated "+str(full.issues))
	for key in ["ports","mode","paths","routes","required","reachable","failures","problems"]:
		check(full[key]==pass_report[key] and full[key]==app.report[key],label+" agreement "+key)
	for k in full.paths:
		var path=full.paths[k]
		check(path.size()==1 and path[0].from_t==0 and path[0].to_t==1,"Straight "+k)
	for pair in full.ports:
		var a=app.book.by_id[pair.entry].points
		var b=app.book.by_id[pair.exit].points
		check(a[0].distance_to(b[-1])<20,"Co-located port "+pair.id)
	evidence.append({"case":tag,"stage":label,"ports":full.ports,"routes":full.routes,"failed_turns":full.failures.size(),"clearance":full.clearance})

func legacy():
	checkpoint("old")
	old_lines=[]
	for j in 2:
		await press("draw")
		await press("pair")
		await press("penlanes_plus")
		if j==1:await number_slide("y",9)
		if j==0:await capture("old_controls")
		await press("draw_settings")
		for pos in axes[j]:await tap(world(pos))
		if j==1:await capture("old_preview")
		await press("ok")
		check(app.book.roads.size()==2*(j+1),"Old pair")
		verify_pair(j,j*9,2,3,true)
		for r in app.book.roads.slice(2*j):old_lines.append([r.points[0],r.points[-1]])
		await press("done")
	verify_ports("legacy")
	checkpoint("reset")
	await blank()

func quick_pair(idx:int):
	checkpoint("new")
	await press("draw")
	await capture("entry")
	await press("mainlines")
	check(pen.active and app.pairing and app.alternating,"Two-way tool")
	await capture("ready")
	var history=app.book.past.size()
	for j in 2:
		if j:await press("ml_level")
		var before=app.book.data.duplicate(true)
		var a=world(axes[j][0])
		var b=world(axes[j][1])
		var orthogonal=idx%2==0 and j==1
		var dir=a.direction_to(b)
		if orthogonal:b+=dir.orthogonal()*5
		check(ui.accepts_map(a) and ui.accepts_map(b),"Drag on map")
		steps.append([tag,phase,"draw",str(a),str(b)])
		await send(a,true)
		await slide(a.lerp(b,0.5))
		await slide(b)
		check(pen.valid and pen.preview.size()==2 and app.book.roads.size()==j*2,"Pair preview before release")
		if j==1:
			check(pen.axis==("normal" if orthogonal else ""),"Free or perpendicular "+pen.axis)
			await capture("new_preview")
		var expected=pen.preview.duplicate(true)
		await send(b,false)
		await frames(2)
		check(app.book.past.size()==mini(history+j+1,64) and app.book.past[-1]==before and app.book.roads.size()==(j+1)*2,"One history step per pair")
		if app.book.roads.size()!=(j+1)*2:
			print(ui.note.text)
			quit(1)
			await process_frame
			return
		for k in 2:
			var pts=app.book.roads[j*2+k].points
			check(pts==expected[k].points,"Preview equals built")
			check(pts[0].distance_to(old_lines[j*2+k][0])<0.03 and pts[-1].distance_to(old_lines[j*2+k][1])<0.03,"Same placement as old")
		verify_pair(j,j*9,2,3,true)
	checkpoint("history")
	verify_ports("drag")
	await capture("built")
	await press("undo")
	check(app.book.roads.size()==2 and pen.active and pen.level==9,"Undo pair and retain pen")
	await press("redo")
	check(app.book.roads.size()==4 and pen.active,"Redo pair")
	await press("check")
	check(ui.page=="check" and not pen.active,"Inspect after drawing")
	await capture("audit")
	for i in 4:
		check(ui.scroll.get_global_rect().encloses(ui.buttons["port_show_"+str(i)].get_global_rect()),"Four directions visible")

func pair_review():
	checkpoint("review")
	var stable=app.report.ports.duplicate(true)
	await press("port_show_0")
	check(app.verifier.stats.queries==0,"Choose entry without scanning routes")
	await press("port_to_1")
	check(pen.ports.selected_route.ok and app.verifier.stats.queries==1,"On demand straight")
	await capture("straight")
	await press("port_to_2")
	check(not pen.ports.selected_route.ok and app.verifier.stats.queries==2,"Explain missing turn")
	await capture("missing")
	await press("port_all")
	await press("port_pairs")
	await press("port_in_0")
	await capture("choices")
	await press("port_out_0")
	check(pen.ports.selected==0,"Reject far end of same road")
	await press("port_out_3")
	check(pen.ports.pairs[0].exit!=stable[0].exit,"Wrong choice is visible")
	await capture("wrong")
	await press("ok")
	await press("ok")
	check(pen.ports.editing and not app.book.data.has("passage"),"Distant swap cannot be forced")
	await press("cancel")
	check(app.report.ports==stable and not app.book.data.has("passage"),"Cancel mistaken pairing")
	await press("port_pairs")
	await press("port_in_0")
	await press("port_out_3")
	await press("port_in_0")
	await press("port_out_1")
	check(pen.ports.pairs==stable,"Swap back with IDs unchanged")
	await press("ok")
	check(app.report.mode=="manual" and app.book.data.passage.ports==stable,"Manual pin")
	await press("undo")
	check(app.report.mode=="auto" and not app.book.data.has("passage"),"Undo pin")
	await press("redo")
	check(app.report.mode=="manual","Redo pin")
	checkpoint("reload")
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	await press("menu")
	await press("settings")
	await press("lang")
	check(app.report.mode=="manual" and app.report.ports==stable,"Manual ports after language change")
	await press("menu")
	await press("open")
	await press("file_"+file)
	await press("menu")
	await press("settings")
	await press("lang")
	check(app.report.mode=="manual" and app.book.data.passage.ports.map(func(r):return [r.id,r.entry,r.exit])==stable.map(func(r):return [r.id,r.entry,r.exit]) and app.report.ports==stable,"Reload stable port IDs")
	await press("check")
	verify_ports("reload")
	await capture("reload")
	await press("port_pairs")
	await press("port_auto")
	check(app.report.mode=="auto" and not app.book.data.passage.has("ports"),"Back to automatic")
	await press("undo")
	check(app.report.mode=="manual" and app.report.ports==stable,"Undo auto")

func touch_path():
	checkpoint("reset tap")
	await blank()
	checkpoint("tap pairs")
	await press("draw")
	await press("mainlines")
	var c=ui.map_rect.get_center()
	await tap(c+Vector2(-100,25))
	await tap(c+Vector2(100,-25))
	await press("ml_level")
	await tap(c+Vector2(-20,-92))
	await tap(c+Vector2(20,92))
	check(app.book.roads.size()==4,"Two tap pairs")
	verify_ports("tap")
	checkpoint("interruption")
	await drag(c,c+Vector2(12,0),"short")
	check(app.first.is_empty() and app.book.roads.size()==4,"Short slip ignored")
	await drag(c,ui.buttons.ok.get_global_rect().get_center(),"release over Done")
	check(pen.active and app.first.is_empty() and app.book.roads.size()==4,"Release on toolbar cancels")
	await tap(c)
	check(app.first.id=="" and app.first.y==9,"No bind on crossing")
	var prior=app.first.duplicate(true)
	var span=app.site.span
	steps.append([tag,phase,"pinch"])
	await send(c,true)
	await slide(c+Vector2(42,10))
	await send(c+Vector2(120,0),true,1)
	await slide(c+Vector2(162,0),1)
	await send(c+Vector2(162,0),false,1)
	await send(c+Vector2(42,10),false)
	await frames(3)
	check(app.first==prior and app.last.is_empty() and app.site.span<span and app.book.roads.size()==4,"Pinch rolls back, keeps start")
	await press("cancel")
	check(pen.active and app.first.is_empty(),"Cancel start")
	await press("ok")

func height_test():
	checkpoint("adjust")
	await press("menu")
	await press("templates")
	await press("new_empty")
	await press("ok")
	check(app.site.pitch<1.25,"Oblique view")
	await press("draw")
	await press("mainlines")
	await press("draw_settings")
	await press("side")
	await press("penlanes_plus")
	await press("gap_plus")
	await enter_number("y","12")
	await capture("adjust")
	await press("draw_settings")
	await press("snap")
	var c=ui.map_rect.get_center()
	var a=c+Vector2(-120,-15)
	var b=c+Vector2(105,25)
	await tap(a)
	await press("ml_level")
	check(app.first.y==0,"Move existing start to ground")
	await press("ml_level")
	check(app.first.y==12,"Move existing start up")
	await tap(b)
	verify_pair(0,12,3,3.5,false)
	var p=app.book.roads[0].points
	check(world(p[0]).distance_to(a)<0.05 and world(p[-1]).distance_to(b)<0.05,"Ray hits raised plane at both ends")
	await press("ml_level")
	var over=world(p[p.size()/2])
	await tap(over)
	check(app.first.y==0 and app.first.id=="","No elevation copied from overpass")
	await tap(over+Vector2(40,85))
	verify_pair(1,0,3,3.5,false)
	check(app.report.issues.is_empty(),"Overpass separate")
	await capture("oblique")
	await press("snap")
	await press("draw_settings")
	await press("side")
	await press("penlanes_minus")
	await press("gap_minus")
	await enter_number("y","9")
	await press("ok")

func ambiguous():
	checkpoint("ambiguous")
	await blank()
	await press("draw")
	await press("mainlines")
	var center=ui.map_rect.get_center()
	var delta=Vector2(ui.map_rect.size.x*0.18,0)
	await drag(center-delta,center+delta,"first deck")
	await press("ml_level")
	var shift=Vector2(0,4.0*screen.y/app.site.span)
	await drag(center-delta+shift,center+delta+shift,"parallel deck")
	check(app.report.problems.any(func(x):return x.code=="ambiguous_port"),"Ambiguous parallel decks")
	await press("check")
	await capture("ambiguous")
	await press("port_pairs")
	await press("ok")
	check(pen.ports.editing and not app.book.data.has("passage"),"Incomplete pairing rejected")
	for i in 4:
		await press("port_in_"+str(i))
		await press("port_out_"+str(i^1))
	await press("ok")
	verify_ports("manual recovery")
	await capture("recovered")
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	await press("menu")
	await press("open")
	await press("file_"+file)
	check(app.report.mode=="manual","Cannot silently fall back to ambiguous automatic pairing")
	verify_ports("manual recovery reload")
	await press("check")
	await capture("recovered_reload")

func density():
	checkpoint("standard")
	await blank()
	await press("menu")
	await press("settings")
	await press("standard")
	await press("back")
	await press("menu")
	await press("draw")
	await capture("standard_entry")
	await press("mainlines")
	var c=ui.map_rect.get_center()
	await drag(c+Vector2(-100,0),c+Vector2(100,0),"ground")
	await press("ml_level")
	await tap(c+Vector2(0,-90))
	await tap(c+Vector2(0,90))
	await capture("standard_built")
	await press("check")
	await capture("standard_check")
	verify_ports("standard")
	await press("menu")
	await press("settings")
	await press("compact")
	await press("back")
	await press("menu")

var reuse:=[]

func _record_reuse(mark:int,tick:int,kind:String,index:int,extra:Dictionary={}):
	var labels=[]
	for step in steps.slice(mark):labels.append(step[2])
	var r={"case":tag,"kind":kind,"iteration":index,"labels":labels,"step_index":mark,
		"gestures":labels.size(),"drag_pairs":labels.count("draw pair"),"point_taps":labels.count("map"),
		"endpoint_count":labels.count("map")+2*labels.count("draw pair"),
		"build_confirms":labels.count("ok") if kind=="link" else 0,
		"tool_opens":labels.count("mainlines")+labels.count("link"),
		"returns":labels.count("back"),"menu":labels.count("menu"),"settings":labels.count("draw_settings"),
		"setting_edits":labels.count("side")+labels.count("gap_plus")+labels.count("penlanes_plus")+labels.count("snap")+labels.count("ml_level"),
		"corrections":labels.count("cancel")+labels.count("undo"),
		"retries":maxi(0,labels.count("draw pair")-1)+maxi(0,labels.count("map")-2)+maxi(0,labels.count("ok")-1),
		"elapsed_ms":(Time.get_ticks_usec()-tick)*0.001}
	r.merge(extra,true)
	reuse.append(r)
	print("REUSE ",JSON.stringify(r))

func _read_audit(label:String,count:int):
	var full=Inspect.analyze(app.book.roads,app.book.data.get("passage",{}))
	check(full.required==12 and full.reachable==count,label+" reachable "+str(full.reachable))
	for k in ["mode","ports","routes","paths","failures","problems","issues","clearance","required","reachable"]:
		check(full[k]==app.report[k],label+" local agrees with full "+k)

func _camera_state()->Array:
	return [app.site.focus,app.site.span,app.site.pitch,app.site.yaw,app.site.cam.global_transform]

func _retained_settings()->Array:
	return [pen.lanes,pen.gap,pen.left,pen.level,pen.upper,pen.align,app.pen.lanes,app.tools.gap,app.on_left,app.pen.y,app.pairing,app.alternating]

func _ten_pairs(idx:int):
	checkpoint("ten preparation")
	await blank()
	checkpoint("ten enter")
	var mark=steps.size()
	var tick=Time.get_ticks_usec()
	await press("draw")
	await press("mainlines")
	await press("draw_settings")
	await press("penlanes_plus")
	await press("gap_plus")
	await press("side")
	await press("draw_settings")
	await press("snap")
	await press("ml_level")
	_record_reuse(mark,tick,"ten_setup",0)
	check(pen.active and pen.lanes==3 and is_equal_approx(pen.gap,3.5) and not pen.left and not pen.align and pen.level==9,"Changed defaults once")
	var settings=_retained_settings()
	var camera=_camera_state()
	var box:Rect2=ui.map_rect
	var cell=box.size/Vector2(2,5)
	var order=[]
	for row in 5:
		for side in 2:order.append(Vector2(side if row%2==0 else 1-side,row))
	if idx%2:order.reverse()
	checkpoint("ten pairs")
	for j in order.size():
		var center=box.position+(order[j]+Vector2.ONE*0.5)*cell
		var delta=Vector2(cell.x*0.37,cell.y*(0.08 if (idx+j)%2 else -0.08))
		# Match the stroke sign within each column so pairs retain a clear
		# neighbour even when a 3-lane carriageway is drawn on the right.
		if (int(order[j].x)+idx)%2==0:delta=-delta
		var a=center-delta
		var b=center+delta
		var before=app.book.data.duplicate(true)
		var rev=app.network.revision
		check(ui.accepts_map(a) and ui.accepts_map(b),"Ten unobstructed targets")
		mark=steps.size()
		tick=Time.get_ticks_usec()
		await drag(a,b,"draw pair")
		_record_reuse(mark,tick,"pair",j+1,{"ready":pen.active,"camera_stable":camera==_camera_state(),
			"retained":settings==_retained_settings(),"roads":app.book.roads.size(),"ports":app.report.get("ports",[]).size()})
		check(pen.active and app.first.is_empty() and app.last.is_empty() and settings==_retained_settings(),"Ready again without settings")
		check(camera==_camera_state(),"One gesture leaves camera in place")
		check(app.network.revision==rev+1 and app.book.past[-1]==before,"One undo step")
		check(app.book.roads.size()==(j+1)*2,"Both sides built")
		if app.book.roads.size()!=(j+1)*2:return
		verify_pair(j,pen.level,pen.lanes,pen.gap,pen.left)
		check(world(app.book.roads[-2].points[0]).distance_to(a)<0.1 and world(app.book.roads[-2].points[-1]).distance_to(b)<0.1,"Drag matches endpoints")
	check(app.report.ports.size()==20 and app.report.reachable==20 and app.report.required==380 and not app.report.complete,"Twenty independent ports")
	await capture("ten_pairs")
	checkpoint("ten leave")
	mark=steps.size()
	tick=Time.get_ticks_usec()
	await press("ok")
	_record_reuse(mark,tick,"ten_exit",0)
	check(not pen.active and ui.buttons.has("draw"),"One touch exit")
	# Return settings between independent scenarios through public controls.
	checkpoint("restore defaults")
	await press("draw")
	await press("mainlines")
	await press("draw_settings")
	await press("penlanes_minus")
	await press("gap_minus")
	await press("side")
	await press("draw_settings")
	await press("snap")
	await press("ok")

func _turn_target(roads:Array,source:Dictionary,positive:bool)->Dictionary:
	var right=Book.frame(source,0.5).d.cross(Vector3.UP).normalized()
	var best=0.0
	var chosen={}
	for road in roads:
		var score=right.dot(Book.frame(road,0.5).d)*(1 if positive else -1)
		if score>best:
			chosen=road
			best=score
	return chosen

func _turn_key(source:Dictionary,target:Dictionary)->String:
	var begin=""
	var finish=""
	for p in app.report.ports:
		if p.entry==source.id:begin=p.id
		if p.exit==target.id:finish=p.id
	check(begin!="" and finish!="" and begin!=finish,"Turn between external ports")
	return begin+">"+finish

func _test_loss(id:String,key:String,prior:Dictionary):
	checkpoint("close and undo")
	await press("done")
	await tap(world(Book.frame(app.book.by_id[id],0.5).p))
	check(app.selected==id,"Final connector selected")
	await press("lanes")
	await press("closed")
	await press("ok")
	_read_audit("closed",prior.reachable-1)
	var failure=app.report.failures.get(key,{})
	check(failure.get("code")=="lane_closed" and not app.report.paths.has(key),"Closed movement removed "+str(failure))
	await capture("turn_closed")
	await press("undo")
	check(app.report.paths==prior.paths,"Undo closure")
	_read_audit("restore closed",prior.reachable)
	checkpoint("remove and undo")
	var road=app.book.by_id[id]
	await tap(world(Book.frame(road,0.5).p))
	check(app.selected==id,"Reselect exact connector")
	if app.selected!=id:return
	await press("menu")
	await press("delete")
	await press("ok")
	_read_audit("removed",prior.reachable-1)
	check(not app.book.by_id.has(id) and app.report.failures.has(key) and not app.report.paths.has(key),"Removed movement no longer reachable")
	await capture("turn_missing")
	await press("undo")
	check(app.report.paths==prior.paths and app.book.by_id.has(id),"Undo deletion")
	_read_audit("restore removed",prior.reachable)
	reuse.append({"case":tag,"kind":"loss","key":key,"failure":failure,"restored":app.report.paths==prior.paths})

var safety:=[]

func _review_risk(j:int):
	var gate=app.junction.link
	var rev=app.network.revision
	var cam=_camera_state()
	var old=[app.first,app.last,app.pen,app.book.data,app.book.past,app.book.future,ui.preview_points].duplicate(true)
	var bad=gate.result.duplicate(true)
	var row={"case":tag,"index":j,"a":app.first,"b":app.last,"pen":app.pen.duplicate(),"risk":bad}
	safety.append(row)
	print("BLOCK ",tag," ",JSON.stringify(bad))
	check(gate.current(app) and bad.has("pos") and bad.has("station"),"Located before build")
	await capture("blocked_"+str(j))
	if render:check(ui.canvas.caption==gate.message() and ui.canvas.label_rect.has_area(),"Visible reason "+gate.message())
	await press("ok")
	check(not app.junction.last.ok and app.junction.last.code==bad.code,"Guard rejected same risk")
	await capture("details_"+str(j))
	check(ui.note.visible and ui.safe.encloses(ui.note.get_global_rect()),"Visible details")
	if render:
		print("DETAIL ",tag," ",ui.note.get_rect()," safe=",ui.safe)
		check(ui.note.size.y<ui.safe.size.y*0.4 and ui.note.mouse_filter==Control.MOUSE_FILTER_IGNORE,"Compact passive details")
		check(not ui.note.get_rect().has_point(app.site.cam.unproject_position(bad.pos)),"Details clear of risk marker")
	check(app.network.revision==rev and cam==_camera_state() and old==[app.first,app.last,app.pen,app.book.data,app.book.past,app.book.future,ui.preview_points],"Rejection preserved draft, view and history")
	if bad.code=="grade":
		var grade=bad.issue.grade_percent
		check(grade>bad.issue.limit,"Actual grade")
		# Move one endpoint upstream by the extra run implied by the slope.
		# If it still clips a deck, undo that pick before requesting a bend.
		var key="first" if Lang.code=="zh" else "last"
		var side=app.get(key)
		var host=app.book.by_id[side.id]
		var offset=(ui.preview_length*(grade/bad.issue.limit-1.0)+Inspect.LANE)/host.points[0].distance_to(host.points[-1])
		var station=clampf(side.t+offset*(-1.0 if key=="first" else 1.0),0.001,0.999)
		await press("repick_start" if key=="first" else "repick_end")
		await tap(world(Book.frame(host,station,side.lane).p))
		check(gate.current(app) and side!=app.get(key) and (app.last==old[1] if key=="first" else app.first==old[0]),"One-end correction")
		row.repick={"key":key,"actual":app.get(key),"audit":gate.result}
		await capture("repick_"+str(j))
		if not gate.result.ok:
			await press("undo")
			check([app.first,app.last]==old.slice(0,2) and gate.result.code==bad.code,"Undo correction")
	if not gate.result.ok:
		await press("auto_link")
		for frame in 60:
			if not gate.searching():break
			await frames(1)
		row.offer=gate.proposal.duplicate()
		check(not gate.proposal.is_empty(),"Checked alternative available "+tag)
		if gate.proposal.is_empty():return
		check(old.slice(0,3)==[app.first,app.last,app.pen] and ui.preview_points==old[-1],"Find only proposes")
		await capture("offer_"+str(j))
		await press("auto_link")
		check(app.pen.bend==row.offer.bend and app.pen.lift==row.offer.lift and [app.first,app.last]==old.slice(0,2),"Explicit acceptance only")
	check(app.network.revision==rev and cam==_camera_state() and app.book.past==old[4] and app.book.future==old[5],"Correction keeps camera and history")
	row.corrected=gate.result.duplicate(true)
	await capture("corrected_"+str(j))

func _three_links(idx:int,lang:String):
	checkpoint("link preparation")
	await blank()
	await press("draw")
	await press("mainlines")
	var mirror=lang=="en"
	await press("draw_settings")
	if mirror:await press("side")
	await enter_number("y","7")
	await press("draw_settings")
	await press("ml_level")
	var box:Rect2=ui.map_rect
	var hand=-1 if mirror else 1
	var center=box.get_center()+box.size*Vector2(0.021*hand,-0.023)
	var first_angle=deg_to_rad(6.0+idx*0.8)
	var second_angle=first_angle+deg_to_rad(77.0 if idx%2==0 else 101.0)
	var radius=box.size.y*0.444
	var axes_px=[Vector2.RIGHT.rotated(first_angle)*radius,Vector2.RIGHT.rotated(second_angle)*radius]
	var order=[1,0] if idx%2 else [0,1]
	for j in order:
		if j==1:await press("ml_level")
		var d=axes_px[j]*Vector2(hand,1)
		check(ui.accepts_map(center-d) and ui.accepts_map(center+d),"Offset crossing remains in map")
		await drag(center-d,center+d,"pair for turn")
		if j==1 and order[0]==1:await press("ml_level")
	await press("ok")
	verify_ports("offset",6.9)
	await capture("turn_cross")
	var roads=app.book.roads.duplicate()
	if roads.size()!=4:return
	var external=pen.left
	var last=""
	var key=""
	checkpoint("three links")
	for j in 3:
		var source=roads[(idx+j)%roads.size()]
		var target=_turn_target(roads,source,external)
		if target.is_empty():
			check(false,"Expected an outer turn")
			return
		key=_turn_key(source,target)
		check(app.report.failures.has(key),"New movement "+key)
		var from_lane=source.lanes if external else 1
		var into_lane=target.lanes if external else 1
		var before=app.book.roads.size()
		var mark=steps.size()
		var tick=Time.get_ticks_usec()
		if not app.selected.is_empty():await press("back")
		if j==0:await press("link")
		# Restore the original straight pen via its public numeric field.
		# Previous suggested bends are retained by the tool, not reset silently.
		if app.pen.bend!=0.0:
			await press("draw_settings")
			await enter_number("bend","0")
			await press("draw_settings")
		await tap(world(Book.frame(source,0.055,from_lane).p))
		await tap(world(Book.frame(target,0.945,into_lane).p))
		var picked=app.first.get("id")==source.id and app.last.get("id")==target.id and app.first.get("lane")==from_lane and app.last.get("lane")==into_lane
		check(picked,"Both outer lanes "+str([app.first,app.last]))
		if not picked:return
		var gate=app.junction.link
		check(gate.current(app),"Preview stamped")
		if tag.ends_with("821_8") and j==0:
			check(gate.result.get("code")=="surface_gap" and gate.result.other==source.id and absf(gate.result.issue.gap-0.9)<0.08,"Original deck gap")
			check(gate.result.solids.any(func(h):return h.support!="" and h.gap<0) and gate.result.solids.any(func(h):return h.support=="" and h.gap<0),"Independent cap and beam collisions")
		if tag.ends_with("821_8") and j==2:
			check(gate.result.get("code")=="grade" and absf(gate.result.issue.grade_percent-10.672)<0.002,"Original slope reproduced")
		if tag.ends_with("780_0") and j==2:
			check(gate.result.get("code")=="support" and gate.result.issue.code=="intersection" and absf(gate.result.issue.gap+0.02514)<0.001,"Cap collision takes priority")
			check(absf(gate.result.get("grade_warning",{}).get("grade_percent",0)-10.210)<0.002,"Original slope also measured")
			check(not gate.keeping_grade(app) and not gate.proposal.has("grade_override"),"Physical risk cannot be waived")
		var risk=not gate.result.ok
		if risk:await _review_risk(j)
		check(gate.result.ok and gate.result.verified,"Safe before commit")
		if not gate.result.ok:return
		var preview=ui.preview_points
		var previous=app.book.data.duplicate(true)
		await press("ok")
		check(app.mode=="link" and app.first.is_empty() and app.last.is_empty() and ui.buttons.has("done"),"Ready to link next pair")
		check(app.book.past.back()==previous,"Single link history entry")
		_record_reuse(mark,tick,"link",j+1,{"source":source.id,"target":target.id,"key":key,
			"route":app.report.paths.get(key,[]),"reachable":app.report.reachable,
			"remains_active":app.mode=="link","grade":app.report.grade,
			"rejected":int(risk),"build_confirms":1,"retries":int(risk),"corrections":int(risk),
			"setting_edits":steps.slice(mark).filter(func(x):return x[2]=="type").size(),"issues":app.report.issues.size(),"warnings":app.report.issues.duplicate(true)})
		check(app.book.roads.size()==before+1,"Link commit")
		if app.book.roads.size()!=before+1:return
		last=app.book.roads[-1].id
		var path=app.report.paths.get(key,[])
		check(path.size()==3 and path[0].id==source.id and path[0].lane==from_lane and path[1].id==last and path[1].lane==1 and path[2].id==target.id and path[2].lane==into_lane,"Actual lanes and direction "+key)
		check(app.book.by_id[last].points==preview,"Same preview and built connector")
		_read_audit("turn "+str(j+1),5+j)
		check(app.report.issues.is_empty(),"No warnings on any new ramp")
		print("GEOMETRY ",tag," ",j," ",app.report.issues)
		var witness=app.verifier.trace(key)
		check(witness.ok and witness.joints.size()==2 and witness.turn in ["left","right"],"Three-road lane trace")
		reuse[-1].merge({"turn":witness.turn,"length_m":witness.length,"angle_deg":witness.angle_deg,"joints":witness.joints})
		await capture("turn_"+str(j+1))
	await _test_loss(last,key,app.report.duplicate(true))
	await press("check")
	var ends=key.split(">")
	var ids=app.report.ports.map(func(p):return p.id)
	await press("port_show_"+str(ids.find(ends[0])))
	await press("port_to_"+str(ids.find(ends[1])))
	check(pen.ports.selected_route.ok and pen.ports.selected_route.segments.size()==3,"Visible turn")
	await capture("trace_turn")
	await press("port_all")
	await press("check")
	if safety.any(func(row):return row["case"]==tag):
		checkpoint("corrected history")
		var saved=app.book.data.duplicate(true)
		var shape=app.book.roads.map(func(rd):return rd.points.duplicate())
		for n in 3:
			await press("undo")
			check(app.book.roads.size()==6-n,"Undo corrected link")
		for n in 3:
			await press("redo")
			check(app.book.roads.size()==5+n,"Redo corrected link")
		check(app.book.data==saved,"Corrected history restores exact parameters")
		await press("save")
		var name=ui.input.text+".json"
		await press("ok")
		if ui.page=="confirm":await press("ok")
		await press("menu")
		await press("settings")
		await press("lang")
		check(Lang.code!=lang,"Change language")
		await press("menu")
		await press("open")
		await press("file_"+name)
		check(app.book.roads.map(func(rd):return rd.points)==shape,"Corrected links reopen exactly")
		check(app.report.issues.is_empty() and app.report.reachable==7,"Reload confirmed turns")
		await capture("corrected_reload")
		await press("menu")
		await press("settings")
		await press("lang")
		check(lang==Lang.code,"Restore UI")
	checkpoint("restore defaults")
	await press("draw")
	await press("mainlines")
	await press("draw_settings")
	if mirror:await press("side")
	await enter_number("y","9")
	await press("ok")

func repeated_use(idx:int,lang:String):
	await _ten_pairs(idx)
	await _three_links(idx,lang)

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	render=DisplayServer.get_name()!="headless"
	var args=OS.get_cmdline_user_args()
	short_run="--quick" in args
	out_dir=ProjectSettings.globalize_path("res://").path_join(".local/qa/p1i/release/mainlines/").simplify_path()+"/"+("render/" if render else "logic/")+("quick/" if short_run else "")
	if "--links" in args:out_dir+="links/"
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	pen=ui.mainlines
	check(Input.is_emulating_mouse_from_touch(),"Touch GUI")
	for idx in CASES.size():
		if "--risk-only" in args and idx not in [1,5]:continue
		var s=CASES[idx]
		screen=Vector2i(s[0],s[1])
		root.size=screen
		await frames(5)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,s[0],s[2]]
			app.language(lang)
			ui.sim_insets=Vector4(s[2],3 if s[2] else 0,s[3],9 if s[2] else 0)
			ui.resize()
			await frames(3)
			print(tag," ",ui.safe)
			checkpoint("blank")
			await blank()
			if "--links" in args:
				await _three_links(idx,lang)
				continue
			_directions(idx)
			await legacy()
			await quick_pair(idx)
			await pair_review()
			await touch_path()
			await height_test()
			if idx in [0,4,5]:await ambiguous()
			if idx==0:await density()
			await repeated_use(idx,lang)
			checkpoint("")
			if short_run:break
		if short_run:break
	var report=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	report.store_string(JSON.stringify({"passed":passed,"failed":failed,"errors":errors,"pages":measures,"port_checks":evidence,
		"screenshots":screenshots,"safety":safety,"reuse":reuse,"touch":trace,"timings_ms":timings,"steps":steps,"totals":totals,"minimum":str(minimum)},"\t"))
	report.close()
	print("mainlines_test passed=",passed," failed=",failed," screenshots=",screenshots," minimum=",minimum," steps=",steps.size())
	quit(mini(1,failed))
