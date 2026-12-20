extends SceneTree
const B=preload("res://core/blueprint.gd")
const D=preload("res://core/road_draft.gd")
const Tool=preload("res://core/direction_refit.gd")
const Align=preload("res://core/ramp_alignment.gd")
const Retry=preload("res://core/fly_retry.gd")
const Signed=preload("res://core/signed_turn.gd")
const View=preload("res://view/roads.gd")
const Audit=preload("res://core/ramp_clearance.gd")
const Net=preload("res://core/network_delta.gd")
const Guard=preload("res://core/road_guard.gd")
const F=Align.REVERSE_FOLLOWS
const O=Align.REVERSE_OPPOSES
const AUTO=Align.REVERSE_AUTO
var passed:=0
var failed:=0
var logs:={}
var before:=false

func expect(ok:bool,what:String):
	if ok:passed+=1
	else:
		failed+=1
		push_error(what)

func xyz(d:Vector2,y:=0.0)->Vector3:
	return Vector3(d.x,y,d.y)

# Independent chord formula, no call to the algorithm under test.
func chord(axis:Vector2,sweep:float,r:float)->Vector2:
	return axis.rotated(sweep*0.5)*(2.0*r*sin(absf(sweep)*0.5))

func reach(theta:float,bend:float,r:float)->float:
	return r*(2*sin(bend-theta*0.5)+sin(theta*0.5))/cos(theta*0.5)

func host(b:B,at:Vector3,axis:Vector2,n:int,lane:int,curve:float,half:=61.0)->Dictionary:
	var d:=D.new()
	d.lanes=n
	var middle:=at-xyz(axis.orthogonal()*-1.0)*(lane-(n+1)*0.5)*3.6
	if curve==0:
		d.add_point(middle-xyz(axis)*half)
		d.add_point(middle+xyz(axis)*half,"line")
	else:
		var sweep:=deg_to_rad(curve)
		var rad:=half/absf(sweep)
		var u:=axis.rotated(-sweep)
		d.add_point(middle-xyz(chord(u,sweep,rad),0.01*half))
		d.set_handle(0,u*10)
		d.add_arc(rad,curve*2,middle.y+0.01*half)
		d.set_height(0,middle.y-0.01*half,1.0)
		d.set_height(1,middle.y+0.01*half,1.0)
	var added:=d.commit(b)
	expect(added.ok,"draw host")
	return {"id":added.id,"lane":lane,"t":0.5}

func save_state(b:B)->Array:
	return [b.data,b.roads,b.by_id,b.past,b.future].duplicate(true)

func drive(tool:Tool,b:B,t:int,entry:Dictionary)->Dictionary:
	var times:=[]
	var r:Dictionary
	for i in 1200:
		var start:=Time.get_ticks_usec()
		r=tool.advance(t,b,4000)
		times.append(Time.get_ticks_usec()-start)
		if r.get("done",true):break
	expect(r.get("done",false),"completed")
	entry.calls_us=times
	for key in ["code","pos","other","remaining","tried","retry_status","moves","excluded","probes","gap","required","stop","zh","en","plan","ok"]:
		if r.has(key):entry[key]=r[key]
	entry.failures=[]
	for failure in r.get("failures",[]):
		if failure.has("clearance"):entry.get_or_add("measurements",[]).append(failure.clearance)
		entry.failures.append([failure.code,failure.get("other"),failure.get("pos"),failure.get("gap"),failure.get("plan")])
	if r.ok:
		var c:Dictionary=r.candidates[0]
		entry.winner=c.plan
		entry.points=c.road.points
		entry.spec=c.preview.spec
		entry.peak=c.preview.max_grade
		entry.turn=Signed.reverse_turn(c.preview.controls)
		entry.report=c.clearance
		entry.openings=c.road.get("mouths",[]).size()
		expect(c.selectable and c.snapshot.complete and c.clearance.clear and c.clearance.supports_verified,"full checks")
		expect(entry.turn.family==c.plan.reverse_family and c.preview.spec.mouth_v==2,"checked family")
	return r

