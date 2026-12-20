extends SceneTree
const B=preload("res://core/blueprint.gd")
const D=preload("res://core/road_draft.gd")
const G=preload("res://core/road_guard.gd")
const L=preload("res://core/custom_lane.gd")
const C=preload("res://core/lane_center.gd")
const R=preload("res://view/roads.gd")
const Delta=preload("res://core/network_delta.gd")
var old:=false
var plain:=false
var passed:=0
var failed:=0
var rows:=[]
var cases:=[]
var rejects:=[]
func check(ok:bool,tag:String):
	if ok:passed+=1
	else:
		failed+=1
		push_error(tag)

func pick(p:Vector3,id:="",t:=0.0,lane:=0)->Dictionary:
	return {"x":p.x,"y":p.y,"z":p.z,"id":id,"t":t,"lane":lane}

func grade(d:Vector3)->float:
	return 100*d.y/maxf(Vector2(d.x,d.z).length(),0.00001)

func measure(p:Vector3,q:Vector3,u:Vector3,v:Vector3)->Dictionary:
	return {"a":p,"b":q,"incoming":u,"outgoing":v,"gap":p.distance_to(q),"dy":q.y-p.y,
		"degrees":rad_to_deg(u.angle_to(v)),"before_pct":grade(u),"after_pct":grade(v)}

# Recover this road's vertices from the actual sorted, uploaded block arrays.
func vertices(view,id:String)->Array:
	var out:=[[],[],[]]
	for key in view._parts[id]:
		var members:Dictionary=view._blocks[key]
		var ids:=members.keys()
		ids.sort()
		for layer in 3:
			var start:=0
			for owner in ids:
				if owner==id:break
				start+=members[owner][layer].vertices.size()
			var batch=members[id][layer]
			var n:=int(batch.vertices.size())
			if not n:continue
			var mesh=view._nodes[key][layer].mesh
			var a:PackedVector3Array=mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX].slice(start,start+n)
			check(a==batch.vertices,"uploaded vertices")
			for i in range(0,n,4):
				if batch.colors[i]==[R.COPING,R.ROAD,R.PAINT][layer]:
					out[layer].append(a.slice(i,i+4))
	return out

# Find the actual longitudinal edge at this lateral offset. A missing quad
# must not be confused with a predicted endpoint at the station.
func seam_vertex(quads:Array,rd:Dictionary,stop:bool,sign_x:int,layer:int)->Dictionary:
	var line:PackedVector3Array=rd.points
	var k:=line.size()-1 if stop else 0
	var dir:Vector3=(line[-1]-line[-2] if stop else line[1]-line[0]).normalized()
	var side:=dir.cross(Vector3.UP).normalized()*sign_x
	var h:float=1+rd.lanes*1.8
	var center:Vector3=line[k]+side*(h-[0.08,0.0,0.85][layer])+Vector3.UP*([-0.045+0.8,-0.045,0.0][layer])
	var best:={"miss":INF}
	for face in quads:
		for i in 4:
			var offset:float=face[i].distance_to(center)
			if offset>=best.miss:continue
			for j in [(i+1)%4,(i+3)%4]:
				var edge:Vector3=(face[i]-face[j] if stop else face[j]-face[i]).normalized()
				if edge.dot(dir)>0.8:
					best={"miss":offset,"p":face[i],"d":edge}
	return best

