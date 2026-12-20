extends SceneTree

const Inspect = preload("res://core/inspect.gd")
var passed := 0
var failed := 0
var sampled := 0
var clear := 0
var slope_warnings := 0
var overlap := 0


func check(ok: bool, description: String) -> void:
	if ok:
		passed += 1
	else:
		push_error(description)
		failed += 1


func road(id: String, pts: Array, role: String="custom", entry: String="", exit: String="") -> Dictionary:
	return {"id":id, "name":id, "points":PackedVector3Array(pts), "lanes":1, "role":role,
		"from":entry, "to":exit}


func _initialize() -> void:
	var data := Inspect.analyze([])
	check(data.issues.is_empty() and data.required == 0 and data.clearance < 0, "Empty network")
	var east := road("east", [Vector3(-80,0,0),Vector3(80,0,0)], "main","W","E")
	var south := road("south", [Vector3(0,8,-80),Vector3(0,8,80)], "main","N","S")
	data = Inspect.analyze([east,south])
	check(data.issues.is_empty() and is_equal_approx(data.clearance,8), "Grade-separated crossing")
	check(data.routes == ["N>S","W>E"] and data.required == 12, "No inferred turn at a crossing")
	check(is_equal_approx(data.length,320.0), "Total road length")
	var sloped := road("slope",[Vector3(0,0,-100),Vector3(0,12,100)])
	data = Inspect.analyze([east,sloped])
	check(is_equal_approx(data.grade,6.0), "Grade based on horizontal distance")
	check(data.clearance < 5.9 and data.clearance > 5.8 and data.issues.size()==1, "Edge clearance")
	var ground := road("low",[Vector3(-80,0,5.0),Vector3(80,0,5.0)])
	check(Inspect.analyze([east,ground]).issues.size()==1, "Overlapping shoulders")
	ground.points = PackedVector3Array([Vector3(-80,0,6),Vector3(80,0,6)])
	check(Inspect.analyze([east,ground]).issues.is_empty(), "Separate shoulders")
	var steep := road("high",[Vector3.ZERO,Vector3(0,15,100)])
	data = Inspect.analyze([steep])
	check(data.issues.size()==1 and is_equal_approx(data.grade,15.0), "Steep grade")
	var loop := road("loop",[Vector3(-50,0,0),Vector3(50,0,0),Vector3(0,0,-50),Vector3(0,0,50)])
	check(Inspect.analyze([loop]).issues.size()==1, "Self crossing")
	var turn := road("turn",[Vector3(-50,0,0),Vector3(-40,0,0),Vector3(0,8,40),Vector3(0,8,50)], "ramp","W","S")
	data = Inspect.analyze([east, south, turn])
	check(data.routes == ["N>S","W>E","W>S"], "Connected directed ramp")
	turn.points[0] = Vector3(-50,3,0)
	data = Inspect.analyze([east,south,turn])
	check(not "W>S" in data.routes and not data.issues.is_empty(), "Disconnected elevated endpoint")
	turn.points[0] = Vector3(-20,0,0)
	check(not "W>S" in Inspect.analyze([east,south,turn]).routes, "Wrong way at departure")
	var custom := road("custom",[Vector3(-40,0,0),Vector3(-30,0,0),Vector3(0,8,30),Vector3(0,8,40)])
	custom.merge({"source":"east","target":"south","source_t":0.25,"target_t":0.75,
		"source_lane":1,"target_lane":1})
	check("W>S" in Inspect.analyze([custom,east,south]).routes, "Manual lane anchor")
	data = Inspect.analyze([east,turn,south,custom])
	check(data.route_ids.get("W>S")=="custom" and data.route_ids.get("W>E")=="east", "Only point to viable route")
	custom.source_lane = 3
	check(not "W>S" in Inspect.analyze([custom,east,south]).routes, "Removed lane")
	custom.source_lane = 1
	custom.source_t = 0.75
	check(not "W>S" in Inspect.analyze([custom,east,south]).routes, "Wrong sample index")
	var west := road("wide", [Vector3(80,0,0), Vector3(-80,0,0)], "main","E","W")
	west.lanes = 3
	custom.points = PackedVector3Array([Vector3(40,0,3.6), Vector3(30,0,3.6), Vector3(0,8,30), Vector3(0,8,40)])
	custom.source_t = 0.25
	custom.source = "wide"
	check("E>S" in Inspect.analyze([custom,west,south]).routes, "Leftmost lane in direction of travel")
	custom.source_lane = 3
	check(not "E>S" in Inspect.analyze([custom,west,south]).routes, "Lane shifted to wrong side")
	var below := road("underground", [Vector3(-2,-0.2,0), Vector3(12,0,0)])
	check(Inspect.analyze([below]).issues.size()==1, "Underground road flagged")
	var peel := road("peel", [Vector3(-40,0,0),Vector3(-25,0,0),Vector3(0,0,20),Vector3(0,0,40)])
	peel.merge({"source":"east","source_t":0.25})
	check(Inspect.analyze([east,peel]).issues.is_empty(), "Merge strip exemption")
	peel.points.append(Vector3(40,0,-20))
	check(Inspect.analyze([east,peel]).issues.size()==1, "No exemption after merge strip")
	var lifted := road("lifting", [Vector3(-40,0,0),Vector3(-20,0,0),Vector3(0,2,1),Vector3(0,2,40)])
	lifted.merge({"source":"east","source_t":0.25})
	check(not Inspect.analyze([east,lifted]).issues.is_empty(), "Divergence lifted through lane before separation")
	# A custom movement feeds into another custom stretch partway along it.
	# An outlet before that joint is unreachable even if the two roads are near.
	var mid := road("mid",[Vector3(0,0,0), Vector3(50,0,0), Vector3(100,0,0)])
	var bridge := road("bridge",[Vector3(-40,0,0), Vector3(50,0,0)])
	bridge.merge({"source":"east","source_t":0.25,"target":"mid","target_t":0.5})
	var exit := road("exit",[Vector3(0,0,0), Vector3(10,0,0), Vector3(0,8,30), Vector3(0,8,40)])
	exit.merge({"source":"mid","source_t":0.0,"target":"south","target_t":0.75})
	check(not "W>S" in Inspect.analyze([east,south,mid,bridge,exit]).routes, "Cannot reverse along a connector")
	exit.source_t = 1.0
	exit.points[0] = Vector3(100,0,0)
	exit.points[1] = Vector3(110,0,0)
	check("W>S" in Inspect.analyze([east,south,mid,bridge,exit]).routes, "Can continue downstream on a connector")
	if FileAccess.file_exists("res://core/layout.gd"):
		generated_tests()
	if sampled > 0:
		print("sweep: ",sampled," generated, ",clear," clean, ", slope_warnings," with grade warnings, ", overlap," with deck warnings")
	print("inspect_test  passed=",passed,"  failed=",failed)
	quit(int(failed > 0))


