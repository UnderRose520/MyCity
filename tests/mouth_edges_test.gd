extends "res://tests/sibling_test.gd"
const Repair=preload("res://core/sibling_repair.gd")

var data:={}


func uploaded(f:Dictionary) -> Dictionary:
	var out:={}
	for rd in f.book.roads:
		var list:=[]
		for cell in f.view._parts[rd.id]:
			var ids:Array=f.view._blocks[cell].keys()
			ids.sort()
			for kind in [0,1,2]:
				var batch=f.view._parts[rd.id][cell][kind]
				var count:int=batch.vertices.size()
				if count==0: continue
				var ofs:=0
				for owner in ids:
					if owner==rd.id: break
					ofs+=f.view._blocks[cell][owner][kind].vertices.size()
				var arrays=f.view._nodes[cell][kind].mesh.surface_get_arrays(0)
				var verts:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
				var idx:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
				expect(verts.slice(ofs,ofs+count)==batch.vertices and idx==Roads.Batch.pattern.slice(0,idx.size()),"actual upload")
				for j in range(0,count,4):
					list.append([kind,batch.colors[j].to_html(false),verts.slice(ofs+j,ofs+j+4)])
		out[rd.id]=list
	return out


func capture(f:Dictionary,key:String,check,compare:=false) -> void:
	var start:=Time.get_ticks_usec()
	var upload:=uploaded(f)
	var issues:Array=Inspect.analyze(f.book.roads).issues
	var row:={"input":f.book.data.duplicate(true),"roads":f.book.roads.duplicate(true),"quads":upload,
		"issues":issues,"lanes":[],"beams":f.view.support_snapshot().beams,"stats":f.view.stats.duplicate()}
	expect(check.refresh(f.view),"envelope")
	for rd in f.book.roads:
		for lane in range(1,rd.lanes+1):
			for model in ["car","bus","truck"]:
				var result:Dictionary=check.lane(rd.id,lane,model)
				row.lanes.append([rd.id,lane,model,result])
				if key not in ["bad","third","old"]: expect(result.ok,key+" rail "+rd.id+" "+model)
	if key in ["old","bad","third"]: expect(not issues.is_empty(),"keep conflict")
	else: expect(issues.is_empty(),"no false conflict "+key)
	if key=="old": expect(issues.any(func(x):return x.get("detail",{}).get("code")=="uncut"),"uncut")
	if key=="bad": expect(issues.any(func(x):return x.get("detail",{}).get("code")=="same_lane"),"same lane")
	if key=="third": expect(row.lanes.any(func(q):return q[3].code=="rail_intrusion"),"physical rail")
	if compare:
		var copy:=Book.new()
		expect(copy.load_json(Guard.encode(f.book).text),"load")
		var other:=setup(copy)
		expect(upload==uploaded(other),"local / reload full "+key)
		expect(issues==Inspect.analyze(copy.roads).issues,"audit parity")
		other.view.free()
	row.us=Time.get_ticks_usec()-start
	data[key]=row
	print(key," issues=",issues.size()," ms=",row.us/1000.0)


func pair_case(key:String,rot:float,delta:float,bend:=0.0,mirror:=1,reverse:=false) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var id:=host(b,rot,bend)
	var f:=setup(b)
	f.host=id
	f.inspect=Inspect.new()
	f.inspect.rebuild(b.roads)
	var check:=Env.new()
	expect(check.refresh(f.view),"initial")
	var ids:=[]
	var times:=[]
	var single:={}
	for k in ([1,-1] if reverse else [-1,1]):
		var side:int=k*mirror if key!="bad" else -1
		var begin:=Time.get_ticks_usec()
		var r:=branch(f,1 if side<0 else 2,0.39+(delta/240 if k==1 else 0.0),side*(87 if k<0 else 93),-1 if key=="smooth" else 0,68 if k<0 else 75,false)
		times.append(Time.get_ticks_usec()-begin)
		if r.is_empty():
			expect(false,"draw "+key)
			f.view.free()
			return
		ids.append(r.id)
		expect(check.refresh(f.view),"local")
		if ids.size()==1: single=uploaded(f)
	capture(f,key,check,key in ["new","slope","order","smooth"])
	data[key].timing=times
	if key=="new":
		expect(b.undo() and apply(f).has(ids[1]) and uploaded(f)==single and check.refresh(f.view),"undo second")
		expect(b.undo(true) and apply(f).has(ids[1]) and uploaded(f)==data[key].quads and check.refresh(f.view),"redo second")
		var old:=Book.new()
		var historical:Dictionary=b.data.duplicate(true)
		for spec in historical.extra:
			spec.erase("mouth_v")
			spec.a.erase("lane_frame")
		expect(old.load_json(JSON.stringify(historical,"",true,true)),"old")
		var g:=setup(old)
		var audit:=Env.new()
		var encoded:=Guard.encode(old)
		capture(g,"old",audit,true)
		var edit:=Repair.new()
		expect(edit.preview(old,ids).ok and edit.confirm(false).code=="cancelled" and Guard.encode(old).text==encoded.text,"cancel")
		expect(edit.preview(old,ids).ok and edit.confirm(true).ok,"explicit")
		apply(g)
		capture(g,"repair",audit,true)
		expect(data.repair.quads==data.new.quads,"identical geometry")
		expect(old.undo() and not apply(g).is_empty() and uploaded(g)==data.old.quads and Guard.encode(old).text==encoded.text,"old undo")
		expect(old.undo(true) and not apply(g).is_empty() and uploaded(g)==data.repair.quads,"old redo")
		g.view.free()
		var ramp:Dictionary=b.by_id[ids[1]]
		var p:Vector3=ramp.points[3]+Vector3.UP*1.35
		var right:Vector3=(ramp.points[4]-ramp.points[2]).cross(Vector3.UP).normalized()
		add(b,p-right*31,p+right*31)
		apply(f)
		capture(f,"third",check)
	f.view.free()


func start_cases() -> void:
	pair_case("new",0,0)
	pair_case("order",0,0,0,1,true)
	pair_case("slope",0.85,0.08,39)
	pair_case("rotated",-1.13,-0.38,0,-1,true)
	pair_case("smooth",1.01,0.05)
	pair_case("bad",0,0)
	print("mouth_edges_test passed=",passed," failed=",failed)
	quit(int(failed>0))
