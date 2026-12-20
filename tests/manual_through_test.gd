extends "res://tests/merge_siblings_test.gd"

var mode:String
var factory

func quarter(label:String,source_t:=0.35,target_t:=0.25,smooth:=false,rise:=0.0,yaw:=0.0,turn:=90.0,radius:=100.0,reverse_target:=false) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var start:=Vector3(-60,5,12)
	var forward:=Vector3.RIGHT.rotated(Vector3.UP,yaw).normalized()
	var lane:=1 if turn<0 else 2
	var side:=forward.cross(Vector3.UP).normalized()
	var a0:=start-forward*(200*source_t)-side*Center.offset({"lanes":2},lane)
	var aid:=add(b,a0,a0+forward*200,2)
	var d=factory.new()
	d.lanes=1
	d.grade_limit=9
	var source:={"id":aid,"lane":lane,"t":source_t}
	expect(d.add_point(Book.frame(b.by_id[aid],source_t,lane).p).ok,"start")
	expect(d.bind_end(b,true,source).ok,"bind source first")
	var end:Vector3
	if smooth:
		var half:=forward.rotated(Vector3.UP,-turn*.5).normalized()
		var mid:=start+(side-half.cross(Vector3.UP))*radius*signf(turn)*.5+Vector3.UP*rise*.5
		end=start+(side-forward.rotated(Vector3.UP,-turn).cross(Vector3.UP))*radius*signf(turn)+Vector3.UP*rise
		expect(d.add_point(mid).ok and d.add_point(end).ok,"smooth curve")
	else:
		expect(d.add_arc(radius,turn,5.0+rise).ok,"quarter arc")
	var free:Dictionary=d.preview(b)
	var expected_free_mouths:=0 if source_t==1.0 or radius<10.0 else 1
	expect(free.ok and free.get("mouths",[]).size()==expected_free_mouths,"source mouth with target free")
	if not free.ok:
		data[label]={"free":free,"source":source,"draft":d.knots.duplicate(true)}
		return
	var arrival:Vector3=free.points[-1]
	var tangent:Vector3=free.tangents[-1]
	var target_direction:=Vector3(-tangent.x,0,-tangent.z).normalized() if reverse_target else Vector3(tangent.x,0,tangent.z).normalized()
	var right:=target_direction.cross(Vector3.UP).normalized()
	var b0:=arrival-target_direction*(200*target_t)-right*Center.offset({"lanes":2},lane)
	var bid:=add(b,b0,b0+target_direction*200,2)
	var target:={"id":bid,"lane":lane,"t":target_t}
	var f:=setup(b)
	f.host=aid
	var state:Dictionary=b.data.duplicate(true)
	var controls:Array=d.knots.duplicate(true)
	expect(d.bind_end(b,false,target).ok,"bind target last")
	var bound:Array=d.knots.duplicate(true)
	var stamp:=Time.get_ticks_usec()
	var plan:Dictionary=d.preview(b)
	var preview_us:=Time.get_ticks_usec()-stamp
	var row:Dictionary={"free":free,"source":source,"target":target,"controls":controls,"bound":bound,"plan":plan,"preview_us":preview_us}
	data[label]=row
	expect(b.data==state and d.knots==bound,"pure preview")
	print(label," mouth=",plan.get("mouths",[]).size()," code=",plan.get("code","ok"))
	if not plan.ok:
		expect(label in ["wrong_direction","too_short","short_target"] and (not plan.get("ok",false))
			and (not plan.get("verified",true) or label=="wrong_direction"),"reject without claiming verified")
		if label=="wrong_direction": expect(plan.get("code","")!="" and plan.get("index",-1)>=0,"locate direction failure")
		if label in ["too_short","short_target"]:
			expect(plan.get("side","") in ["a","b"] and plan.get("pos",Vector3.INF).is_finite(),"locate failed mouth")
			if label=="short_target":
				expect(plan.get("side")=="b" and plan.get("mouths",[]).is_empty()
					and b.past.size()==2,"failed second cut cannot expose a partial route")
		row.draft=d.knots.duplicate(true)
		f.view.free()
		return
	if label!="reverse_tips":
		var open_host:Dictionary=b.by_id[bid].duplicate(true)
		var closed_host:Dictionary=open_host.duplicate(true)
		closed_host.closed=true
		b.by_id[bid]=closed_host
		var denied:Dictionary=d.preview(b)
		b.by_id[bid]=open_host
		expect(not denied.ok and denied.get("verified",true)==false and denied.get("side","")=="b"
			and d.knots==bound,"closed target fails closed at end")
		row.closed=denied
	var expected:Dictionary=b.make_custom(plan.spec)
	var before_audit:Dictionary=f.audit.check_affected(expected,f.view.preview_supports(expected))
	var saved:Dictionary=d.commit(b)
	expect(saved.ok and b.past[-1]==state,"commit")
	var dirty:=apply(f)
	var rd:Dictionary=b.by_id[saved.id]
	var inspector:=Inspect.new()
	var report:=inspector.rebuild(b.roads)
	var actual:Dictionary=f.audit.check_affected(rd,f.view.support_snapshot())
	var env:=Env.new()
	expect(env.refresh(f.view),"envelope")
	var path:=env.branch(rd.id)
	var models:=[]
	for model in ["car","bus","truck"]:models.append(env.branch(rd.id,model))
	var hit_a:=Center.pair(b.by_id[aid],source_t,lane,rd,1,true)
	var hit_b:=Center.pair(b.by_id[bid],target_t,lane,rd,1,false)
	row.merge({"road":rd,"inspect":report,"local":inspector.update_local(b.roads,dirty),
		"before_audit":before_audit,"actual":actual,"trace":path,"models":models,
		"joints":[hit_a,hit_b],"input":b.data.duplicate(true),"roads":b.roads.duplicate(true),
		"quads":uploaded(f),"supports":f.view.support_snapshot().items,"beams":f.view.support_snapshot().beams,
		"audit_us":Time.get_ticks_usec()-stamp},true)
	print("  issues=",report.issues.size()," audit=",before_audit.clear,"/",actual.clear," route=",path.ok,
		" joints=",hit_a.code,"/",hit_b.code," models=",models.map(func(m):return m.code))
	expect(report.issues.is_empty() and actual.clear and before_audit.clear,"through safe")
	expect(path.ok and path.path.size()==3 and path.path[0].id==aid
		and path.path[1].id==rd.id and path.path[2].id==bid,"direct route")
	for result in models:expect(result.ok and result.verified,"vehicle")
	if label=="reverse_tips":
		expect(not plan.spec.has("mouth_v") and plan.get("mouths",[]).is_empty(),"terminal endpoints keep no cut")
	else:
		var expected_mouths:int=int(source_t!=1.0)+int(target_t!=0.0)
		expect(plan.spec.get("mouth_v")==2 and plan.get("mouths",[]).size()==expected_mouths,"trim all required mouths")
		if source_t<1.0:
			var start_cut:Dictionary=plan.mouths.filter(func(c):return c.start)[0]
			var old_cut:Dictionary=free.mouths[0]
			expect(start_cut.host==old_cut.host and start_cut.edge.distance_to(old_cut.edge)<=0.005
				and absf(start_cut.open-old_cut.open)<=0.005 and absf(start_cut.close-old_cut.close)<=0.005,"keep first opening")
		var xz_error:=0.0
		for i in free.points.size():
			xz_error=maxf(xz_error,Vector2(free.points[i].x,free.points[i].z).distance_to(
				Vector2(plan.points[i].x,plan.points[i].z)))
		expect(xz_error<=0.005 and plan.max_grade<=d.grade_limit+0.00001,"preserve alignment and grade")
		expect(hit_a.code.is_empty() and hit_b.code.is_empty(),"both endpoint directions")
	var reloaded:=Book.new()
	expect(reloaded.load_json(Guard.encode(b).text),"reload")
	var g:=setup(reloaded)
	expect(row.quads==uploaded(g) and Inspect.analyze(reloaded.roads).issues==report.issues,"reload full")
	g.view.free()
	if label not in ["reverse_tips","terminal_start"]:
		expect(b.undo() and apply(f).has(saved.id) and not env.lane(saved.id,1).verified
			and b.undo(true) and apply(f).has(saved.id) and uploaded(f)==row.quads,"history")
	f.view.free()


