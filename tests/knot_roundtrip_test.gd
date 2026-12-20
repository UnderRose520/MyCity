extends "res://tests/ramp_supports_test.gd"
const Session=preload("res://core/direction_refit.gd")
const Path=preload("res://core/road_path.gd")
const Stage=preload("res://core/ramp_commit_stage.gd")
const Supports=preload("res://core/ramp_supports.gd")
const Clearance=preload("res://core/ramp_clearance.gd")
const Lang=preload("res://core/i18n.gd")
const PREFIX="zh_640_0_initial_"
var root_input:String
var baseline:bool
var log_data:={"calls":[],"cycles":[]}
var camera:=Camera3D.new()
var started:int

func read_text(name:String) -> String:
	return FileAccess.get_file_as_string(root_input.path_join(name)).strip_edges()

func bits(x:float) -> String:
	var b:=PackedByteArray()
	b.resize(8)
	b.encode_double(0,x)
	return b.hex_encode()

func measure(op:String,t:int,r:Dictionary) -> void:
	var now:=Time.get_ticks_usec()
	log_data.calls.append([op,r.get("phase",r.get("phase_name","")),now-t,now-started])

func rebuilt(data:Dictionary) -> Book:
	var b:=Book.new()
	b.data=data.duplicate(true)
	b.generate()
	return b

func read_capture() -> Dictionary:
	var f:=FileAccess.open(root_input.path_join(PREFIX+"exact.bin"),FileAccess.READ)
	var e:Dictionary=f.get_var(false)
	f.close()
	var report:Dictionary=JSON.parse_string(read_text("report.json"))
	var diag:Dictionary=JSON.parse_string(read_text(PREFIX+"diagnosis.json"))
	var steps:Array=report.steps.slice(0,19)
	var events:Array=report.events.slice(0,46)
	expect(steps.all(func(v):return v[1]=="blank") and steps[-1][2]=="ok" and report.steps[19][1]=="manual","initial 19 actions")
	expect(events.all(func(v):return v[1]=="cache") and events[-1][3]=="up" and report.events[46][1]=="manual","46 original events before retry")
	expect(report.trials[0][2].result.slice(0,4)==e.request.result.slice(0,4) and int(report.trials[0][2].result[4])==e.request.result[4] and e.request.result[1]=="cache" and not e.request.tampered and e.request.capture_count==1,"initial failure")
	expect(JSON.stringify(e.data,"  ",true,true)==read_text(PREFIX+"stage.json"),"raw stage matches")
	expect(JSON.stringify(e.decoded,"  ",true,true)==read_text(PREFIX+"decoded.json"),"raw decode matches")
	var decoded:=Book.new()
	expect(decoded.load_json(read_text(PREFIX+"stage.json")) and decoded.data==e.decoded,"full precision roundtrip")
	var original:=rebuilt(e.data)
	var restored:=rebuilt(e.decoded)
	var a:Dictionary=e.data.extra[-1]
	var b:Dictionary=e.decoded.extra[-1]
	var historic:={"spec":a==e.spec,"roads":original.roads==e.roads,
		"preview":e.preview_road==e.roads[-1],"reload":restored.roads==e.rebuilt}
	print("capture source parity ",JSON.stringify(historic))
	log_data.capture_source_parity=historic
	expect(a.id==e.spec.id and e.preview_road.id==e.spec.id and e.rebuilt[-1].id==e.spec.id,
		"captured candidate identity")
	var raw:=Guard.encode(original)
	expect(not raw.ok and raw.code=="cache" and raw.id==a.id and not raw.has("text"),"strict raw failure")
	var diff:=[]
	var one_x:Dictionary=e.data.duplicate(true)
	one_x.extra[-1].a.x=b.a.x
	expect(a.a.x!=b.a.x and rebuilt(one_x).roads==original.roads,"bound fallback x has no effect")
	for i in a.path.knots.size():
		for k in a.path.knots[i]:
			var x=a.path.knots[i][k]
			var y=b.path.knots[i][k]
			if x==y:continue
			var one:Dictionary=e.data.duplicate(true)
			one.extra[-1].path.knots[i][k]=y
			var back:Dictionary=e.decoded.duplicate(true)
			back.extra[-1].path.knots[i][k]=x
			var changed:bool=rebuilt(one).roads!=original.roads
			var repaired:bool=rebuilt(back).roads==original.roads
			diff.append([i,k,x,y,bits(x),bits(y),changed,repaired])
			expect(changed==(k=="turn") and repaired==changed,"single field "+str(k))
	var turn:float=a.path.knots[-1].turn
	var round_turn:float=b.path.knots[-1].turn
	expect(bits(turn)==diag.fields[-1].live_le and bits(round_turn)==diag.fields[-1].decoded_le and turn!=round_turn,"binary turn exact")
	for side in ["a","b"]:
		expect(bits(a[side].t)==bits(b[side].t) and bits(a[side].t)==bits(e.request.request[side].t),"unchanged station "+side)
	var pre_mouth:=changes(e.path[0].tangents,e.path[1].tangents)
	expect(Path.solve(a,original).tangents==e.path[0].tangents and Path.solve(b,restored).tangents==e.path[1].tangents,"before mouth")
	log_data.pre_mouth=pre_mouth
	var tangents:=changes(e.roads[-1].path_tangents,e.rebuilt[-1].path_tangents)
	expect(tangents.size()==1 and tangents[0][0]==85 and e.roads[-1].points==e.rebuilt[-1].points,"tangent only")
	print("capture ",JSON.stringify([diff,tangents],"",true,true))
	log_data.capture={"steps":steps,"events":events,"request":e.request,"raw":a,"decoded":b,"changes":diff,"tangents":tangents,"guard":raw}
	return e

