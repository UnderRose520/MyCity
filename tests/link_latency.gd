extends "res://tests/continuous_test.gd"
## The same test runs on 0.3.6 and current using the original six end taps.
var rows=[]
var capture_timing=false
var sample={}

func touch(p:Vector2,label:String):
	if not capture_timing:
		await super.touch(p,label)
		return
	var building=label=="ok"
	var final_pick=label=="map" and not app.first.is_empty()
	if not building and not final_pick:
		await super.touch(p,label)
		return
	steps.append([tag,phase,label,str(p)])
	await send(p,true)
	var ev=InputEventScreenTouch.new()
	ev.index=0
	ev.position=p
	ev.pressed=false
	var rev=app.network.revision
	var tick=Time.get_ticks_usec()
	Input.parse_input_event(ev)
	Input.flush_buffered_events()
	var end=Time.get_ticks_usec()
	trace.append([tag,phase,tick,0,"up",p.x,p.y])
	pointers.erase(0)
	await RenderingServer.frame_post_draw
	var draw=Time.get_ticks_usec()
	await process_frame
	var frame=Time.get_ticks_usec()
	var key="submit" if building else "preview"
	sample[key+"_ms"]=(end-tick)*0.001
	sample[key+"_post_draw_ms"]=(draw-tick)*0.001
	sample[key+"_next_frame_ms"]=(frame-tick)*0.001
	if building:
		check(app.network.revision==rev+1,"Built by first frame")
		sample.update=app.last_update.duplicate(true)
		sample.issues=app.report.issues.duplicate(true)
		sample.camera=app.site.span
		rows.append(sample)
		sample={}
	else:
		sample.a=app.first.duplicate()
		sample.b=app.last.duplicate()
		sample.tag=tag
		sample.warmup=tag.ends_with("_warmup")
		check(app.network.revision==rev and not app.last.is_empty(),"Preview only")
		if app.junction.get("link")!=null:
			var gate=app.junction.link
			check(gate.current(app) and gate.result.ok and gate.result.verified,"Complete check")
			sample.nearby=gate.result.neighbors
			sample.scoped=gate._solids._roads.size()
			sample.verified=gate.result.verified
	await frames(3)

func run():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--dest="):out_dir=arg.trim_prefix("--dest=")+"/"
	if not out_dir.contains("/.local/qa/"):
		quit(2)
		return
	app=load("res://main.tscn").instantiate()
	root.add_child(app)
	await frames(6)
	if not app.mobile_enabled:app.toggle_mobile()
	ui=app.mobile
	curve=ui.curve
	screen=Vector2i(821,369)
	root.size=screen
	await frames(6)
	app.language("zh")
	ui.sim_insets=Vector4(8,3,52,9)
	ui.resize()
	await frames(5)
	tag="zh_821_warmup"
	await blank()
	await zoom_pair(ui.map_rect.get_center(),0.49)
	await draw_ten()
	for iteration in range(-1,5):
		tag="zh_821_"+("warmup" if iteration<0 else str(iteration))
		capture_timing=true
		await regular()
		capture_timing=false
		checkpoint("undo")
		for n in 3:await press("undo")
		check(app.book.roads.size()==10,"Three undo operations")
	var summary={}
	for field in ["preview_ms","preview_next_frame_ms","preview_post_draw_ms","submit_ms","submit_post_draw_ms","submit_next_frame_ms"]:
		var values=rows.filter(func(r):return not r.warmup).map(func(r):return r[field])
		values.sort()
		summary[field]={"n":values.size(),"median":values[values.size()/2],"p95":values[ceili(values.size()*0.95)-1],"max":values.back()}
	var f=FileAccess.open(out_dir+"link.json",FileAccess.WRITE)
	f.store_string(JSON.stringify({"passed":passed,"failed":failed,"version":ProjectSettings.get_setting("application/config/version"),
		"screen":screen,"engine":Engine.get_version_info().string,"cpu":OS.get_processor_name(),"gpu":RenderingServer.get_video_adapter_name(),
		"rows":rows,"summary":summary,"touch":trace,"steps":steps,"misses":misses,"counts":counts},"\t",true,true))
	f.close()
	print("link_latency passed=",passed," failed=",failed," ",JSON.stringify(summary))
	quit(int(failed>0))
