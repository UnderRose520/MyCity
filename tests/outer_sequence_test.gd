extends "res://tests/fly_touch_test.gd"
## Real touch only. Test inputs come from the current ports and lane frames.
## No map edits outside the visible controls. Independent read-only inspection.
const Witness=preload("res://core/passage_trace.gd")
const Guard=preload("res://core/road_guard.gd")
var plan=[]
var journal=[]
var states=[]
var root_time=0
var failure=""
var tilt=0.0
var skew=0.0
var passed_routes=[]
var docs=[]
var events_at=[]
var details=[]
var trace_differences=[]
var grade_offers=0

func flag(name,default):
	return args[args.find(name)+1] if name in args else default

func serial(x):
	if x is Vector3:return [x.x,x.y,x.z]
	if x is Vector2:return [x.x,x.y]
	if x is Dictionary:
		var result={}
		for k in x:result[str(k)]=serial(x[k])
		return result
	if x is PackedVector3Array or x is PackedVector2Array or x is Array:
		var a=[]
		for v in x:a.append(serial(v))
		return a
	if x is Object:return x.get_class()
	return x

func store_doc(name,data):
	var f=FileAccess.open(out_dir+name+".json",FileAccess.WRITE)
	f.store_string(JSON.stringify(serial(data),"",true,true))
	f.close()

func snap(label):
	var item={"stage":label,"key":key,"ms":Time.get_ticks_msec()-root_time,"step":steps.size(),"event":events_raw.size(),
		"routes":app.report.routes.duplicate(),"roads":app.book.roads.size(),"history":app.book.past.size(),
		"page":ui.page,"buttons":ui.buttons.keys(),"style":ramp.style,"caption":ramp._caption() if ramp.active else "",
		"note":ui.note.text if ui.note.visible else "","picks":ramp.points.duplicate(true),"ticket":s.ticket,"phase":s.phase,
		"focus":app.site.focus,"span":app.site.span,"yaw":app.site.yaw,"pitch":app.site.pitch}
	journal.append(item)
	return item

func report_now():
	var hist={}
	for a in steps:hist[a[2]]=hist.get(a[2],0)+1
	store_doc("report",{"args":args,"tag":tag,"status":failure,"passed":passed,"failed":failed,"minimum":str(minimum),
		"errors":errors,"screens":screens,"pages":measures,"records":records,"steps":steps,"events":events_raw,
		"trace_us":trace,"totals":totals,"times":timings,"actions":hist,"plan":plan,"journal":journal,"checks":states,
		"detail_ui":details,"verified_rights":passed_routes,"grade_offers":grade_offers,"live_trace_discrepancies":trace_differences,"elapsed_ms":Time.get_ticks_msec()-root_time})

func check(ok:bool,label:String):
	super.check(ok,label)
	if not ok and failure.is_empty():
		failure=label
		if out_dir!="":report_now()

func sample(stage,at,us):
	events_at.append([key,stage,at,us])

func verify_network(label,count):
	var cfg=app.book.data.get("passage",{})
	var full=app.Inspect.analyze(app.book.roads,cfg)
	var verifier=Witness.new()
	verifier.bind(app.book.by_id,full,cfg)
	var audit=verifier.audit_four()
	var checked={"label":label,"count":app.report.reachable,"full":full.reachable,"required":full.required,"routes":full.routes,
		"paths":full.paths,"ports":full.ports,"problems":full.problems,"issues":full.issues,"grade":full.grade,"clearance":full.clearance,
		"verified":audit.verified,"turns":audit.counts,"live_binding_revision":app.verifier.binding_revision,"live":{}}
	for rk in full.routes:
		var live=app.verifier.trace(rk)
		checked.live[rk]={"ok":live.ok,"turn":live.turn,"error":live.error}
		if not live.ok or live.turn!=audit.traces[rk].turn:
			trace_differences.append([label,rk,checked.live[rk]])
	states.append(checked)
	store_doc(label,{"audit":audit,"report":app.report,"full":full,"data":app.book.data})
	print(label," routes=",full.routes," verified=",audit.verified," counts=",audit.counts," problems=",full.problems," issues=",full.issues," live_diff=",trace_differences.size())
	check(full.routes==app.report.routes and full.paths==app.report.paths and full.ports==app.report.ports,"Local and full report agree "+label)
	check(app.report.reachable==count and full.required==12 and full.ports.size()==4 and full.reachable==count,"Reachable count "+label)
	check(audit.verified==count and audit.counts.right==count-4 and audit.counts.straight==4,"Directed trace "+label)
	check(full.problems.is_empty() and app.report.problems.is_empty() and full.issues.is_empty() and app.report.issues.is_empty(),"No defects "+label)
	check(Guard.encode(app.book).ok,"Guard "+label)
	return audit

