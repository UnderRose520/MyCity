extends SceneTree
const B=preload("res://core/blueprint.gd")
const Guard=preload("res://core/road_guard.gd")
const Draft=preload("res://core/road_draft.gd")
const Net=preload("res://core/network_delta.gd")
const Lane=preload("res://core/custom_lane.gd")
const Tail=B.Tail
var old:=false
var count:=false
var passed:=0
var failed:=0
var results:={}
var reads:={}
var log_rows:=[]

func check(ok:bool,msg:String):
	if ok:passed+=1
	else:
		failed+=1
		push_error(msg)

func reset():
	reads.clear()

func sample(op:String,n:int):
	log_rows.append([n,op,reads.duplicate()])
	if count:
		if old:
			var first:=n*(n-1)
			var second:=n*(n+1)/2-1
			if op in ["generate","load","dirty_chain","preview_all","edit_children"]:
				check(reads=={"occupancy":first,"existing":second},op+" exact base")
			if op=="single_solve":check(reads=={"occupancy":n,"existing":n},"single solve base")
			if op=="single_free":check(reads=={"occupancy":n},"single free base")
			if op=="append_guard":check(reads=={"occupancy":first+n,"existing":n},"append guard base")
			if op=="check":check(reads=={"occupancy":first},"check base")
			if op=="encode":check(reads=={"occupancy":first*2,"existing":second},"encode base")
		else:
			if op.begins_with("single_"):
				check(reads=={"direct":n},"one unscoped pass "+op)
			else:
				var lookups:=n-1
				if op in ["dirty_chain","encode"]:lookups*=2
				if op=="append_guard":lookups+=1
				check(reads=={"build":n,"lookup":lookups},"one pass "+op+" "+str(reads))
	reset()

func pick(p:Vector3)->Dictionary:
	return {"id":"","lane":0,"t":0.0,"x":p.x,"y":p.y,"z":p.z}

func ordinary(a:Dictionary,p:Vector3)->Dictionary:
	return {"a":a,"b":pick(p),"lanes":2,"bend":0.0,"lift":0.0}

func make_chain(n:int)->B:
	var b:=B.new()
	b.data=B.fresh("empty")
	var d:=Draft.new()
	d.lanes=2
	d.add_point(Vector3(14,5,11))
	d.add_point(Vector3(62,5,11),"line")
	check(d.commit(b).ok,"first")
	var net:=Net.new()
	net.apply(b)
	for i in range(1,n):
		var host:Dictionary=b.roads[-1]
		var ready:=Tail.available(b,host.id)
		check(ready.ok,"ready")
		if not ready.ok:break
		var tx:=Guard.new(b)
		var r:Dictionary
		if i%2==1:
			var arc:=Draft.new()
			arc.lanes=ready.lanes
			arc.add_point(ready.p)
			arc.bind_end(b,true,ready.pick)
			arc.add_arc(100,22 if i%4==1 else -22,6.0)
			r=tx.commit_curve(arc)
		else:
			var dir:=Vector3(ready.d.x,0,ready.d.z).normalized()
			tx.stage.add_link(ordinary(ready.pick,ready.p+dir*52+Vector3.DOWN))
			r=tx.commit()
		check(r.ok,"commit "+str(i)+" "+r.get("code",""))
		if not r.ok:break
		net.apply(b)
		var next:Dictionary=b.roads[-1]
		var binding=Lane.new(next).binding("source",{host.id:Lane.new(host)})
		check(binding.pairs==[[1,1],[2,2]] and binding.error.is_empty(),"physical pairs")
		for lane in [1,2]:
			var joint:=B.Center.pair(host,1,lane,next,lane,true)
			check(joint.code=="" and joint.gap<=B.Center.JOIN_EPS and rad_to_deg(joint.in_dir.angle_to(joint.out_dir))<=Tail.ANGLE_DEG,"seam")
	return b

func clone(b:B)->B:
	var c:=B.new()
	c.data=b.data.duplicate(true)
	c.generate()
	return c

func snap(b:B)->Array:
	return [b.data,b.roads,b.by_id,b.past,b.future].duplicate(true)

