extends "res://tests/merge_siblings_test.gd"

const Stage=preload("res://core/ramp_commit_stage.gd")
const Section=preload("res://core/section.gd")
var out:={"events":[],"inputs":{}}
var measured:=false

class Slice:
	signal resume
	var cancelled:=false
	var stop:=""
	var skip:=0
	var calls:={}
	func due(key:String,_amount:=0)->bool:
		calls[key]=calls.get(key,0)+1
		if key!=stop:return false
		if skip>0:
			skip-=1
			return false
		stop=""
		call_deferred("cancel")
		return true
	func cancel()->void:
		cancelled=true
		resume.emit()

func line(name:String,a:Vector3,b:Vector3,lanes:=2,step:=3.0)->Dictionary:
	var pts:=PackedVector3Array()
	var n:=ceili(a.distance_to(b)/step)
	for i in n+1:pts.append(a.lerp(b,float(i)/n))
	return {"id":name,"lanes":lanes,"role":"custom","points":pts,"name":name}

func digest(v)->String:
	var ctx:=HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes(v))
	return ctx.finish().hex_encode()

func signature(view)->Dictionary:
	var meshes:={}
	for node in view.get_children():
		meshes[str(node.name)]=digest(node.mesh.surface_get_arrays(0))
	var snap=view.support_snapshot()
	return {"meshes":meshes,"items":digest(snap.items),"beams":digest(snap.beams)}

func compare(view,roads:Array,label:String,elapsed:=-1)->void:
	var ref:=Roads.new()
	ref.terrain=view.terrain
	ref.rebuild(roads)
	expect(ref.get_child_count()==view.get_child_count(),label+" node count")
	for node in ref.get_children():
		var same=view.get_node_or_null(NodePath(node.name))
		expect(same!=null and same.mesh.surface_get_arrays(0)==node.mesh.surface_get_arrays(0) and same.cast_shadow==node.cast_shadow,label+" "+node.name)
	var snap=view.support_snapshot()
	var other=ref.support_snapshot()
	expect(snap.complete and other.complete and snap.items==other.items and snap.beams==other.beams,label+" supports")
	expect(view._parts.size()==ref._parts.size(),label+" owners")
	var vertices:=0
	for id in ref._parts:
		expect(view._parts.has(id) and ref._parts[id].size()==view._parts[id].size(),label+" chunks")
		for cell in ref._parts[id]:
			for k in 4:
				var batch=ref._parts[id][cell][k]
				vertices+=batch.vertices.size()
				expect(batch.matches(view._parts[id][cell][k]),label+" batch "+id)
	var row:={"label":label,"us":elapsed,"stats":view.stats.duplicate(),"affected":snap.affected,
		"supports":snap.items.size(),"beams":snap.beams.size(),"vertices":vertices,"signature":signature(view)}
	out.events.append(row)
	if not measured:out.inputs[label]=serial(roads)
	if "neighbors_reused" in view.stats:
		var count:=0
		for item in view.get("_probes").values():
			count+=item.positions.size()
		row.probe_count=count
		expect(view.stats.roads_rebuilt + view.stats.neighbors_reused == snap.affected.filter(func(id):return view._source.has(id)).size(),label+" all live owners accounted for")
	ref.free()

func edit(v,roads:Array,dirty:Dictionary,label:String)->void:
	var frozen:=roads.duplicate(true)
	var time:=Time.get_ticks_usec()
	v.update_local(roads,dirty)
	var us:=Time.get_ticks_usec()-time
	expect(roads==frozen,label+" immutable")
	compare(v,roads,label,us)

func paired()->void:
	measured=true
	var roads:=[]
	for j in 3:
		for k in 4:
			var along:=Vector3.RIGHT.rotated(Vector3.UP,0.17+float(j%2)*PI*0.5)
			var center:=Vector3.UP*(9.0*j)+along.cross(Vector3.UP)*((k-1.5)*17.5)
			roads.append(line(str(roads.size()),center-along*61,center+along*61,2,2.5))
	out.inputs.initial=serial(roads)
	var v:=Roads.new()
	var time:=Time.get_ticks_usec()
	v.rebuild(roads)
	out.full_us=Time.get_ticks_usec()-time
	var rd:Dictionary=roads[2]
	var initial:PackedVector3Array=rd.points.duplicate()
	for i in 4:
		var pts:=initial.duplicate()
		for j in pts.size():
			var t:=sin(float(j)/(pts.size()-1)*PI)
			pts[j]+=Vector3(0.27,1.24,2.37 if i%2==0 else -1.32)*t
		rd.points=pts
		out.inputs[str(i)]=serial(pts)
		edit(v,roads,{rd.id:true},"drag"+str(i))
	v.free()

func start_cases() -> void:
	if not prepare_output():
		return
	if "pair" in OS.get_cmdline_user_args():
		paired()
	else:
		layers()
		continue_draw()
		await transaction()
		siblings()
		cap_case()
	var fp:=FileAccess.open(qa_path.path_join("results.json"),FileAccess.WRITE)
	fp.store_string(JSON.stringify(out,"",true,true))
	fp.close()
	print("mesh_locality_test events=",out.events.size()," passed=",passed," failed=",failed)
	quit(int(failed!=0))

