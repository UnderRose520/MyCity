extends "res://tests/draft_lift_test.gd"
## Repeat the physical tap sequence at the corresponding logical positions.
func px(x,y):
	return Vector2(x,y)/3.25

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	options=[]
	started=Time.get_ticks_msec()
	out_dir="res://.local/qa/p1i/release/phone_steps/"
	render=true
	DirAccess.make_dir_recursive_absolute(out_dir)
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(5)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	screen=Vector2i(821,369)
	root.size=screen
	await frames(6)
	tag="zh_821"
	app.language("zh")
	ui.sim_insets=Vector4(52,3,8,9)
	ui.resize()
	await frames(4)
	checkpoint("phone")
	await press("menu")
	await press("templates")
	await press("new_empty")
	await press("ok")
	await touch(px(2493,1083),"draw")
	await tap(px(1050,515))
	await tap(px(1628,630))
	await touch(px(1573,1090),"draw_settings")
	await drag(px(355,685),px(643,685),"lift")
	check(app.first.y==8 and app.last.y==8,"8 m both ends")
	await touch(px(465,1075),"undo")
	await touch(px(578,1085),"redo")
	await touch(px(2488,1083),"ok")
	check(app.book.roads.size()==1 and app.book.roads[0].points[0].y==8 and app.book.roads[0].points[-1].y==8,"8 m road")
	await shot("built")
	await tap(px(2073,695))
	await touch(px(1898,1085),"draw_settings")
	await drag(px(313,903),px(1225,903),"height")
	await shot("steep")
	check(ui.review.tail.eligible() and app.last.y==34,"34 m warning")
	if not failed:
		var original=app.book.data.duplicate(true)
		await touch(px(2490,1083),"ok")
		await frames(45)
		check(app.book.data==original and ui.review.tail.active() and not ui.review.tail.candidate.is_empty(),"Review no auto-commit")
		await shot("after_tap")
		if not failed:
			var choice=ui.review.tail.state
			print("Grade ",choice.original_peak," -> ",choice.peak," end ",choice.from_y," -> ",choice.to_y)
			await press("cancel")
			check(app.book.data==original and app.last.y==34 and ui.page=="draw_settings","Cancel restores height and drawer")
			await touch(px(2490,1083),"ok")
			await frames(45)
			await press("ok")
			check(app.book.roads.size()==2 and app.report.issues.is_empty(),"Accept reviewed grade")
			await shot("applied")
	dump()
	print("phone_steps_test passed=",passed," failed=",failed," screenshots=",screenshots)
	quit(int(failed>0))