func series(n:int):
	var b:=make_chain(n)
	if b.roads.size()!=n:
		check(false,"size")
		return
	var initial:=b.roads.duplicate(true)
	var net:=Net.new()
	reset()
	net.apply(b,true)
	sample("generate",n)
	check(initial==b.roads,"full")
	reset()
	var probe:=Guard.new(b).check()
	sample("check",n)
	check(probe.ok and probe.rebuilt.is_empty(),"unchanged guard")
	reset()
	var payload:=Guard.encode(b)
	sample("encode",n)
	check(payload.ok,"encode")
	if not payload.ok:return
	var path:="user://chain_%d.json"%n
	var file:=FileAccess.open(path,FileAccess.WRITE)
	file.store_string(payload.text)
	file.close()
	var loaded:=B.new()
	reset()
	var ok:=loaded.load_json(FileAccess.get_file_as_string(path))
	sample("load",n)
	loaded.generate()
	check(ok and loaded.roads==initial,"reload")
	var ids:=b.by_id.keys()
	reset()
	var preview:=net.preview(b,ids)
	sample("preview_all",n)
	check(preview==initial,"batch preview")
	var saved:=snap(b)
	var drag:=Guard.new(b)
	drag.stage.data.extra[0].path.knots[-1].y=5.25
	var first:=drag.check()
	check(first.ok and first.rebuilt.size()==n and saved==snap(b),"drag stage")
	reset()
	var committed:=drag.commit()
	check(committed.ok,"drag commit")
	reset()
	var dirty:=net.apply(b)
	sample("dirty_chain",n)
	check(dirty.size()==n and b.roads==clone(b).roads and b.roads!=initial,"incremental")
	var moved:=b.roads.duplicate(true)
	check(b.undo(),"undo")
	net.apply(b)
	check(b.roads==initial and b.undo(true),"undo geometry")
	net.apply(b)
	check(b.roads==moved and Guard.encode(b).ok,"redo geometry")
	var stale:=Guard.new(b)
	b.data.extra[-1].b.y+=0.25
	var before:=snap(b)
	check(stale.commit().code=="stale" and before==snap(b),"stale stage")
	b.data.extra[-1].b.y-=0.25
	results[str(n)]={"initial":initial,"drag":moved,"sha":payload.text.sha256_text(),"bindings":ids}
	reset()
	var solved:=b.solve_saved(b.data.extra[-1])
	sample("single_solve",n)
	check(solved.ok and solved.points==b.roads[-1].points,"single curve matches")
	reset()
	var ready:=Tail.available(b,b.roads[-1].id)
	sample("single_free",n)
	check(ready.ok,"open last end")
	var tx:=Guard.new(b)
	var added:=tx.stage.add_link(ordinary(ready.pick,ready.p+ready.d*52))
	reset()
	var append:=tx.commit()
	sample("append_guard",n+1)
	check(append.ok and append.rebuilt==[added],"one segment appended")
	check(b.undo() and b.data.extra.size()==n,"undo append")
	var edit:=Draft.new()
	check(edit.reopen(b,b.roads[0].id).ok and edit.set_height(1,5.1).ok,"reopen edit")
	reset()
	var out:=edit.commit(b)
	sample("edit_children",n)
	check(out.ok,"edit children")
	net.apply(b)
	check(b.roads==clone(b).roads and Guard.encode(b).ok,"after editing")
	results[str(n)].edited=b.roads
	print("samples ",n," ",log_rows.slice(-10))

