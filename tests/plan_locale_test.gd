extends SceneTree
## Run with an isolated APPDATA. Scans literal mobile translations directly from
## the source; run the test in the project, not an exported executable.
const Lang = preload("res://core/i18n.gd")
const Book = preload("res://core/blueprint.gd")
const OUT := "res://.local/qa/p1i/release/ui/locale/"
const PLANS := "user://plans/"
# Format 1 as saved by 0.2.0. Keep this independent of Book.fresh() to catch
# accidental changes in the loader and defaults when a new schema is added.
const OLD_PLAN := """{
  "format":1,"kind":"cross","serial":3,
  "params":{"angle":90,"height":9,"lanes":3,"rotation":0,"scale":1.0},
  "edits":{
    "W_E":{"kinds":{"1":"bus","2":"closed"},"taper":{"start":40,"end":80,"lanes":4,"fade":20}},
    "C2":{"nodes":[{"t":0.5,"x":2,"y":1,"z":0}]}
  },
  "extra":[
    {"id":"C1","a":{"id":"W_E","lane":3,"t":0.17,"x":0,"y":0,"z":0},
     "b":{"id":"N_S","lane":3,"t":0.83,"x":0,"y":0,"z":0},"lanes":1,"bend":0,"lift":0},
    {"id":"C2","a":{"id":"","lane":0,"t":0,"x":-110,"y":0,"z":-45},
     "b":{"id":"","lane":0,"t":0,"x":160,"y":6,"z":-53},"lanes":2,"bend":8,"lift":2}
  ]
}"""
var app
var ui
var passed := 0
var errors := []
var han := RegEx.new()
var placeholders := RegEx.new()
var summary := {}

func _initialize() -> void:
	call_deferred("run")

func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		errors.append(label)
		print("FAIL ",label)

func signature(text: String) -> Array:
	return placeholders.search_all(text).map(func(m):return m.get_string())

func audit_translations() -> void:
	var source := FileAccess.get_file_as_string("res://ui/mobile.gd")+"\n"+FileAccess.get_file_as_string("res://ui/mobile_curve.gd")
	for module in ["mobile_mainlines","mobile_ports","junction_review","tail_review","draft_lift","mobile_repeat"]:
		source+="\n"+FileAccess.get_file_as_string("res://ui/"+module+".gd")
	# A solver issue can supply a complete, already formatted language pair.
	var ramp_source=FileAccess.get_file_as_string("res://ui/mobile_ramp.gd")
	check(ramp_source.count("ui.t(f.zh,f.en)")==1,"One dynamic solver translation")
	source+="\n"+ramp_source.replace("ui.t(f.zh,f.en)","")
	var calls := RegEx.new()
	var pairs := RegEx.new()
	calls.compile(r'(?<!func )\bt\s*\(')
	pairs.compile(r'\bt\s*\(\s*("(?:[^"\\]|\\.)*")\s*,\s*("(?:[^"\\]|\\.)*")\s*\)')
	var matches := pairs.search_all(source)
	check(matches.size()>50 and matches.size()==calls.search_all(source).size(),"All t(zh,en) calls extracted")
	var catalog := {}
	var variants := {}
	for item in matches:
		var zh: String = JSON.parse_string(item.get_string(1))
		var en: String = JSON.parse_string(item.get_string(2))
		check(not zh.strip_edges().is_empty() and not en.strip_edges().is_empty(),"Empty mobile text "+zh)
		check(han.search(en)==null,"Mixed-language translation "+en)
		check(signature(zh)==signature(en),"Placeholders "+zh)
		if catalog.has(zh):
			check(signature(catalog[zh])==signature(en),"Repeated key mismatch "+zh)
			if catalog[zh]!=en:
				variants[zh]=[catalog[zh],en]
		else:
			catalog[zh]=en
		if Lang.PACKS.en.has(zh):
			check(signature(Lang.PACKS.en[zh])==signature(en),"Desktop/mobile mismatch "+zh)
	summary.mobile_calls=matches.size()
	summary.mobile_keys=catalog.size()
	summary.context_variants=variants
	var table := FileAccess.open(OUT+"mobile-strings.json",FileAccess.WRITE)
	table.store_string(JSON.stringify({"entries":catalog,"context_variants":variants},"\t"))
	table.close()
	var key := "未知道路 %d  /  %.1f m"
	var fallback := "Unknown road %d  /  %.1f m"
	Lang.set_language("en")
	check(Lang.tr_text(key,fallback)%[3,9.5]=="Unknown road 3  /  9.5 m","English dynamic fallback")
	check(Lang.tr_text(key)%[3,9.5]=="未知道路 3  /  9.5 m","Source fallback")
	check(Lang.tr_text("第 %d 车道%s","Missing %d%s")%[2,Lang.tr_text("已封闭")]=="Lane 2 is closed","Dictionary precedes fallback")
	Lang.set_language("zh")
	check(Lang.tr_text(key,fallback)%[3,9.5]=="未知道路 3  /  9.5 m","Chinese dynamic fallback")

func frames(n:=3):
	for j in n:
		await process_frame

func press(id:String):
	if not ui.buttons.has(id):
		check(false,"Missing mobile button "+id+" in "+ui.page)
		return
	var b: Button = ui.buttons[id]
	if ui.scroll and ui.scroll.is_ancestor_of(b):
		ui.scroll.ensure_control_visible(b)
		await frames()
	var p := b.get_global_rect().get_center()
	check(ui.safe.has_point(p),"Button inside mobile screen "+id)
	check(not ui.accepts_map(p),"Action isolated from road selection "+id)
	for state in [true,false]:
		var click := InputEventMouseButton.new()
		click.position=p
		click.global_position=p
		click.button_index=MOUSE_BUTTON_LEFT
		click.pressed=state
		root.push_input(click,true)
	await frames()