func roads():
	if tilt==0 and skew==0:
		await super.roads()
		return
	checkpoint("blank")
	await blank()
	await capture("empty")
	await press("draw")
	await press("mainlines")
	var c=ui.map_rect.get_center()
	await zoom_pair(c,0.38)
	var half=ui.map_rect.size.y*0.4
	var gap=6.1*screen.y/app.site.span
	var a=Vector2.RIGHT.rotated(deg_to_rad(tilt))
	var b=Vector2.DOWN.rotated(deg_to_rad(tilt+skew))
	for axis in [a,b]:
		var mid=c+axis.orthogonal()*-gap
		if axis==b:await press("ml_level")
		await drag((mid-axis*half).round(),(mid+axis*half).round(),"ground" if axis==a else "upper")
	await press("ok")
	base_routes=app.report.routes.duplicate()

func directions():
	var sources={}
	var exits={}
	for start in app.report.ports:
		var a=app.book.by_id[start.entry]
		for finish in app.report.ports:
			if finish.id==start.id:continue
			var b=app.book.by_id[finish.exit]
			var turn=Witness.classify(Book.frame(a,0).d,Book.frame(b,1).d)
			if turn.turn!="right":continue
			check(not sources.has(a.id) and not exits.has(b.id),"Distinct directed ports")
			sources[a.id]=true
			exits[b.id]=true
			plan.append({"route":start.id+">"+finish.id,"from":a.id,"to":b.id,"degrees":turn.angle_deg})
	check(plan.size()==4,"Four geometric right turns")

func pick(i,rd,record):
	# About halfway between the crossing and each street end. No search.
	var lane=rd.lanes
	var t=0.25 if i==0 else 0.75
	var frame=Book.frame(rd,t,lane)
	var px=world(frame.p)
	var axis=px.direction_to(world(frame.p+frame.d*10))
	var jitter=axis*(2*sign_error if i==0 else -2*sign_error)-axis.orthogonal()*5
	var tap_at=(px+jitter).round()
	var item={"id":rd.id,"lane":lane,"fraction":t,"physical":frame.p,"axis":frame.d,"px":px,"tap":tap_at,"error_dp":tap_at-px}
	record.picks.append(item)
	await tap(tap_at)
	var p=ramp.points[i]
	item.first=p.duplicate()
	item.hits=ramp.hits[i].duplicate(true)
	snap("first_"+str(i))
	if p.is_empty():
		check(false,"Missed lane "+rd.id)
		return
	if p.id!=rd.id or p.lane!=lane:
		record.corrections+=1
		await capture("wrong_lane"+str(i))
		await choose_lane(i,rd.id,lane)
	p=ramp.points[i]
	item.accepted=p.duplicate()
	item.displacement_m=app.book.anchor(p).p.distance_to(frame.p)
	check(p.id==rd.id and p.lane==lane and p.lane_frame==1,"Outside lane "+rd.id)
	await capture("origin" if i==0 else "pair")

func option(c):
	return {"verified":c.verified,"selectable":c.selectable,"plan":c.plan,"mouths":c.road.get("mouths",[]),
		"grade":c.preview.max_grade,"length":c.preview.length,"clearance":c.clearance,"points":c.road.points,
		"spec":c.preview.spec,"tangents":c.preview.tangents,"supports":c.snapshot.items.size(),"beams":c.snapshot.beams.size()}

