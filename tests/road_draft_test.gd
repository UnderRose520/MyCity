extends SceneTree
const Archive = preload("res://tests/mouth_archive.gd")
## Headless contract for editable roads, with no UI or network singleton.
const Draft = preload("res://core/road_draft.gd")
const Book = preload("res://core/blueprint.gd")
const Delta = preload("res://core/network_delta.gd")
const Inspect = preload("res://core/inspect.gd")
var passed := 0
var failed := 0
var groups := 0
var samples := []


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)


func reject(result: Dictionary, expected: String) -> void:
	check(not result.ok and result.get("code","") == expected and result.get("hint","") != "",
			"Expected %s, got %s" % [expected,result.get("code","ok")])


func _initialize() -> void:
	var profile := OS.get_user_data_dir().replace("\\","/")
	if not profile.contains("/.local/qa/"):
		printerr("Requires isolated APPDATA under .local/qa/")
		quit(2)
		return
	print("Isolated user:// ",profile)
	drawing()
	curves()
	arc_tests()
	corners()
	elevation()
	stroke()
	history()
	anchors()
	follow()
	continuation()
	tangent_anchor()
	check(groups == 11,"All groups reached end")
	if "--samples" in OS.get_cmdline_user_args():
		var evidence := FileAccess.open("user://p1d-samples.json",FileAccess.WRITE)
		evidence.store_string(JSON.stringify(samples,"",true,true))
		evidence.close()
	print("road_draft_test groups=",groups," passed=",passed," failed=",failed)
	quit(int(failed != 0))


func capture(label: String, r: Dictionary) -> void:
	if "--samples" not in OS.get_cmdline_user_args():
		return
	var data := {"name":label, "length":r.plan_length, "grade":r.max_grade,
			"points":[], "knots":r.controls, "tangents":[]}
	for i in r.points.size():
		var p: Vector3 = r.points[i]
		var t: Vector3 = r.tangents[i]
		data.points.append([p.x,p.z,p.y])
		data.tangents.append([t.x,t.z])
	samples.append(data)


func empty_book():
	var book := Book.new()
	book.data = Book.fresh("empty")
	return book


func drawing() -> void:
	var d := Draft.new()
	var book = empty_book()
	reject(d.preview(),"incomplete")
	check(d.add_point(Vector3.ZERO).ok,"First point")
	reject(d.commit(book),"incomplete")
	reject(d.add_point(Vector3.ZERO),"short")
	reject(d.add_point(Vector3(0.49,0,0)),"short")
	reject(d.add_point(Vector3(NAN,0,0)),"invalid")
	check(d.knots.size()==1 and book.past.is_empty(),"Invalid input did not mutate")
	d.add_point(Vector3(0.5,0,0),"line")
	var p := d.preview()
	check(p.ok and p.points.size()==3 and p.plan_length==0.5,"Short legal straight")
	d.begin_drag()
	d.move_point(1,Vector3(80,0,0))
	check(d.preview().length==80.0,"Point follows drag")
	d.end_drag(false)
	check(d.preview().length==0.5,"Cancel on second finger")
	d.begin_drag()
	d.move_point(1,Vector3(70,0,0))
	d.end_drag()
	d.add_point(Vector3(10,0,0),"line")
	reject(d.commit(book),"reverse")
	check(d.undo_point().ok and d.selected==1,"Undo one control only")
	d.add_point(Vector3(130,0,0),"line")
	p = d.preview()
	check(p.ok and p.plan_length==130.0 and p.controls.size()==3,"Continue same road")
	check(book.past.is_empty() and book.roads.is_empty(),"Preview isolated")
	var saved := d.commit(book)
	book.generate()
	check(saved.ok and book.by_id.C1.points==p.points,"Same sample buffer content")
	check(book.past.size()==1 and book.data.extra.size()==1,"One undo for one complete road")
	groups += 1