func choose_language(id:String,expected:String):
	var original_page:String=ui.page
	var previous_data:Dictionary=app.book.data.duplicate(true)
	var previous_draft:Dictionary=ui.draft.duplicate(true)
	check(not ui.buttons.has("lang") and not ui.buttons.has("system"),"Language actions hidden in browser")
	await press("menu")
	await press("settings")
	check(ui.page=="settings" and ui.buttons.has("lang") and ui.buttons.has("system"),"Settings language actions")
	await press(id)
	check(Lang.preference==expected,"Persisted preference "+expected)
	if id=="system":
		var system:=OS.get_locale_language().to_lower()
		check(Lang.code==(system if Lang.PACKS.has(system) else "en"),"Resolved system language")
	else:
		check(Lang.code==expected,"Switched language "+expected)
	check(ui.page==original_page and ui.draft==previous_draft,"Restored drawer and draft")
	check(app.book.data==previous_data,"No translation written to road data")
	Lang.init()
	check(Lang.preference==expected,"Preference read back from disk")

func open_plan(file:String):
	await press("menu")
	await press("open")
	check(ui.page=="open","Open local plans drawer")
	var key := "file_"+file
	check(ui.buttons.has(key) and ui.buttons[key].text==file,"Filename preserved in list "+file)
	await press(key)
	check(ui.page=="" and ui.note.text==Lang.tr_text("已加载  ")+file,"Opened from mobile list "+file)

func save_plan(file:String):
	await press("save")
	check(ui.input.visible and ui.page=="save","Mobile save dialog")
	ui.input.text=file
	await press("ok")
	if ui.page=="confirm":
		check(ui.confirm_action=="overwrite" and ui._warning().ends_with(file),"Overwrite scope")
		await press("ok")
	check(ui.page=="" and ui.note.text==Lang.tr_text("已保存  ")+file,"Mobile saved "+file)
	check(FileAccess.file_exists(PLANS+file),"File present "+file)

func verify_plan(baseline:Dictionary,where:String):
	check(app.book.data.kind=="cross" and app.book.data.serial==3,where+" format")
	check(app.book.roads.size()==6 and app.report.routes.has("W>S"),where+" turns")
	check(JSON.stringify(app.book.data,"",true,true)==baseline.data,where+" all blueprint fields")
	check(app.report.routes==baseline.routes and app.report.length==baseline.length,where+" geometry totals")
	for road in app.book.roads:
		check(baseline.geometry.get(road.id)==road.points,where+" samples "+road.id)
		check((han.search(road.name)!=null)==(Lang.code=="zh"),where+" name "+road.name)
	check(not app.report.issues.is_empty(),where+" nonempty inspection")
	for issue in app.report.issues:
		check((han.search(issue.text)!=null)==(Lang.code=="zh"),where+" warning "+issue.text)

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		printerr("Run with an isolated profile under .local/qa/")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(OUT)
	DirAccess.make_dir_recursive_absolute(PLANS)
	han.compile("[一-龥]")
	placeholders.compile(r"%[-+0-9.]*[dfs%]")
	Lang.init()
	var original := Lang.preference
	audit_translations()
	var previous := Book.new()
	check(previous.load_json(OLD_PLAN),"0.2 format-1 import")
	previous.generate()
	var audit = preload("res://core/inspect.gd").analyze(previous.roads)
	var baseline := {"geometry":{},"data":JSON.stringify(previous.data,"",true,true),"routes":audit.routes,"length":audit.length}
	for road in previous.roads:baseline.geometry[road.id]=road.points
	var old_file := "原始格式-0.2.json"
	var file := FileAccess.open(PLANS+old_file,FileAccess.WRITE)
	file.store_string(OLD_PLAN)
	file.close()
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames()
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	root.size=Vector2i(844,390)
	await frames(8)
	check(root.get_visible_rect().size==Vector2(844,390),"Mobile viewport")
	await open_plan(old_file)
	verify_plan(baseline,"Legacy zh")
	for pair in [["zh","en","中文方案-02.json"],["en","zh","English-plan-02.json"]]:
		check(Lang.code==pair[0],"Save language "+pair[0])
		await save_plan(pair[2])
		var saved := FileAccess.get_file_as_string(PLANS+pair[2])
		check(JSON.parse_string(saved)==JSON.parse_string(OLD_PLAN),"Round trip all legacy data "+pair[2])
		check(han.search(saved)==null and not saved.contains("Mainline"),"No translated labels in data")
		await choose_language("lang",pair[1])
		check(Lang.code==pair[1],"Switch language "+pair[1])
		verify_plan(baseline,"Live switch "+pair[1])
		app.template("empty")
		ui.sync()
		await frames()
		check(app.book.roads.is_empty(),"Clear before reload")
		await open_plan(pair[2])
		verify_plan(baseline,"Mobile reload "+pair[1])
	check(FileAccess.get_file_as_string(PLANS+old_file)==OLD_PLAN,"Original legacy fixture preserved")
	await choose_language("system","auto")
	verify_plan(baseline,"System preference")
	Lang.set_language(original)
	summary.passed=passed
	summary.failures=errors
	summary.viewport=str(root.size)
	summary.files=DirAccess.get_files_at(PLANS)
	var report := FileAccess.open(OUT+"report.json",FileAccess.WRITE)
	report.store_string(JSON.stringify(summary,"\t"))
	report.close()
	print("plan_locale_test ",summary)
	quit(int(not errors.is_empty()))
