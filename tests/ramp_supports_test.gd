extends SceneTree
const Solver = preload("res://core/ramp_solver.gd")
const Check = preload("res://core/ramp_supports.gd")
const Roads = preload("res://view/roads.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Draft = preload("res://core/road_draft.gd")
const Book = preload("res://core/blueprint.gd")
const Guard = preload("res://core/road_guard.gd")
const Delta = preload("res://core/network_delta.gd")
const Terrain = preload("res://core/terrain_cache.gd")
var passed := 0
var failed := 0
var groups := 0
var records := []


func expect(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		push_error(label)


func add(book, a: Vector3, b: Vector3, lanes := 1) -> String:
	var d := Draft.new()
	d.lanes = lanes
	var start := d.add_point(a)
	var end := d.add_point(b,"line")
	var saved := d.commit(book)
	expect(start.ok and end.ok and saved.ok,"draw host from empty")
	book.generate()
	return saved.id


func setup(book, terrain = null) -> Dictionary:
	var delta := Delta.new()
	delta.apply(book)
	var view := Roads.new()
	view.terrain = terrain
	view.rebuild(book.roads)
	var audit := Audit.new()
	audit.rebuild(book.roads,terrain)
	return {"view":view,"book":book,"audit":audit,"delta":delta,"solver":Solver.new()}


func axes(angle: float, rotation: float, height: float, half: float, offset: float, lanes: int, terrain = null) -> Dictionary:
	var book := Book.new()
	book.data = Book.fresh("empty")
	var a := Vector3.RIGHT.rotated(Vector3.UP,-deg_to_rad(rotation))
	var b := a.rotated(Vector3.UP,-deg_to_rad(angle))
	var ids := []
	for dir: Vector3 in [a,-a,b,-b]:
		var origin := dir.cross(Vector3.UP)*offset + Vector3.UP*(height if ids.size()>=2 else 0.0)
		ids.append(add(book,origin-dir*half,origin+dir*half,lanes))
	var f := setup(book,terrain)
	f.ids = ids
	f.half = half
	f.lanes = lanes
	return f


func pick(f: Dictionary, index: int, distance: float) -> Dictionary:
	return {"id":f.ids[index],"lane":f.lanes,"t":0.5+distance/(2*f.half)}


func draw(f: Dictionary, style: String, i: int, j: int, start: float, end: float, extra := {}) -> Dictionary:
	var options := {"style":style}
	options.merge(extra,true)
	var source := pick(f,i,start)
	var target := pick(f,j,end)
	records.append({"base":f.book.data.duplicate(true),"source":source,"target":target,"options":options})
	print("request ",source," -> ",target," ",options)
	var r: Dictionary = f.solver.solve(f.book,f.audit,source,target,options,f.view.preview_supports)
	records[-1].rejected = r.get("failures",[])
	records[-1].valid = []
	for c in r.get("candidates",[]):
		records[-1].valid.append({"spec":c.preview.spec,"plan":c.plan,"peak":c.preview.max_grade,
			"report":c.clearance,"affected":c.affected})
		print("accepted ",style," radius=",c.plan.radius," bend=",c.plan.bend," grade=",c.preview.max_grade,
			" affected=",c.affected," minimum=",c.clearance.minimum)
	for bad in r.get("failures",[r]):
		print("rejected ",bad.get("code","")," ",bad.get("cause","")," ",bad.get("actual","")," ",bad.get("id","")," ",bad.get("other","")," ",bad.get("support","")," ",bad.get("gap","")," ",bad.pos)
	return r


func apply(f: Dictionary) -> Dictionary:
	var dirty: Dictionary = f.delta.apply(f.book)
	f.view.update_local(f.book.roads,dirty)
	f.audit.update_local(f.book.roads,dirty)
	return dirty

func render_data(view) -> Dictionary:
	var mesh := {}
	for child in view.get_children():
		mesh[str(child.name)] = child.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var snap = view.support_snapshot()
	return {"mesh":mesh,"items":snap.items,"beams":snap.beams}


func state(f: Dictionary) -> Dictionary:
	var nodes := {}
	for child in f.view.get_children():
		nodes[child.get_instance_id()] = child.mesh.get_instance_id()
	return {"network":[f.book.data,f.book.past,f.book.future,f.book.roads,f.book.by_id].duplicate(true),
			"stats":f.view.stats.duplicate(true),"render":render_data(f.view),"nodes":nodes,
			"revision":f.view.support_revision,"delta":f.delta.revision}


# Preserve the original neighbor test's 6 m and 7 m span lengths for the
# displaced pier. The two short connectors and the candidate are RoadDraft.
func sampled(book, a: Vector3, b: Vector3, spans: int, lanes: int) -> String:
	var id := add(book,a,b,lanes)
	var spec: Dictionary = book.data.extra[-1]
	spec.erase("path")
	spec.samples = []
	for i in spans+1:
		var p := a.lerp(b,float(i)/spans)
		spec.samples.append([p.x,p.y,p.z])
	book.generate()
	return id


func displaced() -> void:
	var book := Book.new()
	book.data = Book.fresh("empty")
	var wide := sampled(book,Vector3(0,6.4,0),Vector3(72,6.4,0),12,6)
	var third := sampled(book,Vector3(27,0,5.5),Vector3(27,0,19.5),2,1)
	var enter := add(book,Vector3(21,0,-40),Vector3(21,0,-22))
	var exit_id := add(book,Vector3(21,0,22),Vector3(21,0,40))
	var f := setup(book)
	var a := {"id":enter,"t":1.0,"lane":1}
	var b := {"id":exit_id,"t":0.0,"lane":1}
	var cfg := {"style":"direct"}
	var original := state(f)
	expect(Guard.encode(book).ok,"valid legacy sample input")
	expect(f.audit.check_affected(book.by_id[third],f.view.support_snapshot()).clear,"initial third road clear")
	var seen := []
	var view: Roads = f.view
	var provide := func(road):
		seen.append(road)
		return view.preview_supports(road)
	var bad: Dictionary = f.solver.solve(book,f.audit,a,b,cfg,provide)
	expect(not bad.ok and seen.size()==1 and bad.get("code")=="clearance","solver blocks third-road cap")
	if not seen.is_empty():
		var road: Dictionary = seen[0]
		var snap = f.view.preview_supports(road)
		# Negative control reproduces the previous bug only in this test.
		var old: Dictionary = f.audit.check(road,snap)
		var current: Dictionary = f.audit.check_affected(road,snap,5.0,false)
		print("counterexample single.clear=",old.clear," affected=",snap.affected," hits=",current.issues)
		records.append({"base":book.data.duplicate(true),"source":a,"target":b,"options":cfg,
			"single":old,"affected":snap.affected,"reference":current,"solver":bad.get("failures",[])})
		expect(old.clear and not current.clear and bad.get("clearance")==current,"reference affected vs legacy")
		expect(bad.get("candidate_id")==road.id and bad.get("id")==wide and bad.get("other")==third,
			"actual host and third party distinct from candidate")
		expect(bad.get("upper_kind")=="cap" and bad.get("support")==wide+"@4/cap" \
				and absf(bad.get("gap",0)-4.700223)<0.00001,"4.700223 metre cap")
		expect(bad.get("station")==27.0 and bad.get("pos") is Vector3 and bad.get("hint")==bad.get("action"),
			"locate and correct")
	expect(original==state(f),"cap rejection preserves document, both stacks, delta and renderer")
	f.view.free()
	groups += 1

func reload_and_edit(f: Dictionary, c: Dictionary, uploaded: Dictionary) -> void:
	var id: String = c.road.id
	var payload := Guard.encode(f.book)
	expect(payload.ok,"saveable "+id)
	if not payload.ok:
		return
	var path: String = "user://"+c.plan.style+"-"+id+".json"
	var file := FileAccess.open(path,FileAccess.WRITE)
	file.store_string(payload.text)
	file.close()
	var other := Book.new()
	expect(other.load_json(FileAccess.get_file_as_string(path)),"read "+id)
	var local := setup(other,f.view.terrain)
	var d := Draft.new()
	expect(d.reopen(other,id).ok and d.preview(other).points==c.road.points,"editable reload "+id)
	expect(render_data(local.view)==uploaded,"reloaded mesh, all supports and beams "+id)
	var report: Dictionary = local.audit.check_affected(other.by_id[id],local.view.support_snapshot())
	expect(report==c.clearance,"reloaded report "+id)
	# A small elevation edit at an interior control. Keep both anchors bound.
	var k := maxi(1,(d.knots.size()-1)>>1)
	expect(k<d.knots.size()-1 and d.set_height(k,d.knots[k].y+0.02,d.knots[k].get("grade")).ok,"edit control "+id)
	var raw := d.preview(other)
	var p := Check.editable_preview(d,other)
	print("edit precision ",id," raw_equals_saved=",raw.points==p.points)
	expect(p.ok and p.points!=c.road.points and p.max_grade<=10.0001,"changed editable shape "+id)
	if p.ok:
		var road := other.make_custom(p.spec)
		expect(other.apply_edit(road),"edit section")
		var preview = local.view.preview_supports(road)
		var revised: Dictionary = local.audit.check_affected(road,preview)
		print("reopen ",id," knot=",k," max_grade=",p.max_grade," clear=",revised.clear,
				" issue=",revised.issues.front() if not revised.issues.is_empty() else null)
		expect(revised.clear,"edit clearance "+id)
		if revised.clear and p.max_grade<=10.0001:
			expect(d.commit(other).ok and apply(local)=={id:true},"apply reopened draft")
			expect(Check.verify_rendered(other.by_id[id],local.view,local.audit,preview,revised).ok,"edit rendering matches "+id)
			var encoded := Guard.encode(other)
			expect(encoded.ok and other.by_id[id].points==p.points,"editable roundtrip "+id)
			var reopened := Book.new()
			expect(encoded.ok and reopened.load_json(encoded.text),"edited reload "+id)
			reopened.generate()
			expect(reopened.by_id.get(id)==road,"edited reload samples "+id)
	local.view.free()


func publish(f: Dictionary, r: Dictionary) -> void:
	expect(r.ok and r.candidates.size()>=1 and r.candidates.size()<=3,"real candidate set")
	if not r.ok:
		return
	# Prefer a ring with tangent extensions so an interior control is available.
	var c: Dictionary = r.candidates[0]
	for option in r.candidates:
		if option.plan.style=="loop" and option.plan.lead>0.5 and option.plan.tail>0.5:
			c = option
			break
	var id: String = c.road.id
	var original := state(f)
	var old_data: Dictionary = f.book.data.duplicate(true)
	var old_past: Array = f.book.past.duplicate(true)
	var old_render := render_data(f.view)
	var predicted = c.snapshot
	expect(predicted.complete and predicted.preview_id==id and predicted.affected==c.affected,"fresh preview")
	expect(c.verified and c.clearance.clear and c.clearance.supports_verified and c.clearance.required==5.0,"verified clearance")
	expect(c.preview.max_grade<=10.0001 and c.preview.min_radius>=19.999,"geometry limits")
	expect(c.clearance==f.audit.check_affected(c.road,predicted,5.0,false),"indexed vs reference")
	if c.plan.style=="loop":
		expect(absf(absf(c.preview.arcs[0].turn)-270)<0.001,"major arc")
	if c.plan.style=="flyover":
		expect(c.clearance.minimum.gap>=5.0 and c.preview.arcs[0].turn*c.preview.arcs[1].turn<0,"flyover reverse bend")
	var saved: Dictionary = f.solver.commit(c)
	expect(saved.ok,"commit "+id+" "+str(saved.get("cause",saved.get("code",""))))
	if not saved.ok:
		expect(original==state(f),"no publication on failure")
		return
	expect(saved.id==id and f.book.past==old_past+[old_data] and f.book.future.is_empty(),"one checkpoint")
	expect(saved.snapshot!=predicted and saved.snapshot.complete and saved.snapshot.items==predicted.items \
			and saved.snapshot.beams==predicted.beams,"fresh confirmation matches preview")
	expect(saved.rendered.report==c.clearance and saved.clearance==c.clearance,"staged upload parity")
	expect(apply(f)=={id:true} and not f.delta.full,"local addition")
	var built: Dictionary = f.book.by_id[id]
	expect(built==c.road and built.points==c.preview.points,"committed geometry")
	var checked := Check.verify_rendered(built,f.view,f.audit,saved.snapshot,saved.clearance)
	expect(checked.ok and checked.report==c.clearance and checked.affected==c.affected,"live support and report parity")
	var snap = f.view.support_snapshot()
	var uploaded := render_data(f.view)
	expect(not predicted.complete and not saved.snapshot.complete,"old predictions no longer usable")
	expect(snap.items==predicted.items and snap.beams==predicted.beams,"all live pieces and beam bottoms")
	expect(snap.items.any(func(x):return x.owner==id) and snap.beams.any(func(x):return x.owner==id),"candidate actually elevated")
	print("published ",id," supports=",snap.items.size()," beams=",snap.beams.size(),
		" meshes=",uploaded.mesh.size()," turn_deg=",c.preview.arcs[0].turn," affected=",snap.affected,
		" parity=",checked.ok)
	var after: Dictionary = f.book.data.duplicate(true)
	expect(f.book.undo() and apply(f)=={id:true} and f.book.data==old_data and f.book.past==old_past,"undo")
	expect(f.book.future==[after] and render_data(f.view)==old_render,"undo mesh and redo stack")
	expect(f.book.undo(true) and apply(f)=={id:true} and f.book.data==after and f.book.future.is_empty(),"redo")
	expect(render_data(f.view)==uploaded and f.book.by_id[id]==built,"redo mesh")
	expect(f.audit.check_affected(built,f.view.support_snapshot())==c.clearance,"redo report")
	reload_and_edit(f,c,uploaded)
	groups += 1


func sequence() -> void:
	var f := axes(90,19,8,320,7,2)
	print("from empty, four two-lane directions, crossing 90 deg rotated 19 deg, height=8 m")
	var baseline := state(f)
	var right := draw(f,"direct",0,2,-135,130)
	expect(baseline==state(f),"right preview pure")
	publish(f,right)
	baseline = state(f)
	var loop := draw(f,"loop",0,3,48,-48)
	expect(baseline==state(f),"loop preview pure")
	publish(f,loop)
	baseline = state(f)
	# Explicitly lock the former default to retain the low-crest negative control.
	var low := draw(f,"flyover",0,3,-230,230,{"lift":Solver.DEFAULT.clearance+1.95})
	expect(not low.ok and low.get("code")=="clearance" and low.gap<5 and low.required==5.0,"low crest blocked")
	expect(baseline==state(f),"flight failure leaves history and renderer")
	var flight := draw(f,"flyover",0,3,-230,230,{"lift":7.7,"budget":2})
	expect(baseline==state(f),"flight preview pure")
	publish(f,flight)
	expect(f.book.roads.size()==7 and Guard.encode(f.book).ok,"four hosts plus three single ramp requests")
	f.view.free()

func denied(f: Dictionary, result: Dictionary, original: Dictionary, reason: String) -> void:
	var cause: String = result.get("cause",result.get("code",""))
	expect(not result.ok and cause==reason and not result.get("hint","").is_empty(),"expected "+reason+", got "+cause)
	expect(state(f)==original,"preserved document + undo + redo + mesh + nodes + revision "+reason)
	print("blocked ",result.get("phase","request")," ",cause," unchanged=",original==state(f))


func invalidations() -> void:
	var terrain := Terrain.new()
	terrain.source = func(_xz):return 0.0
	var f := axes(90,-13,8,162,7,2,terrain)
	# Keep a real non-empty redo stack while rejecting invalid requests.
	add(f.book,Vector3(250,0,250),Vector3(270,0,270))
	f.book.undo()
	apply(f)
	expect(f.book.past.size()==4 and f.book.future.size()==1,"nonempty undo and redo")
	var a := pick(f,0,-135)
	var b := pick(f,2,130)
	var cfg := {"style":"direct","radius":120.0}
	var solver: Solver = f.solver
	var view: Roads = f.view
	var book: Book = f.book
	var audit: Audit = f.audit
	var normal := solver.solve(book,audit,a,b,cfg,view.preview_supports)
	expect(normal.ok,"control preview")
	if not normal.ok:
		print(normal.get("code")," ",normal.get("cause")," ",normal.get("gap"))
		view.free()
		return
	var original := state(f)
	denied(f,solver.solve(book,audit,a,b,cfg),original,"missing_supports")
	var c: Dictionary = normal.candidates[0]
	var current = c.snapshot
	var archived = view.support_snapshot()
	var wrong: Dictionary = c.road.duplicate(true)
	wrong.points = c.road.points.duplicate()
	wrong.points[3].y += 1
	var wrong_shape := view.preview_supports(wrong)
	var sibling := Roads.new()
	sibling.terrain = terrain
	var altered: Array = book.roads.duplicate(true)
	altered[1].points = altered[1].points.duplicate()
	altered[1].points[4].y += 1
	sibling.rebuild(altered)
	var other_network := sibling.preview_supports(c.road)
	var alternate := Roads.new()
	alternate.terrain = Terrain.new()
	alternate.rebuild(book.roads)
	var other_terrain := alternate.preview_supports(c.road)
	var invalid := [[null,"missing_supports"],[{},"invalid_snapshot"],
		[{"complete":true,"fixture_empty":true,"items":[]},"invalid_snapshot"],
		[archived,"candidate_mismatch"],[wrong_shape,"candidate_mismatch"],
		[other_network,"network_mismatch"],[other_terrain,"terrain_mismatch"]]
	for item in invalid:
		var bad := solver.solve(book,audit,a,b,cfg,func(_road):return item[0])
		denied(f,bad,original,item[1])
	# Failed confirmation cannot consume a checkpoint, even with valid UI data.
	for item in invalid:
		var calls := []
		var provider := func(road):
			calls.append(road.id)
			return view.preview_supports(road) if calls.size()==1 else item[0]
		var first := solver.solve(book,audit,a,b,cfg,provider)
		expect(first.ok,"fresh before "+item[1])
		if first.ok:
			var rejected := solver.commit(first.candidates[0])
			expect(calls.size()==2 and rejected.get("phase")=="confirm","recollect for confirmation")
			denied(f,rejected,original,item[1])
	var preview := solver.solve(book,audit,a,b,cfg,view.preview_supports)
	var changed: Dictionary = preview.candidates[0].duplicate()
	changed.erase("snapshot")
	denied(f,solver.commit(changed),original,"stale")
	var gesture := []
	var moving := func(road):
		if not gesture.is_empty():
			gesture[0].set_height(1,0.01,0.0)
		return view.preview_supports(road)
	var edit := solver.solve(book,audit,a,b,cfg,moving)
	gesture.append(edit.candidates[0].draft)
	denied(f,solver.commit(edit.candidates[0]),original,"stale")
	var replay := solver.solve(book,audit,a,b,cfg,func(_road):return current)
	denied(f,solver.commit(replay.candidates[0]),original,"preview_mismatch")
	sibling.free()
	alternate.free()
	var before := solver.solve(book,audit,a,b,cfg,view.preview_supports)
	var ticket: int = before.ticket
	solver.cancel()
	denied(f,solver.step(ticket),original,"stale")
	denied(f,solver.commit(before.candidates[0]),original,"stale")
	var live := solver.solve(book,audit,a,b,cfg,view.preview_supports)
	view.update_local(book.roads,{a.id:true})
	original = state(f)
	denied(f,solver.step(live.ticket),original,"stale")
	denied(f,solver.commit(live.candidates[0]),original,"stale_supports")
	denied(f,solver.solve(book,audit,a,b,cfg,func(_r):return current),original,"stale_supports")
	live = solver.solve(book,audit,a,b,cfg,view.preview_supports)
	var old = live.candidates[0].snapshot
	terrain.invalidate(Rect2(-200,-200,400,400))
	original = state(f)
	denied(f,solver.solve(book,audit,a,b,cfg,func(_r):return old),original,"stale_terrain")
	view.update_local(book.roads,{})
	original = state(f)
	denied(f,solver.solve(book,audit,a,b,cfg,view.preview_supports),original,"terrain_mismatch")
	audit.update_local(book.roads,{})
	live = solver.solve(book,audit,a,b,cfg,view.preview_supports)
	expect(live.ok,"resynchronized terrain")
	var replacement := solver.solve(book,audit,a,b,cfg,view.preview_supports)
	denied(f,solver.commit(live.candidates[0]),original,"stale")
	book.edit(a.id).grade = true
	denied(f,solver.commit(replacement.candidates[0]),state(f),"stale")
	book.data.edits.erase(a.id)
	var first: Dictionary
	# Deliberately leave the height source unversioned after both previews.
	# The detached upload must still detect changed terrain under distant piers.
	var height := [0.0]
	terrain.source = func(_xz):return height[0]
	view.rebuild(book.roads)
	audit.rebuild(book.roads,terrain)
	var collected := []
	var drift := func(road):
		var snap := view.preview_supports(road)
		collected.append(snap)
		if collected.size()==2:
			height[0] = 0.2
		return snap
	first = solver.solve(book,audit,a,b,cfg,drift)
	original = state(f)
	var staged := solver.commit(first.candidates[0])
	expect(staged.get("phase")=="render","detect upload drift during detached render")
	denied(f,staged,original,"items_mismatch")
	height[0] = 0.0
	terrain.invalidate(Rect2(-200,-200,400,400))
	view.rebuild(book.roads)
	audit.rebuild(book.roads,terrain)
	var retry := solver.solve(book,audit,a,b,cfg,view.preview_supports)
	expect(retry.ok,"recover after drift")
	var saved := solver.commit(retry.candidates[0])
	expect(saved.ok and apply(f)=={saved.id:true},"publish after corrections")
	if saved.ok:
		var road: Dictionary = book.by_id[saved.id]
		var post := state(f)
		expect(Check.verify_rendered(road,view,audit,saved.snapshot,saved.clearance).ok,"live audit matches")
		denied(f,Check.verify_rendered(road,view,audit,null,saved.clearance),post,"missing_preview")
		denied(f,Check.verify_rendered(road,view,audit,current,saved.clearance),post,"stale_supports")
		denied(f,Check.verify_rendered(wrong,view,audit,saved.snapshot,saved.clearance),post,"candidate_mismatch")
		terrain.invalidate(Rect2(-200,-200,400,400))
		denied(f,Check.verify_rendered(road,view,audit,saved.snapshot,saved.clearance),state(f),"stale_terrain")
	view.free()
	groups += 1

func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	print("Isolated user:// ",OS.get_user_data_dir())
	displaced()
	sequence()
	invalidations()
	expect(groups==5,"all tests completed")
	var file := FileAccess.open("user://requests.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(records,"  ",true,true))
	file.close()
	print("ramp_supports_test groups=",groups," passed=",passed," failed=",failed)
	quit(int(failed > 0))