func assess(rec):
	var first_pending={}
	for n in 2100:
		if ramp.delay==0 and s.done:break
		if not s.pending.is_empty() and first_pending.is_empty():
			first_pending={"verified":s.pending.verified,"selectable":s.pending.selectable,"ticket":s.ticket,"button":ui.buttons.has("ok")}
			check(not first_pending.verified and not first_pending.selectable and (not first_pending.button or not s.picked.is_empty()),"Pending cannot build")
		await process_frame
	await frames(3)
	var item=snap("settled")
	var choices=[]
	for c in s.choices:choices.append(option(c))
	var entry={"state":item,"pending":first_pending,"choices":choices,"first_us":s.first_option,"elapsed_us":Time.get_ticks_usec()-s.started,
		"chosen":s.choices.find(s.picked),"failure":s.failure.duplicate(true),"tried":s.search.get("total_tried"),"request":s.request.duplicate(true)}
	rec.attempts.append(entry)
	print(key," picks=",ramp.points," ticket=",s.ticket," selectable=",choices.size()," failure=",s.failure.get("code")," offers=",s.failure.get("moves",[]).size()," caption=",ramp._caption())
	report_now()
	check(s.done,"Search timeout")
	if not s.picked.is_empty():return
	check(not ui.buttons.has("ok"),"No unverified confirm")
	await capture("blocked"+str(rec.attempts.size()))

