extends "res://tests/sibling_test.gd"
const Repair=preload("res://core/sibling_repair.gd")
const Edges=preload("res://core/sibling_mouth.gd")


# Generate the old input from ordinary hand strokes, then emulate the
# unversioned file format in a detached JSON copy. Do not change the live book.
func historical(curved := false, same_lane := false) -> Dictionary:
	var source:=Book.new()
	source.data=Book.fresh("empty")
	var host_id:=host(source,0.85 if curved else 0.0,39 if curved else 0)
	for side in [-1,1]:
		var d:=Draft.new()
		var lane:=1 if side<0 or same_lane else 2
		var t:=0.39
		var frame:=Book.frame(source.by_id[host_id],t,lane)
		expect(d.add_point(frame.p).ok and d.bind_end(source,true,{"id":host_id,"t":t,"lane":lane}).ok,"anchor")
		expect(d.add_arc(68 if side<0 else 75,(-1 if same_lane else side)*(87 if side<0 else 93)).ok,"arc")
		expect(d.commit(source).ok,"record")
		source.generate()
	var input:=source.data.duplicate(true)
	for spec in input.extra:
		spec.erase("mouth_v")
		spec.a.erase("lane_frame")
	return input


func refuse_unsafe(curved: bool) -> void:
	var b:=Book.new()
	expect(b.load_json(JSON.stringify(historical(curved,not curved),"",true,true)),"load unsafe")
	b.generate()
	var original:=Guard.encode(b)
	var past:=b.past.duplicate(true)
	var future:=b.future.duplicate(true)
	var edit:=Repair.new()
	var result:=edit.preview(b,[b.roads[1].id,b.roads[2].id])
	print("reject curved=",curved," reason=",result.get("code",""))
	expect(not result.ok and edit.confirm(true).code=="stale","unsafe trim cannot be confirmed")
	expect(original.ok and Guard.encode(b).text==original.text and b.past==past and b.future==future,"refusal leaves history and geometry")


func start_cases() -> void:
	refuse_unsafe(false)
	refuse_unsafe(true)
	var input:=historical()
	var b:=Book.new()
	expect(b.load_json(JSON.stringify(input,"",true,true)),"load old file")
	var f:=setup(b)
	var ids:=[b.roads[1].id,b.roads[2].id]
	var old:=Guard.encode(b)
	var before:=Inspect.analyze(b.roads)
	expect(old.ok and before.issues[0].detail.code=="uncut","warn, preserve")
	var d:=Draft.new()
	expect(d.reopen(b,ids[0]).ok and not d.preview(b).spec.has("mouth_v"),"reopen unmarked")
	var edit:=Repair.new()
	var history_size:=b.past.size()
	var p:=edit.preview(b,ids)
	expect(p.ok and edit.confirm(false).code=="cancelled","cancel")
	expect(b.past.size()==history_size and Guard.encode(b).text==old.text,"no writes")
	expect(edit.preview(b,ids).ok,"review")
	var unrelated:=add(b,Vector3(0,0,300),Vector3(50,0,300))
	expect(edit.confirm(true).code=="stale" and b.by_id.has(unrelated),"stale")
	expect(b.undo() and not apply(f).has(unrelated) and Guard.encode(b).text==old.text,"restore after unrelated edit")
	var terrain:=Terrain.new()
	expect(edit.preview(b,ids,terrain).ok,"terrain review")
	terrain.invalidate(Rect2(-20,-20,40,40))
	expect(edit.confirm(true).code=="stale" and Guard.encode(b).text==old.text,"terrain became stale")
	var count:=b.past.size()
	var proposed:=edit.preview(b,ids)
	if not proposed.ok: print("repair failure ",proposed.code)
	expect(proposed.ok and edit.confirm(true).ok,"confirmed")
	apply(f)
	expect(b.past.size()==count+1 and Inspect.analyze(b.roads).issues.is_empty(),"one checkpoint")
	var repaired:=Guard.encode(b)
	var a: Dictionary=b.by_id[ids[0]]
	var z: Dictionary=b.by_id[ids[1]]
	var h: Dictionary=b.by_id[a.source]
	expect(Edges.separated(a,0,z,0,h),"positive proof")
	var bad:=a.duplicate(true)
	bad.points[0].y+=0.006
	expect(not Edges.separated(bad,0,z,0,h),"6mm mismatch")
	var closed:=h.duplicate(true)
	closed.kinds={"1":"closed"}
	expect(not Edges.separated(a,0,z,0,closed),"closed host")
	var local:=Inspect.new()
	local.rebuild(b.roads)
	var alt: Array=b.roads.duplicate()
	alt[0]=closed
	var report:=local.update_local(alt,{closed.id:true})
	expect(report==Inspect.analyze(alt) and report.issues.any(func(x):return x.get("other")==a.id),"host invalidation")
	expect(local.update_local(b.roads,{h.id:true})==Inspect.analyze(b.roads),"host restored")
	var cap:=Audit.Geo.box("touch",h.id,"cap",AABB(a.points[1]+Vector3(-5,-1,-5),Vector3(10,2,10)),0,0,true)
	expect(not Edges.outside_cap(a,0,Audit.Geo.support(cap),h),"intruding cap kept")
	expect(b.undo() and not apply(f).is_empty() and Guard.encode(b).text==old.text,"restore unmarked")
	expect(b.undo(true) and not apply(f).is_empty() and Guard.encode(b).text==repaired.text,"reapply")
	var copy:=Book.new()
	expect(copy.load_json(repaired.text),"reload")
	copy.generate()
	expect(copy.roads==b.roads and Inspect.analyze(copy.roads).issues.is_empty(),"recheck saved")
	f.view.free()
	print("sibling_legacy_test passed=",passed," failed=",failed)
	quit(int(failed>0))
