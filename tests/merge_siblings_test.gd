extends "res://tests/mouth_edges_test.gd"

const Pair=preload("res://core/sibling_mouth.gd")
const Trace=preload("res://core/passage_trace.gd")
const Passage=preload("res://core/custom_passage.gd")
var before:=false
var qa_path:String

func prepare_output() -> bool:
	qa_path=OS.get_user_data_dir().replace("\\","/")
	if not qa_path.contains("/.local/qa/"):
		quit(2)
		return false
	return true

func serial(x):
	match typeof(x):
		TYPE_VECTOR2: return [x.x,x.y]
		TYPE_VECTOR3: return [x.x,x.y,x.z]
		TYPE_DICTIONARY:
			var out:={}
			for key in x: out[str(key)]=serial(x[key])
			return out
		TYPE_ARRAY,TYPE_PACKED_VECTOR3_ARRAY,TYPE_PACKED_VECTOR2_ARRAY,TYPE_PACKED_FLOAT32_ARRAY,TYPE_PACKED_FLOAT64_ARRAY:
			var out:=[]
			for item in x: out.append(serial(item))
			return out
	return x



func incoming(f:Dictionary,side:int,t:float,reach:float,away:float,version:int,crossing:=false) -> Dictionary:
	var d:=Draft.new()
	var lane:=1 if side<0 else 2
	var pick:={"id":f.host,"lane":lane,"t":t}
	var h:Dictionary=f.book.by_id[f.host]
	var frame:=Book.frame(h,t,lane)
	var u:=Vector3(frame.d.x,0,frame.d.z).normalized()
	var v:=u.cross(Vector3.UP)*side
	var p:Vector3=frame.p
	if crossing:
		expect(d.add_point(p-u*(reach+125)-v*away).ok,"far")
	expect(d.add_point(p-u*reach+v*away).ok,"free")
	expect(d.add_point(p).ok and d.bind_end(f.book,false,pick).ok,"bind target")
	d.mouth_v=version
	var state:Dictionary=f.book.data.duplicate(true)
	var gesture:=d.knots.duplicate(true)
	var time:=Time.get_ticks_usec()
	var plan:=d.preview(f.book)
	if not plan.ok:
		print("rejected ",plan)
		expect(false,"preview")
		return {}
	var candidate:Dictionary=f.book.make_custom(plan.spec)
	var report:Dictionary=f.audit.check_affected(candidate,f.view.preview_supports(candidate))
	var prep:=Time.get_ticks_usec()-time
	expect(state==f.book.data and gesture==d.knots,"untouched")
	time=Time.get_ticks_usec()
	var saved:=d.commit(f.book)
	expect(saved.ok and f.book.past[-1]==state,"history")
	var dirty:=apply(f)
	var rd:Dictionary=f.book.by_id[saved.id]
	var scan:Dictionary=f.inspect.update_local(f.book.roads,dirty)
	var actual:Dictionary=f.audit.check_affected(rd,f.view.support_snapshot())
	var live:=Time.get_ticks_usec()-time
	expect(scan==Inspect.analyze(f.book.roads),"local")
	expect(actual==f.audit.check_affected(rd,f.view.support_snapshot(),5.0,false),"unindexed")
	expect(rd.points==candidate.points and rd.get("mouths",[])==candidate.get("mouths",[]),"preview match")
	var joint:=Center.pair(h,t,lane,rd,1,false)
	expect(joint.code=="" and rd.target==h.id and rd.target_lane==lane and rd.get("source","")=="","direction")
	print("  ",rd.id," v=",plan.spec.get("mouth_v",0)," reason=",plan.get("trim_failure","")," inspect=",scan.issues.size()," pre/live=",report.clear,"/",actual.clear," issues=",actual.issues.size())
	return {"id":rd.id,"input":plan.spec,"joint":joint,"inspect":scan.issues,"preview":report,"render":actual,
		"prep_us":prep,"live_us":live,"trim":plan.get("trim_failure",""),"hosts":f.view._support_changed.duplicate()}