func curves() -> void:
	var d := Draft.new()
	var mid := Vector3(55,3,24)
	for p in [Vector3.ZERO,mid,Vector3(110,0,0)]:
		d.add_point(p)
	var r := d.preview()
	check(r.ok and r.points.has(mid),"Three-point interpolation through middle")
	var i: int = r.points.find(mid)
	check(r.tangents[i].dot(Vector3.RIGHT)>0.99999,"Level summit, bisected tangent")
	d.add_point(Vector3(180,4,-10))
	d.add_point(Vector3(220,5,15))
	d.set_handle(1,Vector2(19,6))
	r = d.preview()
	check(r.ok and r.stations.size()==5 and r.points.has(mid),"Multi-point spline with handle")
	i = r.points.find(mid)
	var incoming: Vector3 = r.points[i-1].direction_to(mid)
	var outgoing: Vector3 = mid.direction_to(r.points[i+1])
	capture("多点平滑线与手柄",r)
	check(r.tangents[i].dot(Vector3(19,0,6).normalized())>0.99999,"Manual tangent")
	check(incoming.dot(outgoing)>0.98,"Sampled tangent continuous")
	d.set_handle(1,Vector2(-17,0))
	reject(d.preview(),"handle")
	d.set_handle(1,Vector2(200,0))
	reject(d.preview(),"handle")
	d.set_handle(1,Vector2.ZERO)
	d.move_point(1,Vector3.ZERO)
	reject(d.preview(),"short")
	d.move_point(1,Vector3(45,1,16))
	check(d.preview().ok,"Recover by relocating control")
	d = Draft.new()
	d.add_point(Vector3.ZERO)
	d.add_point(Vector3(160,0,0),"s",16)
	r = d.preview()
	var low := INF
	var high := -INF
	for p in r.points:
		low = minf(low,p.z)
		high = maxf(high,p.z)
	check(absf(low+16)<0.03 and absf(high-16)<0.03,"Two signed S lobes")
	check(r.tangents[0]==Vector3.RIGHT and r.tangents[-1]==Vector3.RIGHT,"S-end travel directions")
	capture("S 弯",r)
	check(r.min_radius>0 and r.length>160,"S metrics")
	check(d.set_span(1,"s",-12).ok and d.preview().points[12].z<0,"Mirror S without re-placing endpoint")
	check(d.set_span(1,"line").ok and d.preview().plan_length==160,"Change to straight")
	groups += 1


func arc_tests() -> void:
	for sign_dir in [-1.0,1.0]:
		var d := Draft.new()
		d.add_point(Vector3.ZERO)
		reject(d.add_arc(-20,90),"radius")
		reject(d.add_arc(30,360),"radius")
		d.add_arc(42,270*sign_dir)
		reject(d.preview(),"heading")
		d.set_handle(0,Vector2(10,0))
		var r := d.preview()
		var center := Vector2(0,sign_dir*42.0)
		capture("左转 270°  ·  R42" if sign_dir < 0 else "右转 270°  ·  R42",r)
		check(r.ok and r.arcs[0].center==center,"Circle center")
		var drift := 0.0
		var advance := 0.0
		for j in r.points.size():
			var v := Vector2(r.points[j].x,r.points[j].z)-center
			drift = maxf(drift,absf(v.length()-42.0))
			if j:
				var prev := Vector2(r.points[j-1].x,r.points[j-1].z)-center
				advance += prev.angle_to(v)
		check(drift<0.00002 and absf(rad_to_deg(advance)-270*sign_dir)<0.001,"All samples on signed major arc")
		check(absf(r.plan_length-42*1.5*PI)<0.00001 and is_equal_approx(r.min_radius,42.0),"True arc length")
		check(r.points[-1].distance_to(Vector3(-42,0,42*sign_dir))<0.0001,"Long arc endpoint")
		check(r.tangents[-1].dot(Vector3(0,0,-sign_dir))>0.99999,"Long arc terminal direction")
		print("Circle ",270*sign_dir," deg R42 samples=",r.points.size()," max_error_m=",drift," sweep=",rad_to_deg(advance))
		reject(d.move_point(1,Vector3.ZERO),"fixed")
		d.set_arc(1,52,265*sign_dir)
		check(d.preview().arcs[0].radius==52,"Adjust radius and angle")
	var mixed := Draft.new()
	mixed.add_point(Vector3(-70,0,0))
	mixed.add_point(Vector3.ZERO,"line")
	mixed.add_arc(32,270,6)
	mixed.add_point(Vector3(-32,6,-40),"line")
	var m := mixed.preview()
	check(m.ok and m.controls.size()==4 and m.arcs.size()==1,"Line/loop/exit as one editable road")
	check(m.tangents[-1].z < -0.9999 and m.points[-1]==Vector3(-32,6,-40),"Continued tangent")
	groups += 1


