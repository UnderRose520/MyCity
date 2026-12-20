extends "res://tests/tail_seam_test.gd"
const Suggest=preload("res://core/tail_grade.gd")
const Audit=preload("res://core/ramp_clearance.gd")
var tool:=Suggest.new()
var log_data:={}
var revision:=0

func host_case(yaw:float,slope:float,curve:int,n:int)->B:
	var b:=B.new()
	b.data=B.fresh("empty")
	var d:=D.new()
	d.lanes=n
	d.add_point(Vector3(32,11 if slope>=0 else 34,-8))
	d.set_handle(0,Vector2.RIGHT.rotated(yaw)*12)
	var y:float=d.knots[0].y+slope*(0.75 if curve else 1.2)
	if curve:d.add_arc(125,curve*36,y)
	else:d.extend_line(120,y)
	d.set_height(1,y,slope)
	check(d.commit(b).ok,"host")
	b.generate()
	return b

func gesture(b:B,kind:String,delta:float,side:int,limit:=0.0):
	var f:=B.Tail.available(b,b.roads[0].id)
	var u:=B.Tail.flat(f.d).normalized()
	var v:=u.cross(Vector3.UP)*side
	var y:float=f.p.y+delta
	if kind in ["line","turn","joint","short","reverse","hump","blocked"]:
		var fwd:=108.0
		if kind=="short":fwd=2.0
		if kind=="reverse":fwd=-60.0
		var dest:Vector3=f.p+u*fwd+Vector3.UP*delta
		if kind in ["turn","joint"]:dest+=v*25
		return {"id":"draft","a":f.pick,"b":pick(dest),"lanes":f.lanes,"lift":8.0 if kind=="hump" else 0.0,
			"bend":side*(13.0 if kind=="joint" else (3.0 if kind=="turn" else 0.0))}
	var d:=D.new()
	d.lanes=f.lanes
	d.add_point(f.p)
	check(d.bind_end(b,true,f.pick).ok,"tail")
	d.grade_limit=limit
	if kind=="run":d.extend_line(110,y,b)
	elif kind=="smooth":d.add_point(f.p+u*123+v*29+Vector3.UP*delta)
	else:
		if kind in ["multi","interior"]:
			d.extend_line(68,f.p.y+(14 if kind=="interior" else 2),b)
			d.set_height(1,d.knots[1].y,2.0)
		d.add_arc(95,-53*side,y)
		if kind=="grade":d.set_height(1,y,1.5)
		if kind=="fixed":d.set_height(1,y,8)
	return d

func full_gate(result:Dictionary,b:B,block:bool)->Dictionary:
	var rd:Dictionary=result.preview[-1]
	var view:=R.new()
	view.rebuild(b.roads)
	var audit:=Audit.new()
	audit.rebuild(b.roads)
	var r:=audit.check_affected(rd,view.preview_supports(rd))
	view.free()
	print(" gate ",rd.id," clear=",r.clear," issues=",r.issues.size())
	check(r.clear!=block and r.supports_verified,"actual support check")
	return {"ok":true} if r.clear else {"ok":false,"code":"clearance","issues":r.issues}

