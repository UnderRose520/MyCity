extends SceneTree
const Roads = preload("res://view/roads.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Draft = preload("res://core/road_draft.gd")
const Book = preload("res://core/blueprint.gd")
const Guard = preload("res://core/road_guard.gd")
const Delta = preload("res://core/network_delta.gd")
const Terrain = preload("res://core/terrain_cache.gd")
var passed := 0
var failed := 0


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
	return {"view":view,"book":book,"audit":audit,"delta":delta}


func apply(f: Dictionary) -> Dictionary:
	var dirty: Dictionary = f.delta.apply(f.book)
	f.view.update_local(f.book.roads,dirty)
	f.audit.update_local(f.book.roads,dirty)
	return dirty

const Inspect=preload("res://core/inspect.gd")
const Env=preload("res://core/lane_envelope.gd")
const Center=preload("res://core/lane_center.gd")


func surfaces(view,rd: Dictionary) -> Array:
	var result:=[]
	for cell in view._parts[rd.id]:
		var joint=view._parts[rd.id][cell][1]
		if joint.vertices.is_empty(): continue
		var order: Array=view._blocks[cell].keys()
		order.sort()
		var start:=0
		for other in order:
			if other==rd.id: break
			start+=view._blocks[cell][other][1].vertices.size()
		var arrays=view._nodes[cell][1].mesh.surface_get_arrays(0)
		var vertices: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
		var count: int=joint.vertices.size()
		expect(vertices.slice(start,start+count)==joint.vertices,"upload "+rd.id)
		for i in range(start*3/2,(start+count)*3/2,3):
			result.append([vertices[indices[i]],vertices[indices[i+1]],vertices[indices[i+2]]])
	return result


func host(book,rotation: float,bend: float) -> String:
	var p:=Vector3(15,3,-21)
	var u:=Vector3.RIGHT.rotated(Vector3.UP,rotation)
	if bend==0: return add(book,p-u*100,p+u*140,2)
	var d:=Draft.new()
	d.lanes=2
	d.add_point(p-u*100)
	d.set_handle(0,Vector2(u.x,u.z)*10)
	d.add_arc(365,bend,6)
	var saved:=d.commit(book)
	expect(saved.ok,"curved host")
	book.generate()
	return saved.id


func branch(f: Dictionary,lane: int,t: float,angle: float,v: int,radius: float,again: bool) -> Dictionary:
	var d:=Draft.new()
	var pick:={"id":f.host,"t":t,"lane":lane}
	d.add_point(Book.frame(f.book.by_id[f.host],t,lane).p)
	expect(d.bind_end(f.book,true,pick).ok,"bind")
	d.mouth_v=maxi(0,v)
	if v<0:
		var frame:=Book.frame(f.book.by_id[f.host],t,lane)
		var out: Vector3=frame.d.cross(Vector3.UP).normalized()*signf(angle)
		expect(d.add_point(frame.p+frame.d*122+out*99,"smooth").ok,"ordinary smooth")
	else:
		expect(d.add_arc(radius,angle).ok,"ordinary arc")
	if again:
		d.add_arc(radius*1.8,-angle*2.0)
		d.extend_line(radius*1.8,-1,f.book)
	var p:=d.preview(f.book)
	if not p.ok:
		print("reject ",p.code," ",pick," ",angle)
		return {}
	var expected: Dictionary=f.book.make_custom(p.spec)
	var frozen: Dictionary=f.book.data.duplicate(true)
	var gesture:=d.knots.duplicate(true)
	var snap=f.view.preview_supports(expected)
	var pre: Dictionary=f.audit.check_affected(expected,snap)
	expect(frozen==f.book.data and gesture==d.knots,"preview preserves draft and document")
	var result:=d.commit(f.book)
	expect(result.ok,"saved")
	var delta:=apply(f)
	var rd: Dictionary=f.book.by_id[result.id]
	expect(rd.points==expected.points and rd.get("mouths",[])==expected.get("mouths",[]),"preview geometry")
	var current: Dictionary=f.audit.check_affected(rd,f.view.support_snapshot())
	expect(current==f.audit.check_affected(rd,f.view.support_snapshot(),5.0,false),"full clearance")
	var start:=Time.get_ticks_usec()
	var report: Dictionary=f.inspect.update_local(f.book.roads,delta)
	var us:=Time.get_ticks_usec()-start
	expect(report==Inspect.analyze(f.book.roads),"incremental")
	var joint:=Center.pair(f.book.by_id[f.host],t,lane,rd,1,true)
	expect(joint.code=="" and joint.gap<=0.005,"seam")
	return {"id":rd.id,"joint":joint,"preview":pre,"render":current,"inspect":report.issues,"inspect_us":us}


func run_case(label: String,v: int,delta: float,rot:=0.0,bend:=0.0,mirror:=1,reverse:=false,angle:=87.0) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var id:=host(b,rot,bend)
	var f:=setup(b)
	f.host=id
	f.inspect=Inspect.new()
	f.inspect.rebuild(b.roads)
	var pair:=[]
	var order:=[-1,1]
	if reverse: order.reverse()
	var check:=Env.new()
	expect(check.refresh(f.view),"start index")
	for k in order:
		var side: int=k*mirror
		var lane:=1 if side<0 else 2
		if label=="one_lane": lane=1
		var sign_x: int=-1 if label=="one_lane" else side
		var result:=branch(f,lane,0.39+(delta/240 if k==1 else 0.0),sign_x*(angle if k<0 else angle+6),v,68 if k<0 else 75,label=="return")
		if result.is_empty():
			expect(false,"draw "+label)
			f.view.free()
			return
		pair.append(result)
		expect(check.refresh(f.view),"index update")
	var entry:={"steps":pair,"triangles":{}}
	var bad:=[]
	for rd in b.roads:
		entry.triangles[rd.id]=surfaces(f.view,rd)
		for lane in range(1,rd.lanes+1):
			for model in ["car","bus","truck"]:
				var r:=check.lane(rd.id,lane,model)
				if not r.ok: bad.append([rd.id,lane,model,r.code])
	var last: Dictionary=pair[-1]
	if label in ["return","one_lane"]:
		expect(not last.inspect.is_empty() and not last.render.clear,"conflict "+label)
		if label=="return":
			expect(last.inspect.any(func(x):return x.get("detail",{}).get("code")=="crossing" and x.detail.station>100),"actual recross")
		elif label=="one_lane":
			expect(last.inspect.any(func(x):return x.get("detail",{}).get("code")=="same_lane"),"same lane")
	else:
		expect(last.inspect.is_empty() and last.render.clear and last.preview.clear and bad.is_empty(),"safe "+label)
	for step in pair:
		expect(step.preview.verified and step.render.verified and step.preview.clear==step.render.clear,"preview parity "+label)
	if label in ["same","slope","return"]: history(f,entry,check)
	if label=="same": third(f,check)
	print(label," inspect=",last.inspect," clearance=",last.preview.issues.size(),"/",last.render.issues.size()," rails=",bad)
	f.view.free()


func history(f: Dictionary,entry: Dictionary,check) -> void:
	var b=f.book
	var encoded:=Guard.encode(b)
	expect(encoded.ok,"encode")
	var loaded:=Book.new()
	expect(loaded.load_json(encoded.text),"load")
	loaded.generate()
	var report:=Inspect.analyze(b.roads)
	expect(report==Inspect.analyze(loaded.roads),"report reload")
	var redo_view:=Roads.new()
	redo_view.rebuild(loaded.roads)
	var all:=Env.new()
	expect(all.refresh(redo_view),"index from disk")
	for rd in loaded.roads:
		expect(entry.triangles[rd.id]==surfaces(redo_view,rd),"uploaded match")
		var a:=all.lane(rd.id,1,"bus")
		var z: Dictionary=check.lane(rd.id,1,"bus")
		a.erase("elapsed_us")
		z.erase("elapsed_us")
		expect(a==z,"local / full")
	redo_view.free()
	var second: String=entry.steps[-1].id
	expect(b.undo(),"undo")
	var dirty:=apply(f)
	expect(f.inspect.update_local(b.roads,dirty)==Inspect.analyze(b.roads) and check.refresh(f.view) and not check.lane(second,1).verified,"undo parity")
	expect(b.undo(true),"redo")
	dirty=apply(f)
	expect(f.inspect.update_local(b.roads,dirty)==report and check.refresh(f.view),"redo parity")
	expect(entry.triangles[second]==surfaces(f.view,b.by_id[second]),"recreated")


func third(f: Dictionary,check) -> void:
	var b=f.book
	var rd: Dictionary=b.roads[-1]
	for rise in [1.35,8.0]:
		var p: Vector3=rd.points[3]+Vector3.UP*rise
		var r: Vector3=(rd.points[4]-rd.points[2]).cross(Vector3.UP).normalized()
		var id:=add(b,p-r*31,p+r*31)
		var dirty:=apply(f)
		var report: Dictionary=f.inspect.update_local(b.roads,dirty)
		expect(report==Inspect.analyze(b.roads) and check.refresh(f.view),"third parity")
		var rail: Dictionary=check.lane(rd.id,1,"bus")
		var gap: Dictionary=f.audit.check_affected(b.by_id[id],f.view.support_snapshot())
		if rise<2:
			expect(report.issues.any(func(x):return x.id==id and x.get("other")==rd.id),"third overlap")
			expect(rail.issues.any(func(x):return x.owner==id) and not gap.clear,"third intrusion")
		else:
			expect(not report.issues.any(func(x):return x.id==id) and rail.ok,"high")
			expect(gap.clear,"high verified")
		expect(b.undo(),"remove third")
		dirty=apply(f)
		expect(f.inspect.update_local(b.roads,dirty)==Inspect.analyze(b.roads) and check.refresh(f.view) and check.lane(rd.id,1,"bus").ok,"third removed")


func _initialize() -> void:
	call_deferred("start_cases")


func start_cases() -> void:
	run_case("default",0,0)
	run_case("smooth",-1,0.05,1.01)
	run_case("same",2,0)
	run_case("swapped",2,0,0,0,1,true)
	run_case("near",2,0.12,0.37)
	run_case("tiny",2,-0.02,-0.73,0,-1,false,107)
	run_case("apart",2,21,-1.52)
	run_case("mirror",2,-0.38,1.98,0,-1,true,71)
	run_case("slope",2,0.08,0.85,39)
	run_case("one_lane",2,0)
	run_case("return",2,0,0,0,1,false,66)
	print("sibling_test passed=",passed," failed=",failed)
	quit(int(failed>0))