func trial(label:String,theta_deg:float,yaw:float,family:String,kind:String,bend:=52.0,curve:=0.0,budget:=5):
	var b:=B.new()
	b.data=B.fresh("empty")
	var t:=deg_to_rad(theta_deg)
	var u:=Vector2.RIGHT.rotated(yaw)
	var v:=u.rotated(t)
	var r:=75.0
	var crossing:=kind in ["cross","fixed","budget","both","clearance"]
	var side:=signf(t)
	var angle:=deg_to_rad(bend)*side
	var gap:=Vector2(6.62,3.72)
	if kind=="copy":gap.y=gap.x
	if crossing:gap=Vector2(1.9,1.76)
	if kind=="outside":gap=Vector2(12,15)
	var n:=1 if crossing or curve!=0 else 2
	var lane:=n if (side>0)!=(kind=="opposes") else 1
	var a:=Vector3(72,0,-36)+xyz(u)*18
	if curve!=0:a.y=5
	var l:=reach(absf(t),absf(angle),r)
	if kind=="opposes":l=-reach(absf(t),-absf(angle),r)
	var end:=a+xyz(u*(l-gap.x)+v*(l-gap.y))
	var from:=host(b,a,u,n,lane,curve)
	var to:=host(b,end,v,n,lane,-curve)
	var obstacle:={}
	if crossing:
		var primary:=-reach(absf(t),-absf(angle),r)
		var mid:=a+xyz(u*(l-gap.x-primary)+chord(u,-angle,r)+chord(u.rotated(-angle),0.5*t+angle,r))
		if kind=="clearance":mid.y=5
		obstacle=host(b,mid,u.rotated(t*0.5).orthogonal(),1,1,0,14)
		if kind=="both":
			var mid2:=a+xyz(-u*gap.x+chord(u,angle,r)+chord(u.rotated(angle),0.5*t-angle,r))
			host(b,mid2,u.rotated(t*0.5).orthogonal(),1,1,0,12)
	var source:={}
	var pivot:=a+Vector3(-360,0,170)
	if kind=="copy":
		var d:=D.new()
		d.add_point(pivot)
		d.set_handle(0,Vector2.RIGHT*12)
		for degrees in [bend,theta_deg-2*bend,bend]:d.add_arc(r*(l-gap.x)/l,degrees)
		source=d.commit(b)
		expect(source.ok,"authored source")
	var net:=Net.new()
	net.apply(b)
	var view:=View.new()
	view.rebuild(b.roads)
	var audit:=Audit.new()
	audit.rebuild(b.roads)
	var tool:=Tool.new()
	var saved:=save_state(b)
	var cfg:={"style":"flyover","radius":r,"bend":bend,"lift":0.0,"budget":budget,"reverse_family":family}
	if kind=="free_bend":cfg.bend=0.0
	if kind=="forbidden":cfg.blocked={from.id:true}
	var rec:={"book":b.data.duplicate(true),"from":from,"to":to,"cfg":cfg,"gap":gap,"first":{},"next":{},"obstacle":obstacle}
	logs[label]=rec
	var req:Dictionary
	if kind=="copy":
		var guide:=tool.begin(b,audit,view,source.id,pivot,rad_to_deg(yaw),a-pivot,cfg)
		expect(guide.ok,"copy scan")
		if not guide.ok:
			print(guide)
			tool.release()
			view.free()
			return
		var i:int=guide.source.candidates.find_custom(func(q):return q.id==from.id and q.lane==from.lane)
		var j:int=guide.target.candidates.find_custom(func(q):return q.id==to.id and q.lane==to.lane)
		expect(i>=0 and j>=0,"rotated anchors")
		rec.copy=[source.id,pivot,rad_to_deg(yaw),a-pivot,i,j]
		req=tool.choose(guide.ticket,b,i,j)
	else:req=tool.connect_lanes(b,audit,view,from,to,cfg)
	if kind=="forbidden":
		rec.first=req
		expect(req.get("code")=="lane" and save_state(b)==saved,"closed lane")
		tool.release()
		view.free()
		return
	expect(req.ok,label+" start")
	if req.ok:
		var first:=drive(tool,b,req.ticket,rec.first)
		var moves:Array=first.get("moves",[])
		var shifts:=[]
		for m in moves:shifts.append(m.shift)
		print(label," ",first.get("code")," shift=",shifts," blocked=",first.get("excluded",[]).map(func(x):return x.code)," gap=",first.get("gap"))
		expect(save_state(b)==saved,label+" unmodified")
		expect(first.get("probes",0)<=Retry.MAX_TRIALS and moves.size()<=Retry.MAX_OFFERS,"bounded suggestions")
		var expected_code:="clearance" if kind=="clearance" else ("intersection" if crossing else "space")
		expect(first.get("code") == expected_code, label+" original rejection")
		if crossing:
			expect(first.clearance.verified and first.clearance.supports_verified and not first.clearance.clear,"verified conflict")
			expect(first.other==obstacle.id and first.gap<first.required and first.plan.reverse_family==O,"real contact")
		if before and kind in ["near","cross","copy","free_bend","both","clearance"]:
			expect(moves.is_empty() and first.retry_status=="no_fit",label+" reproduce missed move")
			if crossing:expect(first.excluded.any(func(x):return x.code=="fixed_crossing"),"old all families excluded")
		if kind=="budget":
			expect(moves.is_empty() and first.retry_status=="budget" and tool.accept_move(req.ticket,b,0).code=="budget","budget")
		elif kind in ["outside","fixed"]:
			expect(moves.is_empty() and first.retry_status=="no_fit" and first.remaining>0,"no suggestion")
			if kind=="fixed":expect(first.excluded.any(func(x):return x.code=="fixed_crossing"),"single family fixed")
		elif not before:
			expect(not moves.is_empty(),label+" has suggestion")
		if not moves.is_empty():
			var move:Dictionary=moves.front()
			var order:=tool.suggest_move(req.ticket,b)
			expect(order.ok and order.moves==moves and not move.verified and not move.selectable and move.status=="pending","pending")
			expect(tool.begin_commit(req.ticket,b,net,move).code=="unchecked","pending cannot commit")
			for i in 2:
				var q:Dictionary=move.after[i]
				var f:=b.anchor(q)
				expect(q.id==[from,to][i].id and q.lane==lane and f.p==q.pos and f.d==q.direction,"same lane")
				expect(move.lines[i][0]==move.before[i].pos and move.lines[i][-1]==q.pos and absf(q.along-move.shift[i])<0.001,"line and shift")
			if curve==0 and not before:
				expect(move.shift.distance_to(Vector2(-gap.x,gap.y))<0.001,"analytic shortfall "+label)
			var accepted:=tool.accept_move(req.ticket,b,move.index)
			expect(accepted.ok,label+" accept")
			if accepted.ok:
				expect(accepted.ticket!=req.ticket and not accepted.verified and not accepted.selectable,"explicit adoption only")
				expect(tool.accept_move(req.ticket,b,0).code=="stale" and tool.advance(req.ticket,b).code=="stale","old ticket")
				var checked:=drive(tool,b,accepted.ticket,rec.next)
				print(label," checked=",checked.get("code","pass")," family=",rec.next.get("turn")," issues=",rec.next.failures)
				expect(save_state(b)==saved,label+" pending no writes")
				expect(checked.total_tried<=budget and checked.remaining==budget-checked.total_tried,"shared audit budget")
				if kind=="both":
					expect(not checked.ok and checked.candidates.is_empty() and checked.failures.size()==2,"both families still unsafe")
					expect(checked.moves.is_empty() and checked.retry_status=="no_fit" and checked.remaining>0,"do not offer known fixed contacts")
					expect(checked.failures[0].other==obstacle.id and checked.failures[1].other==b.roads[-1].id,"two identified contacts")
				elif not before:expect(checked.ok,label+" fresh verification")
				if checked.ok:
					var c:Dictionary=checked.candidates[0]
					var expected:=O if kind=="opposes" else F
					if not before:expect(move.reverse_families==[expected],"families")
					expect(c.plan.reverse_family==expected and c.plan.radius==r and absf(c.plan.bend-bend)<0.001 and c.plan.lift==0,"retained preferences")
					expect(rec.next.openings==2 and c.preview.max_grade<=10 and absf(rec.next.turn.net-move.sweep)<0.01,"real joints")
					for i in 2:
						var q:Dictionary=move.after[i]
						var idx:=0 if i==0 else -1
						expect(c.road.points[idx].distance_to(q.pos)<0.001 and c.preview.tangents[idx].dot(q.direction)>0.99999,"actual landing")
					if crossing:expect(checked.failures[0].code==expected_code and checked.failures[0].other==obstacle.id,"original conflict still rejected")
					if label=="cross":publish(tool,b,net,accepted.ticket,c,saved,rec)
					else:
						tool.cancel(accepted.ticket)
						expect(tool.begin_commit(accepted.ticket,b,net,c).code=="stale" and save_state(b)==saved,"cancel verified")
		elif kind in ["cross","near"] and curve==0 and before:
			# Reproduce a user manually re-picking the exact same two lanes.
			var shifted:=[]
			for i in 2:
				var q:Dictionary=[from,to][i].duplicate()
				q.t+=(-1 if i==0 else 1)*(2.5 if crossing else gap[i])/122.0
				shifted.append(q)
			rec.manual=shifted
			var again:=tool.connect_lanes(b,audit,view,shifted[0],shifted[1],cfg)
			expect(again.ok,"manual request")
			if again.ok:
				var checked:=drive(tool,b,again.ticket,rec.next)
				expect(checked.ok and rec.next.turn.family==F,"manual witness")
				print(label," manual=",checked.get("code","pass")," family=",rec.next.get("turn")," issues=",rec.next.failures)
	tool.release()
	view.free()