func corners() -> void:
	var d := Draft.new()
	for p in [Vector3.ZERO,Vector3(100,0,0),Vector3(100,0,60),Vector3(200,0,60)]:
		d.add_point(p,"line")
	check("sharp" in d.preview().warnings,"Warn on unsmoothed corner")
	d.set_round(1,20)
	d.set_round(2,20)
	var r := d.preview()
	capture("相邻圆角  ·  R20",r)
	check(r.ok and r.arcs.size()==2 and r.arcs[1].turn<0,"Both directions rounded")
	check(r.arcs[0].center.distance_to(Vector2(80,20))<0.001,"Tangent fillet center")
	check(absf(r.plan_length-(180+PI*20))<0.001,"Trim both legs by R*tan(turn/2)")
	check(r.tangents[r.arcs[0].first].dot(Vector3.RIGHT)>0.99999,"Fillet entrance")
	check(r.tangents[r.arcs[0].last].dot(Vector3.BACK)>0.99999,"Fillet exit")
	d.set_round(2,43)
	reject(d.preview(),"corner")
	d.set_round(2,0)
	d.move_point(2,Vector3(30,0,18))
	reject(d.preview(),"corner")
	d.set_round(1,2)
	check(d.preview().ok,"Correct acute input by reducing radius")
	d = Draft.new()
	for p in [Vector3.ZERO,Vector3(20,0,0),Vector3(20,0,40),Vector3(40,0,40)]:
		d.add_point(p,"line")
	d.set_round(1,20)
	d.set_round(2,20)
	r = d.preview()
	check(r.ok and r.arcs[0].last==r.arcs[1].first,"Two touching fillets share one sample")
	var spacing := INF
	for i in range(1,r.points.size()):
		spacing = minf(spacing,r.points[i-1].distance_to(r.points[i]))
	check(spacing>0.1 and r.points[-1]==Vector3(40,0,40),"No duplicate or skipped end at exact fit")
	groups += 1


func elevation() -> void:
	var d := Draft.new()
	for p in [Vector3.ZERO,Vector3(100,5,0),Vector3(200,9,0),Vector3(300,0,0)]:
		d.add_point(p,"line")
	var r := d.preview()
	check(r.ok and r.grades.size()==r.points.size(),"Signed grade for every sample")
	check(r.grades[40]>4.0 and r.grades[40]<5.0 and absf(r.grades[80])<0.00001,"Shared grade and plateau")
	check(absf(r.max_grade-13.5)<0.00001 and r.grades[100]<0,"Analytic peak on descent")
	d.grade_limit = 10.0
	reject(d.preview(),"grade_limit")
	d.set_height(2,6.0,0.0)
	check(d.preview().ok,"Grade recovered after lower crest")
	d.grade_limit = 0.0
	d.set_height(0,0,-1.0)
	reject(d.preview(),"below_ground")
	d.set_height(0,0,2.0)
	d.set_height(3,0,-2.0)
	r = d.preview()
	check(absf(r.grades[0]-2)<0.0001 and absf(r.grades[-1]+2)<0.0001,"Explicit endpoint grades")
	groups += 1


func stroke() -> void:
	var d := Draft.new()
	var raw := PackedVector3Array()
	for i in 161:
		raw.append(Vector3(i,0,18*sin(PI*i/80.0)+0.1*cos(i*PI)))
		if i%7==0:
			raw.append(raw[-1])
	var r := d.add_stroke(raw,1.2)
	capture("手绘简化  ·  %d → %d" % [raw.size(),d.knots.size()],r)
	check(r.ok and d.knots.size() in range(5,25),"Hand-drawn line simplified to editable knots")
	check(r.points[0]==raw[0] and r.points[-1]==raw[-1],"Freehand endpoints preserved")
	var count := d.knots.size()
	reject(d.add_stroke(PackedVector3Array([Vector3.ZERO,Vector3.ZERO])),"short")
	check(d.knots.size()==count,"Rejected gesture is atomic")
	check(d.add_stroke(PackedVector3Array([raw[-1],Vector3(200,0,10)])).ok and d.knots.size()==count+1,"Continue stroke at tail")
	print("Stroke samples=",raw.size()," editable controls=",count)
	groups += 1