func probe(book:B,host:Dictionary,rd:Dictionary,tag:String,view)->Dictionary:
	var row:={"case":tag,"lanes":[],"sides":[],"worst_lane":0.0,"max_angle":0.0,"missing":0,"worst_deck":0.0}
	var a:=B.frame(host,1.0)
	var b:=B.frame(rd,0.0)
	row.frame=measure(a.p,b.p,a.d,b.d)
	row.physical=measure(host.points[-1],rd.points[0],C.edge(host,1,0,true),C.edge(rd,0,0,false))
	var linked=L.new(rd).binding("source",{host.id:L.new(host)})
	row.pairs=linked.pairs
	for lane in range(1,rd.lanes+1):
		var j:=C.pair(host,1,lane,rd,lane,true)
		var m:=measure(j.pos,j.next_pos,j.in_dir,j.out_dir)
		m.code=j.code
		row.lanes.append(m)
		row.worst_lane=maxf(row.worst_lane,m.gap)
		row.max_angle=maxf(row.max_angle,m.degrees)
	var parent:=vertices(view,host.id)
	var child:=vertices(view,rd.id)
	for sign_x in [-1,1]:
		for layer in 3:
			var x:=seam_vertex(parent[layer],host,true,sign_x,layer)
			var y:=seam_vertex(child[layer],rd,false,sign_x,layer)
			var data:={"part":["rail","deck","white"][layer],"side":sign_x,"host":x,"child":y}
			if x.has("p") and y.has("p"):
				data.actual=measure(x.p,y.p,x.d,y.d)
				if layer==1:row.worst_deck=maxf(row.worst_deck,data.actual.gap)
			if maxf(x.miss,y.miss)>C.JOIN_EPS:row.missing+=1
			row.sides.append(data)
	row.input=book.data.extra[-1].duplicate(true)
	row.tail=host.points.slice(-3)
	row.head=rd.points.slice(0,4)
	row.end=rd.points[-1]
	print(tag," lane_mm=",row.worst_lane*1000," angle=",row.max_angle," deck_mm=",row.worst_deck*1000," missing=",row.missing," pairs=",row.pairs.size())
	return row

