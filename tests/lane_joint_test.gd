extends SceneTree
const Archive = preload("res://tests/mouth_archive.gd")
## Synthetic P1D geometry and format-1 compatibility. All saves stay in memory.
const Book := preload("res://core/blueprint.gd")
const Draft := preload("res://core/road_draft.gd")
const Guard := preload("res://core/road_guard.gd")
const Center := preload("res://core/lane_center.gd")
const EPS := 0.00002

var passed := 0
var failed := 0
var groups := 0

func check(value: bool, label: String) -> bool:
	if value:
		passed += 1
	else:
		failed += 1
		push_error(label)
	return value

func empty():
	var book := Book.new()
	book.data = Book.fresh("empty")
	return book

func curve():
	var book = empty()
	var draft := Draft.new()
	draft.lanes = 2
	draft.add_point(Vector3(11,4,8))
	draft.set_handle(0,Vector2(10,4))
	draft.add_arc(24.0,116.0,8.0)
	if not check(draft.commit(book).ok,"sloped arc"):
		return null
	book.edit(book.data.extra[0].id).taper = {"start":5,"end":95,"lanes":3,"fade":8.0}
	book.generate()
	return book

# Independently reconstruct the two adjacent deck cross sections from XZ.
# The left shoulder stays fixed during a taper. Stations are sample indices.
func physical(road: Dictionary, t: float, lane: int) -> Vector3:
	var pts: PackedVector3Array = road.points
	var u := t*(pts.size()-1)
	var first := mini(floori(u),pts.size()-2)
	var offset: float = 0.0 if lane == 0 else (lane-0.5)*3.6 - road.lanes*1.8
	var ends := PackedVector3Array()
	for i in range(first,first+2):
		var delta := pts[mini(i+1,pts.size()-1)] - pts[maxi(i-1,0)]
		var side := Vector3(-delta.z,0.0,delta.x).normalized()
		ends.append(pts[i] + side*offset)
	return ends[0].lerp(ends[1],u-first)

func nonuniform() -> void:
	var host := {"id":"bend","lanes":3,"points":PackedVector3Array([
		Vector3(-120,1,-9),Vector3(-93,1,-8),Vector3(-87,2,-6),Vector3(-73,6,3),
		Vector3(-51,8,25),Vector3(16,7,43),Vector3(97,0,44)])}
	var book = empty()
	book.by_id[host.id] = host
	var worst := 0.0
	for sample in [0.0,1.0,2.0,2.42,3.0,4.0,5.0,6.0]:
		var t: float = sample/6.0
		for lane in 4:
			var expected := physical(host,t,lane)
			var actual: Vector3 = Book.frame(host,t,lane).p
			worst = maxf(worst,expected.distance_to(actual))
			check(actual.distance_to(expected)<EPS,"nonuniform sample %s lane %d" % [sample,lane])
			check(Center.position(host,t,lane).distance_to(expected)<EPS,"cross section")
	var pick := {"id":host.id,"t":2.42/6.0,"lane":3}
	var section := physical(host,pick.t,3)
	var previous: Vector3 = book.anchor(Book.saved_pick(pick)).p
	var revised: Vector3 = book.anchor(pick).p
	check(absf(previous.distance_to(section)-0.272748)<EPS,"legacy discrepancy reproduced")
	check(revised.distance_to(section)<EPS and not pick.has("lane_frame"),"fresh pick uses section")
	print("nonuniform worst_m=",worst," old_m=",previous.distance_to(section)," new_m=",revised.distance_to(section))
	groups += 1