func publish(tool:Tool,b:B,net:Net,ticket:int,c:Dictionary,saved:Array,rec:Dictionary):
	var r:=tool.begin_commit(ticket,b,net,c)
	rec.tx=[]
	var count:=0
	for i in 1500:
		if r.get("done",false) or not r.ok:break
		var install:bool=r.can_publish
		var start:=Time.get_ticks_usec()
		if install:
			count+=1
			r=tool.publish(r.ticket,b)
		else:r=tool.advance_commit(r.ticket,b)
		rec.tx.append(["publish" if install else r.state,Time.get_ticks_usec()-start])
	print("publish ",r.state," count=",count)
	expect(r.ok and r.done and count==1 and r.actual.complete and r.clearance==c.clearance,"one publish with post check")
	if not r.ok:return
	expect(b.past==saved[3]+[saved[0]] and b.roads[-1]==c.road and b.roads.slice(0,-1)==saved[1],"one history unchanged hosts")
	var disk:=Guard.encode(b)
	var other:=B.new()
	expect(disk.ok and other.load_json(disk.text),"save load")
	other.generate()
	expect(other.roads==b.roads,"reloaded")
	expect(b.undo(),"undo")
	net.apply(b)
	expect(b.data==saved[0] and b.roads==saved[1],"restored")
	expect(b.undo(true),"redo")
	net.apply(b)
	expect(b.roads==other.roads and Guard.encode(b).ok,"redo exact")
	rec.post=r.clearance