func history() -> void:
	var book = empty_book()
	var d := Draft.new()
	d.add_point(Vector3(60,0,-20))
	d.set_handle(0,Vector2(10,0))
	d.add_arc(40,-270,8)
	var first := d.commit(book)
	book.generate()
	check(first.ok and book.data.format==1 and Book.valid(book.data),"Format 1 with path")
	check(not book.data.extra[0].has("samples"),"Controls only, no baked polyline")
	check(Book.Nodes.split(book,"C1",0.5)=="","No accidental destructive split")
	d.set_arc(1,55,-245)
	var second := d.commit(book)
	book.generate()
	check(second.ok and second.id=="C1" and book.data.extra.size()==1,"Replace whole road in place")
	check(book.undo(),"Undo arc")
	book.generate()
	check(book.by_id.C1.points==first.points,"Undo restored geometry")
	check(book.undo(true),"Redo arc")
	book.generate()
	check(book.by_id.C1.points==second.points,"Redo restored geometry")
	var file := FileAccess.open("user://p1d.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(book.data,"  ",true,true))
	file.close()
	var other = empty_book()
	check(other.load_json(FileAccess.get_file_as_string("user://p1d.json")),"Open actual saved file")
	other.generate()
	check(other.by_id.C1.points==second.points,"Full precision JSON roundtrip")
	var fresh := Draft.new()
	check(fresh.reopen(other,"C1").ok and fresh.knots[1].turn == -245,"Restore arc parameters")
	fresh.set_arc(1,48,270)
	var after := fresh.commit(other)
	other.generate()
	check(after.ok and after.points==other.by_id.C1.points and after.points!=second.points,"Re-edit after load")
	var prior: Dictionary = other.data.duplicate(true)
	for mutation in [{"radius":-1.0},{"turn":0.0},{"via":"unknown"},{"grade":999},{"via":"line","x":60,"z":-20}]:
		var changed := prior.duplicate(true)
		changed.extra[0].path.knots[1].merge(mutation,true)
		check(not other.load_json(JSON.stringify(changed)) and other.data==prior,"Reject malformed "+str(mutation))
	var legacy := Book.fresh("empty")
	legacy.extra.append({"id":"C1","a":{"id":"","lane":0,"t":0,"x":0,"y":0,"z":0},
			"b":{"id":"","lane":0,"t":0,"x":80,"y":2,"z":20},"lanes":2,"bend":5,"lift":2})
	legacy.serial = 2
	check(other.load_json(JSON.stringify(legacy)),"Open old format without path")
	other.generate()
	check(other.by_id.C1.points==Book.Layout.connect_points(Vector3.ZERO,Vector3(80,2,20),Vector3(80,2,20).normalized(),Vector3(80,2,20).normalized(),5,2),"Legacy shape intact")
	reject(fresh.commit(other),"conflict")
	groups += 1


func anchors() -> void:
	var book := Book.new()
	book.data = Book.fresh("cross")
	book.generate()
	var a := {"id":"W_E","lane":3,"t":0.17}
	var b := {"id":"N_S","lane":3,"t":0.83}
	var d := Draft.new()
	d.add_point(Vector3.ZERO)
	d.add_point(Vector3(40,0,40))
	check(d.bind_end(book,true,a).ok and d.bind_end(book,false,b).ok,"Use existing picks")
	reject(d.set_handle(0,Vector2(10,0)),"fixed")
	var r := d.preview(book)
	check(r.ok and r.points[0]==book.anchor(a).p and r.points[-1]==book.anchor(b).p,"Exact lane centers")
	check(r.tangents[0].dot(book.anchor(a).d)>0.99999 and r.tangents[-1].dot(book.anchor(b).d)>0.99999,"Both driving directions")
	check(r.points[0].direction_to(r.points[1]).dot(book.anchor(a).d)>0.999 and r.points[-2].direction_to(r.points[-1]).dot(book.anchor(b).d)>0.999,"Actual sample directions")
	check(d.commit(book).ok,"Commit anchored road")
	book.generate()
	check(book.by_id.C1.source=="W_E" and book.by_id.C1.target_lane==3 and "W>S" in Inspect.analyze(book.roads).routes,"Lane metadata routed")
	book.data.params.rotation = 29
	book.generate()
	check(book.by_id.C1.points[0]==book.anchor(a).p and book.by_id.C1.points[-1]==book.anchor(b).p,"Follow rotated parent")
	book.edit("N_S").kinds = {"3":"closed"}
	book.generate()
	reject(d.preview(book),"anchor")
	check(book.by_id.has("C1") and "W>S" not in Inspect.analyze(book.roads).routes,"Closed lane remains visible for correction")
	book = empty_book()
	var host := Draft.new()
	host.lanes = 2
	host.add_point(Vector3.ZERO)
	host.add_point(Vector3(200,10,0),"line")
	host.commit(book)
	book.generate()
	var child := Draft.new()
	child.add_point(Vector3.ZERO)
	child.add_point(Vector3(250,10,65))
	var pick := {"id":"C1","lane":2,"t":0.5}
	child.bind_end(book,true,pick)
	var joined := child.commit(book)
	book.generate()
	var frame: Dictionary = book.anchor(pick)
	check(joined.ok and joined.tangents[0].dot(frame.d)>0.999999 and joined.grades[0]>7.0,"Preserve host slope at departure")
	var behind := Draft.new()
	behind.add_point(Vector3.ZERO)
	behind.add_point(Vector3(10,0,1.8))
	behind.bind_end(book,true,pick)
	reject(behind.preview(book),"reverse")
	reject(behind.bind_end(book,true,{"id":"missing","lane":1,"t":0.1}),"anchor")
	host.set_height(1,13)
	check(host.commit(book).ok,"Update host only")
	book.generate()
	check(book.by_id.C2.points[0]==book.anchor(pick).p and book.by_id.C2.points[0]!=frame.p,"Dependent anchor changes with parent")
	var cycle := Draft.new()
	cycle.reopen(book,"C1")
	cycle.bind_end(book,true,{"id":"C2","lane":1,"t":0.0})
	reject(cycle.commit(book),"anchor")
	groups += 1


func follow() -> void:
	var book = empty_book()
	var delta := Delta.new()
	delta.apply(book)
	var d := Draft.new()
	d.add_point(Vector3.ZERO)
	d.set_handle(0,Vector2(10,0))
	d.add_arc(40,270,9)
	d.commit(book)
	delta.apply(book)
	reject(Draft.parallel(book,"C1",55),"offset")
	var r := Draft.parallel(book,"C1",9,true)
	check(r.ok and book.data.extra.size()==1,"Parallel preview isolated")
	var radial_error := 0.0
	for p in r.points:
		radial_error = maxf(radial_error,absf(Vector2(p.x,p.z-40).length()-31))
	check(radial_error<0.00005,"Concentric parallel including both end frames")
	var parallel := Draft.parallel(book,"C1",9,true,true)
	delta.apply(book)
	check(parallel.ok and book.by_id.C2.points==r.points,"Parallel parity")
	check(absf(book.by_id.C1.points[0].distance_to(book.by_id.C2.points[-1])-9.0)<0.001,"Reversed lateral distance")
	var prior: Dictionary = book.data.duplicate(true)
	d.set_arc(1,7,270)
	reject(d.commit(book),"offset")
	check(book.data==prior,"Broken parallel prevents parent commit")
	d.set_arc(1,48,270)
	check(d.commit(book).ok,"Edit parent radius")
	var dirty := delta.apply(book)
	check(not delta.full and dirty.has("C1") and dirty.has("C2"),"Propagate through existing delta")
	check(book.by_id.C2.points!=r.points,"Parallel geometry rebuilt")
	var other = empty_book()
	check(other.load_json(JSON.stringify(book.data,"",true,true)),"Reopen with dependent")
	other.generate()
	check(book.roads==other.roads,"Local update equals full reconstruction")
	groups += 1

func continuation() -> void:
	var book = empty_book()
	var host := Draft.new()
	host.add_point(Vector3(-120,0,-10))
	host.add_point(Vector3(120,0,-10),"line")
	host.commit(book)
	book.generate()
	var d := Draft.new()
	d.add_point(Vector3.ZERO)
	var pick := {"id":"C1","lane":1,"t":0.75}
	d.bind_end(book,true,pick)
	check(d.extend_line(30,-1,book).ok,"Extend by distance along chosen lane")
	d.add_arc(36,270,9)
	check(d.extend_line(45,9,book).ok,"Exact arc continuation")
	d.set_arc(2,44,258)
	var r := d.preview(book)
	check(r.ok and absf(r.plan_length-75-44*deg_to_rad(258))<0.001,"Exit follows changed arc")
	var last: int = r.arcs[0].last
	check(r.points[last].direction_to(r.points[-1]).dot(r.tangents[last])>0.99999,"Tangent exit preserved")
	d.begin_drag()
	d.set_run(3,90)
	d.lanes = 3
	d.grade_limit = 2.0
	reject(d.preview(book),"grade_limit")
	d.end_drag(false)
	check(d.lanes==1 and d.grade_limit==0.0 and d.preview(book).points==r.points,"Cancel all gesture values")
	d.commit(book)
	book.generate()
	var before: Vector3 = book.by_id.C2.points[-1]
	host.move_point(1,Vector3(120,0,60))
	check(host.commit(book).ok,"Reorient parent with tangent-dependent child")
	book.generate()
	check(before!=book.by_id.C2.points[-1] and book.by_id.C2.points[0]==book.anchor(pick).p,"Whole compound line follows")
	var other = empty_book()
	check(other.load_json(JSON.stringify(book.data,"",true,true)),"Reload compound line")
	other.generate()
	var e := Draft.new()
	check(e.reopen(other,"C2").ok and e.set_run(3,50).ok,"Editable tangent distance")
	check(e.commit(other).ok,"Commit new exit length")
	other.generate()
	check(other.by_id.C2.points[-1].distance_to(book.by_id.C2.points[-1])>4.999,"Length applied")
	var child := Draft.new()
	child.add_point(Vector3.ZERO)
	child.bind_end(other,true,pick)
	var origin: Vector3 = other.anchor(pick).p
	var direction: Vector3 = other.anchor(pick).d
	child.add_point(origin+direction*60,"line")
	var blocked := child.commit(other)
	reject(blocked,"mouth_run")
	check(Archive.restore(other,"stationary").ok,"Open constrained stationary world endpoint")
	other.generate()
	var old: Dictionary = other.data.duplicate(true)
	var edit := Draft.new()
	edit.reopen(other,"C1")
	edit.move_point(1,Vector3(120,0,0))
	var issue := edit.commit(other)
	reject(issue,"join")
	check(issue.id=="C3" and old==other.data,"Reject invalidating child, identify offending road")
	groups += 1

func tangent_anchor() -> void:
	var book = empty_book()
	var host := Draft.new()
	host.add_point(Vector3.ZERO)
	host.set_handle(0,Vector2(6,0))
	host.lanes = 2
	host.add_arc(50,-270,8)
	var r := host.commit(book)
	book.generate()
	var pick := {"id":"C1","lane":2,"t":1.0}
	var a: Dictionary = book.anchor(pick)
	check(a.d.dot(r.tangents[-1])>0.999999 and absf(a.d.y)<0.00001,"Arc end frame exact despite chord approximation")
	check(absf(a.p.distance_to(r.points[-1])-1.8)<0.0001,"Outer lane at arc end")
	var d := Draft.new()
	d.add_point(a.p)
	d.bind_end(book,true,pick)
	d.extend_line(50,-1,book)
	var s := d.commit(book)
	book.generate()
	check(s.ok and s.points[0]==a.p and s.tangents[0].dot(a.d)>0.999999,"Tangent extension from existing curved lane")
	host.lanes = 1
	var issue := host.commit(book)
	reject(issue,"anchor")
	check(issue.id=="C2" and book.data.extra[0].lanes==2,"Refuse removing the attached lane")
	var tangent: Vector3 = r.tangents[-1]
	var tail: Vector3 = r.points[-1]
	var stroke := PackedVector3Array([tail,tail+tangent*8,tail+tangent*40])
	check(host.add_stroke(stroke,1.0,book).ok and host.knots.size()==3,"Merge freehand start at derived arc endpoint")
	book.edit("C1").lift = 2.0
	book.generate()
	check(not book.by_id.C1.has("path_tangents"),"Legacy deformation invalidates analytic tangents")
	reject(Draft.new().reopen(book,"C1"),"conflict")
	var bad: Dictionary = r.spec.duplicate(true)
	bad.a.lane = 0.5
	reject(Draft.Path.solve(bad),"invalid")
	bad = r.spec.duplicate(true)
	bad.erase("a")
	reject(Draft.Path.solve(bad),"invalid")
	groups += 1