func pairs() -> void:
	var host := {"lanes":3,"points":PackedVector3Array([Vector3.ZERO,Vector3(80,0,0)])}
	var next := {"lanes":3,"points":PackedVector3Array([Vector3(80,0,0),Vector3(85,0,0.1),Vector3(95,0,1)])}
	check(Book.frame(host,1.0,0).p==Book.frame(next,0.0,0).p,"reference lines coincide")
	for lane in range(1,4):
		var gap := physical(host,1.0,lane).distance_to(physical(next,0.0,lane))
		var start := Center.pair(host,1.0,lane,next,lane,true)
		var finish := Center.pair(next,0.0,lane,host,lane,false)
		check(start==finish,"both declaration sides measure the same joint")
		check(absf(start.gap-gap)<EPS and start.code.is_empty()==(lane==2),"only lane 2 coincides")
		if lane!=2:
			check(gap>0.07 and start.code=="joint_gap","outer lane has longitudinal discrepancy")
	next.points[1] = Vector3(85,0,0)
	for lane in range(1,4):
		var aligned := Center.pair(host,1.0,lane,next,lane,true)
		check(aligned.code.is_empty() and aligned.gap==0.0,"straight joint lane %d" % lane)
	check(Center.pair(host,1.0,1,next,2,true).code=="lateral_gap","wrong lane pair")
	check(Center.JOIN_EPS==0.005,"5 mm threshold")
	for sample in [[Vector3(0,0.0049,0),""],[Vector3(0,0.0051,0),"level_gap"],
			[Vector3(0.004,0.004,0),"joint_gap"],[Vector3(0,0,0.0051),"lateral_gap"],
			[Vector3(0.24,0,0),"joint_gap"],[Vector3(0,0.3,0),"level_gap"]]:
		var v: Vector3 = sample[0]
		var joint := Center.measure(Vector3.ZERO,v,Vector3.RIGHT,Vector3.RIGHT)
		check(joint.code==sample[1] and absf(joint.gap-v.length())<EPS,"3D threshold %s" % v)
	var knee := {"lanes":1,"points":PackedVector3Array([Vector3.LEFT,Vector3.ZERO,Vector3.BACK])}
	check(Center.edge(knee,0.5,1,true)==Vector3.RIGHT and Center.edge(knee,0.5,1,false)==Vector3.BACK,"one-sided knot directions")
	check(Center.measure(Vector3.ZERO,Vector3.ZERO,Vector3.RIGHT,Vector3.LEFT).code=="wrong_direction","reversed")
	check(Center.measure(Vector3.ZERO,Vector3.ZERO,Vector3.ZERO,Vector3.LEFT).code=="undefined_heading","degenerate")
	groups += 1

