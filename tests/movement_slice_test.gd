extends SceneTree
## Logical regression. With -- --blueprint=<file> read an actual touch replay
## instead of creating fixtures. All operations stay in memory.
const Env = preload("res://core/lane_envelope.gd")
const Book = preload("res://core/blueprint.gd")
const Guard = preload("res://core/road_guard.gd")
const Delta = preload("res://core/network_delta.gd")
const Roads = preload("res://view/roads.gd")
const Draft = preload("res://core/road_draft.gd")
const Trace = preload("res://core/passage_trace.gd")
const Inspect = preload("res://core/inspect.gd")
const Passage = preload("res://core/custom_passage.gd")
const Terrain = preload("res://core/terrain_cache.gd")
const TYPES = ["car","bus","truck"]
var passed := 0
var failed := 0
var epoch := 0
var env := Env.new()
var full := Env.new()
var view := Roads.new()
var book := Book.new()
var delta := Delta.new()
var inspect := Inspect.new()
var report := {}
var checks := 0
var rejects := 0


func expect(ok: bool, label: String) -> void:
	if ok: passed += 1
	else:
		failed += 1
		push_error(label)


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		await _siblings(false)
		await _siblings(true)
		await _arrival()
		await _ports()
	elif args.size()==1 and args[0].begins_with("--blueprint="):
		var path := args[0].trim_prefix("--blueprint=")
		var valid := FileAccess.file_exists(path) and book.load_json(FileAccess.get_file_as_string(path))
		expect(valid,"load recorded input")
		if valid:
			await _sync("recorded",true)
			await _audit_pair("recorded")
	else:
		expect(false,"Use -- --blueprint=<absolute path>")
	env.cancel()
	view.free()
	print("movement_slice_test passed=",passed," failed=",failed," checks=",checks," rejects=",rejects)
	quit(int(failed>0))


func _pump(label: String, req: Dictionary) -> Dictionary:
	expect(not req.done and not req.ok and not req.verified,label+" pending")
	var r := req
	var times := []
	for i in 3000:
		if r.done: break
		if r.verified or r.ok or r.has("nearest") or r.has("issues"):
			expect(false,label+" leaked partial result")
			break
		await process_frame
		var start := Time.get_ticks_usec()
		r = env.advance(req.ticket,view,epoch,4000)
		times.append(Time.get_ticks_usec()-start)
	expect(r.done and r.ticket==req.ticket and r.code not in ["stale","pending"],label+" completed")
	expect(r==env.advance(req.ticket,view,epoch,0),label+" cached")
	print("SWEEP ",JSON.stringify({"label":label,"epoch":epoch,"us":times,"result":r},"",true,true))
	return r


func _sync(label: String, reset := false, force := false) -> void:
	epoch += 1
	var dirty := delta.apply(book,reset)
	var cfg: Dictionary=book.data.get("passage",{})
	if reset:
		view.rebuild(book.roads)
		report=inspect.rebuild(book.roads,cfg)
	else:
		view.update_local(book.roads,dirty)
		report=inspect.update_local(book.roads,dirty,cfg)
	expect(report==Inspect.analyze(book.roads,cfg),label+" local inspection")
	var reply := await _pump(label+" index",env.begin_refresh(view,epoch,reset or force))
	expect(reply.ok and reply.code=="indexed" and not reply.verified and env.current(view),label+" uploaded")
	expect(env.stats.partial==(not reset and not force),label+" incremental/full")
	expect(full.refresh(view,true) and env._grid==full._grid,label+" same cells as full")


func _check(label: String, id: String, n: int, model: String, code := "clear") -> Dictionary:
	var blocked := {}
	for k in book.data.get("passage",{}).get("blocked",[]): blocked[k]=true
	var req := env.begin_lane(view,epoch,id,n,model,0.0,1.0,blocked) if n>0 else env.begin_branch(view,epoch,id,model,blocked)
	var r := await _pump("%s %s %s %s" % [label,id,n,model],req)
	var sync := full.lane(id,n,model,0.0,1.0,blocked) if n>0 else full.branch(id,model,blocked)
	var compare := r.duplicate(true)
	for key in ["done","ticket","phase","active_us","elapsed_us"]: compare.erase(key)
	sync.erase("elapsed_us")
	expect(sync==compare,label+" sliced vs full")
	expect(r.code==code and r.verified and r.ok==(code=="clear"),label+" "+id+" "+model+" "+r.code)
	checks += 1
	return r


