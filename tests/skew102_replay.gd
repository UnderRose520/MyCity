extends "res://tests/ramp_supports_test.gd"
const Session = preload("res://core/direction_refit.gd")

var outcome := {"ok":true,"samples":[]}

func replay(f: Dictionary, session, req: Dictionary) -> Dictionary:
	var r := req
	if not req.ok:
		return r
	var before := state(f)
	for i in 3000:
		await process_frame
		r = session.advance(req.ticket,f.book)
		if r.get("done",true):
			break
	expect(state(f)==before,"102 request stays read-only")
	if not r.ok:
		expect(r.get("zh","")!="" and r.get("en","")!="","localized finite rejection")
	return r

func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		push_error("APPDATA is not isolated in the dedicated QA directory")
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not FileAccess.file_exists(args[0]):
		push_error("raw skew102 QA input not supplied")
		quit(2)
		return
	await run_sample(args[0])
	var out := {"passed":passed,"failed":failed,"samples":outcome.samples}
	var file := FileAccess.open("user://skew102_replay.json",FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify(out,"  ",true,true))
		file.close()
	print("skew102_replay passed=",passed," failed=",failed," outcome=",JSON.stringify(outcome.samples))
	quit(int(failed>0))

func run_sample(path: String) -> void:
	var root = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not root is Dictionary:
		expect(false,"read raw skew102 JSON")
		return
	var sample: Dictionary = {}
	for entry in root.get("cases",[]):
		if entry.get("label","")=="skew102":
			sample=entry
			break
	expect(not sample.is_empty(),"exact skew102 record exists")
	if sample.is_empty():
		return
	var book := Book.new()
	book.data=sample.base.duplicate(true)
	book.generate()
	var f := setup(book)
	var session := Session.new()
	var cfg: Dictionary = sample.config.duplicate(true)
	cfg.budget=int(cfg.get("budget",10))
	var original := state(f)
	var start := Time.get_ticks_usec()
	var guide: Dictionary = session.begin(book,f.audit,f.view,"C5",Vector3.ZERO,180,Vector3(0.65,0,-0.35),cfg)
	print("skew102 begin result ",guide)
	expect(guide.ok,"replay original rotated-refit request")
	if not guide.ok:
		f.view.free()
		return
	var req: Dictionary = session.choose(guide.ticket,book,0,0)
	expect(req.ok and req.get("change",{}).get("mode")=="refit","select the exact first anchors")
	if not req.ok:
		f.view.free()
		return
	var expected = sample.attempts[0].input.original
	for i in 2:
		var actual: Dictionary = req.change.anchors[i]
		expect(actual.id==expected[i].id and actual.lane==expected[i].lane and absf(actual.t-expected[i].t)<1e-9,
			"original selected lane and station "+str(i))
	var first := await replay(f,session,req)
	var raw_rejects: Array = sample.attempts[0].result.reject
	var expected_codes := raw_rejects.map(func(x):return x.get("code",x.get("reason","")))
	var actual_codes: Array = first.get("failures",[]).map(func(x):return x.get("code",x.get("cause","")))
	expect(actual_codes.size()>=expected_codes.size()
			and actual_codes.slice(0,expected_codes.size())==expected_codes,
		"102-degree original-family rejection prefix matches the frozen record")
	if actual_codes.size()>=expected_codes.size() and actual_codes.slice(0,expected_codes.size())==expected_codes:
		for i in raw_rejects.size():
			expect(absf(float(first.failures[i].get("gap",0.0))-float(raw_rejects[i].get("gap",0.0)))<0.00001,
				"102-degree original failure gap "+str(i))
	expect(not first.ok and first.tried==cfg.budget and first.get("retry_status","")=="budget",
		"old 102-degree sample is a bounded search result")
	expect(first.get("code","")!="direction" and first.get("retry_status","")!="impossible",
		"do not misclassify the finite search as geometry impossible")
	expect(state(f)==original,"failed first choice leaves document history and render intact")
	var first_summary := {"ok":first.get("ok",false),"code":first.get("code",""),"tried":first.get("tried",0),
		"retry_status":first.get("retry_status",""),"probes":first.get("probes",0),
		"remaining":first.get("remaining",-1),"expected_reject_codes":expected_codes,
		"actual_reject_codes":actual_codes,"failures":first.get("failures",[]).map(func(x):return {
			"code":x.get("code",""),"gap":x.get("gap",null),"other":x.get("other",""),
			"family":x.get("plan",{}).get("reverse_family",""),"bend":x.get("plan",{}).get("bend",null),
			"support":x.get("support","")})}
	var second := {"status":"not offered after finite budget exhaustion","moves":first.get("moves",[]).size()}
	expect(first.get("moves",[]).is_empty(),"budget exhaustion does not invent an unchecked move suggestion")
	if session.has_method("release"):
		session.release()
	outcome.samples.append({"label":"skew102","initial_micros":Time.get_ticks_usec()-start,"request":cfg,
		"anchors":expected,"first":first_summary,"after_explicit_move":second,"document_unchanged":state(f)==original})
	f.view.free()
	groups+=1
