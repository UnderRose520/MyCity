extends SceneTree
## Geometric counterexamples only. Public construction evidence is generated
## separately by mainlines_test and continuous_test via screen events.
const Book=preload("res://core/blueprint.gd")
const Audit=preload("res://core/ramp_clearance.gd")
const Inspect=preload("res://core/inspect.gd")
const Guard=preload("res://core/road_guard.gd")
var app
var gate
var passed=0
var failed=0
var heading=0.0
var mirror=1.0
var samples=[]

func _initialize():
	call_deferred("run")

func expect(ok:bool,msg:String):
	if ok:passed+=1
	else:
		failed+=1
		print("FAIL ",msg)

func point(x,y,z):
	var v=Vector3(x,y,z*mirror).rotated(Vector3.UP,heading)+Vector3(41.45,0,-97.6)
	return {"id":"","t":0.0,"lane":0,"x":v.x,"y":v.y,"z":v.z}

func add(a,b,lanes=1):
	return app.book.add_link({"a":a,"b":b,"lanes":lanes,"lift":0,"bend":0})

func pick(id,t,lane=1):
	var p=Book.frame(app.book.by_id[id],t,lane).p
	return {"id":id,"t":t,"lane":lane,"x":p.x,"y":p.y,"z":p.z}

func begin():
	app.reset_pick()
	app.book.data=Book.fresh("empty")
	app.book.past.clear()
	app.book.future.clear()

func prepare(a,b,ta=1.0,tb=0.0):
	app.rebuild(false,true)
	app.set_mode("link")
	app.first=pick(a,ta)
	app.last=pick(b,tb)
	app.refresh_preview()

func state():
	return [app.book.data,app.book.roads,app.book.past,app.book.future,app.network.revision,app.first,app.last,app.pen,app.site.focus,app.site.span].duplicate(true)

func evidence(label,expected):
	var road=app.book.make_custom(app.link_spec(app.last))
	var result=gate.result
	expect(gate.current(app) and result.get("code","ok")==expected,label+" "+str(result))
	var old=state()
	var report=Inspect.analyze(app.book.roads+[road])
	var hazards=report.issues.filter(func(p):return p.id==road.id or p.get("other")==road.id)
	var local=app.audit.probe_link(road)
	if expected in ["surface_gap","beam","grade","ok"]:
		expect(hazards==local.issues,label+" ordinary vs full strip")
	var full=Audit.new()
	full.rebuild(app.book.roads,app.terrain)
	var view=app.road_view
	var snap=view.preview_supports(road)
	var brute=full.check_affected(road,snap,Audit.DEFAULT_CLEAR,false)
	var reference=full.check_link(road,snap)
	var probe=gate._clearance(app,road)
	expect(probe.issues==reference.issues and probe.clear==reference.clear and probe.verified==reference.verified,label+" scoped solids equal global")
	expect(brute.issues.filter(func(h):return h.id==road.id or h.other==road.id)==probe.issues.filter(func(h):return h.id==road.id or h.other==road.id),label+" brute-force overlap agreement")
	var checks=gate.checks
	for n in 5:app.refresh_preview()
	expect(checks==gate.checks,label+" cache")
	var record={"label":label,"heading":heading,"mirror":mirror,"result":result,"full":hazards,"supports":probe.issues,"ignored_previous":brute.issues.size()-probe.issues.size(),"exempt":full.stats.exempt,"roads":app.book.roads.size(),"local":gate._solids._roads.size()}
	samples.append(record)
	if expected!="ok":
		expect(not app.action("apply") and state()==old and app.junction.last.code==expected,label+" No publication")
	else:
		expect(result.ok and hazards.is_empty() and probe.clear,label+" valid connection")
		expect(app.action("apply")==true and app.book.past.back()==old[0],label+" Build")
		expect(app.report.issues==report.issues,label+" after build")
		expect(app.book.roads[-1].points==road.points,label+" geometry exact")
		var after=app.book.data.duplicate(true)
		app.action("undo")
		expect(app.book.data==old[0],label+" undo")
		app.action("redo")
		expect(app.book.data==after,label+" redo")

