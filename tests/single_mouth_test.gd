extends "res://tests/merge_siblings_test.gd"

var draft_factory=Draft

func fixture(start:bool,side:int,lanes:int,t:float,rot:float,turn:float,offset:Vector3,reach:=100.0) -> Dictionary:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var h = draft_factory.new()
	h.lanes=lanes
	var u:=Vector3.RIGHT.rotated(Vector3.UP,rot)
	var p:=offset+Vector3.UP*7.0
	expect(h.add_point(p).ok,"host")
	if turn:
		expect(h.set_handle(0,Vector2(u.x,u.z)*10).ok and h.add_arc(365,turn,p.y+3).ok,"curved")
	else:
		expect(h.add_point(p+u*240,"line").ok,"straight")
	var id:String=h.commit(b).id
	b.generate()
	var lane:=2 if lanes>2 else (lanes if side==1 else 1)
	var pick:={"id":id,"lane":lane,"t":t}
	var frame:=Book.frame(b.by_id[id],t,lane)
	var forward:=Vector3(frame.d.x,0,frame.d.z).normalized()
	var v:=forward.cross(Vector3.UP)*side
	var d = draft_factory.new()
	if start:
		expect(d.add_point(frame.p).ok and d.bind_end(b,true,pick).ok and d.add_arc(reach,side*88.0,frame.p.y).ok,"departure")
	else:
		expect(d.add_point(frame.p-forward*reach+v*reach*0.8).ok and d.add_point(frame.p).ok and d.bind_end(b,false,pick).ok,"arrival")
	return {"book":b,"draft":d,"pick":pick,"start":start,"side":side}

func measure(key:String,fx:Dictionary,explicit:bool) -> void:
	var b=fx.book
	var d=fx.draft
	if explicit:d.mouth_v=2
	var depth:int=b.past.size()
	var before:Dictionary=b.data.duplicate(true)
	var controls:Dictionary=d._spec()
	var f:=setup(b)
	var h:Dictionary=b.by_id[fx.pick.id]
	var ins:=Inspect.new()
	ins.rebuild(b.roads)
	var tick:=Time.get_ticks_usec()
	var p:Dictionary=d.preview(b)
	var row:={"input":before,"controls":controls,"preview":p,"preview_us":Time.get_ticks_usec()-tick,"host":h,"pick":fx.pick}
	data[key]=row
	var candidate:={}
	if p.ok:
		candidate=b.make_custom(p.spec)
		row.pre=f.audit.check_affected(candidate,f.view.preview_supports(candidate))
	tick=Time.get_ticks_usec()
	var saved:Dictionary=d.commit(b)
	row.commit_us=Time.get_ticks_usec()-tick
	row.saved=saved
	print(key," cut=",p.get("mouths",[]).size()," trim=",p.get("trim_failure","")," saved=",saved.ok," ",saved.code)
	if not saved.ok:
		expect(b.data==before and b.past.size()==depth and controls==d._spec(),"refusal untouched")
		f.view.free()
		return
	var dirty:=apply(f)
	var rd:Dictionary=b.by_id[saved.id]
	var scan:=ins.update_local(b.roads,dirty)
	var snap=f.view.support_snapshot()
	var audit:Dictionary=f.audit.check_affected(rd,snap)
	var env:=Env.new()
	expect(env.refresh(f.view),"index")
	var path:=env.branch(rd.id)
	var cars:=[]
	for model in ["car","bus","truck"]:
		cars.append({"movement":env.branch(rd.id,model),"host":env.lane(h.id,fx.pick.lane,model),"branch":env.lane(rd.id,1,model)})
	var hit:=Center.pair(h,fx.pick.t,fx.pick.lane,rd,1,fx.start)
	var mesh:=uploaded(f)
	row.merge({"audit":audit,"supports":snap.items,"beams":snap.beams,"quads":mesh,"road":rd,"joint":hit,"models":cars,"inspect":scan,"trace":path})
	print(" inspect=",scan.issues.size()," pre/live=",row.pre.clear,"/",audit.clear," path=",path.ok," cars=",cars.map(func(m):return [m.movement.code,m.host.code,m.branch.code]))
	expect(scan==Inspect.analyze(b.roads) and audit==f.audit.check_affected(rd,snap,5.0,false),"full parity")
	expect(candidate.points==rd.points and candidate.get("mouths",[])==rd.get("mouths",[]),"preview parity")
	f.view.free()

func start_cases() -> void:
	if not prepare_output():return
	for v in [false,true]:
		for a in [["exit",true,1,1,0.37,0.0,0.0,100.0],["enter",false,-1,1,0.63,0.51,0.0,100.0],["inner",true,1,3,0.51,0.0,0.0,95.0],["short",true,1,2,0.98,0.0,0.0,90.0],["curve",true,-1,1,0.412,0.71,39.0,90.0],["tip",false,1,1,0.0,0.37,0.0,100.0]]:
			measure(a[0]+("_v2" if v else ""),fixture(a[1],a[2],a[3],a[4],a[5],a[6],Vector3(19,0,-28),a[7]),v)
	var file:=FileAccess.open(qa_path.path_join("cases.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("single_mouth passed=",passed," failed=",failed)
	quit(int(failed>0))