func test_turn(turn):
	var rec={"key":key,"target":turn,"picks":[],"attempts":[],"corrections":0,"moves":[],"commits":[]}
	records.append(rec)
	var before=app.book.data.duplicate(true)
	var history=app.book.past.size()
	var previous=app.report.routes.duplicate()
	var old_geo=app.book.roads.map(func(r):return r.points.duplicate())
	var revision=app.network.revision
	var supports=app.road_view.support_revision
	var camera=[app.site.focus,app.site.span,app.site.pitch,app.site.yaw]
	check(ramp.active and ramp.style=="direct" and ramp.points==[{},{}] and s.ticket<0 and s.choices.is_empty(),"Clean direct tool")
	for i in 2:
		if failed:return
		await pick(i,app.book.by_id[turn.from if i==0 else turn.to],rec)
	if failed:return
	await assess(rec)
	if failed:return
	if s.picked.is_empty() and ui.buttons.has("take_move"):
		var move=s.failure.moves[s.move_index].duplicate(true)
		var old=s.ticket
		var original=ramp.points.duplicate(true)
		var hit_list=ramp.hits.duplicate(true)
		var grade=s.failure.get("code")=="grade_limit" and "--grade-proof" in args
		if grade:
			grade_offers+=1
			check(s.move_index==0 and move.get("requires_confirmation",false) and move.get("far_move",false),"First long suggestion needs consent")
			check(move.estimated_grade<=move.grade_limit and move.grade_limit<s.failure.actual,"Estimate fixes the grade only")
			check(app.book.data==before and ramp.move_undo.is_empty(),"No mutation before consent")
			if "--undo-shift" in args:
				await press("draw_settings")
				await capture("grade_settings")
				await press("draw_settings")
				var count=s.failure.moves.size()
				check(count>1,"Alternatives")
				for n in count:
					await press("move_next")
					check(s.move_index==(n+1)%count and s.ticket==old and ramp.points==original and app.book.data==before,"Browse only")
					await capture("offer_"+str(s.move_index))
				if failed:return
				await press("take_move")
				await assess(rec)
				if failed:return
				check(not s.picked.is_empty() and ramp.points!=original and app.book.data==before,"First review without building")
				await capture("before_undo_shift")
				await press("undo")
				await assess(rec)
				if failed:return
				check(ramp.points==original and ramp.hits==hit_list and ramp.move_undo.is_empty(),"Restore both original picks")
				check(s.ticket!=old and s.picked.is_empty() and s.failure.get("code")=="grade_limit" and not ui.buttons.has("ok"),"Discard verified option")
				check(s.failure.moves[0].after==move.after and app.book.data==before and app.book.past.size()==history,"Same offer after undo")
				old=s.ticket
				if failed:return
		check(not move.verified and not move.selectable,"Untested move")
		rec.moves.append(move)
		await press("take_move")
		check(s.ticket!=old and app.book.data==before,"New ticket before testing shift")
		for i in 2:
			var p=ramp.points[i]
			var actual=move.after[i]
			check(p.id==rec.picks[i].id and p.lane==rec.picks[i].lane and p.t==actual.t,"Explicit shift matches suggestion")
		await assess(rec)
		if grade:
			check(not s.picked.is_empty() and s.picked.preview.max_grade<=move.grade_limit+0.0001,"First suggestion actually clears grade")
			check(app.book.data==before and app.book.past.size()==history and app.network.revision==revision,"Review is not build")
			check(camera==[app.site.focus,app.site.span,app.site.pitch,app.site.yaw],"Review preserves camera")
			if failed:return
	if s.picked.is_empty() and s.failure.get("code")=="grade_limit" and "--spread" in args:
		# One explicit coarse correction per end, prompted by "Space the
		# ends farther apart". No sweep, no replacements on a failed gesture.
		check(app.book.data==before and app.book.past.size()==history and app.report.routes==previous,"Rejected suggestion did not build")
		store_doc(key+"_rejected",{"failure":s.failure,"picks":ramp.points,"report":app.report,"data":app.book.data})
		for i in 2:
			var initial=ramp.points[i]
			var rd=app.book.by_id[initial.id]
			var frame=app.book.anchor(initial)
			var start=world(frame.p)
			var outside=world(Book.frame(rd,float(i),initial.lane).p)
			var axis=start.direction_to(outside)
			var jitter=axis.orthogonal()*(4 if i==0 else -4)
			var a=(start+jitter).round()
			var b=(start.lerp(outside,0.5)+jitter).round()
			check(ui.accepts_map(a) and ui.accepts_map(b),"Spread on visible map")
			var other=ramp.points[1-i].duplicate()
			await drag(a,b,"spread_"+str(i))
			var revised=ramp.points[i]
			snap("spread_"+str(i))
			check(other==ramp.points[1-i] and revised.id==initial.id and revised.lane==initial.lane and revised.t!=initial.t,"Correct same lane only")
			if failed:return
			await assess(rec)
			if not s.picked.is_empty() or s.failure.get("code")!="grade_limit":break
	if s.picked.is_empty():
		check(app.book.data==before and app.book.past.size()==history and app.report.routes==previous,"No failed build")
		check(false,"No verified option "+str(s.failure.get("code")))
		return
	for attempt in 2:
		if failed:return
		var c=s.picked
		var expected=c.road.points.duplicate()
		var inputs=ramp.points.duplicate(true)
		check(c.verified and c.selectable and c.clearance.verified and c.clearance.clear and c.clearance.supports_verified and c.snapshot.complete,"Real clearance and supports")
		var sweep=0.0
		for arc in c.plan.arcs:sweep+=rad_to_deg(arc.turn)
		check(c.plan.style=="direct" and c.preview.max_grade<=10.0001 and absf(sweep-turn.degrees)<0.01 and c.plan.arcs.all(func(a):return a.turn>0),"Direct right curve")
		check(ui.buttons.has("ok") and s.choices.find(c)==0,"First verified choice")
		if failed:return
		await capture("verified" if attempt==0 else "alternative")
		var commit={"inputs":inputs,"phases":[],"ticket":s.ticket,"chosen":s.choices.find(c)}
		rec.commits.append(commit)
		await press("ok")
		for tick in 1800:
			if not ramp.locked():break
			if not commit.phases.has(s.phase):
				commit.phases.append(s.phase)
				if s.phase=="post":await capture("post"+str(attempt))
			if ramp.locked():check(not ui.buttons.has("ok") and not ui.buttons.has("save") and not ui.buttons.has("undo"),"Locked transaction")
			await process_frame
		await frames(3)
		var r=ramp.last_result
		commit.merge({"ok":r.get("ok",false),"state":r.get("state"),"publish_count":s.publish_count,"us":ramp.build_us,"code":r.get("code")})
		print(key," result=",commit," routes=",app.report.routes)
		if not commit.ok:
			commit.failure=r.duplicate(true)
			snap("rejected")
			await capture("rejected"+str(attempt))
			check(app.book.data==before and app.book.past.size()==history and ramp.points==inputs and previous==app.report.routes,"Failed commit rolled back")
			if attempt==0 and not s.rejected.is_empty() and ui.buttons.has("retry"):
				await press("retry")
				await assess(rec)
				if not s.picked.is_empty():continue
			check(false,"Confirmation refused "+str(commit.code))
			return
		check(r.done and r.state=="complete" and r.actual.complete and s.publish_count==1 and commit.phases.has("post"),"Single publication and post")
		check(ramp.move_undo.is_empty(),"Draft undo must not leak to the next connection")
		check(app.network.revision==revision+1 and app.road_view.support_revision==supports+1 and r.dirty=={r.id:true},"One local update")
		check(app.book.past.size()==history+1 and app.book.past[-1]==before and app.book.roads.size()==old_geo.size()+1,"One history step")
		for i in old_geo.size():check(app.book.roads[i].points==old_geo[i],"Earlier geometry unchanged")
		var rd=app.book.roads.back()
		var spec=app.book.data.extra.back()
		check(rd.id==r.id and rd.points==expected and spec.a.lane_frame==1 and spec.b.lane_frame==1 and spec.mouth_v==2,"Exact sampled v2 joins")
		check(rd.source==turn.from and rd.target==turn.to and rd.source_lane==inputs[0].lane and rd.target_lane==inputs[1].lane,"Right hosts")
		check(r.clearance==c.clearance and r.actual.items==c.snapshot.items and r.actual.beams==c.snapshot.beams,"Built beams and supports")
		check(camera==[app.site.focus,app.site.span,app.site.pitch,app.site.yaw],"Same camera")
		commit.joins=[]
		for i in 2:
			var anchor=app.book.anchor(inputs[i])
			var at=0 if i==0 else -1
			var gap=anchor.p.distance_to(rd.points[at])
			var dot=c.preview.tangents[at].dot(anchor.d)
			commit.joins.append({"gap":gap,"dot":dot,"point":anchor.p})
			check(gap<=0.001 and dot>=0.99999,"Physical join")
		commit.actual={"id":rd.id,"spec":spec,"clearance":r.clearance,"supports":r.actual.items.size(),"beams":r.actual.beams.size(),"points":rd.points}
		passed_routes.append(turn.route)
		var result=verify_network(key,4+passed_routes.size())
		check(app.report.routes.has(turn.route) and not previous.has(turn.route) and previous.all(func(k):return app.report.routes.has(k)),"One new intended route")
		var path=app.report.paths.get(turn.route,[])
		check(path.map(func(v):return v.id)==[rd.source,rd.id,rd.target] and path.front().lane==rd.source_lane and path.back().lane==rd.target_lane,"Correct lane witness")
		commit.trace=result.traces[turn.route]
		docs.append(app.book.data.duplicate(true))
		snap("complete")
		await capture("complete")
		report_now()
		return

