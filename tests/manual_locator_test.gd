extends "res://tests/manual_through_test.gd"

var locator_mode: String
var locator_rows: Dictionary = {}


func endpoint_fixture(label: String, source_t: float, target_t: float, smooth := false,
		rise := 0.0, yaw := 0.0, turn := 90.0, radius := 100.0,
		reverse_target := false) -> Dictionary:
	var book := Book.new()
	book.data = Book.fresh("empty")
	var start := Vector3(-60.0,5.0,12.0)
	var forward := Vector3.RIGHT.rotated(Vector3.UP,yaw).normalized()
	var lane := 1 if turn < 0.0 else 2
	var side := forward.cross(Vector3.UP).normalized()
	var a0 := start-forward*(200.0*source_t)-side*Center.offset({"lanes":2},lane)
	var source_id := add(book,a0,a0+forward*200.0,2)
	var draft = factory.new()
	draft.lanes = 1
	draft.grade_limit = 9.0
	var source := {"id":source_id,"lane":lane,"t":source_t}
	expect(draft.add_point(Book.frame(book.by_id[source_id],source_t,lane).p).ok,"locator source point "+label)
	expect(draft.bind_end(book,true,source).ok,"locator source bind "+label)
	if smooth:
		# Unequal intervals, in degrees as used by Draft.add_arc.
		for u in [0.13,0.58,0.81,1.0]:
			var heading:=forward.rotated(Vector3.UP,-deg_to_rad(turn*u))
			var q:Vector3=start+(side-heading.cross(Vector3.UP))*radius*signf(turn)+Vector3.UP*rise*u
			expect(draft.add_point(q).ok,"locator curve controls "+label)
	else:
		expect(draft.add_arc(radius,turn,5.0+rise).ok,"locator curve arc "+label)
	var free: Dictionary = draft.preview(book)
	if source_t==0.0 and not free.ok:
		# Derive the target from the uncut curve, without using that curve as a verdict.
		free=book.solve_saved(draft._spec())
	if not free.get("ok",false):
		return {"book":book,"draft":draft,"free":free,"label":label,"source":source}
	var arrival: Vector3 = free.points[-1]
	var tangent: Vector3 = free.tangents[-1]
	var target_direction := Vector3(-tangent.x,0.0,-tangent.z).normalized() if reverse_target else Vector3(tangent.x,0.0,tangent.z).normalized()
	var right := target_direction.cross(Vector3.UP).normalized()
	var b0 := arrival-target_direction*(200.0*target_t)-right*Center.offset({"lanes":2},lane)
	var target_id := add(book,b0,b0+target_direction*200.0,2)
	var target := {"id":target_id,"lane":lane,"t":target_t}
	expect(draft.bind_end(book,false,target).ok,"locator target bind "+label)
	return {"book":book,"draft":draft,"free":free,"label":label,"source":source,"target":target,
		"source_id":source_id,"target_id":target_id,"controls":draft.knots.duplicate(true)}


func record_failure(label: String, fixture: Dictionary, side: String, close_host := true, close_lane := false) -> Dictionary:
	var book = fixture.book
	var draft = fixture.draft
	var pick: Dictionary = fixture["source" if side=="a" else "target"]
	var id := str(pick.id)
	var host: Dictionary = book.by_id[id].duplicate(true)
	if close_host:
		host.closed = true
	if close_lane:
		host.kinds = {str(pick.lane):"closed"}
	book.by_id[id] = host
	var started := Time.get_ticks_usec()
	var plan: Dictionary = draft.preview(book)
	var elapsed := Time.get_ticks_usec()-started
	var expected: Vector3 = Book.frame(host,float(pick.t),int(pick.lane)).p
	var actual: Vector3 = plan.get("pos",Vector3.INF)
	var detail: Dictionary = plan.get("trim_detail",{})
	var error := actual.distance_to(expected) if actual.is_finite() else INF
	var row := {"modified_host":host,"label":label,"source":fixture.source,"target":fixture.target,"input":book.data.duplicate(true),
		"controls":fixture.controls,"plan":plan,"expected":expected,"position_error":error,
		"elapsed_us":elapsed,"sample_count":plan.get("points",PackedVector3Array()).size(),
		"detail_position_error":detail.get("pos",Vector3.INF).distance_to(expected) if detail.get("pos",Vector3.INF) is Vector3 and detail.get("pos",Vector3.INF).is_finite() else INF,
		"host":id,"lane":pick.lane,"t":pick.t}
	locator_rows[label] = row
	return row


