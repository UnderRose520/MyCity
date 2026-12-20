extends "res://tests/merge_siblings_test.gd"

func draw(label:String,yaw:float,bend:float,t:float,offset:float,radius:float,angle:float,mirror:=1,swap:=false) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var id:=host(b,yaw,bend)
	var f:=setup(b)
	f.host=id
	f.inspect=Inspect.new()
	f.inspect.rebuild(b.roads)
	var env:=Env.new()
	var steps:=[]
	for k in ([1,-1] if swap else [-1,1]):
		var side:int=k*mirror
		var r:=branch(f,1 if side<0 else 2,t+(offset if k>0 else 0.0),side*angle,0,radius,false)
		if r.is_empty():
			expect(false,"failed draft "+label)
			f.view.free()
			return
		steps.append(r)
		expect(env.refresh(f.view),"rail update")
		expect(r.inspect.is_empty() and r.preview.clear and r.render.clear,label+" audit")
		expect(b.by_id[r.id].mouths.size()==1,"one opening "+label)
	var saved:=Guard.encode(b)
	expect(saved.ok,"Save and reopen "+label)
	if not saved.ok:
		var temp:=Book.new()
		var diff:=[]
		if temp.load_json(JSON.stringify(b.data,"  ",true,true)):
			temp.generate()
			for rd in b.roads:
				var other:Dictionary=temp.by_id[rd.id]
				for field in rd:
					if rd[field]!=other.get(field):
						diff.append([rd.id,field])
		saved.different=diff
		print("SAVE FAILURE ",label," ",saved)
	capture(f,label,env,saved.ok)
	data[label].guard=saved if not saved.ok else {"ok":true}
	data[label].steps=steps
	add_routes(label,f,env)
	if label=="gentle":
		var road:Dictionary=b.roads[1]
		var cut:Dictionary=road.mouths[0]
		var j:int=cut.last
		var x:=Center.vertex(road.points,j,-cut.side*2.8)
		var y:=Center.vertex(road.points,j+1,-cut.side*2.8)
		var along:Vector3=(y-x).normalized()
		var arm:=along.cross(Vector3.UP).normalized()*34.0
		var at:Vector3=(x+y)*0.5
		var obstacle:=add(b,at-arm,at+arm)
		var dirty:=apply(f)
		var scan:Dictionary=f.inspect.update_local(b.roads,dirty)
		var audit:Dictionary=f.audit.check_affected(b.by_id[obstacle],f.view.support_snapshot())
		var mesh:=uploaded(f)
		expect(not scan.issues.is_empty() and scan==Inspect.analyze(b.roads),"third local/full report")
		expect(not audit.clear and audit==f.audit.check_affected(b.by_id[obstacle],f.view.support_snapshot(),5.0,false),"third local/full supports")
		expect(env.refresh(f.view),"third at restored span")
		var conflict:=false
		for issue in scan.issues:
			if issue.get("other","")==road.id and issue.get("pos",Vector3.INF).is_finite() and issue.get("detail",{}).get("code","") in ["crossing","same_lane"]:
				conflict=true
		expect(conflict,"localized third-road conflict")
		var ink:=0
		for face in mesh[road.id]:
			if face[1]!=Roads.COPING.to_html(false):continue
			var center:Vector3=(face[2][0]+face[2][1]+face[2][2]+face[2][3])*0.25
			if absf((center-at).dot(along))<0.3 and center.distance_to(at)<1.0: ink+=1
		expect(ink==0,"no curb over third route")
		data[label].obstacle={"input":b.data.duplicate(true),"owner":obstacle,"at":at,"issue":scan.issues,
			"audit":audit,"coping_in_gap":ink,"branch_quads":mesh[road.id],"movement":env.branch(road.id,"truck")}
		expect(b.undo() and apply(f).has(obstacle) and env.refresh(f.view) and uploaded(f)==data[label].quads,"restore gap")
		expect(b.undo(true) and apply(f).has(obstacle) and uploaded(f)==mesh,"redo third")
	f.view.free()

func add_routes(label:String,f:Dictionary,env) -> void:
	var paths:=[]
	for rd in f.book.roads:
		if not rd.has("mouths") or rd.mouths.is_empty():continue
		for model in ["car","bus","truck"]:
			var movement:Dictionary=env.branch(rd.id,model)
			expect(movement.ok and movement.verified and movement.path.size()==2,label+" "+rd.id+" "+model)
			paths.append({"id":rd.id,"model":model,"result":movement})
	data[label].sweeps=paths

func start_cases() -> void:
	if not prepare_output():return
	var folder:=qa_path
	var args:=OS.get_cmdline_user_args()
	if "critical_only" in args:
		draw("gentle",0.3,0,0.36,0.0001,600,55)
		var quick:=FileAccess.open(folder.path_join("critical_cases.json"),FileAccess.WRITE)
		quick.store_string(JSON.stringify(serial(data),"",true,true))
		quick.close()
		print("curb_critical passed=",passed," failed=",failed)
		quit(int(failed>0))
		return
	pair_case("new",0,0)
	pair_case("order",0,0,0,1,true)
	pair_case("slope",0.85,0.08,39)
	pair_case("rotated",-1.13,-0.38,0,-1,true)
	pair_case("smooth",1.01,0.05)
	pair_case("bad",0,0)
	for label in ["new","order","slope","rotated","smooth","repair"]:
		var b:=Book.new()
		expect(b.load_json(JSON.stringify(data[label].input,"",true,true)),"reopen "+label)
		var f:=setup(b)
		var env:=Env.new()
		expect(env.refresh(f.view) and uploaded(f)==data[label].quads,"upload "+label)
		add_routes(label,f,env)
		f.view.free()
	draw("shallow",-0.32,0,0.391,0.003,205,55)
	draw("knots",0,0,0.375,0,99,72,-1,true)
	draw("swept",0.57,-42,0.378,-0.002,147,67)
	draw("bend",1.43,39,0.36,0.006,110,115,-1)
	draw("gradual",0.21,0,0.29,0.0002,465,48)
	draw("long",0.64,0,0.22,0.001,810,32)
	draw("near_knot",0.0,0,0.3751,0.0001,68,87)
	draw("oblique",-1.14,0,0.417,0.007,47,123)
	draw("gentle",0.3,0,0.36,0.0001,600,55)
	draw("gentle_flip",-0.7,0,0.37,-0.0005,594,28,-1,true)
	arrivals("same")
	arrivals("in_slope",0.85,39,0.08)
	arrivals("in_reverse",-1.13,0,-0.38,-1,true)
	var file:=FileAccess.open(folder.path_join("cases.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("curb_test passed=",passed," failed=",failed)
	quit(int(failed>0))
