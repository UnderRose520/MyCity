extends SceneTree

const Layout = preload("res://core/layout.gd")
const Inspect = preload("res://core/inspect.gd")

var failed := 0
var cases := 0

func check(ok:bool, description:String) -> void:
	cases += 1
	if not ok:
		failed += 1
		push_error(description)

func _init() -> void:
	for kind in ["clover","stack","turbine","panlong","trumpet","cross"]:
		var ids := []
		for params in [{},{"angle":60.0},{"lanes":5},{"scale":0.7},{"height":14.0},{"angle":110.0,"lanes":2,"rotation":35.0,"scale":1.25}]:
			var roads := Layout.generate(kind,params)
			var report := Inspect.analyze(roads)
			var target := 4 if kind=="cross" else (6 if kind=="trumpet" else 12)
			var current := []
			var sampling_ok := true
			for road:Dictionary in roads:
				current.append(road.id)
				var path:PackedVector3Array = road.points
				for i in range(1,path.size()):
					var gap := path[i].distance_to(path[i-1])
					if not path[i].is_finite() or gap<0.1 or gap>3.1:
						sampling_ok = false
			if params.is_empty():
				ids = current
				print(kind," ",params,"  ", report.reachable,"  grade ",snappedf(report.grade,0.01),"  gap ",snappedf(report.clearance,0.01))
				check(report.issues.is_empty(),"Default geometry " + kind)
			check(ids==current,"Stable ids " + kind)
			check(report.reachable==target,"Directed routes " + kind)
			check(report.clearance>=5.99,"Deck gap " + kind + str(params))
			check(sampling_ok,"Sample continuity " + kind)
	check(Layout.generate("empty",{}).is_empty(),"Empty drawing")
	test_connections()
	print("layout checks ",cases," failures ",failed)
	quit(1 if failed else 0)

func test_connections() -> void:
	var start := Vector3(-175,0,11)
	var finish := Vector3(-11,9,175)
	var right := Layout.connect_points(start,finish,Vector3.RIGHT,Vector3.BACK,0,0)
	check(right[0]==start and right[-1]==finish,"Preserve endpoints")
	check((right[1]-right[0]).normalized().dot(Vector3.RIGHT)>0.99,"Start tangent")
	check((right[-1]-right[-2]).normalized().dot(Vector3.BACK)>0.99,"Finish tangent")
	var roads := Layout.generate("cross",{})
	roads.append({"id":"custom","points":right,"lanes":1,"role":"custom","source":"W_E","target":"N_S",
		"source_lane":3,"target_lane":3})
	var inspection := Inspect.analyze(roads)
	check(inspection.reachable==5 and inspection.issues.is_empty(),"Manual ramp on crossing " + str(inspection.issues))
	for bend in [-42,0,42]:
		var pts := Layout.connect_points(Vector3.ZERO,Vector3(240,0,0),Vector3.RIGHT,Vector3.RIGHT,bend,7)
		var peak := pts[pts.size()>>1]
		check(absf(peak.y-7.0)<0.05 and absf(peak.z-bend)<0.05,"Independent lift and bend")
