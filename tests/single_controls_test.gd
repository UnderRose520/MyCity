extends "res://tests/single_mouth_test.gd"

func check_pass(key:String,fx:Dictionary) -> void:
	measure(key,fx,false)
	var row:Dictionary=data[key]
	expect(row.saved.ok,key+" committed")
	if not row.saved.ok:return
	var cuts:Array=row.preview.get("mouths",[])
	expect(cuts.size()==1 and cuts[0].start==fx.start and cuts[0].side==fx.side and cuts[0].host==fx.pick.id,key+" opening")
	expect(row.trace.ok and row.trace.path.size()==2 and row.trace.path[0 if fx.start else 1].id==fx.pick.id and row.trace.path[0 if fx.start else 1].lane==fx.pick.lane and row.joint.code=="" and row.joint.gap<=0.005,key+" trace")
	expect(row.pre.clear and row.audit.clear and row.pre.supports_verified and row.audit.supports_verified and row.inspect.issues.is_empty(),key+" audit")
	for m in row.models:
		for model in m.values():
			expect(model.ok and model.verified,key+" vehicle "+model.code)

func check_pending(label:String,fx:Dictionary) -> void:
	var d=fx.draft
	var b=fx.book
	var prior:Array=[b.data,b.past,b.future,d.selected,d._spec()].duplicate(true)
	var p:Dictionary=d.preview(b)
	var r:Dictionary=d.commit(b)
	data[label]={"input":prior,"preview":p,"saved":r}
	print(label," preview=",p.ok," code=",p.get("trim_failure","")," commit=",r.ok," ",r.code)
	expect(p.ok and p.get("verified",true)==false and p.has("trim_failure") and p.has("trim_detail"),label+" keep drawing")
	expect(not r.ok and not r.get("verified",true) and not r.has("spec") and r.get("mouths",[]).is_empty(),label+" stopped")
	if not r.has("trim_detail"):return
	var detail:Dictionary=r.trim_detail
	var expected:Vector3=Book.frame(b.by_id[fx.pick.id],fx.pick.t,fx.pick.lane).p
	expect(detail==p.trim_detail and r.pos==detail.pos and r.anchor_pos==detail.anchor_pos and r.anchor_pos.distance_to(expected)<=0.005 and r.side==("a" if fx.start else "b") and r.index==(0 if fx.start else d.knots.size()-1) and r.host_lane==fx.pick.lane and r.code==p.trim_failure and r.original_code==r.code and r.hint!="" and r.en!="",label+" locate")
	expect(prior==[b.data,b.past,b.future,d.selected,d._spec()],label+" preserve")
	if r.has("joint"):expect(r.pos==r.joint.pos,label+" exact joint")

func edits() -> void:
	for start in [true,false]:
		var k:="exit" if start else "entry"
		var f:=fixture(start,1,3,0.45,0.0,0,Vector3.ZERO)
		check_pending(k+"_interior",f)
		f.pick.lane=3
		expect(f.draft.bind_end(f.book,start,f.pick).ok,k+" select edge")
		check_pass(k+"_again",f)
		var short:=fixture(start,-1,1,0.97 if start else 0.03,0.32,0,Vector3.ZERO)
		check_pending(k+"_short",short)
		var blocked:=fixture(start,-1,1,0.45,0.65,0,Vector3.ZERO)
		var spec:Dictionary=blocked.draft._spec()
		var old:Dictionary=blocked.book.data.duplicate(true)
		blocked.book.by_id[blocked.pick.id].kinds={"1":"closed"}
		var r:Dictionary=blocked.draft.commit(blocked.book)
		expect(not r.ok and r.code=="target_closed" and r.side==("a" if start else "b") and blocked.draft._spec()==spec and blocked.book.data==old,k+" closed")
		data[k+"_closed"]=r
		blocked.book.by_id[blocked.pick.id].kinds={"1":"bus"}
		blocked.book.data.passage={"vehicle":"car"}
		expect(blocked.draft.commit(blocked.book).code=="target_closed",k+" car cannot use bus lane")
		blocked.book.data.passage={"vehicle":"bus","blocked":[blocked.pick.id]}
		expect(blocked.draft.commit(blocked.book).code=="target_closed",k+" blocked road")
		blocked.book.data.passage={"vehicle":"bus"}
		expect(blocked.draft.preview(blocked.book).get("mouths",[]).size()==1,k+" bus lane reopened")
		var tip:=fixture(start,1,1,1.0 if start else 0.0,0.8,0,Vector3.ZERO)
		measure(k+"_terminal",tip,false)
		var row:Dictionary=data[k+"_terminal"]
		expect(row.saved.ok and row.joint.code=="" and row.trace.ok and not row.saved.spec.has("mouth_v"),k+" terminal")
		var inward:=fixture(start,1,1,0.0 if start else 1.0,0.5,0,Vector3.ZERO)
		var no_span:Dictionary=inward.draft.commit(inward.book)
		expect(not no_span.ok and no_span.code=="undefined_heading",k+" no incoming/outgoing")
		data[k+"_inward"]=no_span
	var f:=fixture(true,1,1,0.36,0,0,Vector3.ZERO)
	var d=f.draft
	expect(d.undo_point().ok and d.add_arc(100,10,7).ok,"short arc")
	check_pending("unfinished",f)
	expect(d.add_arc(100,78,7).ok and d.preview(f.book).ok and d.preview(f.book).get("mouths",[]).size()==1,"extend pending stroke")
	var prior:Dictionary=d.preview(f.book)
	var u:Vector3=prior.tangents[-1]
	var p:Vector3=prior.points[-1]
	var id:=add(f.book,p-u*90,p+u*150)
	var second:={"id":id,"t":0.375,"lane":1}
	expect(d.bind_end(f.book,false,second).ok,"bind other")
	var both:Dictionary=d.preview(f.book)
	expect(both.ok and both.get("mouths",[]).size()==2,"both")
	expect(d.bind_end(f.book,false,{}).ok and d.preview(f.book).points==prior.points and d.preview(f.book).mouths==prior.mouths,"release")
	expect(d.bind_end(f.book,false,second).ok and d.commit(f.book).ok,"rebind")
	data.rebind={"single":prior,"double":both,"input":f.book.data}
	var old:Dictionary=f.book.data.duplicate(true)
	old.extra[-1].erase("mouth_v")
	var historical:=Book.new()
	var editor:=Draft.new()
	expect(historical.load_json(JSON.stringify(old,"",true,true)),"old")
	historical.generate()
	var stored:Dictionary=historical.data.duplicate(true)
	expect(editor.reopen(historical,old.extra[-1].id).ok and not editor.preview(historical).spec.has("mouth_v") and historical.data==stored,"old untouched")