func draft_ends() -> void:
	var book = curve()
	if book==null:
		return
	var host: Dictionary = book.roads[0]
	var n: int = host.points.size()-1
	var i := floori(n*0.42)
	var t := (i+0.371)/n
	var pick := {"id":host.id,"lane":2,"t":t}
	var point := physical(host,t,2)
	var tangent: Vector3 = host.path_tangents[i].lerp(host.path_tangents[i+1],0.371).normalized()
	var frame: Dictionary = book.anchor(pick)
	check(frame.p.distance_to(point)<EPS and frame.d.distance_to(tangent)<EPS and tangent.y>0.01,"arc section plus analytic grade")
	var first := Draft.new()
	first.add_point(frame.p)
	check(first.bind_end(book,true,pick).ok and not pick.has("lane_frame"),"start binding leaves pick intact")
	check(first.extend_line(33.0,10.0,book).ok,"extend")
	var last := Draft.new()
	last.add_point(frame.p-frame.d*20)
	last.add_point(frame.p)
	check(last.bind_end(book,false,pick).ok,"end binding")
	var before: Dictionary = book.data.duplicate(true)
	var prior: int = book.past.size()
	for draft in [first,last]:
		var side := "a" if draft==first else "b"
		var end := 0 if draft==first else -1
		var valid: Dictionary = draft.preview(book)
		check(valid.ok and valid.points[end].distance_to(point)<EPS and valid.tangents[end].dot(tangent)>0.999999,"valid "+side)
		draft.lanes = 2
		var bad: Dictionary = draft.preview(book)
		check(not bad.ok and bad.code=="lateral_gap" and bad.side==side and absf(bad.joint.gap-1.8)<0.0001,"two-lane single pick "+side)
		check(not draft.commit(book).ok and book.data==before and book.past.size()==prior,"rejected edit is atomic")
		draft.lanes = 1
	var centered := Draft.new()
	centered.lanes = 2
	centered.add_point(point)
	check(centered.bind_end(book,true,{"id":host.id,"t":t,"lane":0}).ok,"reference pick")
	check(centered.extend_line(25,-1,book).ok,"extend reference")
	var reference := centered.preview(book)
	check(reference.ok and reference.points[0].distance_to(physical(host,t,0))<EPS
			and reference.spec.a.lane==0 and not reference.spec.a.has("lane_frame"),"lane zero keeps the base centre through a taper")
	var wide := Draft.new()
	wide.add_point(point)
	wide.bind_end(book,true,{"id":host.id,"lane":3,"t":t})
	wide.extend_line(25,-1,book)
	var built := wide.preview(book)
	check(built.ok and built.points[0].distance_to(physical(host,t,3))<EPS,"third lane available inside taper")
	wide.bind_end(book,true,{"id":host.id,"lane":3,"t":0.01})
	check(not wide.preview(book).ok,"third lane not formed")
	var preview := first.preview(book)
	var denied := first.commit(book)
	check(not denied.ok and denied.code=="mouth_width" and book.data==before and book.past.size()==prior,"No overlapping taper stroke")
	var saved := Archive.restore(book,"taper")
	if not check(saved.ok and saved.points==preview.points and book.past.size()==prior+1,"load historical stroke with one history entry"):
		return
	book.generate()
	check(book.by_id[saved.id].points==preview.points and book.data.extra[-1].a.lane_frame==1,"marked generated anchor")
	var encoded := Guard.encode(book)
	var loaded = empty()
	if not check(encoded.ok and loaded.load_json(encoded.text.to_utf8_buffer().get_string_from_utf8()),"guarded UTF-8 roundtrip"):
		return
	loaded.generate()
	check(loaded.by_id[saved.id].points==preview.points,"reload exact")
	var retry := Draft.new()
	check(retry.reopen(loaded,saved.id).ok and retry.preview(loaded).points==preview.points,"reopen exact")
	check(retry.set_run(1,49).ok,"edit length")
	var moved := retry.preview(loaded)
	check(moved.ok and moved.points[0].distance_to(point)<EPS and moved.points[-1]!=preview.points[-1],"edited preview")
	check(retry.commit(loaded).ok,"edit commit")
	loaded.generate()
	check(loaded.by_id[saved.id].points==moved.points,"edit exact")
	check(loaded.undo(),"undo")
	loaded.generate()
	check(loaded.by_id[saved.id].points==preview.points,"undo exact")
	check(loaded.undo(true),"redo")
	loaded.generate()
	check(loaded.by_id[saved.id].points==moved.points,"redo exact")
	groups += 1

func ordinary() -> void:
	var book = curve()
	if book==null:
		return
	var host: Dictionary = book.roads[0]
	for lane in [0,2]:
		var pick := {"id":host.id,"t":0.51437,"lane":lane,"x":0,"y":0,"z":0}
		var frame: Dictionary = book.anchor(pick)
		var end: Vector3 = frame.p+frame.d*55
		var raw := {"id":"draft","a":pick,"b":{"id":"","t":0.0,"lane":0,"x":end.x,"y":end.y,"z":end.z},
			"lanes":1,"bend":0.0,"lift":0.0}
		var preview: Dictionary = book.make_custom(Book.new_link_spec(raw))
		var id: String = book.add_link(raw)
		book.generate()
		var spec: Dictionary = book.data.extra[-1]
		check(not pick.has("lane_frame") and not raw.a.has("lane_frame"),"input immutable")
		check(spec.a.has("lane_frame")==bool(lane) and not spec.b.has("lane_frame"),"only numbered anchors are marked")
		check(preview.points==book.by_id[id].points and preview.points[0].distance_to(physical(host,pick.t,lane))<EPS,"ordinary preview and commit")
		var copy = empty()
		var encoded := Guard.encode(book)
		if not check(encoded.ok and copy.load_json(encoded.text),"ordinary save/load"):
			return
		copy.generate()
		check(copy.by_id[id].points==preview.points,"ordinary reload")
		if lane==0:
			check(Book.saved_pick(pick)==pick and copy.by_id[id].source_lane==0,"lane 0 stays on centreline")
			continue
		var original := Book.frame(host,pick.t)
		var expected: Vector3 = original.p+original.d.cross(Vector3.UP).normalized()*1.8
		var legacy_data: Dictionary = book.data.duplicate(true)
		legacy_data.extra[-1].a.erase("lane_frame")
		for explicit in [false,true]:
			if explicit:
				legacy_data.extra[-1].a.lane_frame = 0
			check(copy.load_json(JSON.stringify(legacy_data,"",true,true)),"load legacy ordinary")
			copy.generate()
			check(copy.by_id[id].points[0]==expected and copy.data.extra[-1].a.has("lane_frame")==explicit,"preserve legacy ordinary")
	groups += 1