func crosses():
	for y in [-1.0,0.0,3.0,6.04,8.7]:
		begin()
		var a=add(point(-165,0,0),point(-65,0,0))
		var b=add(point(65,0,0),point(165,0,0))
		if y>=0:add(point(-17,y,-80),point(17,y,80))
		for i in 4:add(point(-20,12,400+65*i),point(190,12,400+65*i))
		prepare(a,b)
		var code="ok" if y<0 or y>7 else ("beam" if y>6 else "surface_gap")
		evidence("third road y="+str(y),code)
		expect(samples[-1].local<samples[-1].roads,"Far roads not included")
		if code=="beam":
			expect(gate.result.issue.gap<5.0 and gate.result.issue.surface_gap>=6.0,"Soffit, not pavement")

func search():
	app.auto_link()
	for i in 80:
		if not gate.searching():break
		gate.step_search(app)
	expect(not gate.searching() and gate.proposal.get("attempts",0)>0,"Complete real search")

func negative():
	begin()
	var a=add(point(-100,0,0),point(-6,0,0))
	var b=add(point(6,1.4,0),point(100,1.4,0))
	prepare(a,b)
	evidence("short climb","grade")
	var prior=state()
	search()
	expect(gate.proposal.get("grade_override",false) and gate.proposal.get("grade")==gate.result.issue.grade_percent,"Offer only the measured grade after trials")
	expect(prior==state(),"Offering explicit grade choice does not change the draft")
	app.auto_link()
	expect(gate.keeping_grade(app) and gate.result.ok and gate.result.grade_overridden and gate.result.verified,"Explicit override still runs geometry and clearance")
	app.change("pen","lanes",2)
	expect(not gate.keeping_grade(app) and not app.link_spec(app.last).has("grade_override"),"Changing lane count clears consent")
	app.change("pen","lanes",1)
	expect(not gate.keeping_grade(app) and not gate.result.ok,"Reverting lanes does not renew consent")
	search()
	app.auto_link()
	app.cancel()
	expect(not gate.keeping_grade(app) and app.last.is_empty(),"Cancel accepted grade")
	prepare(a,b)
	search()
	app.auto_link()
	app.book.data.passage={"blocked":[b]}
	expect(not gate.keeping_grade(app) and not app.action("apply"),"Stale consent cannot cross a road closure")
	app.book.data.erase("passage")
	prepare(a,b)
	search()
	app.auto_link()
	var draft=app.book.make_custom(app.link_spec(app.last))
	expect(draft.grade_override and Inspect.analyze(app.book.roads+[draft]).issues.any(func(x):return x.id==draft.id and x.get("severity")=="advisory" and x.get("grade_override",false)),"Flag the noncompliant grade for inspection")
	var base=app.book.data.duplicate(true)
	expect(app.action("apply") and app.book.data.extra[-1].get("grade_override",false),"Commit accepted grade marker")
	var saved=Guard.encode(app.book)
	var reopened=Book.new()
	var loaded=saved.ok and reopened.load_json(saved.text)
	if loaded:reopened.generate()
	expect(loaded and reopened.data.extra[-1].get("grade_override",false) and reopened.by_id.get("C3",{}).get("grade_override",false),"Serialize accepted grade marker")
	app.action("undo")
	expect(app.book.data==base,"Undo accepted grade")
	app.action("redo")
	var redone=Guard.encode(app.book)
	expect(redone.ok and redone.text==saved.text and app.book.by_id.get("C3",{}).get("grade_override",false),"Redo accepted grade")
	# An explicit grade choice cannot waive an unrelated physical overlap.
	begin()
	a=add(point(-100,0,-50),point(-6,0,-50))
	b=add(point(6,1.4,-50),point(100,1.4,-50))
	# Intersect the actual short connector near its lane-frame offset. The
	# previous fixture crossed the same XY coordinate 25 m away from the link.
	add(point(0,0.7,-60),point(0,0.7,-10))
	prepare(a,b)
	var unsafe=app.link_spec(app.last)
	unsafe.grade_override=true
	var checked=gate.evaluate(app,app.book.make_custom(unsafe))
	expect(not checked.ok and checked.code=="surface_gap" and gate.result.code=="surface_gap","Physical overlap takes priority over grade")
	expect(not gate.commit(app,app.book.make_custom(unsafe)).ok,"Unconfirmed grade flag refused")
	# A high crest on a clear road can be repaired without moving either end.
	begin()
	a=add(point(-150,0,0),point(-55,0,0))
	b=add(point(55,0,0),point(150,0,0))
	prepare(a,b)
	app.change("pen","lift",12)
	expect(gate.result.get("code")=="grade","High crest requires a decision")
	prior=state()
	search()
	expect(prior==state() and gate.proposal.has("lift") and gate.proposal.grade<=Inspect.MAX_GRADE,"Find a compliant shape without editing")
	var offered=gate.proposal.duplicate()
	app.auto_link()
	expect(gate.result.ok and not gate.keeping_grade(app) and gate.result.grade==offered.get("grade") and app.pen.lift==offered.get("lift") and [app.first,app.last]==[prior[5],prior[6]],"Use only offered geometry at fixed anchors")
	expect(app.action("apply") and not app.book.data.extra[-1].has("grade_override"),"Build repaired grade without override")
	begin()
	a=add(point(-100,0,0),point(-6,0,0))
	b=add(point(6,1.4,0),point(100,1.4,0))
	prepare(a,b)
	app.auto_link()
	app.cancel()
	expect(not gate.searching() and gate.proposal.is_empty() and app.last.is_empty() and not gate.keeping_grade(app),"Cancel leaves no grade acceptance")
	begin()
	a=add(point(-150,0,0),point(-55,0,0))
	b=add(point(55,0,0),point(150,0,0))
	app.book.data.passage={"vehicle":"car"}
	for kind in ["closed","shoulder","bus"]:
		app.book.edit(b).kinds={"1":kind}
		prepare(a,b)
		evidence("Lane "+kind,{"closed":"lane_closed","shoulder":"shoulder","bus":"bus_only"}[kind])
	app.book.data.passage.vehicle="bus"
	expect(not gate.current(app),"Vehicle changes expire preview")
	app.refresh_preview()
	expect(gate.result.ok,"Bus permitted on bus lane")
	app.book.data.passage.blocked=[b]
	expect(not gate.current(app),"Blocked road changes expire preview")
	app.refresh_preview()
	evidence("Configured road closure","road_closed")
	app.book.data.erase("passage")
	app.book.edit(b).kinds={}
	prepare(a,b)
	var rd=app.book.make_custom(app.link_spec(app.last))
	var wrong=rd.duplicate(true)
	wrong.points[1]=wrong.points[0]-(rd.points[1]-rd.points[0])
	expect(gate.evaluate(app,wrong).code=="wrong_direction","Reverse")
	wrong=rd.duplicate(true)
	wrong.points[-1]+=Vector3(0,0.15,0)
	expect(not gate.evaluate(app,wrong).ok,"Misaligned tip")
	app.book.future.append(Book.fresh("empty"))
	app.pen.lift=0.5
	var old=state()
	expect(not app.action("apply") and app.junction.last.code=="stale" and state()==old,"No stale build, keep redo")
	app.pen.lift=0.0
	app.refresh_preview()
	var snap=app.road_view.preview_supports(rd)
	var prior_checks=gate.checks
	var prior_revision=app.network.revision
	app.rebuild(false,true)
	expect(not snap.complete and app.network.revision>prior_revision,"Rebuild invalidates snapshot")
	expect(gate.current(app) and gate.checks>prior_checks,"Desktop automatically rechecks changed revision")
	app.refresh_preview()
	app.book.edit(b).kinds={"1":"closed"}
	app.rebuild()
	old=state()
	expect(not app.action("apply") and state()==old,"Closure after preview")
	begin()
	a=add(point(-150,0,0),point(-55,0,0))
	b=add(point(55,0,0),point(150,0,0))
	add(point(-100,0,30),point(100,0,30))
	add(point(0,0,14),point(0,0,50))
	prepare(a,b)
	expect(not app.report.issues.is_empty(),"Existing unrelated warning")
	evidence("preserve prior warning","ok")
	expect(not app.report.issues.is_empty(),"Unrelated warning still present")