func validate_closed_cases() -> void:
	var samples := [
		{"label":"quarter.closed","source_t":0.35,"target_t":0.25,"rise":0.0,"yaw":0.0,"turn":90.0},
		{"label":"oblique_rise.closed","source_t":0.417,"target_t":0.25,"rise":3.2,"yaw":1.37,"turn":74.0},
		{"label":"mirrored_descent.closed","source_t":0.538,"target_t":0.25,"rise":-2.0,"yaw":-0.72,"turn":-99.0}
	]
	for sample in samples:
		var fixture := endpoint_fixture(sample.label,sample.source_t,sample.target_t,false,sample.rise,sample.yaw,sample.turn)
		var row := record_failure(sample.label,fixture,"b")
		if locator_mode=="old":
			expect(row.position_error>1.0 and row.plan.pos==row.plan.points[fixture.controls.size()-1],"reproduce bad index")
		if locator_mode == "new":
			var plan: Dictionary = row.plan
			expect(not plan.get("ok",true) and plan.get("code","")=="target_closed"
				and plan.get("side","")=="b" and plan.get("original_code","")=="target_closed",
				"target closure keeps its original cause at "+sample.label)
			expect(row.position_error<=0.005 and row.detail_position_error<=0.005
				and plan.get("position_source","")=="sampled_endpoint"
				and plan.get("control_index",-1)==fixture.draft.knots.size()-1
				and plan.get("sample_index",-1)==row.sample_count-1,
				"target closure points to sampled endpoint at "+sample.label)
			var source_fixture := endpoint_fixture(sample.label+".source",sample.source_t,sample.target_t,false,sample.rise,sample.yaw,sample.turn)
			var source_row := record_failure(sample.label+".source",source_fixture,"a")
			var source_plan: Dictionary = source_row.plan
			expect(not source_plan.get("ok",true) and source_plan.get("code","")=="target_closed"
				and source_plan.get("side","")=="a" and source_row.position_error<=0.005,
				"source closure points to sampled endpoint at "+sample.label)