func changes(a:PackedVector3Array,b:PackedVector3Array) -> Array:
	var out:=[]
	expect(a.size()==b.size(),"same sample count")
	for i in mini(a.size(),b.size()):
		if a[i]!=b[i]:out.append([i,[a[i].x,a[i].y,a[i].z],[b[i].x,b[i].y,b[i].z],(b[i]-a[i]).length()])
	return out

func pose() -> Array:
	return [camera.transform,camera.size,camera.projection,camera.current]

func fork_checks(f: Dictionary) -> void:
	var stage:=Stage.new()
	stage.prepare(f.book,f.delta,f.view,f.audit)
	expect(not is_same(stage.book.data,f.book.data) and not is_same(stage.book.past,f.book.past)
		and not is_same(stage.book.future,f.book.future),"stage owns book snapshots")
	expect(not is_same(stage.delta._specs,f.delta._specs) and not is_same(stage.delta._committed,f.delta._committed),"delta maps forked")
	expect(not is_same(stage.audit._roads,f.audit._roads) and not is_same(stage.audit._grid,f.audit._grid),"clearance maps forked")
	expect(stage.audit._host_parts.is_empty() and stage.audit._host_hits.is_empty(),"request memos private")
	for field in ["_grid","_blocks","_nodes","_fork_ends","_building"]:
		var src:Dictionary=f.view.get(field)
		var dst:Dictionary=stage.view.get(field)
		expect(not is_same(src,dst),"view map "+field)
		for key in src:
			if src[key] is Dictionary or src[key] is Array:
				expect(dst.has(key) and not is_same(src[key],dst[key]),"view bucket "+field+" "+str(key))
	for field in ["_source","_occupied","_parts","_support_parts","_support_keys"]:
		expect(not is_same(f.view.get(field),stage.view.get(field)),"view state map "+field)
	expect(f.view._building.is_empty(),"live renderer has no active scratch build")
	var owners:={f.book.roads[0].id:true}
	var snap:=Supports.Snapshot.new(f.view,f.view.support_revision,f.view._support_keys,
		f.view._support_parts,f.view._support_changed,"","",owners)
	expect(not is_same(snap._owners,owners) and snap.complete,"support owner snapshot isolated")
	owners.clear()
	expect(snap._owners.size()==1 and snap.validate(f.book.roads[0],f.audit._roads,
		f.audit._indexed_keys,f.view.terrain,Supports.Snapshot.terrain_version(f.view.terrain)).is_empty(),
		"support proof keeps owner fence")
	stage.dispose()


