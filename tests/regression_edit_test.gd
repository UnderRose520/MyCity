extends "res://tests/single_mouth_test.gd"
const Archive=preload("res://tests/mouth_archive.gd")

func encoded_binding(value:Dictionary) -> String:
	return JSON.stringify(value,"",true,true)

func historical(key:String) -> void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var loaded:=Archive.restore(b,key)
	expect(loaded.ok,key+" load")
	if not loaded.ok:return
	var id:String=loaded.id
	var d:=Draft.new()
	var before:Dictionary=b.data.duplicate(true)
	var roads:=b.roads.duplicate(true)
	var depth:=b.past.size()
	var spec:Dictionary=before.extra[-1]
	var at_start:bool=spec.a.id!=""
	var binding:Dictionary=spec.a if at_start else spec.b
	expect(d.reopen(b,id).ok and d.preview(b).points==loaded.points,key+" exact unmarked preview")
	expect(not d.preview(b).spec.has("mouth_v") and before==b.data and depth==b.past.size(),key+" no migration")
	var index:=d.knots.size()-1 if at_start else 0
	var pts:PackedVector3Array=loaded.points
	var step:=pts[-2].direction_to(pts[-1]) if at_start else pts[1].direction_to(pts[0])
	step.y=0
	var end:=pts[-1] if at_start else pts[0]
	var changed:=d.set_run(index,float(d.knots[index].run)+3.0) if d.knots[index].has("run") else d.move_point(index,end+step.normalized()*3.0)
	expect(changed.ok,key+" edit")
	var plan:=d.preview(b)
	var saved:=d.commit(b)
	print("EDIT ",key," ",saved.ok," ",saved.code)
	expect(saved.ok and plan.ok and not saved.spec.has("mouth_v") and b.past.size()==depth+1,key+" write once")
	if not saved.ok:return
	b.generate()
	var rd:Dictionary=b.by_id[id]
	var updated:=b.data.duplicate(true)
	var joint:=Center.pair(b.by_id[binding.id],binding.t,int(binding.lane),rd,1,at_start)
	expect(joint.code=="" and joint.gap<=Center.JOIN_EPS,key+" seam")
	var current:Dictionary=updated.extra[-1].get("a" if at_start else "b")
	print("BIND ",key," old_type=",typeof(binding.lane)," edited_type=",typeof(current.lane)," same_dictionary=",current==binding)
	expect(rd.points==plan.points and rd.points!=pts,key+" edit applied")
	expect(current.keys().size()==binding.keys().size() and current.keys().all(func(field):return binding.has(field) and current[field]==binding[field]),key+" retain all binding values")
	expect(JSON.parse_string(encoded_binding(current))==binding,key+" retain exact serialized binding")
	var encoded:=Guard.encode(b)
	expect(encoded.ok,key+" encode after edit")
	if not encoded.ok:return
	var f:=FileAccess.open("user://"+key+".json",FileAccess.WRITE)
	f.store_string(encoded.text)
	f.close()
	var copy:=Book.new()
	expect(copy.load_json(FileAccess.get_file_as_string("user://"+key+".json")),key+" disk")
	copy.generate()
	var opened:=Draft.new()
	expect(copy.roads==b.roads and opened.reopen(copy,id).ok and opened.preview(copy).points==plan.points and not copy.data.extra[-1].has("mouth_v"),key+" editable reload")
	expect(b.undo(),key+" undo")
	b.generate()
	expect(b.roads==roads and b.data==before and b.future.size()==1,key+" undo exact")
	expect(b.undo(true),key+" redo")
	b.generate()
	expect(b.data==updated and b.roads==copy.roads,key+" redo exact")
	data[key]={"before":before,"edited":updated,"joint":joint,"before_points":pts,"after_points":rd.points,"encoded_sha":encoded.text.sha256_text()}

func start_cases() -> void:
	if not Archive.start_allowed():
		quit(2)
		return
	for key in ["fixed","run","nested","destination","compound","stationary","taper"]:historical(key)
	expect(data.size()==7,"all edits")
	var f:=FileAccess.open(Archive.out_file("edits.json"),FileAccess.WRITE)
	f.store_string(JSON.stringify(serial(data),"",true,true))
	f.close()
	print("regression_edit passed=",passed," failed=",failed)
	quit(int(failed>0))