func validate_binding_failures() -> void:
	var closed_fixture := endpoint_fixture("closed_terminal_start",1.0,0.25)
	var closed_start := record_failure("closed_terminal_start",closed_fixture,"a")
	if locator_mode == "new":
		expect(closed_start.plan.get("code","")=="target_closed" and closed_start.plan.get("side","")=="a"
			and closed_start.position_error<=0.005,"closed terminal source is checked before terminal exemption")
	var closed_end_fixture := endpoint_fixture("closed_terminal_end",0.35,0.0)
	var closed_end := record_failure("closed_terminal_end",closed_end_fixture,"b",false,true)
	if locator_mode == "new":
		expect(closed_end.plan.get("code","")=="target_closed" and closed_end.plan.get("side","")=="b"
			and closed_end.position_error<=0.005,"closed terminal target is checked before terminal exemption")

	var stale_fixture := endpoint_fixture("stale_source",0.35,0.25)
	stale_fixture.book.by_id.erase(stale_fixture.source_id)
	var stale_started := Time.get_ticks_usec()
	var stale_plan: Dictionary = stale_fixture.draft.preview(stale_fixture.book)
	var stale_us := Time.get_ticks_usec()-stale_started
	locator_rows.stale_source = {"plan":stale_plan,"sample_count":stale_plan.get("points",PackedVector3Array()).size(),"elapsed_us":stale_us}
	if locator_mode == "new":
		expect(not stale_plan.get("ok",true) and stale_plan.get("failure_kind","")=="stale_binding"
			and stale_plan.get("side","")=="a" and stale_plan.get("pos",Vector3.INF).is_finite()
			and stale_plan.get("sample_index",0)==-1 and stale_plan.get("position_source","")=="draft_control",
			"stale binding without samples remains locatable")

	var missing_fixture := endpoint_fixture("missing_book",0.35,0.25)
	if locator_mode == "new" or "--nil" in OS.get_cmdline_user_args():
		var missing_started := Time.get_ticks_usec()
		var missing_plan: Dictionary = missing_fixture.draft.preview()
		var missing_us := Time.get_ticks_usec()-missing_started
		locator_rows.missing_book = {"plan":missing_plan,"sample_count":missing_plan.get("points",PackedVector3Array()).size(),"elapsed_us":missing_us}
		expect(not missing_plan.get("ok",true) and missing_plan.get("failure_kind","")=="missing_book"
			and missing_plan.get("side","")=="a" and missing_plan.get("pos",Vector3.INF).is_finite()
			and missing_plan.get("sample_index",0)==-1,"preview without a book does not crash or invent a sample")
	else:
		locator_rows.missing_book = {"baseline":"preview throws while trying to resolve an endpoint without a Book",
			"source":"separate retained crash evidence in qa/locator_old_missing_book_crash"}

	var wrong_fixture := endpoint_fixture("wrong_direction",0.35,0.25,false,0.0,0.0,90.0,100.0,true)
	var wrong_started := Time.get_ticks_usec()
	var wrong_plan: Dictionary = wrong_fixture.draft.preview(wrong_fixture.book)
	var wrong_us := Time.get_ticks_usec()-wrong_started
	locator_rows.wrong_direction = {"plan":wrong_plan,"sample_count":wrong_plan.get("points",PackedVector3Array()).size(),"elapsed_us":wrong_us}
	if locator_mode == "new":
		var side:String=str(wrong_plan.get("side",""))
		var wrong_pick:Dictionary=wrong_fixture.target
		var expected_wrong:Vector3=Book.frame(wrong_fixture.book.by_id[wrong_pick.id],wrong_pick.t,wrong_pick.lane).p
		expect(not wrong_plan.get("ok",true) and wrong_plan.get("code","")=="join"
			and wrong_plan.get("original_code","")=="join"
			and wrong_plan.get("failure_kind","")=="endpoint_geometry_mismatch"
			and side=="b" and wrong_plan.get("sample_index",0)==-1
			and wrong_plan.get("position_source","")=="host_anchor"
			and wrong_plan.get("pos",Vector3.INF).distance_to(expected_wrong)<=0.005,
			"join is reported as endpoint geometry failure when no samples exist")

	var short_fixture := endpoint_fixture("short_target",0.35,0.08)
	var short_plan: Dictionary = short_fixture.draft.preview(short_fixture.book)
	locator_rows.short_target = {"plan":short_plan,"sample_count":short_plan.get("points",PackedVector3Array()).size()}
	if locator_mode == "new":
		expect(not short_plan.get("ok",true) and short_plan.get("side","")=="b"
			and short_plan.get("mouths",[]).is_empty() and short_plan.get("spec",{}).get("mouth_v",0)==0,
			"failed second trim does not return a partial mouth")


func validate_terminal_semantics() -> void:
	if locator_mode != "new":
		return
	var predicate = factory.new()
	expect(predicate._terminal_continuation("a",{"t":1.0})
		and predicate._terminal_continuation("b",{"t":0.0})
		and not predicate._terminal_continuation("a",{"t":0.0})
		and not predicate._terminal_continuation("b",{"t":1.0}),
		"only the travel-facing terminal endpoints bypass trimming")
	quarter("terminal_start",1.0,0.25)
	quarter("terminal_end",0.35,0.0)
	quarter("reverse_tips",1.0,0.0)
	locator_rows.terminal_runs=data
	for combo in [[0.0,1.0,"a"],[0.0,0.25,"a"],[0.35,1.0,"b"],[1.0,1.0,"b"],[0.0,0.0,"a"]]:
		var f:=endpoint_fixture("inward",combo[0],combo[1])
		rejection("inward_"+str(combo),f,combo[2],"undefined_heading")
		if combo[0]!=0.0 or combo[1]!=1.0:
			expect(f.draft.bind_end(f.book,combo[2]=="b",{}).ok,"release other side")
			if combo[2]=="b": expect(f.draft.set_handle(0,Vector2.RIGHT*12).ok,"supply free heading")
			rejection("inward_single_"+str(combo),f,combo[2],"undefined_heading")


