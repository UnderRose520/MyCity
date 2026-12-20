extends SceneTree
## Run in a QA profile. Optional -- --capture stores desktop frames under .local/qa/p1i/release/ui/desktop.
const Lang = preload("res://core/i18n.gd")
var app
var passed := 0
var failures := 0
var captures := 0
var han := RegEx.new()
var capture := false

func _initialize() -> void:
	call_deferred("_run")

func check(value: bool, message: String) -> void:
	if value:
		passed += 1
	else:
		failures += 1
		push_error(message)

func check_words(words: String, where: String) -> void:
	if Lang.code=="en" and not words.is_empty():
		check(han.search(words)==null,where+" · "+words)

func check_node(node: Node, where: String) -> void:
	if (node is Control or node is Window) and not node.visible:
		return
	if node is Button or node is Label:
		if node!=app.hud.actions.language:
			check_words(node.text,where)
		check_words(node.tooltip_text,where)
		check(node.size.x+1.0>=node.get_combined_minimum_size().x,where+" cropped "+node.text)
	if node is Window:
		check_words(node.title,where)
	if node is AcceptDialog:
		check_words(node.dialog_text,where)
		check_words(node.get_ok_button().text,where)
	if node is FileDialog or node is PopupMenu:
		return
	for child in node.get_children():
		check_node(child,where)

func audit(tag: String, screenshot:=false) -> void:
	for _i in 4:
		await process_frame
	var h=app.hud
	var where := Lang.code+"_"+tag
	check_node(h.root,where)
	check(h.panel.size.x<=h.panel.get_parent().size.x+1,where+" horizontal panel overflow "+str(h.panel.size.x))
	check(h.actions.export.get_global_rect().end.x<=h.root.size.x-16,where+" toolbar overflow")
	check(h.bottom.get_global_rect().end.x<=h.root.size.x-16,where+" status bar overflow")
	check(h.right_tools.get_global_rect().end.x<=h.root.size.x-16,where+" view controls overflow")
	if screenshot and capture:
		await RenderingServer.frame_post_draw
		var error=root.get_texture().get_image().save_png("res://.local/qa/p1i/release/ui/desktop/"+where+".png")
		check(error==OK,"Write "+where)
		captures += 1

func _run() -> void:
	capture = "--capture" in OS.get_cmdline_user_args() and DisplayServer.get_name()!="headless"
	DirAccess.make_dir_recursive_absolute("res://.local/qa/p1i/release/ui/desktop")
	han.compile("[一-龥]")
	Lang.init()
	var original := Lang.preference
	var placeholders := RegEx.new()
	placeholders.compile("%(?:\\.[0-9]+)?[dfs%]")
	var english: Dictionary = Lang.PACKS.en
	for key: String in english:
		var before := placeholders.search_all(key).map(func(m):return m.get_string())
		var after := placeholders.search_all(english[key]).map(func(m):return m.get_string())
		check(before == after, "Format mismatch for " + key)
	Lang.set_language("invalid")
	check(Lang.preference=="auto" and Lang.code in ["en","zh"],"Automatic locale")
	Lang.set_language("en")
	Lang.init()
	check(Lang.code=="en" and Lang.preference=="en","Preference persists")
	check(Lang.tr_text("缺键","fallback")=="fallback" and Lang.tr_text("缺键")=="缺键","Missing-key fallback")
	Lang.set_language("zh")
	check(Lang.tr_text("缺键","fallback")=="缺键","Chinese source fallback")
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	for _i in 3:await process_frame
	for locale in ["zh","en"]:
		var plan := JSON.stringify(app.book.data)
		var prev_mesh: int = app.road_view.get_child(0).get_instance_id()
		app.hud.actions.language.pressed.emit()
		await process_frame
		check(app.hud.locale_popup.visible,"Open language menu")
		app.hud.locale_popup.id_pressed.emit(app.hud.LOCALES.find(locale))
		app.hud.locale_popup.hide()
		check(Lang.code==locale,"Apply "+locale)
		check(JSON.stringify(app.book.data)==plan,"Changing language preserves blueprint")
		check(app.road_view.get_child(0).get_instance_id()==prev_mesh,"Changing language keeps road meshes")
		check(app.hud.title.text==Lang.tr_text("互通工坊"),"Toolbar language")
		app.template("clover")
		app.hud.note.hide()
		await audit("layout",true)
		for road in app.book.roads:
			check_words(road.name,"Generated road")
		app.locate("W_E")
		await audit("select",true)
		for tab in ["变换","车道","并行","节点"]:
			app.switch_tab(tab)
			if tab=="车道":
				app.book.edit("W_E").taper={"start":5,"end":95,"lanes":6,"fade":25}
				app.book.edit("W_E").kinds={"1":"bus","2":"shoulder","3":"closed"}
				app.rebuild()
				for issue in app.report.issues:
					check_words(issue.text,"Road inspector")
			await audit({"变换":"move","车道":"lanes","并行":"pair","节点":"nodes"}[tab],true)
		app.set_group(["W_E","E_W"])
		await audit("multi")
		app.set_mode("draw")
		app.toggle_pair("pair")
		await audit("draw",true)
		app.set_mode("link")
		await audit("link")
		app.template("cross")
		app.action("top")
		app.set_mode("link")
		for host in [["W_E",0.17],["N_S",0.83]]:
			var p=app.Book.frame(app.book.by_id[host[0]],host[1],3).p
			app.click(app.site.cam.unproject_position(p))
		check(app.junction.link.current(app) and not app.junction.link.result.ok,"Desktop risk")
		app.hud.note.hide()
		await audit("link_risk",true)
		app.action("auto_link")
		for frame in 40:
			if not app.junction.link.searching():break
			await process_frame
		check(not app.junction.link.proposal.is_empty(),"Desktop solution")
		await audit("link_offer",true)
		app.action("auto_link")
		check(app.junction.link.result.ok,"Desktop accepted")
		await audit("link_checked",true)
		app.set_mode("select")
		for key in ["check","routes","compare","help"]:
			app.action(key)
			await audit(key,true)
			if key=="help":app.hud.popup.hide()
			else:app.menu.hide()
		app.set_mode("select")
	app.language("auto")
	check(Lang.preference=="auto","Restore system language in app")
	Lang.set_language(original)
	print("i18n_test passed=",passed," failures=",failures," screenshots=",captures)
	quit(int(failures>0))