func further() -> void:
	var f:=fixture(true,-1,1,0.42,0.21,0,Vector3.ZERO)
	var d=f.draft
	expect(d.undo_point().ok and d.add_arc(100,-8,7).ok,"gesture start")
	check_pending("gesture_pending",f)
	var p:Dictionary=d.preview(f.book)
	var v:Vector3=p.tangents[-1]
	var edge:Vector3=p.points[-1]
	var points:=PackedVector3Array([edge,edge+v*25-v.cross(Vector3.UP)*9,edge+v*98-v.cross(Vector3.UP)*82])
	var next:Dictionary=d.add_stroke(points,0.5,f.book)
	expect(next.ok and d.knots.size()>2,"extend pending stroke by drag")
	data.drag={"next":next,"points":points}
	var floor_fx:=fixture(true,1,1,0.45,0.2,0,Vector3.ZERO)
	var host_draft=floor_fx.draft
	var b=floor_fx.book
	var id:String=host_draft.commit(b).id
	b.generate()
	var pick:={"id":id,"t":0.55,"lane":1}
	var child:=Draft.new()
	var frame:=Book.frame(b.by_id[id],pick.t,1)
	expect(child.add_point(frame.p).ok and child.bind_end(b,true,pick).ok and child.add_arc(58,-112,frame.p.y).ok,"depart from ramp")
	var cp:=child.preview(b)
	data.nested={"host":b.by_id[id],"preview":cp,"input":b.data.duplicate(true)}
	if cp.has("trim_failure"):
		check_pending("nested_pending",{"book":b,"draft":child,"pick":pick,"start":true})
	else:
		expect(cp.ok and cp.get("mouths",[]).size()==1,"nested cut")
		measure("nested_commit",{"book":b,"draft":child,"pick":pick,"start":true},false)