func rejection(label:String,f:Dictionary,side:String,code:String,conflict:=false) -> void:
	var draft=f.draft
	var book=f.book
	var pick:Dictionary=f.source if side=="a" else f.target
	var spec:Dictionary=draft._spec()
	var saved: Array=[book.data,book.past,book.future,draft.knots,draft.selected,spec].duplicate(true)
	var idx:int=0 if side=="a" else draft.knots.size()-1
	var expected:Vector3=Book.frame(book.by_id[pick.id],pick.t,pick.lane).p if book.by_id.get(pick.id,{}).get("points",[]).size()>1 and pick.lane<=book.by_id[pick.id].lanes else Vector3(spec[side].x,spec[side].y,spec[side].z)
	var start:=Time.get_ticks_usec()
	var plan:Dictionary=draft.preview(book)
	var us:=Time.get_ticks_usec()-start
	var commit:Dictionary=draft.commit(book)
	var detail:Dictionary=plan.get("trim_detail",{})
	var err:float=plan.get("anchor_pos",Vector3.INF).distance_to(expected)
	locator_rows[label]={"input":book.data.duplicate(true),"live_host":book.by_id.get(pick.id,{}),"spec":spec,"plan":plan,"expected":expected,"position_error":err,"elapsed_us":us}
	print(label," ",plan.get("code")," side=",plan.get("side")," err=",err)
	expect(not plan.ok and not plan.get("verified",true) and plan.code==code and plan.get("side")==side and plan.get("index")==idx and plan.get("mouths",[]).is_empty() and not plan.has("spec"),label+" correct side and code")
	expect(not commit.ok and commit==plan and saved==[book.data,book.past,book.future,draft.knots,draft.selected,draft._spec()],label+" untouched")
	expect(detail.get("code")==code and detail.get("side")==side and detail.get("host")==pick.id and detail.get("lane")==pick.lane and detail.get("t")==pick.t and detail.get("control_index")==idx and detail.get("anchor_pos")==plan.get("anchor_pos") and err<=0.005,label+" anchor")
	expect(detail.get("pos")==plan.get("pos") and not detail.get("zh","").is_empty() and not detail.get("en","").is_empty(),label+" bilingual")
	if conflict:
		var cut:=spec.duplicate(true)
		cut.mouth_v=2
		var raw:Dictionary=book.solve_saved(cut)
		expect(not raw.ok and raw.has("joint") and raw.joint==plan.get("joint") and plan.pos==raw.joint.pos and plan.pos.distance_to(expected)>0.5 and plan.sample_index==raw.joint.span and plan.original_hint==raw.hint,label+" real conflict away from anchor")
	else:
		expect(plan.get("pos",Vector3.INF).distance_to(expected)<=0.005,label+" endpoint")