func arrivals(label:String,rot:=0.0,bend:=0.0,delta:=0.0,mirror:=1,reverse:=false,version:=0) -> void:
	print(label)
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var id:=host(b,rot,bend)
	var f:=setup(b)
	f.host=id
	f.inspect=Inspect.new()
	f.inspect.rebuild(b.roads)
	var steps:=[]
	var env:=Env.new()
	expect(env.refresh(f.view),"base index")
	var single:={}
	for k in ([1,-1] if reverse else [-1,1]):
		var r:=incoming(f,k*mirror if label!="same_lane" else -1,0.58+(delta/240 if k>0 else 0),122 if k<0 else 136,99 if k<0 else 93,version,label=="cross")
		if r.is_empty():
			f.view.free()
			return
		steps.append(r)
		expect(env.refresh(f.view),"update upload")
		if steps.size()==1: single=uploaded(f)
	data[label]={"steps":steps,"input":b.data.duplicate(true),"roads":b.roads.duplicate(true),"quads":uploaded(f),"supports":f.view.support_snapshot().items,"beams":f.view.support_snapshot().beams}
	var row:Dictionary=data[label]
	var last:Dictionary=steps[-1]
	if before:
		expect(not last.inspect.is_empty() and not last.render.clear,"reproduced")
	elif label in ["same_lane","cross"]:
		expect(last.inspect.any(func(x):return x.get("other")==steps[0].id and x.id==last.id),"real crossing")
		expect(not last.preview.clear and last.render.issues.any(func(x):return x.other==steps[0].id),"clearance hits")
		if label=="cross":
			var cut:Dictionary=b.by_id[last.id].mouths[0]
			expect(last.render.issues.all(func(hit):return hit.span<cut.last),"only real upstream hits")
			expect(last.inspect[0].detail.station<last.joint.pos.distance_to(b.by_id[last.id].points[0]),"upstream station")
	else:
		for it in steps:
			expect(it.input.get("mouth_v")==2 and it.inspect.is_empty() and it.render.clear and it.preview.clear,label+" safe")
		expect(b.past.size()==3,"three drafts")
		row.paths=[]
		row.lanes=[]
		for rd in b.roads:
			for lane in range(1,rd.lanes+1):
				for model in ["car","bus","truck"]:
					var res:=env.lane(rd.id,lane,model)
					row.lanes.append([rd.id,lane,model,res])
					expect(res.ok and res.verified,"lane "+label+" "+rd.id+" "+model)
			if rd.id==id: continue
			var path:=env.branch(rd.id)
			expect(path.ok and path.path.size()==2 and path.path[0].id==rd.id and path.path[1].id==id and path.path[1].lane==rd.target_lane,"directed merge")
			var trip:={"trace":path,"models":[]}
			for model in ["car","bus","truck"]:
				var res:=env.branch(rd.id,model)
				trip.models.append(res)
				expect(res.ok and res.verified,"trip "+label+" "+rd.id+" "+model)
			row.paths.append(trip)
		if label in ["same","slope"]:
			var other:=Book.new()
			expect(other.load_json(Guard.encode(b).text),"load")
			var full:=setup(other)
			expect(row.quads==uploaded(full) and Inspect.analyze(b.roads)==Inspect.analyze(other.roads),"full parity")
			expect(full.audit.check_affected(other.by_id[last.id],full.view.support_snapshot()).clear,"fresh check")
			full.view.free()
			expect(b.undo() and apply(f).has(last.id) and uploaded(f)==single and env.refresh(f.view) and not env.lane(last.id,1).verified,"undo disconnect")
			expect(b.undo(true) and apply(f).has(last.id) and uploaded(f)==row.quads and env.refresh(f.view),"redo")
			negative(f,row,env)
			if label=="same":
				var extra:=incoming(f,-1,0.22,106,81,0)
				expect(extra.render.clear and extra.preview.clear and extra.inspect.is_empty() and env.refresh(f.view),"third merge")
				row.continuous={"third":extra,"input":b.data.duplicate(true),"new_models":[]}
				for rd in b.roads.slice(1):
					for model in ["car","bus","truck"]:
						var res:=env.branch(rd.id,model)
						expect(res.ok,"continuous routes")
						row.continuous.new_models.append(res)
				b.checkpoint()
				b.remove(extra.id)
				var change:=apply(f)
				expect(change.has(extra.id) and uploaded(f)==row.quads and f.inspect.update_local(b.roads,change)==Inspect.analyze(b.roads),"delete")
				expect(b.undo() and apply(f).has(extra.id) and b.undo(true) and apply(f).has(extra.id) and uploaded(f)==row.quads,"undo redo delete")
	f.view.free()

# Deliberate invalid pairing. Never use this to certify a one-way branch.
func invalid_ports(rd:Dictionary) -> Dictionary:
	return {"ports":[{"id":"in","entry":rd.id,"exit":rd.id,"entry_lane":1},
		{"id":"out","entry":rd.target,"exit":rd.target,"exit_lane":rd.target_lane}]}