func generated_tests() -> void:
	var layout = load("res://core/layout.gd")
	var params := {"scale":1.0, "height":9.0, "lanes":3, "angle":90.0, "rotation":0.0}
	for kind in ["clover","stack","turbine","trumpet","cross"]:
		var roads: Array = layout.generate(kind,params)
		var before := Time.get_ticks_usec()
		var data := Inspect.analyze(roads)
		print(kind, " · ", snappedf(0.001*(Time.get_ticks_usec()-before),0.01), "ms · ",
			data.reachable,"/",data.required," · ",data.grade,"% · ",data.clearance," m · ",data.issues)
		check(data.reachable == (4 if kind=="cross" else 6 if kind=="trumpet" else 12), kind + " reachability")
		check(data.issues.is_empty(), kind + " geometry")
		if "--sweep" in OS.get_cmdline_user_args():
			sweep(layout,kind)


func sweep(layout, kind: String) -> void:
	for scale_value in [0.7,1.0,1.6]:
		for angle in [60.0,90.0,120.0]:
			for lanes in [2,5]:
				for height in [7.0,14.0]:
					var params := {"scale":scale_value, "height":height, "lanes":lanes, "angle":angle, "rotation":32.0}
					var data := Inspect.analyze(layout.generate(kind,params))
					sampled += 1
					check(data.reachable == (4 if kind=="cross" else 6 if kind=="trumpet" else 12), kind + " reachability " + str(params))
					if data.issues.is_empty():
						clear += 1
					else:
						if data.issues.any(func(issue):return "纵坡" in issue.text):
							slope_warnings += 1
						if data.issues.any(func(issue):return issue.has("other")):
							overlap += 1
						print(kind," · ",scale_value,"× ",angle,"° ",lanes," lanes ",height,"m · ",data.issues.size()," issues · ",data.issues[0])
