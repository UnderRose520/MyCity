extends "res://tests/fly_touch_test.gd"
## Build both ramps solely with public controls. The geometry and trace APIs
## below supply read-only oracles, never an alternate way to place roads.
const Snap=preload("res://core/repeat_snap.gd")
var rp
var samples:=[]
var saved:=[]
var negatives:=[]

func _sample(stage:String,_start:int,us:int):
	samples.append([stage,us])

func _camera():
	return [app.site.span,app.site.focus,app.site.yaw,app.site.pitch]

func reload_map(label:String):
	var payload=app.Guard.encode(app.book)
	var old=app.book.roads.duplicate(true)
	var routes=app.report.routes.duplicate()
	var lang=Lang.code
	await press("save")
	var file=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	var bytes=FileAccess.get_file_as_bytes(ui.PLANS+file)
	check(payload.ok and bytes==payload.text.to_utf8_buffer(),"Saved bytes")
	var copy=FileAccess.open(out_dir+tag+"_"+label+".json",FileAccess.WRITE)
	copy.store_buffer(bytes)
	copy.close()
	await press("menu")
	await press("settings")
	await press("lang")
	check(Lang.code!=lang,"Language switched")
	await blank()
	await press("menu")
	await press("open")
	await press("file_"+file)
	check(app.book.roads.size()==old.size() and app.Guard.encode(app.book).ok,"Editable reload")
	for rd in old:
		var current=app.book.by_id[rd.id]
		rd.name=current.name
		check(rd==current,"Lossless "+rd.id)
	check(routes==app.report.routes,"Routes after language change")
	saved.append([tag,label,lang,Lang.code,payload.text.sha256_text(),routes])
	await press("view")
	await press("top")
	await capture(label+"_reopened_"+Lang.code)

func select_last():
	var rd=app.book.roads[-1]
	await tap(world(rd.points[rd.points.size()/2]))
	if app.selected!=rd.id and ui.buttons.has("layers"):
		await press("layers")
		for i in ui.picks.size():
			if ui.picks[i].id==rd.id:
				await press("layer_"+str(i))
				break
	check(app.selected==rd.id and ui.buttons.has("curve_edit"),"Select editable road")

func enter_angle(n):
	await press("rp_angle")
	check(ui.page=="number","Angle entry")
	steps.append([tag,phase,"type",str(n)])
	for ch in str(n):
		for down in [true,false]:
			var event=InputEventKey.new()
			event.pressed=down
			event.unicode=ch.unicode_at(0)
			event.keycode=event.unicode
			Input.parse_input_event(event)
		await frames(1)
	await capture("number_"+str(n)+"_"+str(steps.size()))
	await press("ok")
	check(is_equal_approx(rp.degrees,float(n)),"Typed angle")
	await settle(true)
	print(tag," degrees=",n," phase=",s.phase," reason=",s.failure.get("code")," selected=",s.selected," caption=",rp._caption())
	check(s.done,"Search finished")

func exercise_controls():
	var old=app.book.data.duplicate(true)
	var rev=app.network.revision
	var keep=rp.pivot
	var candidate=s.picked.road.points
	var selected=s.selected.duplicate()
	await press("rp_from")
	await capture("origin_lanes")
	var other=1-selected[0]
	await press("rp_lane_"+str(other))
	await settle(true)
	check(s.selected[0]==other and s.selected[1]==selected[1],"Change source only")
	await capture("source_changed")
	await press("rp_from")
	await press("rp_lane_"+str(selected[0]))
	await settle(true)
	await press("rp_to")
	await capture("target_lanes")
	other=1-selected[1]
	await press("rp_lane_"+str(other))
	await settle(true)
	check(s.selected[1]==other and s.selected[0]==selected[0],"Change target only")
	await capture("target_changed")
	await press("rp_to")
	await press("rp_lane_"+str(selected[1]))
	await settle(true)
	check(not s.picked.is_empty() and s.picked.road.points==candidate,"Manual recheck")
	var knob=rp._handle()
	await drag(knob,knob+Vector2.DOWN*36,"turn")
	await settle(true)
	check(absf(rp.degrees-180)>1.0 and rp.pivot==keep and s.picked.is_empty() and not ui.buttons.has("ok"),"Handle resnaps only on release")
	await capture("turned")
	await enter_angle(165.1)
	check(s.picked.is_empty() and not ui.buttons.has("ok") and rp.pivot==keep,"Misalignment revokes approval")
	negatives.append([tag,rp.degrees,s.phase,s.failure.get("code"),s.selected])
	await capture("misaligned")
	await enter_angle(180)
	check(not s.picked.is_empty() and s.picked.road.points==candidate,"Corrected angle")
	var old_cam=_camera()
	await zoom_pair(ui.map_rect.get_center(),1.13)
	check(old_cam!=_camera() and rp.pivot==keep and rp.degrees==180 and s.picked.road.points==candidate,"Two-finger keeps draft")
	await press("view")
	await press("top")
	check(s.picked.road.points==candidate and rp.pivot==keep,"View keeps center")
	await press("ok")
	check(app.ramp_transaction_locked() and ui.buttons.has("cancel"),"Cancellable")
	var toggle=InputEventKey.new()
	toggle.pressed=true
	toggle.keycode=KEY_F8
	root.push_input(toggle,true)
	check(app.mobile_enabled and app.ramp_transaction_locked(),"F8 locked")
	await press("cancel")
	await settle(true)
	check(not s.picked.is_empty() and s.picked.road.points==candidate,"Same preview after cancellation")
	check(app.book.data==old and app.network.revision==rev and s.publish_count==0,"No accidental publication")
	await capture("cancelled")

