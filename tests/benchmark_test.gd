extends SceneTree
## Run once with and once without -- --mobile on a rendered viewport.
func _initialize():
	call_deferred("_run")

func _run():
	var app=load("res://main.tscn").instantiate()
	root.add_child(app)
	var bench=load("res://core/benchmark.gd").new()
	app.add_child(bench)
	await process_frame
	app.benchmarking=true
	var result=await bench.run(app)
	var passed=result.restored and result.tiers.size()==3 and not result.has("error")
	for row in result.tiers:
		passed=passed and row.rendered and row.cars>0 and row.cars==row.car_instances
		passed=passed and row.committed and row.pick_hits==24 and row.preview_steps==36
		passed=passed and row.pan_frame_ms.n==60 and row.zoom_frame_ms.n==60
		if app.mobile_enabled:
			passed=passed and row.mobile_tap_hits==24 and row.mobile_preview_steps==36 and row.mobile_committed
	print("benchmark_test restored=",result.restored," tiers=",result.tiers.size()," passed=",passed)
	quit(0 if passed else 1)