func layers()->void:
	var v:=Roads.new()
	var high:=line("upper",Vector3(-90,9,0),Vector3(90,9,0))
	var roads:=[high]
	v.rebuild(roads)
	var unblocked:=v.support_snapshot().items
	var low:=line("lower",Vector3(-73.5,0,-35),Vector3(-73.5,0,35))
	roads.append(low)
	var pre=v.preview_supports(low)
	var predicted:=[pre.items,pre.beams,pre.affected]
	expect(pre.complete,"complete prediction")
	edit(v,roads,{"lower":true},"pier_insert")
	var live=v.support_snapshot()
	expect(not pre.complete and predicted==[live.items,live.beams,live.affected],"preview parity")
	expect(unblocked!=live.items and v.stats.roads_rebuilt==2,"pier relocated")
	roads[1]=line("lower",Vector3(-73.5,19,-35),Vector3(-73.5,19,35))
	edit(v,roads,{"lower":true},"swap_above")
	expect(v._support_parts.upper.items==unblocked,"pier recovered")
	roads[1]=line("lower",Vector3(-73.5,0,-35),Vector3(-73.5,0,35))
	edit(v,roads,{},"swap_back_missing_flag")
	roads[1]=line("lower",Vector3(304,0,-36),Vector3(304,0,36))
	edit(v,roads,{"lower":true},"across_blocks")
	expect(v._support_parts.upper.items==unblocked,"old location clean")
	roads.pop_back()
	edit(v,roads,{"lower":true},"delete_crossing")
	for z in [9.451,9.449]:
		var adj:=line("near",Vector3(-87,9,z),Vector3(87,9,z))
		if roads.size()==1:roads.append(adj)
		else:roads[1]=adj
		edit(v,roads,{"near":true},"rail_"+str(z))
		if z<9.45:expect(v.stats.roads_rebuilt==2,"near rail boundary")
	for y in [10.054,10.056,7.856,7.854]:
		roads[1]=line("near",Vector3(-87,y,9.2),Vector3(87,y,9.2))
		edit(v,roads,{"near":true},"height_"+str(y))
	Section.apply(roads[1],{"taper":{"start":0,"end":94,"fade":22,"lanes":4},"kinds":{"2":"closed"}})
	edit(v,roads,{"near":true},"taper")
	roads.reverse()
	roads[0].points[9]+=Vector3(.02,-.12,.6)
	edit(v,roads,{"near":true},"node")
	roads[0]=line("near",Vector3(-84,20,-4.38),Vector3(81,20,-4.38))
	roads[1].role="main"
	edit(v,roads,{"near":true,"upper":true},"lamp_above")
	roads[0]=line("near",Vector3(-84,19.9,-4.38),Vector3(81,19.9,-4.38))
	edit(v,roads,{"near":true},"lamp_below")
	expect(v.stats.roads_rebuilt==2,"lamp threshold changes upper")
	var cache:=Terrain.new()
	var level:=[0.0]
	cache.source=func(p):return level[0] if p.x<0 else 0.0
	v.terrain=cache
	edit(v,roads,{},"terrain_attached")
	var snapshot=v.support_snapshot()
	level[0]=2.5
	cache.invalidate(Rect2(-95,-12,96,24))
	expect(not snapshot.complete,"stale heights")
	edit(v,roads,{"near":true,"upper":true},"terrain_dirty")
	level[0]=0.3
	cache.invalidate(Rect2(-95,-12,96,24))
	edit(v,roads,{},"terrain_fallback")
	v.free()

func continue_draw()->void:
	var book:=Book.new()
	book.data=Book.fresh("empty")
	var id:=add(book,Vector3(-72,3,0),Vector3(24,3,0),2)
	var f:=setup(book)
	for k in 3:
		var tip:=Roads.Tail.available(book,id)
		var d:=Draft.new()
		d.lanes=tip.lanes
		expect(d.add_point(tip.p).ok and d.bind_end(book,true,tip.pick).ok and d.extend_line(41.5,-1,book).ok,"continue")
		var saved:=d.commit(book)
		expect(saved.ok,"continued")
		id=saved.id
		apply(f)
		compare(f.view,book.roads,"tail_"+str(k))
	var adjust:=Draft.new()
	expect(adjust.reopen(book,id).ok,"reopen curve")
	var gesture:=adjust.knots.duplicate(true)
	adjust.begin_drag()
	expect(adjust.set_height(1,3.7).ok,"temporary height")
	adjust.end_drag(false)
	expect(adjust.knots==gesture,"cancel drag")
	expect(adjust.set_height(1,3.4).ok and adjust.commit(book).ok,"move end height")
	apply(f)
	compare(f.view,book.roads,"move")
	expect(book.by_id.has(id) and book.roads.size()==4,"move kept roads")
	var after:=signature(f.view)
	for k in 3:
		expect(book.undo(),"undo")
		apply(f)
		compare(f.view,book.roads,"undo_"+str(k))
	for k in 3:
		expect(book.undo(true),"redo")
		apply(f)
		compare(f.view,book.roads,"redo_"+str(k))
	expect(after==signature(f.view),"redo identical")
	var encoded:=Guard.encode(book)
	expect(encoded.ok,"save "+str(encoded.get("code","")))
	if encoded.ok:
		var copy:=Book.new()
		expect(copy.load_json(encoded.text),"reopen")
		var g:=setup(copy)
		expect(signature(g.view)==after,"reopened identical")
		out.saved=encoded.text
		g.view.free()
	f.view.free()