func conflict():
	var b:=make_chain(4)
	var host:String=b.roads[0].id
	var child:String=b.roads[1].id
	var last:String=b.roads[-1].id
	var extra:=ordinary(pick(Vector3(-8,2,32)),Vector3(2,2,60))
	var tx:=Guard.new(b)
	var third:=tx.stage.add_link(extra)
	check(tx.commit().ok,"third road")
	var net:=Net.new()
	net.apply(b)
	var initial:=snap(b)
	var drag:=Guard.new(b)
	var serial:int=drag.stage.data.serial
	var items:Array=drag.stage.data.extra
	var which:Dictionary=items[-1]
	var stage_before:=drag.check()
	check(stage_before.ok and stage_before.rebuilt.is_empty(),"initial stage")
	for end in ["a","b"]:
		var original:Dictionary=which[end].duplicate()
		var point:Dictionary=which[end]
		point.id=host
		point.lane=1
		point.t=0.999999
		check(drag.check().ok and Tail.available(drag.stage,host,child).ok,"inside station")
		point.t=1
		var bad:=drag.check()
		check(not bad.ok and bad.code=="tail_used" and bad.id==child and bad.parent==host,"third "+end)
		check(not Tail.available(drag.stage,host,child).ok and Tail.available(drag.stage,host,third).code=="tail_used","multiple owners")
		check(drag.commit().code=="tail_used" and snap(b)==initial and is_same(items,drag.stage.data.extra) and serial==drag.stage.data.serial,"retry safe")
		point.merge(original,true)
		check(drag.check().ok and Tail.available(drag.stage,host,child).ok,"drag release "+end)
		results["issue_"+end]=bad
	# Bypass the guard on a private copy only to test delta invalidation.
	var ptr:Dictionary=b.data.extra[-1].b
	ptr.id=host
	ptr.t=1
	var all:=clone(b)
	var changed:=net.apply(b)
	var agrees:bool=b.roads==all.roads and b.by_id==all.by_id
	print("late claimant full vs delta ",agrees," dirty=",changed.keys())
	check(agrees!=old,"reproduce and fix late claimant")
	if not old:
		check(not b.by_id.has(child) and not b.by_id.has(last) and changed.has(child),"dirty subtree")
	var refuse:=Guard.encode(b)
	check(not refuse.ok and refuse.code=="tail_used" and not refuse.has("text"),"no bad payload")
	var damaged:=JSON.stringify(b.data,"  ",true,true)
	var receiver:=make_chain(2)
	var before:=snap(receiver)
	check(not receiver.load_json(damaged) and before==snap(receiver),"bad import atomic")
	ptr.merge(extra.b,true)
	net.apply(b)
	check(b.roads==clone(b).roads and snap(b)==initial,"recovered subtree")
	var host_data:Dictionary=b.by_id[host]
	var pick0:=Tail.available(b,host,child)
	check(pick0.ok and Tail.available(b,host).code=="tail_used","exclude only self")
	var own:Dictionary=b.data.extra[1]
	host_data.closed=true
	check(Tail.available(b,host,child).code=="tail_end" and b.solve_saved(own).ok,"closed host old vs new")
	host_data.erase("closed")
	b.data.passage={"blocked":[host]}
	check(Tail.available(b,host,child).code=="lane" and b.solve_saved(own).ok and Guard.encode(b).ok,"old marker blocked")
	var without:=own.duplicate(true)
	own.a.erase("tail_v")
	check(b.solve_saved(without).code=="lane","same id different marker")
	own.a.tail_v=1
	check(b.solve_saved(without).ok,"marker restored")
	b.data.erase("passage")
	# Same number and IDs, different document, including a stale transaction.
	var pending:=Guard.new(b)
	var other:=clone(b)
	other.data.extra[-1].a.id=last
	other.data.extra[-1].a.t=1
	other.generate()
	net.apply(other)
	check(Tail.available(other,last).code=="tail_used" and Tail.available(b,last).ok,"separate documents")
	var good:=Guard.encode(other)
	check(good.ok and b.load_json(good.text),"replace document")
	net.apply(b)
	check(pending.commit().code=="stale" and Tail.available(b,last).code=="tail_used","reload invalidates")
	check(b.undo(),"undo file")
	net.apply(b)
	check(Tail.available(b,last).ok and b.undo(true),"undo clears")
	net.apply(b)
	check(Tail.available(b,last).code=="tail_used","redo claims")
	# Duplicate references from one child do not count as a foreign owner.
	var both:Dictionary=b.data.extra[-1]
	both.b.id=last
	both.b.t=1
	check(Tail.available(b,last,third).ok,"same owner repeated")
	if not old:
		var idx=load("res://core/tail_seam.gd").get("Occupancy").new()
		check(not idx.used(b.data,last,third) and idx.used(b.data,last,child),"index repeated owner")
	var bad_tx:=Guard.new(b)
	bad_tx.stage.data.extra[-1].b.id=host
	check(bad_tx.check().code=="tail_used","same and foreign")
	results.legacy=good.text.sha256_text()