func _initialize():
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	before="before" in OS.get_cmdline_user_args()
	trial("explicit",76,0.0,F,"near")
	trial("auto",76,0.0,AUTO,"near")
	trial("mirror",-76,-0.61,F,"near")
	trial("obtuse",108,0.39,F,"near",59.0)
	trial("curved",76,0.31,F,"near",52.0,1.2)
	trial("cross",76,0,AUTO,"cross",61.0)
	trial("fixed",76,0,O,"fixed",61.0)
	trial("opposes",76,0.19,O,"opposes")
	trial("outside",76,0,F,"outside")
	trial("budget",76,0,AUTO,"budget",61.0,0.0,1)
	trial("copy",76,0.73,F,"copy")
	trial("auto_bend",76,-0.21,F,"free_bend",40.0)
	trial("blocked",76,0,F,"forbidden")
	trial("two_conflicts",76,0,AUTO,"both",61.0)
	trial("elevated",76,0,AUTO,"clearance",61.0)
	if not before:
		var p:PackedVector3Array=logs.explicit.next.points
		var q:PackedVector3Array=logs.mirror.next.points
		var worst:=0.0
		expect(p.size()==q.size(),"mirror sampling")
		for i in mini(p.size(),q.size()):
			var rel:=Align.flat(p[i]-p[0])
			rel.y=-rel.y
			worst=maxf(worst,(xyz(rel.rotated(-0.61),p[i].y-p[0].y)+q[0]).distance_to(q[i]))
		logs.mirror.track_error=worst
		expect(worst<0.001,"mirrored path")
	var raw:=FileAccess.open("user://cases.bin",FileAccess.WRITE)
	raw.store_var(logs,false)
	raw.close()
	var f:=FileAccess.open("user://cases.json",FileAccess.WRITE)
	f.store_string(JSON.stringify(logs,"",true,true))
	f.close()
	print("fly_retry_family passed=",passed," failed=",failed)
	quit(int(failed>0))