func cancellation_case(book: Book,f: Dictionary,q: Dictionary) -> void:
	var original:=state(f)
	var retry:=Session.new()
	var req:=retry.connect_lanes(book,f.audit,f.view,q.a,q.b,q.opts)
	expect(req.ok,"cancellable preview starts")
	if req.ok:
		await process_frame
		var cancelled:=retry.cancel(req.ticket)
		expect(not cancelled.ok and cancelled.code=="cancelled" and state(f)==original,
			"cancelled preview leaves live graph untouched")
		expect(retry.advance(req.ticket,book).code=="stale" and state(f)==original,
			"retired preview ticket cannot publish")
	retry.release()


func rollback_case(book: Book,f: Dictionary,q: Dictionary,original: Dictionary) -> void:
	var copy:=Book.new()
	copy.data=original.network[0].duplicate(true)
	copy.past=original.network[1].duplicate(true)
	copy.future=original.network[2].duplicate(true)
	copy.generate()
	var g:=setup(copy)
	var start:=state(g)
	var retry:=Session.new()
	var req:=retry.connect_lanes(copy,g.audit,g.view,q.a,q.b,q.opts)
	var r:=req
	for i in 1200:
		if not req.ok or r.get("done",false):break
		await process_frame
		r=retry.advance(req.ticket,copy,4000)
	expect(r.ok and not r.candidates.is_empty(),"rollback fixture candidate")
	if not r.ok or r.candidates.is_empty():
		retry.release()
		g.view.free()
		return
	var candidate:Dictionary=r.candidates[0]
	var tx:=retry.begin_commit(req.ticket,copy,g.delta,candidate)
	var token:int=tx.get("ticket",-1)
	for i in 1400:
		if not tx.ok or tx.done or tx.can_publish:break
		await process_frame
		tx=retry.advance_commit(token,copy,4000)
	expect(tx.ok and tx.can_publish,"rollback transaction prepared")
	if tx.ok and tx.can_publish:
		tx=retry.publish(token,copy)
		expect(tx.ok and tx.state=="post" and copy.past.size()==start.network[1].size()+1,
			"rollback fixture published once")
		if tx.ok:
			# Emulate support invalidation after exchange. The adapter must restore
			# the previous object buckets and undo stack rather than expose half state.
			g.view.support_revision+=1
			var failed:=retry.advance_commit(token,copy,4000)
			expect(not failed.ok and failed.get("restored",false),"failed post audit restores transaction")
			var after:=state(g)
			var equality:={}
			for key in start:equality[key]=start[key]==after.get(key)
			print("rollback component parity ",JSON.stringify(equality))
			log_data.rollback={"restored":failed.get("restored",false),"components":equality}
			expect(state(g)==start,"failed post audit restores exact live state")
			expect(retry.publish(req.ticket,copy).code=="stale" and Guard.encode(copy).ok,
				"rolled back result cannot be republished or corrupt save")
	retry.release()
	g.view.free()