func _audit_pair(label: String) -> Array:
	var ids := []
	var host := ""
	var directions := []
	for rd in book.roads:
		if rd.get("source","")=="" or rd.get("target","")!="" or rd.lanes!=1: continue
		if host.is_empty(): host=rd.source
		expect(host==rd.source,label+" common host")
		ids.append(rd.id)
	expect(book.data.kind=="empty" and ids.size()==2 and book.by_id.has(host),label+" two free exits")
	if ids.size()!=2 or not book.by_id.has(host): return []
	expect(report.issues.is_empty(),label+" conflicts "+str(report.issues))
	var lanes := []
	for id in ids:
		var rd: Dictionary=book.by_id[id]
		var cuts: Array=rd.get("mouths",[])
		expect(cuts.size()==1 and cuts[0].host==host and cuts[0].start,label+" measured cut")
		if cuts.size()==1: directions.append(cuts[0].side)
		lanes.append(rd.source_lane)
		for model in TYPES:
			var r := await _check(label,id,0,model)
			if not r.ok: continue
			expect(r.path.size()==2 and r.path[0].id==host and r.path[0].lane==rd.source_lane and
				r.path[0].from_t==0 and r.path[0].to_t==rd.source_t and r.path[1].id==id and
				r.path[1].lane==1 and r.path[1].from_t==0 and r.path[1].to_t==1,label+" binding and station")
			expect(r.joints.size()==1 and r.joints[0].code=="" and r.joints[0].gap<=Trace.JOIN_EPS
				and r.joints[0].dot>=Trace.MIN_DOT,label+" measured seam")
			await _check(label+" through",host,rd.source_lane,model)
	expect(abs(lanes[0]-lanes[1])==1 and -1 in directions and 1 in directions,label+" adjacent left/right")
	return ids


func _save(d: Draft) -> String:
	var snap := book.data.duplicate(true)
	var history := book.past.size()
	var p := d.preview(book)
	expect(p.ok and book.data==snap,"preview "+p.get("code",""))
	if not p.ok: return ""
	var r := d.commit(book)
	expect(r.ok and r.points==p.points and book.past.size()==history+1,"commit exactly once")
	return r.get("id","")


func _line(a: Vector3, b: Vector3, lanes := 1) -> String:
	var d := Draft.new()
	d.lanes=lanes
	expect(d.add_point(a).ok and d.add_point(b,"line").ok,"draw")
	return _save(d)


func _siblings(curved: bool) -> void:
	var label := "skew" if curved else "level"
	book=Book.new()
	book.data=Book.fresh("empty")
	var u:=Vector3.RIGHT.rotated(Vector3.UP,0.85 if curved else 0.0)
	var p:=Vector3(15,3,-21)
	var host: String
	if curved:
		var d:=Draft.new()
		d.lanes=2
		expect(d.add_point(p-u*100).ok and d.set_handle(0,Vector2(u.x,u.z)*10).ok and d.add_arc(365,39,6).ok,"curved host")
		host=_save(d)
	else:
		host=_line(p-u*100,p+u*140,2)
	await _sync(label+" host",true)
	for side in ([1,-1] if curved else [-1,1]):
		var number:=1 if side<0 else 2
		var t:=0.39+(0.08/240.0 if curved and side>0 else 0.0)
		var d:=Draft.new()
		var pick:={"id":host,"t":t,"lane":number}
		expect(d.add_point(Book.frame(book.by_id[host],t,number).p).ok and d.bind_end(book,true,pick).ok,"bind")
		expect(d.add_arc(68 if side<0 else 75,side*(87 if side<0 else 93)).ok,"arc")
		if _save(d).is_empty(): return
		await _sync(label+" draw")
	var ids := await _audit_pair(label)
	if ids.size()!=2: return
	var encoded := Guard.encode(book)
	expect(encoded.ok,"encode")
	if not encoded.ok: return
	if not curved:
		await _fences(ids,host)
		var rd: Dictionary=book.by_id[ids.back()]
		var center: Vector3=rd.points[3]+Vector3.UP*1.35
		var right: Vector3=(rd.points[4]-rd.points[2]).cross(Vector3.UP).normalized()
		var third :=_line(center-right*31,center+right*31)
		await _sync("intruder")
		expect(not report.issues.is_empty(),"intruder conflict")
		for model in TYPES:
			var r := await _check("intruder",rd.id,0,model,"rail_intrusion")
			expect(r.get("issues",[]).any(func(x): return x.owner==third),"intruder owner")
		expect(book.undo(),"undo intruder")
		await _sync("recovered")
		await _check("recovered",rd.id,0,"bus")
		expect(book.undo(),"undo branch")
		await _sync("undo")
		expect(not env.branch(rd.id).verified,"removed branch")
		expect(book.undo(true),"redo branch")
		await _sync("redo")
		await _check("redo",rd.id,0,"bus")
	book=Book.new()
	expect(book.load_json(encoded.text),"reload")
	await _sync(label+" reload",true)
	await _audit_pair(label+" reload")


func _reject(r: Dictionary, code: String, label: String) -> void:
	expect(r.done and not r.ok and not r.verified and r.code==code,label+" "+r.code)
	print("REJECT ",label," ",r.code)
	rejects += 1