func expire_preview():
	# Fault injection is separate from the public replay. The cache invalidation
	# changes no road data and must still kill a completed candidate.
	var keep=[rp.pivot,rp.degrees,rp.shift]
	var old=app.book.data.duplicate(true)
	var before=rp._pair()
	check(s.done and not s.picked.is_empty(),"Verified before invalidation")
	app.terrain.invalidate(Rect2(Vector2.ZERO,Vector2.ONE))
	await frames(4)
	check(s.picked.is_empty() and s.failure.get("code")=="stale" and not ui.buttons.has("ok"),"Terrain revision invalidates proof")
	check(rp.previous_lanes==before and [rp.pivot,rp.degrees,rp.shift]==keep,"Keep previous lane intent")
	check(app.book.data==old and ui.buttons.has("rp_retry"),"No publication on stale data")
	await capture("expired")
	await press("done")

func publish(label:String):
	if s.picked.is_empty():
		check(false,"Missing verified road "+label+" "+str(s.failure.get("code")))
		await capture("refused")
		return false
	var r0=app.report.routes.duplicate()
	var before=app.book.data.duplicate(true)
	var rev=app.network.revision
	var binding=app.verifier.binding_revision
	var camera=_camera()
	var c=s.picked
	var first_us=s.first_option
	var anchors=s.change.get("anchors",[])
	var previous_samples=samples.size()
	check(c.verified and c.selectable and c.clearance.clear and c.clearance.supports_verified and c.snapshot.complete,"Geometry, grade and supports verified")
	check(s.choices.find(c)==0,"No manual cycling")
	await capture("candidate")
	if label=="copy" and render:
		check(ui.canvas.caption==rp._caption() and ui.canvas.label_rect.has_area(),"Copy caption visible")
		check(ui.canvas.trace_px.size()>1 and ui.canvas.trace_px[-1].distance_to(world(c.road.points[-1]))<0.01,"Visible endpoint")
	await press("ok")
	check(app.ramp_transaction_locked(),"Shared lock")
	var phases=[]
	for i in 2000:
		if s.tx==null:break
		if not phases.has(s.phase):phases.append(s.phase)
		check(not ui.buttons.has("ok") and not ui.buttons.has("save") and not ui.buttons.has("undo"),"No double submission")
		await process_frame
	await frames(3)
	var result=rp.outcome if label=="copy" else ramp.last_result
	print(tag," ",label," ok=",result.get("ok")," reason=",result.get("code")," routes=",app.report.routes," pts=",c.road.points.size()," phases=",phases)
	if not result.get("ok",false):
		check(false,"Rejected "+label)
		await capture("refused")
		return false
	check(result.state=="complete" and s.publish_count==1 and phases.has("post"),"Post and publish once")
	check(app.network.revision==rev+1 and app.book.past[-1]==before and app.verifier.binding_revision==binding+1,"One revision, checkpoint and passage rebind")
	check(_camera()==camera and result.dirty=={result.id:true},"Camera and local rebuild")
	var rd=app.book.roads[-1]
	var spec=app.book.data.extra[-1]
	check(rd.points==c.road.points and spec.a.lane_frame==1 and spec.b.lane_frame==1,"Published preview and lane frames")
	for i in 2:
		var at=0 if i==0 else -1
		var host=app.book.anchor(spec.a if i==0 else spec.b)
		check(host.p.distance_to(rd.points[at])<0.001 and host.d.dot(rd.path_tangents[at])>0.9999,"Bound seam "+str(i))
	check(result.actual.complete and c.snapshot.items==result.actual.items and c.snapshot.beams==result.actual.beams,"Built piers and beams")
	check(app.report.required==12 and app.report.reachable==r0.size()+1 and app.report.issues.is_empty(),"One new route, no issues")
	var route=app.report.routes.filter(func(x):return not r0.has(x))
	check(route.size()==1 and r0.all(func(x):return x in app.report.routes),"Preserve paths")
	if route.size()!=1:return false
	var passage=app.verifier.trace(route[0])
	var path=app.report.paths[route[0]]
	check(passage.ok and path.map(func(x):return x.id)==[rd.source,rd.id,rd.target],"New route through actual road")
	check(path[0].lane==rd.source_lane and path[-1].lane==rd.target_lane,"Exact lanes")
	records.append({"case":tag,"lang":Lang.code,"label":label,"path":path,"trace_ok":passage.ok,"turn":passage.turn,"route":route[0],
		"anchors":anchors,"points":rd.points.size(),"grade":c.preview.max_grade,"minimum":c.clearance.minimum,"supports":result.actual.items.size(),
		"beams":result.actual.beams.size(),"first_us":first_us,"samples":samples.slice(previous_samples),"phases":phases,"published":s.publish_count})
	await capture("built")
	return true