func replay(e:Dictionary) -> void:
	var book:=Book.new()
	book.data=Book.fresh("empty")
	book.checkpoint()
	for i in e.data.extra.size()-1:
		var host:Dictionary=e.data.extra[i]
		if not host.has("parallel"):book.checkpoint()
		expect(book.add_link(host)==host.id,"captured host")
	var f:=setup(book)
	var host_ids:=[]
	for road in book.roads:host_ids.append(road.id)
	var capture_ids:=[]
	for road in e.roads.slice(0,-1):capture_ids.append(road.id)
	print("starting host ids ",host_ids," captured ",capture_ids," history ",book.past.size()," request ",e.request.history)
	log_data.starting_network={"host_ids":host_ids,"capture_ids":capture_ids,
		"history":book.past.size(),"request_history":e.request.history,"old_geometry_match":book.roads==e.roads.slice(0,-1)}
	expect(book.roads.size()==capture_ids.size() and host_ids==capture_ids,"exact host road set")
	expect(book.past.size()==e.request.history[0],"captured history depth")
	var before:=state(f)
	fork_checks(f)
	await cancellation_case(book,f,e.request.request)
	var view_before:=pose()
	var tool:=Session.new()
	var q:Dictionary=e.request.request
	started=Time.get_ticks_usec()
	var r:=tool.connect_lanes(book,f.audit,f.view,q.a,q.b,q.opts)
	measure("request",started,r)
	expect(r.ok,"initial request")
	var pending:={}
	for i in 1000:
		if not r.ok and not r.has("done"):break
		await process_frame
		var t:=Time.get_ticks_usec()
		r=tool.advance(r.ticket,book,4000)
		measure("preview",t,r)
		if pending.is_empty() and not r.get("pending",{}).is_empty():pending=r.pending.road
		if r.get("done",true):break
	expect(r.ok and r.tried==1 and r.candidates.size()==1 and before==state(f),"only first option")
	if r.ok:
		var c:Dictionary=r.candidates[0]
		var spec:Dictionary=c.preview.spec
		var draft:Dictionary=c.draft._spec()
		var diag:Dictionary=JSON.parse_string(read_text(PREFIX+"diagnosis.json"))
		expect(c.plan==e.plan and c.road==pending and c.preview.points==pending.points and c.preview.tangents==pending.path_tangents,"same alignment, pending and verified")
		expect(c.verified and c.selectable and c.clearance.clear and c.snapshot.complete and c.clearance.supports_verified,"full preview")
		expect(spec.a==e.spec.a and spec.b==e.spec.b and c.road.points==e.preview_road.points,"host frames and trajectory unchanged")
		var tangent_diff:=changes(e.preview_road.path_tangents,c.road.path_tangents)
		var expected:Dictionary=e.spec.duplicate(true)
		if not baseline:expected.path.knots[-1].turn=e.decoded.extra[-1].path.knots[-1].turn
		expect(spec==expected and draft.path.knots[-1].turn==expected.path.knots[-1].turn,"only intended turn")
		var raw_draft:Dictionary=expected.duplicate(true)
		raw_draft.id="draft"
		# First interior arc uses derived horizontal coordinates at solve.
		raw_draft.path.knots[1].x=0.0
		raw_draft.path.knots[1].z=0.0
		expect(draft==raw_draft,"raw draft inputs")
		expect(JSON.parse_string(JSON.stringify(draft,"",true,true))==diag.draft,"draft cross-check")
		expect(c.road==(e.preview_road if baseline else e.rebuilt[-1]),"entire road matches expected rebuild")
		log_data.candidate={"plan":c.plan,"draft":draft,"spec":spec,"clearance":c.clearance,"tangent_diff":tangent_diff,"grade":c.preview.max_grade,"tried":r.tried}
		var evidence:=FileAccess.open("user://candidate.bin",FileAccess.WRITE)
		evidence.store_var({"draft":draft,"spec":spec,"road":c.road,"plan":c.plan,"snapshot":c.snapshot,"clearance":c.clearance},false)
		evidence.close()
		var t:=Time.get_ticks_usec()
		var tx:=tool.begin_commit(r.ticket,book,f.delta,c)
		measure("confirm",t,tx)
		var pub:=0
		expect(tx.ok and not Guard.encode(book).ok and Guard.encode(book).code=="busy","one confirmation lock")
		var blocked:=Guard.new(book)
		var guard_busy:=blocked.check()
		expect(guard_busy.code=="busy" and blocked.commit().code=="busy" and state(f)==before,
			"legacy guard cannot publish through the transaction lock")
		var language:=Lang.code
		Lang.code="zh"
		var busy_zh:=Guard.message(guard_busy)
		Lang.code="en"
		var busy_en:=Guard.message({"code":"busy"})
		Lang.code=language
		expect(busy_zh.contains("匝道") and busy_en.contains("transaction"),"transaction lock is bilingual")
		for i in 1500:
			if not tx.ok or tx.done:break
			await process_frame
			t=Time.get_ticks_usec()
			if tx.can_publish:
				pub+=1
				tx=tool.publish(tx.ticket,book)
				measure("publish",t,tx)
			else:
				tx=tool.advance_commit(tx.ticket,book,4000)
				measure("commit",t,tx)
		print("commit ",tx.ok," ",tx.get("code")," ",tx.get("cause")," publishes=",pub," history=",before.network[1].size(),"/",book.past.size()," pose=",pose()==view_before," diff=",tangent_diff)
		log_data.commit={"ok":tx.ok,"code":tx.get("code"),"id":tx.get("id"),"publishes":pub,"history":[before.network[1].size(),book.past.size()],"same_state":before==state(f),"same_camera":pose()==view_before,"same_draft":c.draft._spec()==draft}
		expect(pose()==view_before and not RepeatBusy(book),"camera and lock")
		if baseline:
			expect(not tx.ok and tx.code=="cache" and pub==0 and state(f)==before and c.draft._spec()==draft,"reproduce cache, no writes")
		else:
			expect(tx.ok and tx.done and pub==1 and book.by_id[tx.id]==c.road,"post complete")
			if tx.ok:
				await after_commit(f,tx,c,before)
				await rollback_case(book,f,e.request.request,before)
	tool.release()
	f.view.free()

