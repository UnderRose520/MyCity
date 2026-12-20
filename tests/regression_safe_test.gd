extends "res://tests/single_mouth_test.gd"
const Archive=preload("res://tests/mouth_archive.gd")

func safe_chain(rotation:float,side:int) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var u:=Vector3.RIGHT.rotated(Vector3.UP,rotation)
	var origin:=Vector3(8,7,-21)
	var id:=add(b,origin,origin+u*800)
	var f:=setup(b)
	var inspect:=Inspect.new()
	inspect.rebuild(b.roads)
	var meshes:=[uploaded(f)]
	var ids:=[]
	var steps:=[]
	var reports:=[]
	var env:=Env.new()
	expect(env.refresh(f.view),"initial index")
	for j in 3:
		var start:=j!=1
		var sign_x:=side if start else -side
		var pick:={"id":id,"lane":1,"t":0.2431+0.25*j}
		var frame:=Book.frame(b.by_id[id],pick.t,1)
		var point:Vector3=frame.p
		var forward:Vector3=frame.d.normalized()
		var d:=Draft.new()
		var state:Array=[b.data,b.past,b.future].duplicate(true)
		if start:
			expect(d.add_point(point).ok and d.bind_end(b,true,pick).ok,"draw from host")
			expect(d.extend_line(12,-1,b).ok,"draw temporary continuation")
			var pending:=d.preview(b)
			var refused:=d.commit(b)
			expect(pending.ok and refused.code=="mouth_run" and not refused.ok and refused.hint!="" and refused.en!="" and refused.pos==pending.pos,"short stroke refused")
			expect([b.data,b.past,b.future]==state,"not checkpointed")
			expect(d.add_arc(84,sign_x*84,point.y).ok,"extend the same draft")
			steps.append({"pick":pick,"pending":pending,"rejected":refused})
		else:
			var free:=point-forward*105+forward.cross(Vector3.UP)*sign_x*83
			expect(d.add_point(free).ok and d.add_point(point).ok and d.bind_end(b,false,pick).ok,"draw onto host")
			var wrong:=pick.duplicate()
			wrong.t=1.0
			expect(d.bind_end(b,false,wrong).ok,"wrong travel end")
			var bad:=d.commit(b)
			expect(not bad.ok and bad.code=="undefined_heading" and bad.side=="b" and [b.data,b.past,b.future]==state,"no exit")
			expect(d.bind_end(b,false,pick).ok,"same draft reselect")
			steps.append({"pick":pick,"rejected":bad})
		var plan:=d.preview(b)
		print("PLAN ",side," ",j," ",plan.code," ",plan.get("trim_failure",""))
		expect(plan.ok and not plan.has("trim_failure") and plan.spec.get("mouth_v")==2 and plan.mouths.size()==1,"open")
		if not plan.ok or plan.has("trim_failure"):break
		var candidate:=b.make_custom(plan.spec)
		var audit:Dictionary=f.audit.check_affected(candidate,f.view.preview_supports(candidate))
		expect(audit.clear and audit.supports_verified,"pre")
		if not audit.clear:break
		var saved:=d.commit(b)
		expect(saved.ok and b.past[-1]==state[0] and b.past.size()==state[1].size()+1 and b.future.is_empty(),"single checkpoint")
		if not saved.ok:break
		var dirty:=apply(f)
		var rd:Dictionary=b.by_id[saved.id]
		var local:=inspect.update_local(b.roads,dirty)
		var post:Dictionary=f.audit.check_affected(rd,f.view.support_snapshot())
		expect(local==Inspect.analyze(b.roads) and local.issues.is_empty(),"inspect")
		expect(post.clear and post.supports_verified and post==f.audit.check_affected(rd,f.view.support_snapshot(),5.0,false),"support parity")
		expect(candidate.points==rd.points and candidate.mouths==rd.mouths and rd.mouths[0].side==sign_x,"mesh plan")
		expect(env.refresh(f.view),"update index")
		ids.append(rd.id)
		var stage:=[]
		for rid in ids:
			var branch:Dictionary=b.by_id[rid]
			var cut:Dictionary=branch.mouths[0]
			var first:String=id if cut.start else rid
			var last:String=rid if cut.start else id
			var path:=env.branch(rid)
			expect(path.ok and path.path.size()==2 and path.path[0].id==first and path.path[1].id==last and path.joints[0].gap<=Center.JOIN_EPS,"real movement")
			var cars:=[]
			for model in ["car","bus","truck"]:
				var vehicle:Dictionary=env.branch(rid,model)
				expect(vehicle.ok and vehicle.verified and env.lane(rid,1,model).ok and env.lane(id,1,model).ok,"swept "+model)
				cars.append(vehicle)
			stage.append({"id":rid,"trace":path,"cars":cars})
		var encoded:=Guard.encode(b)
		expect(encoded.ok,"save")
		if not encoded.ok:break
		var copy:=Book.new()
		expect(copy.load_json(encoded.text),"open")
		var full:=setup(copy)
		var mesh:=uploaded(f)
		expect(mesh==uploaded(full) and copy.roads==b.roads,"uploaded all")
		full.view.free()
		for rid in ids:
			var editor:=Draft.new()
			expect(editor.reopen(copy,rid).ok and editor.preview(copy).points==b.by_id[rid].points,"reopen")
		meshes.append(mesh)
		reports.append({"stage":stage,"input":b.data.duplicate(true),"pre":audit,"post":post,"dirty":dirty,"plan":plan})
	expect(ids.size()==3,"three safe operations")
	for i in range(ids.size()-1,-1,-1):
		expect(b.undo() and apply(f).has(ids[i]) and uploaded(f)==meshes[i],"undo")
	for i in ids.size():
		expect(b.undo(true) and apply(f).has(ids[i]) and uploaded(f)==meshes[i+1],"redo")
	data[str(side)]={"steps":steps,"reports":reports,"mesh":meshes[-1]}
	f.view.free()

func start_cases() -> void:
	if not Archive.start_allowed():
		quit(2)
		return
	safe_chain(0.45,1)
	safe_chain(-1.28,-1)
	var file:=FileAccess.open(Archive.out_file("safe.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("regression_safe passed=",passed," failed=",failed)
	quit(int(failed>0))
