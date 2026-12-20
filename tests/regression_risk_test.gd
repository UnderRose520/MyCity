extends "res://tests/single_mouth_test.gd"
const Archive=preload("res://tests/mouth_archive.gd")

func replay(key:String,expected:String) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var record:=Archive.restore(b,key)
	expect(record.ok,key+" read")
	if not record.ok:return
	var spec:Dictionary=b.data.extra[-1]
	var start:bool=spec.a.id!=""
	var bind:Dictionary=spec.a if start else spec.b
	var pick:={"id":bind.id,"lane":int(bind.lane),"t":bind.t}
	var h:Dictionary=b.by_id[pick.id]
	var road:Dictionary=b.by_id[record.id]
	var f:=setup(b)
	var meshes:=uploaded(f)
	var snapshot=f.view.support_snapshot()
	var audit:Dictionary=f.audit.check_affected(road,snapshot)
	var env:=Env.new()
	expect(env.refresh(f.view),"actual barriers")
	var models:=[]
	for model in ["car","bus","truck"]:
		models.append(env.lane(road.id,1,model))
	var row:={"quads":meshes,"host":h,"road":road,"pick":pick,"input":b.data.duplicate(true),
		"inspect":Inspect.analyze(b.roads),"audit":audit,"vehicles":models}
	data[key]=row
	f.view.free()
	# Keep the original parent and unrelated roads. Remove only the selected leaf
	# through the public transaction, preserving a live redo before confirmation.
	var tx:=Guard.new(b)
	expect(tx.remove([record.id]).ok and tx.commit().ok,key+" remove leaf")
	b.generate()
	b.checkpoint()
	b.edit(h.id).closed=true
	expect(b.undo() and b.future.size()==1,"live redo")
	b.generate()
	var d:=Draft.new()
	var pts:PackedVector3Array=road.points
	var knots:Array=spec.path.knots
	if start:
		expect(d.add_point(pts[0]).ok and d.bind_end(b,true,pick).ok,"bind source")
		if knots[1].has("run"):
			expect(d.extend_line(knots[1].run,pts[-1].y,b).ok,"project")
		else:
			expect(d.add_point(pts[-1],knots[1].via).ok,"fixed")
	else:
		expect(d.add_point(pts[0]).ok and d.add_point(pts[-1]).ok and d.bind_end(b,false,pick).ok,"arrival")
	var before:Array=[b.data,b.past,b.future,b.roads,d._spec(),d.selected].duplicate(true)
	var p:=d.preview(b)
	var r:=d.commit(b)
	row.preview=p
	row.result=r
	row.before=before
	var delta:=0.0
	if p.points.size()==pts.size():
		for j in pts.size():delta=maxf(delta,pts[j].distance_to(p.points[j]))
	else:delta=INF
	row.max_error=delta
	print("RISK ",key," ",p.get("trim_failure","")," ",r.code," delta=",delta)
	expect(delta<=0.005 and p.ok and not p.get("verified",true) and p.get("trim_failure","")==expected,key+" same geometry pending")
	expect(not r.ok and r.code==expected and not r.has("spec"),key+" refused")
	expect(before==[b.data,b.past,b.future,b.roads,d._spec(),d.selected],key+" preserve")
	if not r.has("trim_detail"):return
	var anchor:=Center.position(h,pick.t,pick.lane)
	expect(r.original_code==expected and r.trim_detail==p.trim_detail and r.hint!="" and r.en!="" and r.side==("a" if start else "b"),key+" bilingual")
	expect(r.anchor_pos.distance_to(anchor)<=0.005 and r.pos==r.trim_detail.pos and r.index==(0 if start else d.knots.size()-1),key+" location")
	if r.has("joint"):expect(r.pos==r.joint.pos,key+" conflict")
	expect(b.undo(true),"redo preserved")
	b.generate()
	expect(b.undo(),"undo")
	b.generate()
	expect(b.data==before[0] and b.roads==before[3],"history remains usable")

func start_cases() -> void:
	if not Archive.start_allowed():
		quit(2)
		return
	for k in ["fixed","run","nested","stationary","taper","destination"]:
		replay(k,{"taper":"mouth_width","destination":"mouth_host"}.get(k,"mouth_run"))
	expect(data.size()==6,"all cases")
	var file:=FileAccess.open(Archive.out_file("cases.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("regression_risk passed=",passed," failed=",failed)
	quit(int(failed>0))