func scenario():
	var start=steps.size()
	var inputs=events_raw.size()
	key="source"
	await roads()
	await capture("hosts")
	await press("link")
	await press("ramp")
	await press("direct")
	await tap(lane_point(0,-150))
	await tap(lane_point(2,150))
	await settle(true)
	if not await publish("source"):return
	check(steps.size()-start==19 and events_raw.size()-inputs==46,"Original first attempt 19 / 46")
	checkpoint("source_reload")
	await press("done")
	await reload_map("five")
	key="copy"
	checkpoint(key)
	var original=app.book.roads[-1].duplicate(true)
	var old=app.book.data.duplicate(true)
	var rev=app.network.revision
	await select_last()
	await capture("selected")
	await press("rp_open")
	check(rp.active and rp.origin==original.id and ui.buttons.has("rp_crossing"),"Pivot offered for selected original")
	await capture("offer")
	if "--negative" in args:
		var finger=ui.map_rect.get_center()+Vector2(5.375,-3.125)
		var desired=app.site.ground_at(finger)
		await tap(finger)
		check(rp.pivot==desired and rp.pivot!=rp.crossing.pos,"Unrounded free pivot")
		await capture("free")
	await press("rp_crossing")
	var pivot=rp.pivot
	check(pivot==rp.crossing.pos and rp.shift==Vector3.ZERO and not rp.refit,"Explicit axis choice")
	await capture("pivot")
	await enter_angle(180)
	check(not s.picked.is_empty() and s.change.get("mode")=="copy" and not s.selected.has(-1),"First as-is preview")
	if s.picked.is_empty():return
	check(s.picked.road.points.size()==original.points.size(),"Sample count")
	for idx in [0,-1]:
		var point=Snap.transform_point(original.points[idx],pivot,PI,Vector3.ZERO)
		check(point.distance_to(s.picked.road.points[idx])<0.001,"Exact rotated endpoint")
	if "--negative" in args:await exercise_controls()
	if "--expire" in args:
		await expire_preview()
		return
	check(app.book.data==old and app.network.revision==rev,"No hidden edits")
	if not await publish("copy"):return
	check(app.book.by_id[original.id]==original and rp.active and rp.fresh and rp.pivot==pivot,"Original and tool state")
	var result=app.book.data.duplicate(true)
	checkpoint("history")
	await press("undo")
	check(rp.active and app.book.data==old and app.report.reachable==5,"Undo only copy")
	await press("redo")
	check(rp.active and app.book.data==result and app.report.reachable==6,"Redo copy")
	await press("done")
	check(not rp.active and app.mode=="select","Exit once")
	await reload_map("six")
	await select_last()
	await press("curve_edit")
	check(curve.active() and curve.result.ok and curve.bindings.size()==2,"Reopen both end bindings")
	await capture("controls")
	await press("cancel")
	await press("back")

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	args=OS.get_cmdline_user_args()
	render=DisplayServer.get_name()!="headless"
	out_dir=ProjectSettings.globalize_path("res://.local/qa/p1i/release/pivot/")+("render/" if render else "logic/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(4)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	ramp=ui.ramp
	rp=ui.repeat_tool
	s=ramp.session
	s.sampled.connect(_sample)
	for idx in CASES.size():
		if "--single" in args and idx!=int(args[args.find("--single")+1]):continue
		var item=CASES[idx]
		screen=Vector2i(item[0],item[1])
		root.size=screen
		await frames(6)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,item[0],item[2]]
			app.language(lang)
			ui.sim_insets=Vector4(item[2],3 if item[2] else 0,item[3],9 if item[2] else 0)
			ui.resize()
			await frames(3)
			await scenario()
			checkpoint("")
			report_now()
			if failed:break
		if failed or "--quick" in args:break
	print("pivot_test passed=",passed," failed=",failed," minimum=",minimum," builds=",records.size()," screenshots=",screenshots," steps=",steps.size())
	quit(mini(failed,1))

func report_now():
	var f=FileAccess.open(out_dir+"report.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"passed":passed,"failed":failed,"minimum":str(minimum),"errors":errors,"screens":screens,"pages":measures,
		"records":records,"steps":steps,"events":events_raw,"totals":totals,"timings":timings,"saved":saved,"negatives":negatives},"\t"))
	f.close()