func detail(label):
	var turn=plan.front()
	var src=-1
	var dst=-1
	for i in app.report.ports.size():
		var p=app.report.ports[i]
		if p.entry==turn.from:src=i
		if p.exit==turn.to:dst=i
	await press("check")
	await capture(label+"_count")
	await press("port_show_"+str(src))
	var id="port_to_"+str(dst)
	var title=ui.buttons[id].text
	await press(id)
	await frames(4)
	var ports=ui.mainlines.ports
	var selected=ports.selected_route
	details.append({"stage":label,"title":title,"key":turn.route,"caption":ports.summary(selected),"trace":selected,
		"binding_revision":app.verifier.binding_revision,"reachable":app.report.reachable,"report_path":app.report.paths[turn.route],
		"encoding_sha256":Guard.encode(app.book).text.sha256_text(),"step":steps.size()})
	print(label," UI ",title," => ",ports.summary(selected)," rev=",app.verifier.binding_revision)
	await capture(label+"_trace")
	snap(label)
	report_now()
	await press("port_all")
	await press("check")
	return selected.ok and selected.turn=="right"

func inspect_first():
	key="inspect"
	checkpoint(key)
	await press("done")
	var saved=Guard.encode(app.book)
	var prior=app.book.roads.duplicate(true)
	var valid=await detail("immediate")
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	check(saved.ok and FileAccess.get_file_as_bytes(ui.PLANS+file)==saved.text.to_utf8_buffer(),"Unmodified plan saved")
	await press("menu")
	await press("open")
	await press("file_"+file)
	verify_network("reopen",5)
	check(await detail("reopened"),"Inspect after reload")
	var reencoded=Guard.encode(app.book)
	snap("compare_reload").merge({"same_encoding":reencoded.text==saved.text,"same_roads":prior==app.book.roads,"file":file})
	check(prior==app.book.roads and reencoded.ok,"Same materialized roads, joins and caches")
	check(valid,"New ramp is marked open but detail trace fails immediately")