func RepeatBusy(book) -> bool:
	return book.has_meta(&"ramp_commit")

func cycle(book:Book,label:String) -> Book:
	var encoded:=Guard.encode(book)
	expect(encoded.ok,"strict encode "+label)
	if not encoded.ok:return book
	var path:="user://"+label+".json"
	var file:=FileAccess.open(path,FileAccess.WRITE)
	file.store_string(encoded.text)
	file.close()
	var result:=Book.new()
	expect(result.load_json(FileAccess.get_file_as_string(path)),"read "+label)
	result.generate()
	expect(result.roads==book.roads and result.by_id==book.by_id,"all roads exact "+label)
	log_data.cycles.append([label,encoded.text.sha256_text()])
	return result


func after_commit(f:Dictionary,tx:Dictionary,c:Dictionary,before:Dictionary) -> void:
	var b:Book=f.book
	var id:String=tx.id
	var check:=Check.verify_rendered(b.by_id[id],f.view,f.audit,tx.snapshot,tx.clearance)
	var full:=Book.new()
	full.data=b.data.duplicate(true)
	full.generate()
	expect(full.roads==b.roads and full.by_id==b.by_id,"published delta equals full blueprint generation")
	var fullview:=Roads.new()
	fullview.terrain=Supports.Snapshot.probe(f.view.terrain)
	fullview.rebuild(full.roads)
	fullview._support_changed=f.view._support_changed.duplicate()
	var fullsnapshot=fullview.support_snapshot()
	expect(render_data(fullview)==render_data(f.view),"published local mesh and supports equal full renderer")
	var fullaudit:=Clearance.new()
	fullaudit.rebuild(full.roads,fullview.terrain)
	expect(fullaudit.check_affected(full.by_id[id],fullsnapshot)==tx.clearance,
		"published local clearance equals full clearance")
	fullview.free()
	expect(check.ok and tx.actual.complete and check.report==c.clearance,"post/rendered supports")
	expect(b.data.extra[-1]==c.preview.spec and b.past==before.network[1]+[before.network[0]] and b.future.is_empty(),"one independent history")
	var saved:=b.data.duplicate(true)
	var mesh:=render_data(f.view)
	expect(b.undo() and apply(f)=={id:true} and b.data==before.network[0] and render_data(f.view)==before.render,"undo")
	expect(b.undo(true) and apply(f)=={id:true} and b.data==saved and render_data(f.view)==mesh,"redo")
	var other:=b
	for i in 5:
		other=cycle(other,"initial_"+str(i))
		var d:=Draft.new()
		expect(d.reopen(other,id).ok and d.preview(other).tangents==c.road.path_tangents and d.preview(other).points==c.road.points,"reopened draft")
		expect(other.data.extra[-1].path.knots[-1].turn==saved.extra[-1].path.knots[-1].turn,"no turn drift")
	var local:=setup(other)
	expect(render_data(local.view)==mesh and local.audit.check_affected(other.by_id[id],local.view.support_snapshot()).clear,"reloaded scene")

	var guard:=Guard.new(other)
	var edit:=Draft.new()
	var prior:=state(local)
	expect(edit.reopen(other,id).ok and edit.set_height(1,0.15).ok,"reopen and adjust saved road")
	var candidate:=edit.preview(other)
	expect(candidate.ok and candidate.points!=c.road.points and state(local)==prior,"editable draft changes without publishing")
	var staged:=edit.commit(guard.stage)
	expect(staged.ok and guard.check().ok,"reopened edit passes guard preflight")
	var committed:=guard.commit()
	expect(committed.ok and other.data.extra[-1].id==id and other.past.size()==prior.network[1].size()+1,
		"reopened edit publishes one guarded history item")
	if committed.ok:
		var dirty:=apply(local)
		expect(dirty.has(id) and local.view.supports_current(),"edited geometry updates local caches")
		var again:=cycle(other,"reedit")
		var read:=Draft.new()
		expect(read.reopen(again,id).ok and read.preview(again).ok and again.by_id[id].points==other.by_id[id].points,
			"saved edit reopens for further changes")
		var undone:=other.undo()
		var undo_dirty:=apply(local) if undone else {}
		expect(undone and undo_dirty.has(id) and other.by_id[id]==c.road,"edit undo")
		var redone:=other.undo(true)
		var redo_dirty:=apply(local) if redone else {}
		var redo_points:PackedVector3Array=other.by_id.get(id,{}).get("points",PackedVector3Array())
		var redo_saved:=Guard.encode(other)
		var redo_equal:bool=redone and redo_dirty.has(id) and redo_points.size()==candidate.points.size() \
				and other.data.extra[-1]==staged.spec and redo_saved.ok
		var redo_diffs:=changes(candidate.points,redo_points)
		var reloaded_preview:=read.preview(again)
		print("edit redo parity ",JSON.stringify({"undone":undone,"redone":redone,
			"dirty":redo_dirty,"candidate_samples":candidate.points.size(),"stored_samples":redo_points.size(),
			"points_equal":redo_points==candidate.points,"diff_count":redo_diffs.size(),"first_diff":redo_diffs.slice(0,3),
			"reloaded_preview_equal":reloaded_preview.get("ok",false) and reloaded_preview.get("points",PackedVector3Array())==candidate.points,
			"spec_equal":other.data.extra[-1]==staged.spec}))
		expect(redo_equal,"edit redo and save")
		log_data.edit={"spec":staged.spec,"points":candidate.points,"history":other.past.size(),
			"redo":{"equal":redo_equal,"dirty":redo_dirty,"samples":redo_points.size(),
				"diff_count":redo_diffs.size(),"first_diff":redo_diffs.slice(0,3),
				"reloaded_preview_equal":reloaded_preview.get("ok",false) and reloaded_preview.get("points",PackedVector3Array())==candidate.points}}
	local.view.free()