func originals():
	# Read the serialized inputs captured by the old touch replay, never
	# substitute their maps for the public build/correction tests.
	var base="res://.local/qa/p1g/base/.local/qa/p1g/probe/logic/"
	if not DirAccess.dir_exists_absolute(base):base="res://build/P1G/original/probe/"
	var count=0
	for name in DirAccess.get_files_at(base):
		if not name.ends_with(".json") or name=="report.json":continue
		var doc=JSON.parse_string(FileAccess.get_file_as_string(base+name))
		begin()
		expect(app.book.load_json(JSON.stringify(doc.input,"",true,true)),"Archive format 1 "+name)
		app.rebuild(false,true)
		var before=app.book.data.duplicate(true)
		app.set_mode("link")
		app.first=doc.spec.a
		app.last=doc.spec.b
		app.refresh_preview()
		var candidate=app.book.make_custom(app.link_spec(app.last))
		var full=Audit.new()
		full.rebuild(app.book.roads,app.terrain)
		var snap=app.road_view.preview_supports(candidate)
		var brute=full.check_affected(candidate,snap,Audit.DEFAULT_CLEAR,false)
		var local=gate._clearance(app,candidate)
		var reference=full.check_link(candidate,snap)
		expect(reference.issues==local.issues and reference.clear==local.clear,"original scope "+name)
		var visible=brute.issues.filter(func(h):return h.id==candidate.id or h.other==candidate.id)
		expect(visible==local.issues.filter(func(h):return h.id==candidate.id or h.other==candidate.id),"original brute force "+name)
		var strip=Inspect.analyze(app.book.roads+[candidate]).issues.filter(func(p):return p.id==candidate.id)
		var blocking=strip.filter(func(p):return p.get("code","")!="grade")
		var has_grade=strip.any(func(p):return p.get("code","")=="grade")
		expect(gate.result.ok==(local.clear and blocking.is_empty() and (not has_grade or candidate.get("grade_override",false))),"original parity "+name)
		if name.contains("_C6") and not brute.issues.is_empty():
			expect(gate.result.ok and local.issues.is_empty(),"Prior cap overlap not recounted "+name)
		var bytes=Guard.encode(app.book)
		expect(bytes.ok and app.book.data==before,"Safe reload, original unchanged "+name)
		samples.append({"label":name,"result":gate.result,"full":strip,"new_solids":local.issues,"all":brute.issues.size(),"old":brute.issues.size()-local.issues.size(),"exempt":full.stats.exempt})
		count+=1
	expect(count==36,"36 archived ordinary combinations")

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await process_frame
	gate=app.junction.link
	for angle in [0.0,0.463,-1.993,2.715]:
		heading=angle
		for hand in [-1,1]:
			mirror=hand
			crosses()
	negative()
	originals()
	var path="user://" if "--profile-output" in OS.get_cmdline_user_args() else "res://.local/qa/p1i/release/"
	var f=FileAccess.open(path+"safety.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"samples":samples,"checks":gate.checks,"cache_hits":gate.cache_hits,"passed":passed,"failed":failed},"\t",true,true))
	f.close()
	print("link_safety_test passed=",passed," failed=",failed," checks=",gate.checks," cache_hits=",gate.cache_hits," rows=",samples.size())
	quit(int(failed>0))