func transaction()->void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var top:=add(b,Vector3(-48,10,0),Vector3(48,10,0),2)
	var f:=setup(b)
	var before:=signature(f.view)
	var original_probes:Dictionary=f.view._probes.duplicate()
	for key in ["supports","replay","upload",""]:
		var stage:=Stage.new()
		stage.prepare(b,f.delta,f.view,f.audit)
		var other:=add(stage.book,Vector3(-48,23,2),Vector3(48,23,2),2)
		stage.delta.apply(stage.book)
		var q:=Slice.new()
		q.stop=key
		if key=="replay":
			q.stop="supports"
			q.skip=stage.book.by_id[other].points.size()-1
		var candidate:Dictionary=stage.book.by_id[other]
		var pre=f.view.preview_supports(candidate)
		var expected:=[pre.items,pre.beams,pre.affected]
		var done:bool=await stage.build(candidate,f.view,q)
		expect(pre.complete and signature(f.view)==before and b.roads.size()==1,"detached "+key)
		if key!="":
			expect(not done and q.cancelled,"cancel "+key)
		else:
			expect(done and stage.install(b,f.delta,f.view,f.audit),"publish")
			expect(await stage.matches(f.view,q),"matches")
			var snap=f.view.support_snapshot()
			expect(snap.complete and [snap.items,snap.beams,snap.affected]==expected,"published supports")
			compare(f.view,b.roads,"installed")
			expect(f.view.stats.neighbors_reused==1 and f.view.stats.probes_replayed>0,"reuse tested against new deck")
			stage.rollback(b,f.delta,f.view,f.audit,false)
		stage.dispose()
		expect(f.view._probes==original_probes and f.view._recording==null,"restore probe ownership "+key)
		expect(b.roads.size()==1 and b.by_id.has(top) and before==signature(f.view) and f.view.supports_current(),"no residue")
		out.get_or_add("stage",[]).append({"key":key,"cancelled":q.cancelled,"calls":q.calls})
	var d:=Draft.new()
	expect(d.reopen(b,top).ok and d.move_point(1,Vector3(50,10.6,1)).ok and d.commit(b).ok,"edit after rollback")
	apply(f)
	compare(f.view,b.roads,"edit_after_rollback")
	f.view.free()

func siblings()->void:
	pair_case("new",0,0)
	pair_case("slope",0.85,0.08,39)
	for key in ["new","slope","third"]:
		var row:Dictionary=data[key]
		var copy:=Book.new()
		expect(copy.load_json(JSON.stringify(row.input,"",true,true)),"sibling input")
		var f:=setup(copy)
		expect(row.quads==uploaded(f) and row.beams==f.view.support_snapshot().beams,"sibling mesh "+key)
		var full:=signature(f.view)
		f.view.free()
		out.inputs[key]=row.input
		var hits:=[]
		for lane in row.lanes:
			if lane[3].code=="rail_intrusion":hits.append(serial(lane))
		out.get_or_add("branches",{})[key]={"signature":full,"issues":serial(row.issues),"lanes":row.lanes.size(),"hits":hits,"stats":row.stats}

func cap_case()->void:
	var roads:=[line("span",Vector3(0,6.4,0),Vector3(72,6.4,0),6,6),
		line("third",Vector3(27,0,5.5),Vector3(27,0,19.5),1,7)]
	var v:=Roads.new()
	v.rebuild(roads)
	var lower:=line("under",Vector3(21,0,-22),Vector3(21,0,22),1,2.5)
	var audit:=Audit.new()
	audit.rebuild(roads)
	var pre=v.preview_supports(lower)
	var report:=audit.check_affected(lower,pre)
	var prediction:=[pre.items,pre.beams,pre.affected]
	expect(pre.complete and not report.clear and report.issues.any(func(x):return x.upper_kind=="cap" and absf(x.gap-4.700223)<0.00001),"third cap")
	roads.append(lower)
	edit(v,roads,{"under":true},"third_cap")
	audit.update_local(roads,{"under":true})
	var actual=v.support_snapshot()
	expect(prediction==[actual.items,actual.beams,actual.affected],"cap parity")
	var check:=audit.check_affected(lower,actual)
	expect(check==report and check==audit.check_affected(lower,actual,5.0,false),"cap full and local")
	out.cap=serial(check.issues)
	roads.pop_back()
	edit(v,roads,{"under":true},"cap_restore")
	v.free()