func run_case(label:String,origin:Vector3,yaw:float,scale:float,mirror:int,n:int,curved:bool,slope:float,ops:Array):
	var book:=B.new()
	book.data=B.fresh("empty")
	var d:=D.new()
	d.lanes=n
	var u:=Vector2.RIGHT.rotated(yaw)
	d.add_point(origin)
	d.set_handle(0,u*20)
	if curved:d.add_arc(80*scale,mirror*57,origin.y+slope*scale*0.8)
	else:d.extend_line(140*scale,origin.y+slope*scale*1.4)
	d.set_height(1,d.knots[-1].y,slope)
	check(d.commit(book).ok,"draw host")
	var net:=Delta.new()
	net.apply(book)
	var view:R=R.new()
	view.rebuild(book.roads)
	var prior:Dictionary=book.roads[0]
	var t:=Time.get_ticks_usec()
	for i in ops.size():
		var tag:=label+"_"+str(i)
		var op:String=ops[i]
		var h:Dictionary=book.roads[-1]
		var axis:=B.frame(h,1.0)
		var p:Vector3=h.points[-1]
		var vec:=Vector3(axis.d.x,0,axis.d.z).normalized()
		var out:=p+(vec*135+vec.cross(Vector3.UP)*(mirror*(37.0+0.371)))*scale+Vector3.UP*(3.0*scale)
		var start:=pick(p,h.id,1.0)
		if not old:
			var ready:Dictionary=load("res://core/tail_seam.gd").available(book,h.id)
			check(ready.ok and ready.lanes==n,"free tail")
			start=ready.pick
		var prior_roads:=book.roads.duplicate(true)
		var before:=book.data.duplicate(true)
		var history:=book.past.size()
		var tx:=G.new(book)
		var result:Dictionary
		var preview:PackedVector3Array
		var info:={}
		var stamp:=Time.get_ticks_usec()
		if op=="draw":
			var spec:=B.new_link_spec({"id":"C%d"%int(book.data.serial),"a":start,"b":pick(out),"lanes":n,"bend":mirror*9*scale,"lift":0.0})
			var road:=book.make_custom(spec)
			preview=road.points
			tx.stage.add_link(spec)
			result=tx.commit()
		else:
			var draft:=D.new()
			draft.lanes=n
			draft.add_point(p+Vector3(0.29,0,0.13))
			check(draft.bind_end(book,true,start).ok,"bind "+tag)
			if op=="arc":draft.add_arc(89*scale,-mirror*49,p.y+2*scale)
			elif op=="run":draft.extend_line(110*scale,p.y+2*scale,book)
			else:draft.add_point(out,"smooth")
			var sample:=draft.preview(book)
			check(sample.ok,"draft "+tag+" "+str(sample.get("code")))
			if not sample.ok:break
			preview=sample.points
			info=sample.get("tail",{})
			result=tx.commit_curve(draft)
		check(result.ok,"tx "+tag+" "+str(result.get("code")))
		if not result.ok:break
		var duration:=Time.get_ticks_usec()-stamp
		var dirty:=net.apply(book)
		view.update_local(book.roads,dirty)
		var rd:Dictionary=book.roads[-1]
		check((old or rd.points==preview) and book.past.size()==history+1 and book.roads[0]==prior,"history "+tag)
		check(book.roads.slice(0,-1)==prior_roads,"all existing roads untouched")
		var row:=probe(book,h,rd,tag,view)
		row.preview_matches=rd.points==preview
		row.preview=preview
		row.physical_fit=info
		row.preview_and_guard_us=duration
		row.output=rd.points
		row.action=op
		row.picked=out
		row.before_count=history
		row.after_count=book.past.size()
		if op in ["draw","smooth"]:check(rd.points[-1].distance_to(out)<0.001,"unchanged destination")
		rows.append(row)
		if not old:
			check(row.worst_lane<=C.JOIN_EPS and row.worst_deck<=C.JOIN_EPS and row.pairs.size()==n and row.max_angle<0.5,"actual joint "+tag)
			if not plain:
				check(row.missing==0,"missing edge "+tag)
				for part in row.sides:
					check(part.has("actual") and part.actual.gap<=C.JOIN_EPS and part.actual.degrees<0.5,"mesh "+tag+" "+part.part)
			check(row.physical.degrees<0.01 and absf(row.physical.before_pct-row.physical.after_pct)<0.01,"physical grade "+tag)
			check(rd.source==h.id and rd.source_t==1.0 and rd.source_lane==0 and rd.lanes==n,"binding")
		var built:=book.roads.duplicate(true)
		if not old and not plain:
			var clean=R.new()
			clean.rebuild(book.roads)
			for uid in [rd.id,h.id]:
				var left:=vertices(clean,uid)
				var right:=vertices(view,uid)
				check(left==right,"incremental vs full mesh")
			clean.free()
		check(book.undo() and book.data==before,"undo")
		net.apply(book)
		check(book.undo(true),"redo")
		net.apply(book)
		check(book.roads==built,"redo geometry")
		var save:=G.encode(book)
		check(save.ok,"save "+tag+" "+str(save.get("code")))
		if save.ok:
			var path:="user://"+tag+".json"
			var file:=FileAccess.open(path,FileAccess.WRITE)
			file.store_string(save.text)
			file.close()
			var disk:=B.new()
			check(disk.load_json(FileAccess.get_file_as_string(path)),"load")
			disk.generate()
			check(disk.roads==built,"reload geometry")
			if op!="draw":
				var edit:=D.new()
				check(edit.reopen(disk,rd.id).ok and edit.preview(disk).points==rd.points,"reopen controls")
				if not old and op=="arc":
					var target:float=edit.knots[-1].y+0.25
					check(edit.set_height(edit.knots.size()-1,target).ok,"change free end height")
					var revision:=G.new(disk).commit_curve(edit)
					disk.generate()
					check(revision.ok and revision.id==rd.id and absf(disk.roads[-1].points[-1].y-target)<0.0001 and disk.roads[-1].points!=rd.points and G.encode(disk).ok,"real edit after reload")
	cases.append([label,origin,yaw,scale,mirror,n,curved,slope,ops,Time.get_ticks_usec()-t])
	view.free()

func snapshot(book:B)->Array:
	return [book.data,book.roads,book.by_id,book.past,book.future].duplicate(true)

