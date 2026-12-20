extends SceneTree
## Headless regression for the swept road section, overlays, lane restrictions and GLB.
const Section = preload("res://core/section.gd")
const Roads = preload("res://view/roads.gd")
const Cars = preload("res://view/cars.gd")
var failures := 0

func _initialize():
	call_deferred("_run")

func check(ok: bool, label: String) -> void:
	if not ok:
		push_error(label)
		failures += 1

func _run():
	var rd={"id":"W_E","from":"W","to":"E","role":"main","lanes":3,"points":PackedVector3Array()}
	for i in range(-120,121,2):
		rd.points.append(Vector3(i,9,0))
	Section.apply(rd,{"kinds":{"1":"bus","3":"shoulder","4":"closed"},"taper":{"lanes":5,"fade":40.0,"start":15.0,"end":85.0}})
	var r=Roads.new()
	root.add_child(r)
	r.rebuild([rd])
	var mesh=r.get_node("Carriageways").mesh
	var vertices=mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	for j in range(0,vertices.size(),4):
		check(abs(vertices[j].z+6.4)<0.001,"fixed left edge")
		check(abs(vertices[j+1].z-(Section.count_at(rd,j/4)*3.6-4.4))<0.001,"variable right edge")
	r.preview_network([rd])
	check(r.get_node("Preview").mesh.get_aabb().size.z>19.99,"parallel preview width")
	r.preview({})
	r.highlight(rd.id)
	check(r.get_node("Highlight").mesh.get_aabb().size.z>20.5,"selection width")
	r.highlight("")
	var c=Cars.new()
	root.add_child(c)
	c.rebuild([rd])
	check(c._cars.has(6),"bus lane in use")
	for j in 120:
		c._process(0.08)
		for k in c._cars:
			for car in c._cars[k]:
				var p=car.pose.origin
				check(abs(p.z+3.6)<0.05 or abs(p.z)<0.05 or abs(p.z-10.8)<0.05,"avoid blocked lanes")
				if p.z< -1.0: check(k==6,"bus lane only")
				if p.z>5.0: check(absf(p.x)<=44.1,"new lane starts after taper")
	var doc=GLTFDocument.new()
	var glb=GLTFState.new()
	check(doc.append_from_scene(r,glb)==OK,"encode scene")
	var data=doc.generate_buffer(glb)
	var loaded=GLTFState.new()
	check(doc.append_from_buffer(data,"",loaded)==OK,"decode GLB")
	check(loaded.get_meshes().size()>=3,"GLB meshes")
	Section.apply(rd,{"kinds":{"1":"closed","2":"shoulder","3":"bus"},"taper":{"lanes":1,"fade":1.0,"start":12.5,"end":87.5}})
	r.rebuild([rd])
	c.rebuild([rd])
	for item in r.get_children():
		check(item.mesh.get_aabb().is_finite(),"abrupt taper mesh")
	for j in 90:
		c._process(0.1)
		for k in c._cars:
			for car in c._cars[k]:
				check(k==6 and absf(car.pose.origin.x)>=90,"reduced lanes")
	var via = {"id":"C1","source":"W_E","source_t":0.5,"source_lane":3,"role":"custom",
		"points":PackedVector3Array([Vector3(0,9,3.6),Vector3(0,9,93.6)]),"lanes":1}
	var hosts = {"W_E":rd}
	check(c._access(via,hosts)=="closed","missing taper lane")
	via.source_t=0.0
	check(c._access(via,hosts)=="bus","bus anchor")
	via.source_lane=2
	check(c._access(via,hosts)=="closed","shoulder anchor")
	print("road_section_test failures=",failures)
	quit(mini(1,failures))