func scalar_cases(e:Dictionary) -> void:
	var raw:float=e.spec.path.knots[-1].turn
	var legacy:=rebuilt(e.data)
	var prior:=legacy.data.duplicate(true)
	var read:=Draft.new()
	expect(read.reopen(legacy,e.spec.id).ok and read.knots[-1].turn==raw,"no migration on reopen")
	expect(read.preview(legacy).points==e.preview_road.points and legacy.data==prior,"legacy immutable")
	var old:Dictionary=e.data.duplicate(true)
	old.extra[-1].erase("mouth_v")
	var doc:=rebuilt(old)
	var unversioned:=Draft.new()
	expect(unversioned.reopen(doc,e.spec.id).ok and unversioned.mouth_v==0 and unversioned.knots[-1].turn==raw,"unversioned controls")
	var copier:=preload("res://core/repeat_road.gd").new()
	var f:=setup(legacy)
	var before_copy:=state(f)
	var blocker=preload("res://core/repeat_road.gd").new()
	var overlap=blocker.begin(legacy,f.audit,f.view,e.spec.id,Vector3.ZERO,0.0,Vector3.ZERO)
	var picked:Dictionary=blocker.choose(overlap.ticket,legacy,0,0) if overlap.ok else overlap
	var conflict:Dictionary=picked
	for i in 900:
		if not picked.ok or conflict.get("done",false):break
		await process_frame
		conflict=blocker.advance(picked.ticket,legacy,4000)
	print("overlap copy selection ",conflict.get("code")," verified=",conflict.get("verified",false))
	expect(not conflict.ok and conflict.code=="duplicate" and state(f)==before_copy,
		"overlapping copy conflict is rejected without writes")
	blocker.release()
	var copy:=copier.begin(legacy,f.audit,f.view,e.spec.id,Vector3(7,0,-11),37.2,Vector3(320,0,-94))
	expect(copy.ok and copy.draft.knots[-1].turn==e.decoded.extra[-1].path.knots[-1].turn and legacy.data==prior,"new copy only")
	copier.release()
	f.view.free()
	log_data.scalar=[]
	for sign_x in [1,-1]:
		for yaw in [0.0,0.5467]:
			var b:=Book.new()
			b.data=Book.fresh("empty")
			var d:=Draft.new()
			d.add_point(Vector3(37,8,-13))
			d.set_handle(0,Vector2.RIGHT.rotated(yaw)*20)
			d.add_arc(raw,sign_x*raw,9.0)
			d.extend_line(raw,10.0)
			d.add_arc(raw*2,-sign_x*raw,9.0)
			d.add_arc(raw,sign_x*raw,8.0)
			d.set_height(1,9.0,sign_x*1.23)
			d.set_height(2,10.0,-sign_x*0.61)
			expect(d.set_arc(3,raw*2,-sign_x*raw).ok and d.set_run(2,raw).ok,"editable scalars")
			var preview:=d.preview(b)
			expect(preview.ok and preview.arcs.size()==3,"reverse arcs")
			for k in d.knots:
				for key in ["radius","turn","run"]:
					if k.has(key):expect(k[key]==JSON.parse_string(JSON.stringify(k[key],"",true,true)),"stable "+key)
			var result:=d.commit(b)
			b.generate()
			expect(result.ok and b.roads[0].points==preview.points and b.roads[0].path_tangents==preview.tangents,"first solve parity")
			var disk:=cycle(b,"arcs_"+str(log_data.scalar.size()))
			var again:=Draft.new()
			expect(again.reopen(disk,result.id).ok and again.preview(disk).tangents==preview.tangents,"disk reverse")
			log_data.scalar.append({"spec":result.spec,"arcs":preview.arcs,"grade":preview.max_grade})
	var corner:=Draft.new()
	corner.add_point(Vector3.ZERO)
	corner.add_point(Vector3.RIGHT*100,"line")
	corner.add_point(Vector3.RIGHT*100+Vector3.BACK*100,"line")
	expect(corner.set_round(1,raw).ok and corner.preview().ok and corner.knots[1].round==Path.stable_station(raw),"round")