func legacy() -> void:
	var book = curve()
	if book==null:
		return
	var host: Dictionary = book.roads[0]
	var pick := {"id":host.id,"lane":2,"t":1.0}
	var raw := Book.frame(host,1.0)
	var previous: Vector3 = raw.p+raw.d.cross(Vector3.UP).normalized()*1.8
	var expected := physical(host,1.0,2)
	var draft := Draft.new()
	draft.add_point(previous)
	draft.bind_end(book,true,pick)
	draft.extend_line(36,-1,book)
	var spec := draft._spec()
	spec.id = "C%d" % int(book.data.serial)
	spec.a.erase("lane_frame")
	spec.a.merge({"x":previous.x,"y":previous.y,"z":previous.z},true)
	spec.path.knots[0] = {"x":previous.x,"y":previous.y,"z":previous.z}
	var source: Dictionary = book.data.duplicate(true)
	source.serial += 1
	source.extra.append(spec)
	var loaded = empty()
	if not check(loaded.load_json(JSON.stringify(source,"",true,true)),"format 1 legacy load"):
		return
	loaded.generate()
	check(loaded.by_id[spec.id].points[0]==previous and previous.distance_to(expected)>0.005,"legacy geometry retained")
	var snapshot: Dictionary = loaded.data.duplicate(true)
	var prior: int = loaded.past.size()
	var encoded := Guard.encode(loaded)
	check(encoded.ok and not encoded.text.contains("lane_frame") and loaded.data==snapshot,"encode without migration")
	var edit := Draft.new()
	check(edit.reopen(loaded,spec.id).ok and edit.preview(loaded).points[0]==previous,"legacy preview")
	edit.begin_drag()
	edit.bind_end(loaded,true,pick)
	check(edit.preview(loaded).points[0].distance_to(expected)<EPS,"explicit change preview")
	edit.end_drag(false)
	check(edit.preview(loaded).points[0]==previous and loaded.data==snapshot and loaded.past.size()==prior,"cancel exact")
	edit.bind_end(loaded,true,pick)
	check(edit.commit(loaded).ok and loaded.past.size()==prior+1,"upgrade once")
	loaded.generate()
	check(loaded.data.extra[-1].a.lane_frame==1 and loaded.by_id[spec.id].points[0].distance_to(expected)<EPS,"rebound geometry")
	check(loaded.undo() and loaded.data==snapshot,"undo removes new marker")
	loaded.generate()
	check(loaded.by_id[spec.id].points[0]==previous,"undo original geometry")
	for value in [-1,0.5,2,"1"]:
		var invalid := source.duplicate(true)
		invalid.extra[-1].a.lane_frame = value
		check(not loaded.load_json(JSON.stringify(invalid)) and loaded.data==snapshot and loaded.future.size()==1,"reject invalid marker %s" % value)
	check(loaded.undo(true),"redo survived failed import")
	loaded.generate()
	check(loaded.by_id[spec.id].points[0].distance_to(expected)<EPS,"redo geometry")
	print("legacy old_m=",previous.distance_to(expected)," rebound_m=",loaded.by_id[spec.id].points[0].distance_to(expected))
	groups += 1

func _initialize() -> void:
	nonuniform()
	pairs()
	draft_ends()
	ordinary()
	legacy()
	check(groups==5,"all geometry groups completed")
	print("lane_joint_test groups=",groups," passed=",passed," failed=",failed)
	quit(int(failed>0))
