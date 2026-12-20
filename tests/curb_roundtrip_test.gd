extends "res://tests/sibling_test.gd"

var baseline:=false
var evidence:={}
func bits(x:float) -> String:
	var buf:=PackedByteArray()
	buf.resize(8)
	buf.encode_double(0,x)
	return buf.hex_encode()

func vec(v:Vector3)->Array:
	return [v.x,v.y,v.z]

func compare(a:PackedVector3Array,b:PackedVector3Array)->Dictionary:
	var worst:=0.0
	var diff:=[]
	expect(a.size()==b.size(),"sample counts")
	for i in mini(a.size(),b.size()):
		if a[i]!=b[i]:
			worst=maxf(worst,a[i].distance_to(b[i]))
			diff.append([i,vec(a[i]),vec(b[i])])
	return {"samples":a.size(),"max":worst,"diff":diff}

func draw(label:String,yaw:float,bend:float,t:float,offset:float,radius:float,angle:float,mirror:=1)->void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var id:=host(b,yaw,bend)
	var f:=setup(b)
	f.host=id
	f.inspect=Inspect.new()
	f.inspect.rebuild(b.roads)
	var began:=Time.get_ticks_usec()
	var row:={"joints":[],"guards":[],"diffs":[],"changes":[]}
	for k in [-1,1]:
		var side:int=k*mirror
		var r:=branch(f,1 if side<0 else 2,t+(offset if k>0 else 0.0),side*angle,0,radius,false)
		expect(not r.is_empty() and r.inspect.is_empty() and r.preview.clear and r.render.clear,"audit "+label)
		row.joints.append({"gap":r.joint.gap,"angle":r.joint.angle_deg,"live":r.render.clear,"preview":r.preview.clear})
		var saved:=Guard.encode(b)
		expect(b.past.size()==row.joints.size()+1 and b.future.is_empty(),"one checkpoint per branch")
		if baseline:
			expect(not saved.ok and saved.code=="cache" and saved.id==b.roads[1].id,"reproduce cache at each step")
		else:expect(saved.ok,"first encode "+label)
		row.guards.append(saved.get("code","ok"))
	if not baseline and label in ["bend","swept"]:
		guarded_draw(b,yaw,bend,t,offset,radius,angle,mirror)
	var raw:=JSON.stringify(b.data,"  ",true,true)
	var copy:=Book.new()
	expect(copy.load_json(raw),"decode")
	copy.generate()
	row.raw=b.data
	row.samples=[]
	for road in b.roads:
		var line:={"id":road.id,"points":[],"path_tangents":[]}
		for point in road.points:line.points.append(vec(point))
		for v in road.path_tangents:line.path_tangents.append(vec(v))
		row.samples.append(line)
	for i in b.roads.size():
		var a:Dictionary=b.roads[i]
		var c:Dictionary=copy.roads[i]
		var d:={"id":a.id,"points":compare(a.points,c.points),"tangents":compare(a.path_tangents,c.path_tangents)}
		row.diffs.append(d)
		var s:Dictionary=b.data.extra[i]
		var decoded:Dictionary=copy.data.extra[i]
		for j in s.path.knots.size():
			for key in s.path.knots[j]:
				var x=s.path.knots[j][key]
				var y=decoded.path.knots[j][key]
				if x==y:continue
				var fix:Dictionary=decoded.duplicate(true)
				fix.path.knots[j][key]=x
				var restored:Dictionary=copy.solve_saved(fix)
				row.changes.append([s.id,j,key,bits(x),bits(y),restored.tangents==a.path_tangents and restored.points==a.points])
		if a!=c:
			print(label," ",d)
	print(label," ",row.guards," changes ",row.changes)
	var spec:Dictionary=b.data.extra[1]
	var spec_disk:Dictionary=copy.data.extra[1]
	var a0:=Draft.Path.solve(spec,b)
	var a1:=Draft.Path.solve(spec_disk,copy)
	var end:Dictionary=spec.path.knots[-1]
	var fix:Dictionary=spec_disk.duplicate(true)
	fix.path.knots[-1].y=end.y
	var y_only:=Draft.Path.solve(fix,copy)
	var before:Dictionary=spec.duplicate(true)
	before.path.knots[-1].y=spec_disk.path.knots[-1].y
	var drift:=Draft.Path.solve(before,b)
	row.isolation={"end_y":[bits(end.y),bits(spec_disk.path.knots[-1].y)],
		"untrimmed_delta":compare(a0.tangents,a1.tangents),
		"pre_cut_end":[vec(a0.tangents[-1]),vec(a1.tangents[-1])],
		"changed_y_only_replays":drift.tangents==a1.tangents,
		"restore_y_only_repairs":y_only.tangents==a0.tangents}
	expect(drift.tangents==a1.tangents and y_only.tangents==a0.tangents,"isolate free height")
	if label in ["bend","swept"]:
		var input:=FileAccess.get_file_as_string("res://tests/mouth_history/"+label+".raw.json")
		expect(input==JSON.stringify(b.data,"",true,true),"same original input")
		if baseline:expect(a0.tangents!=a1.tangents and a0.points==a1.points,"actual drift before cut")
	if baseline:
		expect(row.diffs[1].tangents.diff.size()==1 and row.diffs[1].tangents.diff[0][0]==a0.points.size()-1,"only final tangent")
	else:
		expect(copy.roads==b.roads and a0.tangents[-1].y==0.0 and a1.tangents[-1].y==0.0,"exact full rebuild")
		validate_cycles(label,b,b.roads[1].id,row)
	row.elapsed_us=Time.get_ticks_usec()-began
	evidence[label]=row
	f.view.free()