func negative(f:Dictionary,row:Dictionary,env) -> void:
	var b=f.book
	var a:Dictionary=b.roads[1]
	var z:Dictionary=b.roads[2]
	var h:Dictionary=b.roads[0]
	var i:int=a.points.size()-2
	var j:int=z.points.size()-2
	expect(Pair.separated(a,i,z,j,h),"proof")
	var broken:=a.duplicate(true)
	broken.mouths[0].edge+=Vector3.UP*0.1
	expect(not Pair.separated(broken,i,z,j,h),"broken cut")
	broken=a.duplicate(true)
	broken.mouths[0].close+=0.25
	expect(not Pair.separated(broken,i,z,j,h),"stale rim")
	if broken.mouths[0].get("curved",false):
		broken=a.duplicate(true)
		broken.mouths[0].bottom[1]+=Vector3.UP
		expect(not Pair.separated(broken,i,z,j,h),"false lower edge")
	var fold:=a.duplicate(true)
	fold.points[i]=a.points[-1]+a.points[-1]-a.points[i]
	expect(not Pair.separated(fold,i,z,j,h),"fold")
	var altered:=h.duplicate(true)
	altered.kinds[str(a.target_lane)]="closed"
	var cache:=Inspect.new()
	cache.rebuild(b.roads)
	var batch:=[altered,a,z]
	var denied:=cache.update_local(batch,{h.id:true})
	expect(not denied.issues.is_empty() and denied==Inspect.analyze(batch) and not Pair.separated(a,i,z,j,altered),"target invalidation")
	expect(cache.update_local(b.roads,{h.id:true})==Inspect.analyze(b.roads),"target restored")
	var cfg:=invalid_ports(a)
	var invalid:=Passage.analyze(b.roads,cfg)
	expect(not invalid.paths.has("in>out") and invalid.failures["in>out"].code=="wrong_pair","same-road return rejected")
	var denied_view:=Roads.new()
	denied_view.rebuild(batch)
	var closed:=Env.new()
	expect(closed.refresh(denied_view) and not closed.branch(a.id).ok,"closed path")
	denied_view.free()
	var d:=Draft.new()
	d.add_point(a.points[0])
	d.add_point(a.points[-1])
	d.bind_end(b,false,{"id":h.id,"t":a.target_t,"lane":a.target_lane})
	var gesture:=d.knots.duplicate(true)
	var past:int=b.past.size()
	b.by_id[h.id]=altered
	var refusal:=d.commit(b)
	b.by_id[h.id]=h
	expect(not refusal.ok and refusal.code=="target_closed" and d.knots==gesture and b.past.size()==past,"closed gate")
	row.refusal=refusal
	row.denied=denied.issues
	var legacy:=Book.new()
	var old_data:Dictionary=b.data.duplicate(true)
	for spec in old_data.extra:
		spec.erase("mouth_v")
	expect(legacy.load_json(JSON.stringify(old_data,"",true,true)),"legacy load")
	var old:=setup(legacy)
	var encoded:=Guard.encode(legacy)
	var reopened:=Draft.new()
	expect(reopened.reopen(legacy,a.id).ok and not reopened.preview(legacy).spec.has("mouth_v"),"no auto migration")
	row.legacy={"input":legacy.data,"quads":uploaded(old),"issues":Inspect.analyze(legacy.roads).issues}
	expect(not row.legacy.issues.is_empty() and Guard.encode(legacy).text==encoded.text,"preserve old")
	old.view.free()
	expect(not f.audit.check(z).verified,"no snapshot")
	var mid:int=a.points.size()/2
	var at:Vector3=a.points[mid]+Vector3.UP*1.35
	var right:Vector3=(a.points[mid+1]-a.points[mid-1]).cross(Vector3.UP).normalized()
	var third_id:=add(b,at-right*31,at+right*31)
	apply(f)
	expect(env.refresh(f.view),"third index")
	var danger:Dictionary=env.lane(a.id,1,"bus")
	var clash:Dictionary=f.audit.check_affected(b.by_id[third_id],f.view.support_snapshot())
	expect(not clash.clear and danger.issues.any(func(x):return x.owner==third_id),"third collision")
	row.third={"input":b.data.duplicate(true),"rail":danger,"clearance":clash,"inspect":Inspect.analyze(b.roads).issues}
	expect(b.undo() and apply(f).has(third_id) and env.refresh(f.view) and env.lane(a.id,1,"bus").ok and row.quads==uploaded(f),"third recovery")

func start_cases() -> void:
	if not prepare_output():return
	before="before" in OS.get_cmdline_user_args()
	arrivals("same")
	arrivals("forced",0,0,0,1,false,2)
	arrivals("slope",0.85,39,0.08)
	arrivals("slope_explicit",0.85,39,0.08,1,false,2)
	if not before:
		arrivals("mirror",-1.13,0,-0.38,-1,true)
		arrivals("apart",1.98,0,21)
		arrivals("order",0,0,0,1,true)
		arrivals("same_lane")
		arrivals("cross")
		run_case("split",0,0)
		run_case("return",2,0,0,0,1,false,66)
	var file:=FileAccess.open(qa_path.path_join("cases.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(serial(data),"",true,true))
	file.close()
	print("merge_siblings_test passed=",passed," failed=",failed)
	quit(int(failed>0))