func _fences(ids: Array, host: String) -> void:
	var blocked:={}
	var r:=env.begin_branch(view,epoch,ids[0],"bus",blocked)
	expect(not env.advance(r.ticket,view,epoch,1).done,"suspended branch")
	blocked[host]=true
	_reject(env.advance(r.ticket,view,epoch),"stale","changed access")
	r=env.begin_branch(view,epoch,ids[0],"truck",blocked)
	_reject(await _pump("forbidden",r),"road_closed","blocked host")
	r=env.begin_branch(view,epoch,ids[1])
	_reject(env.advance(r.ticket,view,epoch+1),"stale","document replaced")
	r=env.begin_branch(view,epoch,ids[0])
	var other:=env.begin_lane(view,epoch,host,2)
	_reject(env.advance(r.ticket,view,epoch),"stale","switched to lane")
	_reject(env.cancel(other.ticket),"cancelled","cancel active")
	_reject(env.advance(other.ticket,view,epoch),"stale","late result")
	r=env.begin_branch(view,epoch,ids[1])
	expect(not env.advance(r.ticket,view,epoch,1).done,"suspended edit")
	book.by_id[host].kinds["2"]="closed"
	_reject(env.advance(r.ticket,view,epoch),"stale","host lane edited")
	book.by_id[host].kinds.erase("2")
	var drain:=env.begin_refresh(view,epoch,true)
	expect(not env.advance(drain.ticket,view,epoch,1).done and not env.current(view),"no partial index")
	_reject(env.cancel(drain.ticket),"cancelled","cancel removal")
	_reject(env.begin_branch(view,epoch,ids[0]),"stale_rails","partial unusable")
	var recovered:=await _pump("restart",env.begin_refresh(view,epoch))
	expect(recovered.ok and not recovered.stats.partial and full._grid==env._grid,"cancel recovery")


func _arrival() -> void:
	book=Book.new()
	book.data=Book.fresh("empty")
	var host:=_line(Vector3(-133,4,17),Vector3(105,4,17),2)
	await _sync("arrival host",true)
	var t:=0.59
	var f:=Book.frame(book.by_id[host],t,2)
	var d:=Draft.new()
	d.mouth_v=2
	var start: Vector3=f.p-f.d*122+f.d.cross(Vector3.UP)*99
	expect(d.add_point(start).ok and d.add_point(f.p,"smooth").ok,"arrival curve")
	expect(d.bind_end(book,false,{"id":host,"lane":2,"t":t}).ok,"arrival bind")
	var id:=_save(d)
	if id.is_empty(): return
	await _sync("arrival")
	expect(report.issues.is_empty(),"arrival sane "+str(report.issues))
	for model in TYPES:
		var r := await _check("arrival",id,0,model)
		expect(r.ok and r.path[0].id==id and r.path[1].id==host and r.path[1].from_t==t
			and r.path[1].lane==2 and r.joints[0].gap<=Trace.JOIN_EPS,"arrival direction")


func _ports() -> void:
	book=Book.new()
	book.data=Book.fresh("empty")
	var a:=_line(Vector3(-140,2,6),Vector3(150,2,6),2)
	var b:=_line(Vector3(150,2,-6),Vector3(-140,2,-6),2)
	var terrain:=Terrain.new()
	view.terrain=terrain
	await _sync("ports",true)
	var cfg:={"ports":[{"id":"near","entry":a,"exit":b},{"id":"far","entry":b,"exit":a}]}
	var passage:=Passage.new()
	var found:=passage.rebuild(book.roads,cfg)
	expect(found.reachable==2 and found.required==2,"manual pair")
	var reader:=Trace.new()
	reader.bind(book.by_id,found,cfg,passage._resolved)
	var key:="near>far"
	expect(reader.trace(key).ok,"manual through path")
	for model in TYPES:
		var r:=await _pump("bound "+model,env.begin_movement(view,epoch,reader,key,model))
		var sync:=full.movement(reader,key,model)
		expect(r.ok and r.verified and r.nearest==sync.nearest and r.spans==sync.spans,"movement parity")
		checks+=1
	var old:=env.begin_movement(view,epoch,reader,key)
	expect(not env.advance(old.ticket,view,epoch,1).done,"movement suspended")
	reader.bind(book.by_id,found,cfg,passage._resolved)
	_reject(env.advance(old.ticket,view,epoch),"stale","reader rebound")
	var old_lane:=env.begin_lane(view,epoch,a,1)
	terrain.invalidate(Rect2(-20,-20,40,40))
	_reject(env.advance(old_lane.ticket,view,epoch),"stale","terrain")
	_reject(env.begin_refresh(view,epoch),"stale_rails","unrebuilt terrain")