func negative_cases(e:Dictionary) -> void:
	var data:Dictionary=e.data.duplicate(true)
	data.extra.pop_back()
	data.serial-=1
	var b:=rebuilt(data)
	var f:=setup(b)
	var before:=state(f)
	var current:=pose()
	var q:Dictionary=e.request.request
	log_data.rejected=[]
	for reason in ["lane","grade_limit"]:
		var tool:=Session.new()
		var opts:Dictionary=q.opts.duplicate(true)
		if reason=="lane":opts.blocked={q.a.id:true}
		else:opts.max_grade=1.0
		var req:=tool.connect_lanes(b,f.audit,f.view,q.a,q.b,opts)
		var r:=req
		for i in 900:
			if not req.ok or r.get("done",false):break
			await process_frame
			r=tool.advance(req.ticket,b)
		print("reject ",reason," ",r.get("code")," ",r.get("cause"))
		expect(not r.ok and r.get("code")==reason and state(f)==before and pose()==current,"real refusal "+reason)
		log_data.rejected.append([reason,opts,r.get("code"),r.get("failures",[]),r.get("zh"),r.get("en")])
		tool.release()
	f.view.free()


func ordinary(b:Book,pairs:Array) -> void:
	var normal:=rebuilt(b.data)
	log_data.ordinary=[]
	for i in pairs.size():
		var pair:Array=pairs[i].duplicate(true)
		for p in pair:
			var pos:Vector3=normal.anchor(p).p
			p.merge({"x":pos.x,"y":pos.y,"z":pos.z})
		var spec:={"a":pair[0],"b":pair[1],"lanes":1,"bend":0.0,"lift":0.0}
		normal.checkpoint()
		var id:=normal.add_link(spec)
		normal.generate()
		var disk:=cycle(normal,"ordinary_"+str(i))
		var road:Dictionary=disk.by_id[id]
		expect(not road.has("path_tangents") and road.source_t==Path.stable_station(pair[0].t) and road.target_t==Path.stable_station(pair[1].t),"ordinary station")
		log_data.ordinary.append([pair,bits(road.source_t),bits(road.target_t)])
		normal=disk