func run(label:String,kind:String,slope:float,delta:float,yaw:float,curve:int,n:int,side:int,limit:float,expect_code:="ok"):
	var b:=host_case(yaw,slope,curve,n)
	var input=gesture(b,kind,delta,side,limit)
	if kind=="bound":input.bind_end(b,false,{"id":b.roads[0].id,"t":0.2,"lane":1})
	if kind=="blocked":
		var end:=Vector3(input.b.x,input.b.y,input.b.z)
		var mid:Vector3=Vector3(b.roads[0].points[-1]).lerp(end,0.5)
		mid.y=b.roads[0].points[-1].y+4.0
		var branch:=D.new()
		branch.add_point(mid+Vector3.BACK*32)
		branch.add_point(mid-Vector3.BACK*32,"line")
		check(branch.commit(b).ok,"third road")
		b.generate()
	var old:=snapshot(b)
	var spec:Dictionary=input._spec() if input is D else input.duplicate(true)
	revision+=1
	var times:=[]
	var start:=Time.get_ticks_usec()
	var status:=tool.begin(b,input,revision)
	times.append(Time.get_ticks_usec()-start)
	var ticket:int=status.ticket
	while not status.done and times.size()<=Suggest.MAX_TRIES+1:
		var t:=Time.get_ticks_usec()
		status=tool.advance(ticket,b,revision,0)
		times.append(Time.get_ticks_usec()-t)
	var info:=status.duplicate(true)
	info.erase("points")
	print(label," ",info)
	log_data[label]={"host":b.data.duplicate(true),"input":spec,"result":info,"calls_us":times}
	check(status.done and status.get("code","ok")==expect_code and status.ok==(expect_code=="ok"),label+" outcome")
	check(snapshot(b)==old and not status.verified and not status.selectable and not status.clearance_checked,label+" untouched and pending")
	check((input._spec() if input is D else input)==spec,label+" unchanged input")
	if not status.ok:
		if kind=="joint":check(status.blocker.code=="join" and status.blocker.position==b.roads[0].points[-1],"joint location")
		check(status.position.is_finite() and not tool.accept(ticket,b,input,revision).ok,"located rejection")
		return
	check(status.tried<=Suggest.MAX_TRIES and status.peak<=status.limit and status.original_peak>status.limit,"limit")
	check(absf(status.to_y-status.from_y)==absf(status.delta_y) and status.end.y==status.to_y,"display")
	check(status.bracket_m<=0.001,"nearest boundary "+label)
	# Test the original solver at a height closer to the user's request.
	var closer:Dictionary=spec.duplicate(true)
	closer.b.y=status.to_y+signf(status.from_y-status.to_y)*0.002
	if input is D:closer.path.knots[-1].y=closer.b.y
	var base_points:PackedVector3Array
	if input is D:
		var original:Dictionary=input.preview(b)
		base_points=original.points
		if original.index==-1:check(B.Tail.fit(b.roads[0],base_points,false)=="","same fit")
	else:
		base_points=b.make_custom(spec).points
	var drift:=0.0
	check(base_points.size()==status.points.size(),"same count")
	for i in mini(base_points.size(),status.points.size()):
		drift=maxf(drift,B.Tail.flat(base_points[i]-status.points[i]).length())
	check(drift==0,"same XZ at every sample")
	log_data[label].xz=drift
	log_data[label].original_points=base_points
	log_data[label].proposal_points=status.points
	check(base_points[0]==status.points[0] and base_points[1]==status.points[1],"unchanged seam chord")
	var test:=b.make_custom(closer)
	var why:String=test.get("path_error",test.get("tail_error",{}).get("code","ok"))
	log_data[label].closer=[closer.b.y,why]
	check(why=="grade_limit","closer 2 mm "+label+" "+why)
	var accepted_at:=Time.get_ticks_usec()
	var chosen:=tool.accept(ticket,b,input,revision)
	log_data[label].accept_us=Time.get_ticks_usec()-accepted_at
	check(chosen.ok and not chosen.verified and not tool.accept(ticket,b,input,revision).ok,"one use")
	if not chosen.ok:return
	check(snapshot(b)==old,"only proposal")
	var changed:Dictionary=chosen.draft._spec() if input is D else chosen.spec.duplicate(true)
	if input is D:
		changed.path.knots[-1].y=spec.path.knots[-1].y
		check(chosen.draft.selected==input.selected,"selection kept")
		check(chosen.draft.grade_limit==limit,"grade limit kept")
	changed.b.y=spec.b.y
	check(changed==spec,"only free height "+label)
	var tx:=G.new(b)
	var ok:Dictionary
	if input is D:
		ok=tx.commit_curve(chosen.draft,full_gate.bind(b,false))
	else:
		tx.stage.add_link(chosen.spec)
		ok=tx.commit(full_gate.bind(b,kind=="blocked"))
	if kind=="blocked":
		check(not ok.ok and ok.code=="clearance" and snapshot(b)==old,"blocked actual")
		check(ok.issues[0].other==b.roads[-1].id and ok.issues[0].gap<ok.issues[0].required,"third road location")
		log_data[label].blocker=ok.issues[0]
		return
	check(ok.ok and b.past==old[3]+[old[0]],label+" guard")
	if not ok.ok:return
	var net:=Delta.new()
	net.apply(b)
	var road:Dictionary=b.roads[-1]
	check(b.roads[0]==old[1][0] and road.source==b.roads[0].id and road.source_lane==0 and road.lanes==n,"whole tail")
	check(road.points==status.points and road.points[-1]==status.end,"preview equals built")
	var seam:=B.Tail.verify(b.roads[0],road.points,n,status.limit)
	check(seam.ok and seam.pairs.size()==n and seam.peak==status.chord_peak,"actual seams")
	var view:=R.new()
	view.rebuild(b.roads)
	var audit:=Audit.new()
	audit.rebuild(b.roads)
	var check_after:=audit.check_affected(road,view.support_snapshot())
	check(check_after.clear and check_after.supports_verified,"after")
	var measured:=probe(b,b.roads[0],road,label,view)
	check(measured.pairs.size()==n and measured.worst_deck<=C.JOIN_EPS and measured.worst_lane<=C.JOIN_EPS and measured.max_angle<=B.Tail.ANGLE_DEG and measured.missing==0,"rendered")
	view.free()
	var disk:=G.encode(b)
	var other:=B.new()
	check(disk.ok,"encoded "+label)
	if not disk.ok:return
	var path:="user://"+label+".json"
	var file:=FileAccess.open(path,FileAccess.WRITE)
	file.store_string(disk.text)
	file.close()
	check(other.load_json(FileAccess.get_file_as_string(path)),"read saved "+label)
	other.generate()
	check(other.roads==b.roads,"reload")
	if input is D:
		var e:=D.new()
		check(e.reopen(other,road.id).ok and e.preview(other).points==road.points,"editable")
	var saved:=b.roads.duplicate(true)
	check(b.undo(),"undo")
	net.apply(b)
	check(b.data==old[0] and b.roads==old[1],"restored")
	check(b.undo(true),"redo")
	net.apply(b)
	check(b.roads==saved and G.encode(b).ok,"redo saved")
	log_data[label].merge({"saved":b.data,"post":check_after.clear,"seam":seam,"measured":measured,
		"built_points":road.points,"reload":other.roads==saved,"redo":b.roads==saved})

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	run("line","line",4,26,0,0,2,1,0)
	run("turn","turn",3,25,0.31,0,2,1,0)
	run("down","line",-4,-19,0.48,0,3,-1,0)
	run("bend","arc",4,23,0.42,1,2,1,0)
	run("mirror","arc",4,23,-0.42,-1,2,-1,0)
	run("grade","grade",-3,-18,0.33,0,2,-1,6)
	run("run","run",2,16,0.15,0,4,1,5)
	run("smooth","smooth",3,19,0.77,0,1,-1,0)
	run("multi","multi",2,19,0.38,0,2,1,0)
	run("fixed","fixed",2,20,0.31,1,2,1,6,"fixed_grade")
	run("bound","bound",2,20,0.31,1,2,1,0,"fixed")
	run("short","short",2,20,0.31,0,2,1,0,"short")
	run("reverse","reverse",2,20,0.31,0,2,1,0,"reverse")
	run("joint","joint",4,26,0.42,1,2,1,0,"search_limit")
	run("steep","line",12,18,0.3,0,2,1,0,"fixed_grade")
	run("interior","interior",2,20,0.27,0,2,1,0,"fixed_span")
	run("hump","hump",2,22,0,0,2,1,0,"search_limit")
	run("legal","line",2,2,0,0,2,1,0,"already_ok")
	run("obstacle","blocked",4,26,0,0,2,1,0)
	tickets()
	var raw:=FileAccess.open("user://results.bin",FileAccess.WRITE)
	raw.store_var(log_data,false)
	raw.close()
	var file:=FileAccess.open("user://results.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(log_data,"",true,true))
	file.close()
	print("tail_grade_test passed=",passed," failed=",failed)
	quit(int(failed>0))

func tickets():
	var b:=host_case(0,3,0,2)
	var input=gesture(b,"line",24,1)
	var old:=snapshot(b)
	var first:=tool.begin(b,input,1)
	check(tool.accept(first.ticket,b,input,1).code=="pending","pending")
	check(not tool.advance(first.ticket,b,1,0).done,"one probe")
	tool.cancel()
	check(tool.advance(first.ticket,b,1).code=="stale","cancel")
	var second:=tool.begin(b,input,2)
	var third:=tool.begin(b,input,3)
	check(tool.advance(second.ticket,b,2).code=="stale","replaced")
	check(tool.advance(third.ticket,B.new(),3).code=="stale","document")
	check(tool.advance(third.ticket,b,3).code=="stale","old document not revived")
	third=tool.begin(b,input,3)
	check(tool.advance(third.ticket,b,4).code=="stale","revision")
	check(tool.advance(third.ticket,b,3).code=="stale","old revision not revived")
	third=tool.begin(b,input,3)
	var result:=tool.advance(third.ticket,b,3)
	while not result.done:result=tool.advance(third.ticket,b,3)
	check(result.ok,"ready")
	input.b.y+=1
	check(tool.accept(third.ticket,b,input,3).code=="stale","changed input")
	input.b.y-=1
	check(tool.accept(third.ticket,b,input,3).code=="stale","consumed stale")
	var fourth:=tool.begin(b,input,4)
	result=tool.advance(fourth.ticket,b,4)
	while not result.done:result=tool.advance(fourth.ticket,b,4)
	check(snapshot(b)==old and result.ok,"unchanged")
	var c:Dictionary=input.duplicate(true)
	c.b.y=b.roads[0].points[-1].y
	var tx:=G.new(b)
	tx.stage.add_link(c)
	check(tx.commit().ok,"third claimant")
	b.generate()
	check(tool.accept(fourth.ticket,b,input,4).code=="stale","tail occupied")
	check(tool.begin(b,input,5).code=="tail_used","used")
	check(b.undo(),"undo foreign")
	b.generate()
	check(b.roads==old[1] and tool.advance(fourth.ticket,b,6).code=="stale","undo not revival")
	input.a.erase("tail_v")
	check(tool.begin(b,input,7).code=="tail_end","legacy unaffected")
	check(tool.begin(b,{"a":false},8).code=="invalid","bad input")
	var invalid=gesture(b,"line",22,1)
	invalid.lanes+=1
	check(tool.begin(b,invalid,9).code=="tail_width","width")
	invalid.lanes-=1
	invalid.grade_override=true
	check(tool.begin(b,invalid,10).code=="invalid","no override")
	var foreign:Dictionary=gesture(b,"line",22,1)
	foreign.b=foreign.a.duplicate()
	foreign.b.erase("tail_v")
	check(tool.begin(b,foreign,11).code=="fixed","ordinary bound")
	log_data.tickets={"cancel":true,"replaced":true,"used":true,"undo":true}