func chain() -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var u:=Vector3.RIGHT.rotated(Vector3.UP,0.45)
	var origin:=Vector3(-240,7,53)
	var id:=add(b,origin,origin+u*800)
	var f:=setup(b)
	var audit:=Inspect.new()
	audit.rebuild(b.roads)
	var meshes:=[uploaded(f)]
	var ids:=[]
	var steps:=[]
	for i in 3:
		var pick:={"id":id,"lane":1,"t":(i+1)*0.25}
		var d:=Draft.new()
		var p:Vector3=Book.frame(b.by_id[id],pick.t,1).p
		var before:=b.data.duplicate(true)
		expect(d.add_point(p).ok and d.bind_end(b,true,pick).ok and d.add_arc(75,78 if i%2==0 else -78,p.y).ok,"draw")
		var saved:=d.commit(b)
		expect(saved.ok and saved.get("mouths",[]).size()==1 and b.past[-1]==before,"checkpoint")
		if not saved.ok:break
		var dirty:=apply(f)
		var local:=audit.update_local(b.roads,dirty)
		expect(local==Inspect.analyze(b.roads) and local.issues.is_empty(),"local")
		var road:Dictionary=b.by_id[saved.id]
		var check:Dictionary=f.audit.check_affected(road,f.view.support_snapshot())
		expect(check.clear and check.supports_verified,"supports")
		var env:=Env.new()
		expect(env.refresh(f.view),"refresh")
		for model in ["bus","car","truck"]:
			expect(env.lane(id,1,model).ok and env.lane(saved.id,1,model).ok,"lane")
		var encoded:=Guard.encode(b)
		var copy:=Book.new()
		expect(encoded.ok and copy.load_json(encoded.text),"reload")
		if not encoded.ok:break
		var other:=setup(copy)
		var mesh:=uploaded(f)
		expect(uploaded(other)==mesh and Inspect.analyze(copy.roads)==local,"full")
		other.view.free()
		ids.append(saved.id)
		for rid in ids:
			var editor:=Draft.new()
			expect(editor.reopen(copy,rid).ok and editor.preview(copy).points==b.by_id[rid].points,"editable")
		meshes.append(mesh)
		steps.append({"id":saved.id,"dirty":dirty,"check":check,"hash":hash(mesh)})
	expect(ids.size()==3,"three")
	for i in range(ids.size()-1,-1,-1):
		expect(b.undo() and apply(f).has(ids[i]) and uploaded(f)==meshes[i],"undo")
	for i in ids.size():
		expect(b.undo(true) and apply(f).has(ids[i]) and uploaded(f)==meshes[i+1],"redo")
	data.chain={"input":b.data,"steps":steps}
	f.view.free()

func refresh_and_danger() -> void:
	var f:=fixture(true,1,1,0.457,1.21,0,Vector3(-15,0,22))
	var b=f.book
	var d=f.draft
	var valid:Dictionary=d.preview(b)
	expect(valid.ok and valid.mouths.size()==1,"initial opening")
	var state:Array=[b.data,b.past,b.future,d._spec()].duplicate(true)
	var host:Dictionary=b.by_id[f.pick.id]
	host.closed=true
	var blocked:Dictionary=d.commit(b)
	expect(not blocked.ok and blocked.code=="target_closed" and blocked.anchor_pos==valid.points[0] and state==[b.data,b.past,b.future,d._spec()],"closed after preview")
	host.erase("closed")
	var before_tip:Vector3=valid.points[0]
	expect(d.bind_end(b,true,{}).ok and d.set_handle(0,Vector2(valid.tangents[0].x,valid.tangents[0].z)*10).ok,"release source")
	var free:Dictionary=d.preview(b)
	expect(free.ok and not free.spec.has("mouth_v") and free.spec.a.id=="" and not free.has("trim_failure"),"free preview")
	var zero:Dictionary=f.pick.duplicate()
	zero.lane=0
	expect(d.bind_end(b,true,zero).ok,"axis binding")
	check_pending("axis",{"draft":d,"book":b,"pick":zero,"start":true})
	expect(d.bind_end(b,true,f.pick).ok,"select again")
	var live:=setup(b)
	var saved:Dictionary=d.commit(b)
	expect(saved.ok and saved.points==valid.points and saved.points[0]==before_tip,"recover")
	apply(live)
	var road:Dictionary=b.by_id[saved.id]
	var env:=Env.new()
	expect(env.refresh(live.view) and env.lane(road.id,1,"bus").ok,"clear before intrusion")
	var mesh:=uploaded(live)
	var mid:int=road.points.size()/2
	var center:Vector3=road.points[mid]+Vector3.UP*1.35
	var normal:Vector3=(road.points[mid+1]-road.points[mid-1]).cross(Vector3.UP).normalized()
	var id:=add(b,center-normal*31,center+normal*31)
	apply(live)
	expect(env.refresh(live.view),"refresh third")
	var danger:Dictionary=env.lane(road.id,1,"bus")
	var clash:Dictionary=live.audit.check_affected(b.by_id[id],live.view.support_snapshot())
	expect(not clash.clear and danger.code=="rail_intrusion" and danger.issues.any(func(x):return x.owner==id),"physical hazard")
	data.third={"blocked":blocked,"free":free,"input":b.data.duplicate(true),"hazard":danger,"audit":clash,"quads_third":uploaded(live)}
	expect(b.undo() and apply(live).has(id) and env.refresh(live.view) and env.lane(road.id,1,"bus").ok and uploaded(live)==mesh,"remove hazard")
	live.view.free()


func start_cases() -> void:
	if not prepare_output():return
	for start in [true,false]:
		for side in [1,-1]:
			var key:=("out" if start else "in")+str(side)
			check_pass(key,fixture(start,side,1,0.5113,1.05,0,Vector3(-70,0,87)))
			check_pass(key+"_curve",fixture(start,side,1,0.503,-0.41,-41.0,Vector3(80,0,-97)))
	edits()
	further()
	refresh_and_danger()
	chain()
	var file:=FileAccess.open(qa_path.path_join("cases.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("single_controls passed=",passed," failed=",failed)
	quit(int(failed>0))