func more_cases() -> void:
	var multi:=endpoint_fixture("multi",0.321,0.394,true,1.7,0.38,-84.0)
	var row:=record_failure("nonuniform",multi,"b")
	if locator_mode=="old":
		expect(row.position_error>1.0,"reproduce old nonuniform error")
		return
	expect(row.sample_count>multi.controls.size() and row.position_error<=0.005 and row.detail_position_error<=0.005,"nonuniform samples")
	rejection("multi_closed",multi,"b","target_closed")
	for side in ["a","b"]:
		var f:=endpoint_fixture("inner",0.35,0.25)
		var pick:Dictionary=f.source if side=="a" else f.target
		var h:Dictionary=f.book.by_id[pick.id]
		var frame:=Book.frame(h,pick.t,pick.lane)
		var p:Vector3=frame.p
		var u:Vector3=frame.d
		var new_id:=add(f.book,p-u*200*pick.t,p+u*200*(1-pick.t),3)
		var original:=pick.duplicate()
		pick.id=new_id
		pick.lane=2
		expect(f.draft.bind_end(f.book,side=="a",pick).ok,"bind interior")
		rejection("inner_"+side,f,side,"mouth_host")
		f.book.by_id[new_id].kinds={"2":"shoulder"}
		rejection("shoulder_"+side,f,side,"target_closed")
		expect(f.draft.bind_end(f.book,side=="a",original).ok and f.draft.preview(f.book).ok,"same draft re-pick")
		var stale:=endpoint_fixture("stale",0.35,0.25)
		var stale_pick:Dictionary=stale.source if side=="a" else stale.target
		stale.book.by_id[stale_pick.id]={"points":PackedVector3Array()}
		rejection("empty_host_"+side,stale,side,"anchor")
		stale.book.by_id.erase(stale_pick.id)
		rejection("removed_"+side,stale,side,"anchor")
		var single:=endpoint_fixture("single",1.0,0.0)
		expect(single.draft.bind_end(single.book,side=="b",{}).ok,"release opposite")
		if side=="b":
			expect(single.draft.set_handle(0,Vector2.RIGHT*12).ok,"free heading")
		var single_plan:Dictionary=single.draft.preview(single.book)
		locator_rows["single_"+side]=single_plan
		expect(single_plan.ok and single_plan.get("mouths",[]).is_empty(),"single continuation")
		single.book.by_id[single[("source" if side=="a" else "target")].id].closed=true
		rejection("closed_single_"+side,single,side,"target_closed")
	var short_end:=endpoint_fixture("short",0.35,0.25)
	var point:Vector3=short_end.free.points[0]
	short_end.target={"id":add(short_end.book,point,point+Vector3.RIGHT*80),"lane":1,"t":0.0}
	expect(short_end.draft.undo_point().ok and short_end.draft.add_point(point+Vector3.RIGHT*12).ok and short_end.draft.bind_end(short_end.book,false,short_end.target).ok,"short fixture")
	rejection("short_no_samples",short_end,"b","short")
	var bad:=endpoint_fixture("bad",0.35,0.25)
	var anchor:Vector3=bad.free.points[-1]
	var direction:Vector3=bad.free.tangents[-1]
	var start:Vector3=anchor-direction*50+direction.cross(Vector3.UP)*1.8
	bad.target={"id":add(bad.book,start,start+direction*200,2),"lane":1,"t":0.25}
	expect(bad.draft.bind_end(bad.book,false,bad.target).ok,"reverse side")
	rejection("inside_target",bad,"b","mouth_host",true)
	var near:=endpoint_fixture("near",0.999,0.25)
	rejection("near_end_not_tip",near,"a","mouth_host")
	var broken:=endpoint_fixture("stale_lane",0.35,0.25)
	broken.book.by_id[broken.target.id].lanes=1
	rejection("stale_lane",broken,"b","anchor")
	expect(locator_rows.stale_lane.plan.original_code=="join" and locator_rows.stale_lane.plan.position_source=="stored_pick","preserve stale lane secondary failure")
	var mismatch:=endpoint_fixture("offset",0.35,0.25)
	mismatch.target.t+=0.02
	expect(mismatch.draft.bind_end(mismatch.book,false,mismatch.target).ok,"change station")
	rejection("offset",mismatch,"b","join")
	# A closed end can be changed to another actual road on the same draft.
	var retry:=endpoint_fixture("retry",1.0,0.0)
	var initial:Dictionary=retry.target.duplicate()
	var h:Dictionary=retry.book.by_id[initial.id]
	var at:Vector3=Book.frame(h,initial.t,initial.lane).p
	var d:Vector3=Book.frame(h,initial.t,initial.lane).d
	var other:=add(retry.book,at-d*70,at+d*170,1)
	# The second host is a binding fixture, not a clearance verdict.
	retry.target={"id":other,"t":70.0/240,"lane":1}
	expect(retry.draft.bind_end(retry.book,false,retry.target).ok,"select closed host")
	retry.book.by_id[other].closed=true
	rejection("closed_retry",retry,"b","target_closed")
	expect(retry.draft.bind_end(retry.book,false,initial).ok,"explicitly select different host")
	var recovered:Dictionary=retry.draft.preview(retry.book)
	expect(recovered.ok and recovered.spec.b.id==initial.id and recovered.spec.a.id==retry.source.id and retry.book.past.size()==3,"same draft ready")
	locator_rows.retry=recovered
	var partial:=endpoint_fixture("partial",1.0,0.0)
	var stroke:=Draft.new()
	partial.draft=stroke
	var origin:Vector3=partial.free.points[0]
	expect(stroke.add_point(origin).ok and stroke.bind_end(partial.book,true,partial.source).ok and stroke.add_point(origin+Vector3.RIGHT*20,"line").ok,"first span")
	expect(stroke.add_point(partial.free.points[-1],"s",400.0).ok and stroke.bind_end(partial.book,false,partial.target).ok,"oversized final sway")
	rejection("partial_samples",partial,"b","handle")
	var partial_plan:Dictionary=locator_rows.partial_samples.plan
	expect(not partial_plan.points.is_empty() and partial_plan.points[-1].distance_to(partial_plan.pos)>1 and partial_plan.sample_index==-1,"prefix is not the endpoint")
	var gap:=endpoint_fixture("grade",0.35,0.25,false,3.2)
	gap.draft.grade_limit=1.0
	var grade:Dictionary=gap.draft.preview(gap.book)
	expect(not grade.ok and grade.code=="grade_limit" and grade.index==-1 and not grade.has("side") and grade.hint==Draft.Path.HINT.grade_limit,"global failure kept")
	locator_rows.grade=grade