func refused(book:B,tx:G,code:String):
	var before:=snapshot(book)
	var r:=tx.commit()
	rejects.append([code,r,tx.stage.data])
	check(not r.ok and r.get("code")==code and before==snapshot(book),"expected "+code+" got "+str(r))

func counterexamples():
	var helper=load("res://core/tail_seam.gd")
	var book:=B.new()
	book.data=B.fresh("empty")
	var a:=pick(Vector3(21,4,20))
	var b:=pick(Vector3(163,4,20))
	var id:=book.add_link({"a":a,"b":b,"bend":0.0,"lift":0.0,"lanes":2})
	book.generate()
	var ready:Dictionary=helper.available(book,id)
	var start:Dictionary=ready.pick
	var spec:={"a":start,"b":pick(Vector3(275,6,64)),"lanes":2,"bend":0.0,"lift":0.0}
	var tx:=G.new(book)
	var ninety:=spec.duplicate(true)
	ninety.b=pick(ready.p+Vector3.BACK*160)
	tx.stage.add_link(ninety)
	check(tx.check().ok,"perpendicular end")
	tx=G.new(book)
	tx.stage.add_link(spec)
	var stale:=G.new(book)
	stale.stage.add_link(spec)
	check(tx.commit().ok,"first")
	book.generate()
	refused(book,stale,"stale")
	var child:Dictionary=book.roads[-1]
	tx=G.new(book)
	tx.stage.add_link(spec)
	refused(book,tx,"tail_used")
	tx=G.new(book)
	tx.stage.edit(id).lanes=1
	refused(book,tx,"tail_width")
	tx=G.new(book)
	tx.stage.edit(child.id).lift=1.0
	refused(book,tx,"controls")
	var view=R.new()
	view.rebuild(book.roads)
	var x:Vector3=C.vertex(child.points,0,4.6)-Vector3.UP*0.045
	var y:Vector3=C.vertex(child.points,1,4.6)-Vector3.UP*0.045
	var mid:Vector3=(x+y)*0.5
	check(seam_vertex(vertices(view,child.id)[0],child,false,1,0).miss<=C.JOIN_EPS,"rail present before crossing")
	check(view._blocked(mid,child.id,-1.10,1.10,0.25),"raw occupancy remains for non-edge queries")
	check(not view._edge_blocked(x,y,child,0,1,{},{},true),"adjacent rail")
	var blocker:=D.new()
	blocker.add_point(mid-Vector3.BACK*18)
	blocker.add_point(mid+Vector3.BACK*18,"line")
	check(blocker.commit(book).ok,"third road")
	book.generate()
	view.rebuild(book.roads)
	check(view._blocked(mid,child.id,-1.10,1.10,0.25),"third road still blocks")
	check(view._edge_blocked(x,y,child,0,1,{},{},true),"third road still cuts rail")
	var hits:=seam_vertex(vertices(view,child.id)[0],child,false,1,0)
	check(hits.miss>C.JOIN_EPS,"actual cut at third road")
	rejects.append(["third",hits,book.data.duplicate(true)])
	view.free()
	check(book.undo(),"remove third")
	book.generate()
	tx=G.new(book)
	tx.stage.data.passage={"blocked":[id]}
	check(tx.commit().ok,"later closure")
	book.generate()
	var closed:=B.new()
	check(closed.load_json(G.encode(book).text),"closed plan saved")
	closed.generate()
	check(closed.roads==book.roads,"closure preserves geometry")
	check(book.undo() and book.undo(),"recover free tail")
	book.generate()
	for pair in [["reverse",Vector3(80,4,20)],["short",Vector3(164,4,20)],["grade_limit",Vector3(213,38,20)]]:
		var bad:=spec.duplicate(true)
		bad.b=pick(pair[1])
		tx=G.new(book)
		tx.stage.add_link(bad)
		refused(book,tx,pair[0])
	for key in ["lane","tail_v","t"]:
		var bad:=spec.duplicate(true)
		bad.a[key]={"lane":1,"tail_v":2,"t":0.8}[key]
		tx=G.new(book)
		tx.stage.add_link(bad)
		refused(book,tx,"invalid")
	var draft:=D.new()
	draft.lanes=2
	draft.add_point(ready.p)
	check(draft.bind_end(book,true,start).ok,"grade bind")
	draft.add_arc(50,45,40)
	var before:=snapshot(book)
	var controls:=draft._spec()
	var r:=G.new(book).commit_curve(draft)
	check(not r.ok and r.code=="grade_limit" and snapshot(book)==before and controls==draft._spec(),"grade draft preserved")
	rejects.append(["grade arc",r,controls])
	tx=G.new(book)
	tx.stage.edit(id).kinds={"1":"closed"}
	tx.stage.add_link(spec)
	refused(book,tx,"lane")
	var legacy:=spec.duplicate(true)
	legacy.a.erase("tail_v")
	var raw:=B.Layout.connect_points(ready.p,Vector3(275,6,64),ready.d,Vector3(112,2,44).normalized(),0,0)
	tx=G.new(book)
	tx.stage.add_link(legacy)
	check(tx.commit().ok,"legacy")
	book.generate()
	check(book.roads[-1].points==raw and not book.roads[-1].has("tail_v"),"old center unchanged")
	var disk:=B.new()
	check(disk.load_json(G.encode(book).text),"old file loads")
	disk.generate()
	check(disk.roads==book.roads and not disk.data.extra[-1].a.has("tail_v"),"no migration")
	var lane:=pick(ready.p,id,1,2)
	var point:Vector3=B.frame(book.roads[0],1,2).p
	var one:=D.new()
	one.add_point(ready.p)
	check(one.bind_end(book,true,lane).ok,"physical lane")
	one.add_point(point+Vector3.RIGHT*60,"line")
	var ver:=one.preview(book)
	check(ver.ok and ver.points[0]==point and point!=ready.p and ver.spec.a.lane==2 and not ver.spec.a.has("tail_v"),"single preserved")
	rejects.append(["single",ver.spec,ready])

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	old="base" in OS.get_cmdline_user_args()
	plain="plain" in OS.get_cmdline_user_args()
	run_case("straight",Vector3.ZERO,0,1.0,1,2,false,0,["draw","draw","arc","smooth","run"])
	run_case("curve",Vector3(150,6,-170),0.63,1.0,1,2,true,3.5,["arc","draw","smooth"])
	run_case("mirror",Vector3(-246,6,387),-0.72,1.0,-1,2,true,3.5,["arc","draw","smooth"])
	run_case("rise",Vector3(471,9,220),1.12,0.77,1,3,false,4.0,["smooth","arc"])
	run_case("wide",Vector3(-250,15,-125),-1.29,1.36,-1,4,true,-3.0,["draw","run"])
	run_case("one",Vector3(27,2,8),0.21,0.92,1,1,false,0,["arc"])
	run_case("climb",Vector3(-120,4,90),0.08,1.25,1,2,false,0,["run","smooth"])
	run_case("flat_arc",Vector3(230,12,1),1.3,1.1,-1,3,true,0,["smooth","arc"])
	run_case("six",Vector3(-186,8,70),0.28,1.6,-1,6,false,0,["draw","arc"])
	check(rows.size()==22,"all joints")
	if not old and not plain:counterexamples()
	var raw_file:=FileAccess.open("user://measure.bin",FileAccess.WRITE)
	raw_file.store_var(rows,false)
	raw_file.close()
	var file:=FileAccess.open("user://measure.json",FileAccess.WRITE)
	file.store_string(JSON.stringify({"cases":cases,"rows":rows,"rejects":rejects},"",true,true))
	file.close()
	print("tail_seam_test cases=",cases.size()," joints=",rows.size()," passed=",passed," failed=",failed)
	quit(int(failed>0))