func start_cases()->void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	baseline="--baseline" in OS.get_cmdline_user_args()
	draw("swept",0.57,-42,0.378,-0.002,147,67)
	draw("bend",1.43,39,0.36,0.006,110,115,-1)
	draw("swept_mirror",-0.57,42,0.378,-0.002,147,67,-1)
	draw("bend_mirror",-1.43,-39,0.36,0.006,110,115,1)
	draw("oblique",0.91,39,0.36,0.006,110,115,-1)
	if not baseline:endpoint_check()
	var file:=FileAccess.open("user://proof.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(evidence,"",true,true))
	file.close()
	print("curb_roundtrip_test baseline=",baseline," passed=",passed," failed=",failed)
	quit(int(failed!=0))

func validate_cycles(label:String,b,first:String,row:Dictionary)->void:
	var frozen:Array=b.roads.duplicate(true)
	var current=b
	row.cycles=[]
	for i in 5:
		var save:=Guard.encode(current)
		expect(save.ok,"cycle encode "+label)
		if not save.ok:return
		var path:="user://%s-%d.json"%[label,i]
		var file:=FileAccess.open(path,FileAccess.WRITE)
		file.store_string(save.text)
		file.close()
		current=Book.new()
		expect(current.load_json(FileAccess.get_file_as_string(path)),"disk read")
		current.generate()
		expect(current.roads==frozen,"all fields stable")
		var check:=Draft.new()
		expect(check.reopen(current,first).ok,"reopen controls")
		var same:=check.preview(current)
		expect(same.ok and same.points==frozen[1].points and same.tangents==frozen[1].path_tangents,"editable geometry")
		var knot:Dictionary=check.knots[1]
		expect(check.set_arc(1,knot.radius+1.0,knot.turn).ok,"edit radius")
		var next:=check.preview(current)
		expect(next.ok and next.points!=same.points,"changed radius preview")
		row.cycles.append({"iteration":i+1,"hash":save.text.sha256_text(),"preview_radius":next.min_radius,
				"unchanged":current.roads==frozen,"points":compare(same.points,frozen[1].points),
				"tangents":compare(same.tangents,frozen[1].path_tangents)})
	var d:=Draft.new()
	expect(d.reopen(current,first).ok,"edit")
	var old:Dictionary=current.data.duplicate(true)
	var old_past:Array=current.past.duplicate(true)
	var key:Dictionary=d.knots[1]
	expect(d.set_arc(1,key.radius+1.0,key.turn).ok,"change radius")
	var preview:=d.preview(current)
	var stale:=Guard.new(current)
	var edited:=Guard.new(current).commit_curve(d)
	expect(edited.ok and edited.id==first and current.past==old_past+[old],"one new checkpoint")
	current.generate()
	var rd:Dictionary=current.by_id[first]
	expect(rd.points==preview.points and rd.path_tangents==preview.tangents and rd.points!=frozen[1].points,"real edit")
	var anchor:Dictionary=current.data.extra[1].a
	var prior:Dictionary=old.extra[1].a
	row.anchor={"before":prior,"after":anchor,"start":vec(rd.points[0]),"original":vec(frozen[1].points[0])}
	for field in prior:
		if prior[field]!=anchor[field]:
			print("anchor ",label," ",field," ",bits(prior[field])," -> ",bits(anchor[field]))
	for field in ["id","lane","lane_frame","t"]:
		expect(anchor[field]==prior[field],"same binding "+field)
	for axis in ["x","y","z"]:
		expect(anchor[axis]==frozen[1].points[0][axis] and float32_bits(anchor[axis])==float32_bits(prior[axis]),"fallback matches lane")
	expect(rd.points[0]==frozen[1].points[0] and rd.path_tangents[0]==frozen[1].path_tangents[0],"start unchanged")
	expect(current.data.extra[1].mouth_v==2 and current.roads[0]==frozen[0] and current.roads[2]==frozen[2],"same mouth version and other roads")
	var active:=setup(current)
	var audit:Dictionary=active.audit.check_affected(rd,active.view.support_snapshot())
	expect(audit.clear and audit.supports_verified and Inspect.analyze(current.roads).issues.is_empty(),"edited clearance")
	active.view.free()
	var after:Array=current.roads.duplicate(true)
	var payload:=Guard.encode(current)
	var again:=Book.new()
	expect(payload.ok and again.load_json(payload.text),"edited file")
	again.generate()
	expect(again.roads==after,"edited reload exact")
	var new_data:Dictionary=current.data.duplicate(true)
	var history:Array=current.past.duplicate(true)
	var reject:=stale.commit()
	expect(reject.get("code")=="stale" and current.data==new_data and current.past==history,"stale transaction")
	expect(current.undo(),"undo")
	current.generate()
	expect(current.data==old and current.roads==frozen and current.past==old_past,"undo all roads")
	expect(current.undo(true),"redo")
	current.generate()
	expect(current.roads==after and current.past==history,"redo exact")
	var road:Dictionary=current.by_id[first]
	var old_end:Vector3=road.path_tangents[-1]
	var tiny:=old_end
	tiny.y+=1.0e-18
	road.path_tangents[-1]=tiny
	var bad:=Guard.encode(current)
	expect(tiny!=old_end and not bad.ok and bad.get("code")=="cache" and bad.id==first and not bad.has("text"),"tiny tangent tamper")
	road.path_tangents[-1]=old_end
	expect(current.data==new_data and current.past==history and current.future.is_empty() and Guard.encode(current).ok,"tamper rejected, history intact")
	row.edit={"radius":preview.min_radius,"clear":audit.clear,"supports":audit.supports_verified,"stale":reject.code,"tamper":bad.code,"reload":again.roads==after}

func endpoint_check()->void:
	for grade in [-4.25,0.0,2.75]:
		var d:=Draft.new()
		d.add_point(Vector3(17,8,42))
		d.add_point(Vector3(120,9,43),"line")
		d.add_point(Vector3(231,11,42),"line")
		d.set_height(1,9,grade)
		d.set_height(2,11,-grade)
		var p:=d.preview()
		expect(p.ok,"grade preview")
		for j in [1,2]:
			var i:int=p.chain.find(p.stations[j])
			var expected:float=grade if j==1 else -grade
			expect(i>=0 and p.grades[i]==expected*0.01*100.0,"preserve specified knot derivative")



func float32_bits(x:float)->String:
	var buf:=PackedByteArray()
	buf.resize(4)
	buf.encode_float(0,x)
	return buf.hex_encode()

# Recreate both original gestures through the controller's guarded transaction.
func guarded_draw(reference,yaw:float,bend:float,t:float,offset:float,radius:float,angle:float,mirror:int)->void:
	var b:=Book.new()
	b.data=Book.fresh("empty")
	var id:=host(b,yaw,bend)
	for k in [-1,1]:
		var side:int=k*mirror
		var pick:={"id":id,"lane":1 if side<0 else 2,"t":t+(offset if k>0 else 0.0)}
		var d:=Draft.new()
		expect(d.add_point(b.anchor(pick).p).ok and d.bind_end(b,true,pick).ok and d.add_arc(radius,side*angle).ok,"guarded shape")
		var p:=d.preview(b)
		var previous:=b.past.size()
		var result:=Guard.new(b).commit_curve(d)
		expect(result.ok and b.past.size()==previous+1,"guarded first commit")
		b.generate()
		expect(b.roads[-1].points==p.points and b.roads[-1].path_tangents==p.tangents and Guard.encode(b).ok,"guarded save exact")
	expect(reference.roads==b.roads and reference.data==b.data,"guarded and direct gestures agree")