func station_cases() -> void:
	var fractions:=[PackedByteArray([153,153,153,153,153,153,217,63]).decode_double(0),
		PackedByteArray([204,204,204,204,204,204,220,63]).decode_double(0)]
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var pairs:=[]
	for i in 2:
		var u:=Vector3.RIGHT.rotated(Vector3.UP,0.36*i)
		var v:=u.rotated(Vector3.UP,-PI/2)
		var pivot:=Vector3(400*i,0,0)
		var pair:=[]
		for j in 2:
			var dir:=u if j==0 else v
			var point:=pivot+dir*(-140 if j==0 else 140)
			var fraction:float=fractions[(i+j)%2]
			var x:=point-dir*100*fraction
			var id:=add(b,x,x+dir*100)
			pair.append({"id":id,"lane":1,"t":fraction})
		pairs.append(pair)
	ordinary(b,pairs)
	var f:=setup(b)
	var tool:=Session.new()
	log_data.fractions=[]
	for pair in pairs:
		var before:=state(f)
		var req:=tool.connect_lanes(b,f.audit,f.view,pair[0],pair[1],{"style":"direct"})
		var r:=req
		for i in 800:
			if not req.ok:break
			await process_frame
			r=tool.advance(req.ticket,b)
			if r.get("done",true):break
		print("fraction preview ",r.ok," ",r.get("code")," ",r.get("cause"))
		expect(r.ok and state(f)==before,"fraction road")
		if not r.ok:break
		var c:Dictionary=r.candidates[0]
		var tx:=tool.begin_commit(req.ticket,b,f.delta,c)
		for i in 1200:
			if not tx.ok or tx.done:break
			await process_frame
			tx=tool.publish(tx.ticket,b) if tx.can_publish else tool.advance_commit(tx.ticket,b)
		expect(tx.ok and tx.done and b.past.size()==before.network[1].size()+1,"fraction publish")
		if not tx.ok:break
		var disk:=cycle(b,"fraction_"+str(log_data.fractions.size()))
		var row:=[]
		for j in 2:
			var k:Dictionary=c.preview.spec.a if j==0 else c.preview.spec.b
			var saved:Dictionary=disk.data.extra[-1].a if j==0 else disk.data.extra[-1].b
			expect(k.t==Path.stable_station(pair[j].t) and saved.t==k.t and saved.id==pair[j].id,"binding fixed point")
			row.append([bits(pair[j].t),bits(k.t),bits(saved.t)])
		print("station bits ",row)
		log_data.fractions.append({"picks":pair,"spec":c.preview.spec,"bits":row,"report":c.clearance})
		expect(tool.begin_commit(req.ticket,b,f.delta,c).code=="stale","retired ticket")
	expect(log_data.fractions.size()==2,"continuous saves")
	tool.release()
	f.view.free()


func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	root_input=OS.get_cmdline_user_args()[0]
	baseline=OS.get_cmdline_user_args()[1]=="base"
	await process_frame
	root.add_child(camera)
	camera.position=Vector3(113,280,12)
	camera.rotation_degrees=Vector3(-80,33,0)
	camera.set_orthogonal(700,0.1,2000)
	camera.make_current()
	var e:=read_capture()
	await replay(e)
	if not baseline:
		scalar_cases(e)
		await negative_cases(e)
	await station_cases()
	camera.free()
	var file:=FileAccess.open("user://proof.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(log_data,"",true,true))
	file.close()
	print("knot_roundtrip_test baseline=",baseline," passed=",passed," failed=",failed)
	quit(int(failed>0))