func history():
	key="history"
	checkpoint(key)
	var n=passed_routes.size()
	var expected=app.book.roads.map(func(rd):return rd.points.duplicate())
	var saved=app.report.routes.duplicate()
	if not ramp.points[0].is_empty():await press("cancel")
	for i in range(n-1,-1,-1):
		await press("undo")
		check(app.book.data==docs[i] and app.report.reachable==4+i,"Undo one independent ramp")
		snap("undo")
	if n:await capture("undo")
	for i in n:
		await press("redo")
		check(app.book.data==docs[i+1] and app.report.reachable==5+i,"Redo one independent ramp")
		snap("redo")
	if n:await capture("redo")
	if n and not failed:verify_network("redo",4+n)
	check(ramp.active and ramp.style=="direct" and not ramp.locked(),"One tool through history")
	await press("done")
	check(not ramp.active and app.mode=="select","Exit once")
	if n and not failed:check(await detail("after_redo"),"Same direction after undo/redo")
	var guard=Guard.encode(app.book)
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	check(guard.ok and FileAccess.get_file_as_bytes(ui.PLANS+file)==guard.text.to_utf8_buffer(),"Disk equals Guard")
	var archive=FileAccess.open(out_dir+"blueprint.json",FileAccess.WRITE)
	archive.store_buffer(FileAccess.get_file_as_bytes(ui.PLANS+file))
	archive.close()
	snap("saved").merge({"filename":file,"sha256":guard.text.sha256_text()})
	await press("menu")
	await press("settings")
	await press("lang")
	await blank()
	await press("menu")
	await press("open")
	await press("file_"+file)
	await frames(3)
	check(app.report.routes==saved and app.book.roads.map(func(rd):return rd.points)==expected,"Reload exact roads and routes")
	if n and not failed:check(await detail("after_reload"),"Direction after cross-language reload")
	verify_network("reload",4+n)
	snap("reloaded")
	await capture("reload")

func run():
	args=OS.get_cmdline_user_args()
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	out_dir=ProjectSettings.globalize_path("res://.local/qa/p1i/release/outer_sequence/")
	if "--inspect-first" in args:out_dir+="immediate/"
	out_dir+=flag("--lang","zh")+"_"+flag("--single","0")+"/"
	if DirAccess.dir_exists_absolute(out_dir):
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	root_time=Time.get_ticks_msec()
	render=DisplayServer.get_name()!="headless"
	tilt=float(flag("--tilt","0"))
	skew=float(flag("--skew","0"))
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	ramp=ui.ramp
	curve=ui.curve
	s=ramp.session
	s.sampled.connect(sample)
	var item=CASES[int(flag("--single","0"))]
	screen=Vector2i(item[0],item[1])
	root.size=screen
	await frames(6)
	var lang=flag("--lang","zh")
	tag="%s_%d_%d"%[lang,item[0],item[2]]
	key="roads"
	sign_error=1 if lang=="zh" or "--same-finger" in args else -1
	app.language(lang)
	ui.sim_insets=Vector4(item[2],3 if item[2] else 0,item[3],9 if item[2] else 0)
	ui.resize()
	await frames(4)
	check(Input.is_emulating_mouse_from_touch() and root.size==screen,"Touch GUI and viewport")
	await roads()
	await capture("hosts")
	verify_network("straight",4)
	directions()
	docs.append(app.book.data.duplicate(true))
	snap("hosts")
	report_now()
	if not failed:
		checkpoint("tool")
		await press("link")
		await press("ramp")
		await capture("style")
		await press("direct")
		var inspect_first_only="--inspect-first" in args
		for i in (1 if inspect_first_only else plan.size()):
			key="turn"+str(i+1)
			checkpoint(key)
			await test_turn(plan[i])
			if failed:
				snap("stop")
				await capture("stop")
				store_doc("blocked",{"before":docs.back(),"now":app.book.data,"report":app.report,"failure":s.failure,"request":s.request})
				break
		if inspect_first_only:
			if not failed:await inspect_first()
		else:
			if not ramp.locked() and ramp.active and not passed_routes.is_empty():await history()
			check(passed_routes.size()==4 and app.report.reachable==8 and app.report.required==12,"Eight of twelve")
		for id in ["link","ramp","direct"]:check(steps.filter(func(a):return a[2]==id).size()==1,"Only once "+id)
	checkpoint("")
	if "--grade-proof" in args:check(grade_offers==2,"Both original steep ramps reviewed")
	store_doc("slices",events_at)
	check(trace_differences.is_empty(),"Live route details must agree before save and reload")
	if not failed:failure="complete"
	report_now()
	print("outer_sequence_test passed=",passed," failed=",failed," status=",failure," routes=",app.report.reachable," turns=",passed_routes.size()," min=",minimum," png=",screenshots," steps=",steps.size()," events=",events_raw.size())
	quit(mini(1,failed))
