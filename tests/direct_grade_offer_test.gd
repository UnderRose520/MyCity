extends SceneTree
const Book = preload("res://core/blueprint.gd")
const Net = preload("res://core/network_delta.gd")
const View = preload("res://view/roads.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Guard = preload("res://core/road_guard.gd")
const Tool = preload("res://core/direction_refit.gd")
var mode
var records
var tool=Tool.new()
var b
var net
var view
var audit
var failed=0
var checks=0
var calls
var cases=[]
var name_tag=""
var starts={}
var ends={}
var opts={}
var phase=""
var verified_midpoint

func check(ok,what):
	checks+=1
	if not ok:
		failed+=1
		print("FAIL ",name_tag," ",what)

func v(p):
	return Vector3(p[0],p[1],p[2])

func free_end(p):
	return {"id":"","t":0.0,"lane":0,"x":p.x,"y":p.y,"z":p.z}

func transform(p):
	if opts.get("mirror",false): p.x=-p.x
	if opts.get("swap",false): p.y=9-p.y
	p.y*=opts.get("vertical_scale",1.0)
	return p.rotated(Vector3.UP,opts.get("rotation",0.0))+opts.get("shift",Vector3.ZERO)

func reset(config):
	opts=config
	b=Book.new()
	b.data=Book.fresh("empty")
	for id in ["C1","C3"]:
		var a=starts[id]
		var z=ends[id]
		var offset=(z-a).cross(Vector3.UP).normalized()*Book.Center.offset({"lanes":2},2)
		a=transform(a-offset)
		z=transform(z-offset)
		if config.has("short"):
			if id=="C1":a=a.lerp(z,config.short)
			else:z=z.lerp(a,config.short)
		b.checkpoint()
		var actual=b.add_link({"a":free_end(a),"b":free_end(z),"bend":opts.get("bend",0.0),"lift":opts.get("lift",0.0),"lanes":2})
		b.generate()
		b.add_link(b.parallel_spec(b.by_id[actual],12.2 if config.get("mirror",false) else -12.2,true))
		b.generate()
	if config.get("crossing",false):
		# The extra road crosses the middle of the previously verified
		# connection. A grade estimate must not bypass the clearance check.
		var delta=Vector3.RIGHT*30
		b.add_link({"a":free_end(verified_midpoint-delta),"b":free_end(verified_midpoint+delta),"bend":0.0,"lift":0.0,"lanes":1})
		b.generate()
	net=Net.new()
	net.apply(b)
	view=View.new()
	view.rebuild(b.roads)
	audit=Audit.new()
	audit.rebuild(b.roads)

func pick(p):
	var t=p.t
	if opts.has("short"):
		t=(t-opts.short)/(1-opts.short) if p.id=="C1" else t/(1-opts.short)
	return {"id":p.id,"lane":3-int(p.lane) if opts.get("mirror",false) else int(p.lane),"t":t,"lane_frame":1}

func log_us(t,label):
	calls.store_csv_line([name_tag,phase,label,str(Time.get_ticks_usec()-t)])

func drive(r):
	if not r.ok:return r
	for i in 5000:
		var t=Time.get_ticks_usec()
		r=tool.advance(r.ticket,b,4000)
		log_us(t,r.get("phase_name","advance"))
		if r.get("done",true):return r
	check(false,"timeout")
	return {}

func save_result(r):
	var row={}
	for k in ["ok","code","ticket","pos","plan","actual","tried","total_tried","remaining","moves","probes","excluded","original","zh","en","retry_status","exhausted","failures","required"]:
		if r.has(k):row[k]=r[k]
	if not r.get("candidates",[]).is_empty():
		var c=r.candidates[0]
		row.candidate={"grade":c.preview.max_grade,"plan":c.plan,"points":c.road.points,"spec":c.preview.spec,"clearance":c.clearance,"supports":c.snapshot.complete}
	return row

func start_request(req):
	var a=pick(req.a)
	var z=pick(req.b)
	var cfg=req.opts.duplicate(true)
	cfg.merge(opts.get("cfg",{}),true)
	var t=Time.get_ticks_usec()
	var r=tool.connect_lanes(b,audit,view,a,z,cfg)
	log_us(t,"connect")
	return drive(r)

func state():
	return [b.data,b.roads,b.past,b.future].duplicate(true)

func confirm(r):
	phase="confirm"
	var c=r.candidates[0]
	check(c.verified and c.selectable and c.clearance.clear and c.snapshot.complete and c.clearance.supports_verified and c.road.mouths.size()==2,"verified")
	var n=b.past.size()
	var was=b.data.duplicate(true)
	var t=Time.get_ticks_usec()
	var step=tool.begin_commit(r.ticket,b,net,c)
	log_us(t,"begin")
	for i in 5000:
		if not step.ok or step.get("done",false):break
		var pub=step.can_publish
		t=Time.get_ticks_usec()
		step=tool.publish(step.ticket,b) if pub else tool.advance_commit(step.ticket,b)
		log_us(t,"publish" if pub else step.get("phase","advance"))
	print(name_tag," commit ",step.get("code",step.ok))
	check(step.ok and step.get("done",false),"commit")
	if not step.ok:return
	check(step.actual.complete and step.clearance==c.clearance and b.past.size()==n+1,"post")
	cases[-1].post={"clearance":step.clearance,"complete":step.actual.complete,"history":b.past.size()}
	var disk=Guard.encode(b)
	check(disk.ok,"guard")
	var now=b.data.duplicate(true)
	var rebuilt=Book.new()
	Book.Lang.code="en"
	if disk.ok:
		var path="user://"+name_tag+".json"
		var f=FileAccess.open(path,FileAccess.WRITE)
		f.store_string(disk.text)
		f.close()
		check(rebuilt.load_json(FileAccess.get_file_as_string(path)),"load")
		rebuilt.generate()
		check(Guard.encode(rebuilt).ok and rebuilt.roads[-1].points==c.road.points and rebuilt.roads[-1].path_tangents==c.road.path_tangents,"cross-language reload")
	Book.Lang.code="zh"
	check(b.undo() and b.data==was,"undo")
	net.apply(b)
	check(b.undo(true) and b.data==now,"redo")
	net.apply(b)
	check(Guard.encode(b).ok,"redo guard")
	view.rebuild(b.roads)
	audit.rebuild(b.roads)

func run_case(label,i,commit=false):
	name_tag=label
	var attempts=records[i].attempts
	var req=attempts[0].request
	var original=state()
	var data={"name":label,"options":opts,"hosts":b.data.duplicate(true),"request":req}
	cases.append(data)
	phase="origin"
	var r=start_request(req)
	data.origin=save_result(r)
	print(label," orig ",r.get("code","pass")," ",r.get("actual")," probes=",r.get("probes")," remaining=",r.get("remaining")," moves=",r.get("moves",[]).map(func(m):return m.shift))
	check(state()==original,"unchanged")
	if label=="blocked":
		check(not r.ok and r.get("code")=="lane" and r.get("moves",[]).is_empty(),"closed")
		return
	if label=="budget":
		check(not r.ok and r.get("exhausted",false) and r.moves.is_empty(),"budget")
		return
	check(r.get("code")=="grade_limit","original grade")
	if r.get("code")!="grade_limit":return
	check(r.probes<=12 and r.remaining>0,"bounded proposal work")
	if opts.is_empty():
		data.errors=[]
		for j in 2:
			var p=req.a if j==0 else req.b
			data.errors.append(b.anchor(p).p.distance_to(Vector3(p.x,p.y,p.z)))
		check(data.errors.max()<0.001 and absf(r.actual-attempts[0].expected)<0.0001,"Match frozen input")
		print("drift m ",data.errors," expected ",attempts[0].expected)
	if label=="short":
		check(r.get("moves",[]).is_empty() or mode=="base","no room")
		return
	if r.get("moves",[]).is_empty():
		check(false,"no offer")
		return
	if mode=="work":
		for item in r.moves:
			check(item.get("requires_confirmation",false) and item.estimated_grade<=item.grade_limit and item.grade_limit<=10.0,"Estimated only within budget")
			for j in 2:
				check(item.before[j].id==item.after[j].id and item.before[j].lane==item.after[j].lane,"Same lane")
			check(item.shift.x<=0.0 and item.shift.y>=0.0,"Preserve forward direction")
		var first=r.moves[0]
		check(first.snap_radius==preload("res://core/repeat_snap.gd").SNAP and first.far_move==(maxf(absf(first.shift.x),absf(first.shift.y))>first.snap_radius),"Move range explicit")
		if label=="mild":check(not first.far_move and r.actual<10.5,"Small correction stays local")
		elif opts.is_empty():check(first.far_move,"Original pair needs a longer run")
	var m=r.moves[0]
	check(not m.selectable and not m.verified and tool.begin_commit(r.ticket,b,net,m).get("code")=="unchecked","pending")
	for side in ["source","target"]:
		var filtered=tool.suggest_move(r.ticket,b,side)
		for item in filtered.get("moves",[]):
			var locked=1 if side=="source" else 0
			check(item.index==r.moves[item.index].index and item.after[locked].t==item.before[locked].t and item.shift[locked]==0,"filter")
	phase="accept"
	var t=Time.get_ticks_usec()
	var q=tool.accept_move(r.ticket,b,m.index)
	log_us(t,"accept")
	check(q.ok and q.ticket!=r.ticket and tool.accept_move(r.ticket,b,m.index).get("code")=="stale","ticket")
	var result=drive(q)
	data.accepted=save_result(result)
	print(label," retry ",result.get("code","pass")," ",result.candidates[0].preview.max_grade if result.ok else result.get("actual")," total=",result.get("total_tried"))
	check(original==state(),"pending history")
	if label=="crossing":
		check(not result.ok and result.get("code") in ["intersection","clearance"] and result.get("candidates",[]).is_empty(),"New obstacle prevents acceptance")
		check(tool.begin_commit(result.ticket,b,net,m).get("code")=="unchecked" and original==state(),"Conflict cannot publish")
		return
	if mode=="base" and opts.is_empty():check(absf(result.get("actual",0.0)-attempts[1].expected)<0.0001,"Reproduced ineffective offer")
	if mode=="base" and opts.is_empty():
		check(not result.ok and result.code=="grade_limit","old failure")
		phase="manual"
		result=start_request(attempts[-1].request)
		data.manual=save_result(result)
		print(label," manual ",result.candidates[0].preview.max_grade if result.ok else result.get("code"))
	if mode=="work" or opts.is_empty():check(result.ok,"first or manual")
	if result.ok:
		var c=result.candidates[0]
		check(c.verified and c.selectable and c.snapshot.complete and c.clearance.clear and c.clearance.supports_verified,"Rechecked")
		if mode=="work":
			check(c.preview.max_grade<=m.grade_limit+0.0001 and result.total_tried<=10,"Slope and budget")
			if label=="fixed":check(c.plan.radius==opts.cfg.radius and m.requested_radius==opts.cfg.radius,"Requested radius kept")
			if label=="strict":check(c.preview.max_grade<=opts.cfg.max_grade and m.grade_limit==opts.cfg.max_grade,"Use requested grade limit")
			check(c.road.points[0].distance_to(m.after[0].pos)<0.001 and c.road.points[-1].distance_to(m.after[1].pos)<0.001,"Actual endpoints")
		if label=="first":verified_midpoint=c.road.points[c.road.points.size()>>1]
		if commit:confirm(result)

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var args=OS.get_cmdline_user_args()
	mode="base" if "--before" in args else "work"
	calls=FileAccess.open("user://calls.csv",FileAccess.WRITE)
	calls.store_line("case,phase,call,us")
	var fixture=JSON.parse_string(FileAccess.get_file_as_string("res://tests/fixtures/direct_grade.json"))
	records=fixture.records
	for id in fixture.starts:starts[id]=v(fixture.starts[id])
	for id in fixture.ends:ends[id]=v(fixture.ends[id])
	reset({})
	run_case("first",0,true)
	run_case("second",1,true)
	view.free()
	if mode=="work":
		for entry in [["mirror",{"mirror":true}],["transformed",{"rotation":0.61,"shift":Vector3(370,0,-128)}],
				["swap",{"swap":true}],["curve",{"bend":1.0}],["short",{"short":0.24}],
				["crossing",{"crossing":true}],["mild",{"vertical_scale":0.83,"cfg":{"radius":22.0}}],
				["fixed",{"cfg":{"radius":22.0}}],["strict",{"cfg":{"max_grade":9.0}}],
				["blocked",{"cfg":{"blocked":{"C1":true}}}],["budget",{"cfg":{"budget":1}}]]:
			reset(entry[1])
			run_case(entry[0],0)
			view.free()
	tool.release()
	var raw=FileAccess.open("user://cases.bin",FileAccess.WRITE)
	raw.store_var(cases,false)
	raw.close()
	var json=FileAccess.open("user://cases.json",FileAccess.WRITE)
	json.store_string(JSON.stringify(cases,"",true,true))
	json.close()
	calls.close()
	print("direct_grade_offer_test passed=",checks-failed," failed=",failed)
	quit(1 if failed else 0)