func refusal():
	var b:=make_chain(4)
	var last:Dictionary=b.roads[-1]
	var ready:=Tail.available(b,last.id)
	var initial:=snap(b)
	for code in ["tail_width","grade_limit","reverse"]:
		var tx:=Guard.new(b)
		var dest:Vector3=ready.p+ready.d*(50 if code!="reverse" else -50)
		if code=="grade_limit":dest.y+=25
		var spec:=ordinary(ready.pick,dest)
		if code=="tail_width":spec.lanes=1
		var id:=tx.stage.add_link(spec)
		var bad:=tx.commit()
		print("refusal ",code," ",bad)
		check(not bad.ok and bad.code==code and bad.id==id and bad.parent==last.id and snap(b)==initial,"reject "+code)
		results[code]=bad
	var point:Vector3=last.points[2]
	last.points[2]+=Vector3.UP*0.01
	var issue:=Guard.encode(b)
	check(not issue.ok and issue.code=="cache" and issue.id==last.id and not issue.has("text"),"cache strict")
	last.points[2]=point
	check(Guard.encode(b).ok and initial==snap(b),"cache restored")
	results.cache=issue
	var host:Dictionary=b.roads[0]
	var marked:Dictionary=b.data.extra[1]
	var other:Dictionary=ordinary(ready.pick,ready.p+ready.d*50)
	other.id="pending"
	other.a=marked.a.duplicate(true)
	host.closed=true
	check(Tail.available(b,host.id).code=="tail_end","closed before used")
	check(Tail.solve(b,other,b.roads[1].points.duplicate()).code=="tail_end","unmarked closed before used")
	var claimant:=other.duplicate(true)
	claimant.a.erase("tail_v")
	claimant.id="claimant"
	b.data.extra.push_front(claimant)
	check(b.solve_saved(marked).code=="tail_used","closed marked after claimant")
	b.data.extra.pop_front()
	host.erase("closed")
	check(initial==snap(b),"no leaked synthetic state")
	var labels:={}
	for lang in ["zh","en"]:
		B.Lang._select(lang)
		labels[lang]=Guard.message(results.issue_a)
	B.Lang._select("zh")
	check(labels.zh.contains("末端") and labels.en.to_lower().contains("end"),"localized tail_used")
	print("messages ",labels)
	results.messages=labels

func legacy():
	var b:=B.new()
	b.data=B.fresh("empty")
	var id:=b.add_link(ordinary(pick(Vector3.ZERO),Vector3(70,0,0)))
	b.generate()
	var first:=pick(Vector3(70,0,0))
	first.merge({"id":id,"t":1},true)
	b.add_link(ordinary(first,Vector3(130,0,0)))
	reset()
	b.generate()
	check(not b.roads[-1].has("tail_v") and Guard.encode(b).ok and reads.is_empty(),"no marker no index")
	check(Tail.available(b,id).code=="tail_used","legacy claims")
	var net:=Net.new()
	net.apply(b)
	var ready:=Tail.available(b,b.roads[-1].id)
	check(ready.ok,"old tail free")
	var tx:=Guard.new(b)
	tx.stage.add_link(ordinary(ready.pick,Vector3(190,0,0)))
	tx.stage.data.passage={"blocked":[ready.pick.id]}
	check(tx.check().code=="lane","stage marker does not grant existing rights")
	tx.stage.data.erase("passage")
	check(tx.commit().ok,"new after legacy")
	net.apply(b)
	check(Guard.encode(b).ok and b.roads==clone(b).roads,"mixed reload")
	results.mixed=b.roads

func station_cache():
	var b:=B.new()
	b.data=B.fresh("empty")
	var start:=pick(Vector3.ZERO)
	start.t=0
	var spec:=ordinary(start,Vector3(90,0,20))
	spec.b.t=1
	var id:=b.add_link(spec)
	b.generate()
	var before:=snap(b)
	var saved:=Guard.encode(b)
	check(saved.ok and snap(b)==before,"Integer stations encode without mutating the live road")
	var c:=B.new()
	check(saved.ok and c.load_json(saved.get("text","")),"Reload integer endpoint station")
	c.generate()
	check(c.by_id.has(id) and c.by_id[id].points==b.by_id[id].points,"Reload integer stations without moving road")
	var row:Dictionary=b.roads[0]
	b.by_id[id]=row.duplicate(true)
	b.by_id[id].target_t=1.0
	check(Guard.encode(b).get("code")=="cache","Divergent live views rejected even when station values match")
	b.by_id[id]=row
	row.target_t=0.99999
	check(Guard.encode(b).get("code")=="cache","Actual station change rejected")
	row.target_t=1
	row.points[1]+=Vector3.UP*0.001
	check(Guard.encode(b).get("code")=="cache","Millimetre geometry change rejected")

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var args=OS.get_cmdline_user_args()
	old="base" in args
	count="count" in args
	Engine.set_meta(&"reads",reads)
	for n in [4,8,16]:series(n)
	conflict()
	refusal()
	legacy()
	station_cache()
	var raw:=FileAccess.open("user://roads.bin",FileAccess.WRITE)
	raw.store_var(results,false)
	raw.close()
	var file:=FileAccess.open("user://counts.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(log_rows,"  ",true,true))
	file.close()
	Engine.remove_meta(&"reads")
	print("tail_index_test passed=",passed," failed=",failed)
	quit(int(failed>0))