func sequence_test() -> void:
	if locator_mode != "new":
		return
	var book := Book.new()
	book.data = Book.fresh("empty")
	var pairs := []
	for i in 3:
		var yaw := float(i)*0.41
		var forward := Vector3.RIGHT.rotated(Vector3.UP,yaw).normalized()
		var start := Vector3(float(i)*1000.0-60.0,5.0,12.0)
		var lane := 2
		var side := forward.cross(Vector3.UP).normalized()
		var source_t := (35.0+float(i)*5.0)/100.0
		if "--drift" in OS.get_cmdline_user_args(): source_t=0.35+float(i)*0.05
		var a0 := start-forward*(200.0*source_t)-side*Center.offset({"lanes":2},lane)
		var source_id := add(book,a0,a0+forward*200.0,2)
		var draft = factory.new()
		draft.lanes=1
		draft.grade_limit=9.0
		var source={"id":source_id,"lane":lane,"t":source_t}
		expect(draft.add_point(Book.frame(book.by_id[source_id],source_t,lane).p).ok
			and draft.bind_end(book,true,source).ok and draft.add_arc(100.0,90.0,5.0).ok,
			"sequence source and curve "+str(i))
		var free: Dictionary=draft.preview(book)
		expect(free.get("ok",false),"sequence free curve "+str(i))
		if not free.get("ok",false):
			continue
		var tangent: Vector3=free.tangents[-1]
		var direction:=Vector3(tangent.x,0.0,tangent.z).normalized()
		var right:=direction.cross(Vector3.UP).normalized()
		var target_t:=0.25
		var b0:Vector3=free.points[-1]-direction*(200.0*target_t)-right*Center.offset({"lanes":2},lane)
		var target_id:=add(book,b0,b0+direction*200.0,2)
		var target={"id":target_id,"lane":lane,"t":target_t}
		expect(draft.bind_end(book,false,target).ok,"sequence target bind "+str(i))
		pairs.append({"draft":draft,"source":source,"target":target})
	var fixture:=setup(book)
	var inspector:=Inspect.new()
	inspector.rebuild(book.roads)
	var ramp_ids:Array[String]=[]
	var uploads:Array=[]
	for i in pairs.size():
		var entry:Dictionary=pairs[i]
		var draft=entry.draft
		var before:Dictionary=book.data.duplicate(true)
		var rejected_pick:Dictionary=entry.target.duplicate()
		rejected_pick.t+=0.017
		expect(draft.bind_end(book,false,rejected_pick).ok,"select displaced target")
		var denied:Dictionary=draft.commit(book)
		expect(not denied.ok and denied.get("side")=="b" and denied.code=="join" and book.data==before and book.past.size()==6+i,"offset target stays editable")
		expect(draft.bind_end(book,false,entry.target).ok,"reselect same tool")
		locator_rows["retry_"+str(i)]=denied
		var preview:Dictionary=draft.preview(book)
		expect(preview.get("ok",false) and preview.get("mouths",[]).size()==2,
			"sequence full two-ended preview "+str(i))
		if not preview.get("ok",false):
			continue
		var saved:Dictionary=draft.commit(book)
		expect(saved.get("ok",false) and book.past[-1]==before,"sequence checkpoint "+str(i))
		if not saved.get("ok",false):
			continue
		ramp_ids.append(saved.id)
		var dirty:Dictionary=apply(fixture)
		var local:Dictionary=inspector.update_local(book.roads,dirty)
		expect(local==Inspect.analyze(book.roads),"sequence local/full inspection "+str(i))
		uploads.append(uploaded(fixture))
		var reopened= factory.new()
		expect(reopened.reopen(book,saved.id).ok,"sequence reopen "+str(i))
		var reopened_plan:Dictionary=reopened.preview(book)
		expect(reopened_plan.get("ok",false) and reopened_plan.points==book.by_id[saved.id].points,
			"sequence reopened geometry "+str(i))
	expect(ramp_ids.size()==3,"three independent connections")
	var final_upload:Dictionary=uploaded(fixture)
	var encoded:Dictionary=Guard.encode(book)
	if not encoded.ok:
		var roundtrip:=Book.new()
		roundtrip.load_json(JSON.stringify(book.data,"  ",true,true))
		roundtrip.generate()
		var changes:={}
		for road in book.roads:
			var diff:={}
			for key in road:
				if road[key]!=roundtrip.by_id[road.id].get(key):
					diff[key]=[road[key],roundtrip.by_id[road.id].get(key)]
			if not diff.is_empty(): changes[road.id]=diff
		locator_rows.roundtrip_changes=changes
		print("changed fields ",changes.keys())
		for key in changes: print(key,changes[key].keys())
	locator_rows.sequence_save={"ok":encoded.get("ok",false),"code":encoded.get("code",""),
		"id":encoded.get("id",""),"preview_count":encoded.get("preview",[]).size(),
		"text_bytes":encoded.get("text","").to_utf8_buffer().size()}
	var reloaded:=Book.new()
	expect(encoded.get("ok",false) and reloaded.load_json(encoded.text),"sequence save and reload")
	if encoded.get("ok",false):
		var full=setup(reloaded)
		for id in ramp_ids:
			var edit:=Draft.new()
			expect(edit.reopen(reloaded,id).ok and edit.preview(reloaded).points==book.by_id[id].points,"reopen saved ramp "+id)
		expect(final_upload==uploaded(full) and Inspect.analyze(reloaded.roads)==Inspect.analyze(book.roads),
			"sequence reload matches upload and full inspection")
		full.view.free()
	var undone := 0
	for reverse_i in range(ramp_ids.size()-1,-1,-1):
		var id:String=ramp_ids[reverse_i]
		expect(book.undo() and apply(fixture).has(id) and not book.by_id.has(id),"undo sequence "+str(reverse_i))
		if reverse_i>0: expect(uploaded(fixture)==uploads[reverse_i-1],"previous upload")
		undone+=1
	for i in range(undone):
		var id:String=ramp_ids[i]
		expect(book.undo(true) and apply(fixture).has(id) and book.by_id.has(id),"redo sequence "+str(i))
		expect(uploaded(fixture)==uploads[i],"redo restores exact upload "+str(i))
	locator_rows.sequence={"ids":ramp_ids,"upload_hashes":uploads.map(func(v):return hash(v)),"undo_count":undone,
		"inspection":Inspect.analyze(book.roads),"roads":book.roads.duplicate(true),"input":book.data.duplicate(true)}
	fixture.view.free()


func start_cases() -> void:
	if not prepare_output():return
	locator_mode="new"
	mode=locator_mode
	factory=Draft
	validate_closed_cases()
	validate_binding_failures()
	validate_terminal_semantics()
	more_cases()
	sequence_test()
	var file:=FileAccess.open(qa_path.path_join("cases.json"),FileAccess.WRITE)
	if file==null:
		push_error("could not write manual locator cases")
		quit(2)
		return
	file.store_string(JSON.stringify(serial(locator_rows),"",true,true))
	file.close()
	var summary:=FileAccess.open(qa_path.path_join("summary.json"),FileAccess.WRITE)
	if summary!=null:
		summary.store_string(JSON.stringify({"mode":locator_mode,"passed":passed,"failed":failed,
			"generated_at_unix":Time.get_unix_time_from_system()},"",true,true))
		summary.close()
	print("manual_locator mode=",locator_mode," passed=",passed," failed=",failed)
	quit(int(failed>0))