func single_start() -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var lane:=2
	var t:=0.35
	var host_id:=add(b,Vector3(-130,5,10.2),Vector3(70,5,10.2),2)
	var f:=setup(b)
	var d=factory.new()
	d.lanes=1
	var start:Vector3=Book.frame(b.by_id[host_id],t,lane).p
	expect(d.add_point(start).ok and d.bind_end(b,true,{"id":host_id,"t":t,"lane":lane}).ok,"single start bind")
	expect(d.add_arc(100,90,start.y).ok,"single end arc")
	var plan:Dictionary=d.preview(b)
	expect(plan.ok and plan.spec.get("mouth_v")==2 and plan.mouths.size()==1
		and plan.mouths[0].host==host_id and plan.mouths[0].start,"single-end preview retains cut")
	var expected:Dictionary=b.make_custom(plan.spec)
	var pre:Dictionary=f.audit.check_affected(expected,f.view.preview_supports(expected))
	expect(pre.clear,"single-end preview supports")
	var saved:Dictionary=d.commit(b)
	expect(saved.ok and b.past.size()==2,"single-end commit")
	var dirty:=apply(f)
	var live:Dictionary=b.by_id[saved.id]
	var inspector:=Inspect.new()
	var local:Dictionary=inspector.update_local(b.roads,dirty)
	var actual:Dictionary=f.audit.check_affected(live,f.view.support_snapshot())
	expect(local==Inspect.analyze(b.roads) and local.issues.is_empty(),"single-end inspect parity")
	expect(actual.clear and live.get("mouths",[]).size()==1,"single-end committed support")
	var env:=Env.new()
	expect(env.refresh(f.view),"single-end envelope")
	var movement:=env.branch(live.id,"car")
	var path:=movement
	expect(path.ok and path.path.size()==2 and movement.ok and movement.verified,"single-end directed route")
	var reloaded:=Book.new()
	expect(reloaded.load_json(Guard.encode(b).text),"single-end load")
	var g:=setup(reloaded)
	var quads:=uploaded(f)
	expect(quads==uploaded(g) and Inspect.analyze(reloaded.roads).issues==local.issues,"single-end reload mesh")
	g.view.free()
	expect(b.undo() and apply(f).has(live.id) and b.undo(true) and apply(f).has(live.id)
		and uploaded(f)==quads,"single-end undo redo")
	data["single_start"]={"input":b.data.duplicate(true),"plan":plan,"path":path,"movement":movement,
		"preview_support":pre,"actual_support":actual,"inspect":local,"quads":quads,
		"supports":f.view.support_snapshot().items}
	f.view.free()


func start_cases() -> void:
	if not prepare_output():return
	mode="new"
	factory=Draft
	quarter("quarter",0.35,0.25)
	quarter("oblique_rise",0.417,0.25,false,3.2,1.37,74.0)
	quarter("mirrored_descent",0.538,0.25,false,-2.0,-0.72,-99.0)
	quarter("reverse_tips",1,0)
	quarter("terminal_start",1.0,0.25)
	quarter("wrong_direction",0.35,0.25,false,0.0,0.0,90.0,100.0,true)
	quarter("too_short",0.35,0.5,false,0.0,0.0,90.0,2.0)
	quarter("short_target",0.35,0.08)
	single_start()
	var file:=FileAccess.open(qa_path.path_join("cases.json"),FileAccess.WRITE)
	if file==null:
		quit(2)
		return
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("manual_through passed=",passed," failed=",failed)
	quit(int(failed>0))
