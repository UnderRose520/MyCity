extends "res://tests/branch_touch_test.gd"
## Public gestures from blank. Use real picked stations, including after pinch.
## An isolated one-way junction is checked with branch(), never a fake return port.

func merge_pair(index:int,reverse:bool):
	checkpoint("blank")
	await blank()
	checkpoint("through")
	var c=ui.map_rect.get_center()
	var axis=Vector2.RIGHT.rotated((index-2)*0.048)*(-1.0 if reverse else 1.0)
	await make_line(c-axis*165,c+axis*165,3)
	var host=app.book.roads[0]
	var original=host.points.duplicate()
	var start_step=steps.size()
	checkpoint("approach")
	await enter("smooth")
	var order=[1,host.lanes]
	if reverse:order.reverse()
	for j in 2:
		var lane=order[j]
		var target=Book.frame(host,0.56+index*0.004,2)
		var out=world(Book.frame(host,0.56+index*0.004,lane).p)-world(target.p)
		var forward=world(target.p+target.d*20)-world(target.p)
		var p=world(target.p)-forward.normalized()*118+out.normalized()*87
		await aim(p)
		await aim(world(target.p))
		if curve.bindings.get(1,{}).get("id")!=host.id:await abort("Did not pick through road")
		var station=curve.bindings[1].t
		if curve.bindings[1].lane!=2:
			await press("repick_end")
			await press("choose_2")
		var plan=curve.result
		if not plan.has("trim_failure"):await abort("Middle lane must not cut through adjacent lane")
		check(plan.ok and not plan.verified and plan.side=="b" and plan.trim_failure=="mouth_host","Editable, unverified end")
		var state=[app.book.data,app.book.past,app.book.future,app.network.revision,curve.bindings,curve.draft.knots].duplicate(true)
		if j==0:
			var span=Vector2(60,0)
			await pair_move(c-span,c+span,c-span*1.04,c+span*1.04,"pinch")
		await shot("pending_"+str(j))
		var cam=camera()
		await press("ok")
		check(ui.note.visible and ui.note.text.contains("终点 2" if Lang.code=="zh" else "To 2"),"Hint names exact lane button")
		check(ui.note.size.y<=48 and not ui.note.get_rect().grow(13).has_point(world(plan.pos)),"Compact hint clears marker")
		check(camera()==cam and state==[app.book.data,app.book.past,app.book.future,app.network.revision,curve.bindings,curve.draft.knots],"Failed confirmation preserves complete draft")
		rejected.append({"case":tag,"binding":curve.bindings[1],"side":plan.side,"code":plan.trim_failure,
			"pos":plan.pos,"anchor":plan.anchor_pos,"note":ui.note.text,"rect":ui.note.get_rect()})
		await shot("blocked_"+str(j))
		await press("repick_end")
		await shot("choose_"+str(j))
		await press("choose_"+str(lane))
		if curve.result.get("mouths",[]).size()!=1:await abort("No opening after correction "+str(curve.result.get("trim_failure")))
		check(curve.bindings[1].t==station and curve.bindings[1].lane==lane and curve.draft.knots[0]==state[-1][0],"Only lane changed")
		var preview=curve.result.points
		var mouth=curve.result.mouths
		check(not mouth[0].start and mouth[0].host==host.id,"Preview arrival")
		await shot("corrected_"+str(j))
		await press("ok")
		if app.book.roads.size()!=j+2:await abort("Cannot build merge "+ui.note.text)
		var rd=app.book.roads.back()
		check(rd.points==preview and rd.mouths==mouth and rd.target_lane==lane and rd.target_t==station,"Exact merge")
		check(app.book.past.back()==state[0] and app.network.revision==state[3]+1 and app.report.issues.is_empty(),"One clean change")
		check(curve.idle() and curve.bindings.is_empty() and curve.draft.lanes==1 and curve.mode=="smooth","Ready for next approach")
		builds.append({"case":tag,"id":rd.id,"lane":lane,"t":station,"cuts":mouth,"points":preview.size()})
		await shot("built_"+str(j))
		checkpoint("second" if j==0 else "finish")
	await press("done")
	var labels=steps.slice(start_step).map(func(s):return s[2])
	check(labels.count("draw")==1 and labels.count("curve")==1 and not labels.has("menu"),"One tool entry")
	var saved=app.book.data.duplicate(true)
	await press("undo")
	check(app.book.roads.size()==2 and app.book.roads[0].points==original,"Only second approach removed")
	await press("redo")
	check(app.book.data==saved,"Undo and redo exact")
	await press("save")
	var name=ui.input.text+".json"
	await press("ok")
	if ui.page=="confirm":await press("ok")
	var lang=Lang.code
	await press("menu")
	await press("settings")
	await press("lang")
	await press("menu")
	await press("open")
	await press("file_"+name)
	check(Lang.code!=lang and app.book.roads.size()==3 and app.book.roads[0].points==original and app.report.issues.is_empty(),"Cross-language reload")
	var env=load("res://core/lane_envelope.gd").new()
	check(env.refresh(app.road_view),"Actual barriers")
	for j in 2:
		var rd=app.book.roads[j+1]
		check(rd.target_lane==order[j] and rd.target==host.id and rd.mouths.size()==1,"Restored openings")
		for model in ["car","bus","truck"]:
			var result=env.branch(rd.id,model)
			check(result.ok and result.verified and result.path.size()==2 and result.path[1].lane==order[j],"Correct lane and actual sweep "+model)
			coverage.append({"case":tag,"road":rd.id,"vehicle":model,"result":result})
	await shot("reopened")
	completed.append({"case":tag,"labels":labels,"order":order,"steps":labels.size()})
	checkpoint("")
	dump()

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	render=DisplayServer.get_name()!="headless"
	out_dir=ProjectSettings.globalize_path("res://.local/qa/p1i/release/merge_touch/")+("render/" if render else "logic/")
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	for i in CASES.size():
		var s=CASES[i]
		screen=Vector2i(s[0],s[1])
		root.size=screen
		await frames(10)
		for lang in ["zh","en"]:
			tag="%s_%d_%d"%[lang,s[0],s[2]]
			app.language(lang)
			ui.sim_insets=Vector4(s[2],3 if s[2] else 0,s[3],9 if s[2] else 0)
			ui.resize()
			await frames(6)
			print("Testing ",tag)
			await merge_pair(i,lang=="en")
		if "--quick" in OS.get_cmdline_user_args():break
	check(misses.is_empty(),"Every map tap registered")
	dump()
	print("merge_touch_test passed=",passed," failed=",failed," cases=",completed.size()," sweeps=",coverage.size()," screenshots=",screenshots)
	quit(mini(1,failed))
