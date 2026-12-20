extends RefCounted
## DirectionRefit owns one of these. No road/draft mutation or approval here.
const Snap = preload("res://core/repeat_snap.gd")
const Signed = preload("res://core/signed_turn.gd")
const Align = preload("res://core/ramp_alignment.gd")
const Lane = preload("res://core/custom_lane.gd")
const Path = preload("res://core/road_path.gd")
const SIDE := ["source","target"]
const MAX_OFFERS := 3
const MAX_TRIALS := 12
var ticket := -1
var original := []
var current := []
var moves := []
var excluded := []
var used := []
var spent := 0
var intent := 0.0
var original_turn := 0.0
var reason := {}
var no_plan := {}
var ready := false
var copy := false
var _axes := []
var _seen := []
var _range := 0.0
var _cfg := {}
var _limit := 0.0
var _checked := 0
var _fixed := {}


# Accumulate actual horizontal length at lane vertices. Blueprint t is a
# sample fraction, so moving by a constant dt is incorrect on curved hosts.
class Axis:
	var road:Dictionary
	var lane:Lane
	var distances := PackedFloat64Array([0.0])
	var vertices := PackedVector3Array()
	var q:Dictionary
	var guide:Dictionary
	var start:bool

	func build(book,item:Dictionary,g:Dictionary,first:bool) -> bool:
		q=item.duplicate(true)
		start=first
		guide=g
		road=book.by_id[item.id]
		lane=Lane.new(road)
		var offset := Lane.Center.offset(road,q.lane)
		for j in road.points.size():
			var p := Lane.Center.vertex(road.points,j,offset)
			if not p.is_finite(): return false
			if j>0:
				var run := Snap.flat(p-vertices[-1]).length()
				if run<0.00001: return false
				distances.append(distances[-1]+run)
			vertices.append(p)
		q.station=station(q.t)
		return true

	func station(t:float) -> float:
		var u := t*lane.last
		var i := mini(floori(u),lane.last-1)
		return lerpf(distances[i],distances[i+1],u-i)

	func point(old:Dictionary,along:float,cfg:Dictionary,reach:float) -> Dictionary:
		var s:float=old.station+along
		if s<0 or s>distances[-1]: return {"error":"host_end"}
		var j := clampi(distances.bsearch(s),1,lane.last)
		var u:float = j-1+inverse_lerp(distances[j-1],distances[j],s)
		var t:float = Path.stable_station(u/lane.last) if along!=0 else old.t
		var error := lane.obstruction(q.lane,minf(q.t,t),maxf(q.t,t),cfg.vehicle,cfg.blocked)
		if error.is_empty():
			error=Snap.allowed(lane,q.lane,t,1,start,cfg)
		if not error.is_empty(): return {"error":error.code,"pos":error.pos}
		var f := Snap.Book.frame(road,t,q.lane)
		var angle:float = rad_to_deg(Snap.flat(guide.tangent).angle_to(Snap.flat(f.d)))
		var offset:Vector3=f.p-guide.desired
		var meters := station(t)
		if absf(meters-q.station)>reach+0.0001 or Snap.flat(offset).length()>reach+0.0001:
			return {"error":"range"}
		if absf(offset.y)>Snap.MAX_DY or absf(f.p.y-q.pos.y)>0.7: return {"error":"level"}
		if absf(angle)>Snap.MAX_ANGLE or f.d.dot(q.direction)<0.99 or Lane.Center.edge(road,t,q.lane,start).dot(f.d)<0.995:
			return {"error":"direction"}
		var line := PackedVector3Array([old.pos])
		var dir := 1 if t>old.t else -1
		var i := floori(old.t*lane.last)+1 if dir>0 else ceili(old.t*lane.last)-1
		while dir*(t*lane.last-i)>0:
			line.append(vertices[i])
			i+=dir
		line.append(f.p)
		var result := q.duplicate(true)
		result.merge({"t":t,"station":meters,"along":meters-old.station,"total":meters-q.station,
			"pos":f.p,"direction":f.d,"offset":offset,"distance":Snap.flat(offset).length(),
			"dy":offset.y,"degrees":angle,"span":mini(floori(t*lane.last),lane.last-1),"line":line},true)
		return result


func track(tool,req:Dictionary,rotated:bool) -> Dictionary:
	if not req.ok and req.get("code")!="space": return req
	if not tool._change.has("anchors"): return req
	copy=rotated
	_cfg=tool._cfg.duplicate(true)
	_range=tool._range
	_limit=minf(_cfg.max_grade,tool._draft.grade_limit if tool._draft.grade_limit>0 else _cfg.max_grade)
	current=tool._change.anchors.duplicate(true)
	intent=angle_of(current)
	original_turn=tool._original_turn.net if copy else intent
	if absf(intent)<1 or absf(intent)>=180 or not Signed.compatible("flyover",original_turn,intent,Snap.MAX_ANGLE):
		tool._renew()
		return Signed.reject(tool._ticket)
	original=current.duplicate(true)
	ticket=tool._ticket
	return _start(tool,req)


func _start(tool,req:Dictionary) -> Dictionary:
	moves=[]
	excluded=[]
	_checked=0
	ready=false
	reason={}
	no_plan={}
	if not req.ok:
		if req.get("code")!="space": return req
		no_plan=req.duplicate(true)
		req={"ok":true,"ticket":ticket,"verified":false,"selectable":false,"plans":0,
			"change":tool._change.duplicate(true),"status":"pending"}
	req.remaining=_cfg.budget-spent
	req.original=original.duplicate(true)
	if tool._preview!=null:
		var solver=tool._preview._solver
		solver._cfg.budget=req.remaining
		# Keep a small part of a long initial queue for explicit retries.
		# A request never starts further full audits without user acceptance.
		if not copy and spent==0 and req.remaining>=6 and solver._queue.size()>req.remaining:
			solver._cfg.budget-=mini(MAX_OFFERS,req.remaining/3)
		req.pass_budget=solver._cfg.budget
	return req


static func angle_of(pair:Array) -> float:
	return rad_to_deg(Snap.flat(pair[0].direction).angle_to(Snap.flat(pair[1].direction)))


func _reject(code:String,delta:Vector2,detail:={}) -> void:
	excluded.append({"code":code,"shift":delta,"detail":detail,"verified":false,"selectable":false})


# Virtually extend the tangent rays so Alignment can enumerate legal
# bend/family combinations even when both forward legs are too short.
# Subtract the extension. Only a solve on real lane frames can offer a move.
func _shortfall(pair:Array) -> Dictionary:
	var u := Snap.flat(pair[0].direction).normalized()
	var v := Snap.flat(pair[1].direction).normalized()
	if absf(u.cross(v))<=0.001:return {}
	var pad := _range+Path.MIN_SPAN
	var a := {"p":pair[0].pos-Vector3(u.x,0,u.y)*pad,"d":pair[0].direction}
	var b := {"p":pair[1].pos+Vector3(v.x,0,v.y)*pad,"d":pair[1].direction}
	var cfg := _cfg.duplicate()
	if cfg.radius<=0:cfg.radius=cfg.min_radius
	var nearest := {}
	for plan in Align.proposals(a,b,cfg):
		var legs:=Vector2(plan.lead-pad,plan.tail-pad)
		# A lead can be absent or at least one minimum span long.
		var shift:=Vector2(legs.x if legs.x<Path.MIN_SPAN else 0.0,-legs.y if legs.y<Path.MIN_SPAN else 0.0)
		var family:String=plan.reverse_family
		if not nearest.has(family) or shift.length_squared()<nearest[family].length_squared():
			nearest[family]=shift
	return nearest


func _try(delta:Vector2, family:="", refinements:=2) -> void:
	if _checked>=MAX_TRIALS or delta.length()<0.01: return
	_checked+=1
	var ends := []
	for i in 2:
		var q:Dictionary=_axes[i].point(current[i],delta[i],_cfg,_range)
		if q.has("error"):
			_reject(q.error,delta,{"side":SIDE[i],"id":current[i].id,"lane":current[i].lane})
			return
		ends.append(q)
	var key := Vector2(ends[0].total,ends[1].total)
	if used.any(func(x):return x.distance_to(key)<0.05) or _seen.any(func(x):return x.distance_to(key)<0.05): return
	var sweep := angle_of(ends)
	if not Signed.compatible("flyover",intent,sweep,Snap.MAX_ANGLE) or not Signed.compatible("flyover",original_turn,sweep,Snap.MAX_ANGLE):
		_reject("direction",delta)
		return
	var a := {"p":ends[0].pos,"d":ends[0].direction}
	var b := {"p":ends[1].pos,"d":ends[1].direction}
	var plans := Align.proposals(a,b,_cfg)
	if plans.is_empty():
		_reject("space",delta)
		# On curved hosts, moving the anchors also rotates their tangents.
		# Correct the same family within the original shared probe budget.
		if family!="" and refinements>0 and _checked<MAX_TRIALS:
			var correction:Vector2=_shortfall(ends).get(family,Vector2.ZERO)
			if correction.length()>Align.EPS:_try(delta+correction,family,refinements-1)
		return
	_seen.append(key)
	# Only the failed reverse family has the same interior crossing.
	# A shift can unlock the other family in auto mode.
	if not _fixed.is_empty():
		var same := true
		for i in 2:
			var old:Dictionary=current[i]
			var offset:Vector3=ends[i].pos-old.pos
			if absf(offset.y)>0.001 or absf(old.direction.y)>0.00001 or offset.cross(old.direction).length()>0.001 or ends[i].direction.distance_to(old.direction)>0.00001:
				same=false
		if same:
			var first:String=plans[0].reverse_family
			plans=plans.filter(func(p):return not _fixed.has(p.reverse_family))
			if plans.is_empty():
				_reject("fixed_crossing",delta,_fixed[first])
				return
	var families := []
	var needed:float=(absf(a.p.y-b.p.y)+2*maxf(0,_cfg.lift))*100/_limit
	for plan in plans:
		var length:float=plan.lead+plan.tail
		for arc in plan.arcs: length+=arc.length
		if reason.code=="mouth_host" and reason.get("side") in SIDE:
			var i := SIDE.find(reason.side)
			var axis:Axis=_axes[i]
			var room_on_host:float=axis.distances[-1]-ends[i].station if i==0 else ends[i].station
			# Joined straight hosts must cover the lead plus the inside
			# edge crossing. This only rejects obviously short spans.
			var leg:float=plan.lead if i==0 else plan.tail
			var half:=preload("res://core/ramp_mouth.gd").HALF
			if room_on_host>0.001 and room_on_host<leg+sqrt(4.0*plan.radius*half) and not axis.road.has("path_warning"):
				continue
		if length<=_cfg.max_length and length>=needed:
			if not families.has(plan.reverse_family):families.append(plan.reverse_family)
	if families.is_empty():
		_reject("host_run" if reason.code=="mouth_host" else "grade_or_length",delta)
		return
	var cost := absf(delta.x)+absf(delta.y)
	var side := "both" if delta.x*delta.y!=0 else ("target" if delta.x==0 else "source")
	var m := {"before":current.duplicate(true),"after":ends,"lines":[ends[0].line,ends[1].line],
		"side":side,"cost":cost,"shift":delta,"sweep":sweep,"angle":sweep,"level_delta":b.p.y-a.p.y,
		"verified":false,"selectable":false,"status":"pending","reason":reason.code,
		"pos":reason.get("pos"),"other":reason.get("other"),"required_run":needed,
		"radius":_cfg.radius,"reverse_families":families,"zh":"沿原车道调整接点，再核验","en":"Move along the same lanes and recheck."}
	if reason.code in ["intersection","clearance"]:
		m.zh="调整接点后复查标记处净空"
		m.en="Shift the connection and recheck the marked crossing."
	elif reason.code in ["space","grade_limit","mouth_grade"]:
		m.zh="拉开接点，复查转弯和变坡距离"
		m.en="Space the ends apart and recheck the turn and grade."
	elif str(reason.code).begins_with("mouth"):
		m.zh="移动接点，复查接头可用长度"
		m.en="Shift the connection and recheck the joint length."
	moves.append(m)


func _generate(tool,side:String) -> void:
	ready=true
	if _axes.is_empty():
		for i in 2:
			var axis := Axis.new()
			if not axis.build(tool._book,current[i],tool._guide[SIDE[i]],i==0):
				_reject("degenerate",Vector2.ZERO)
				_axes.clear()
				return
			_axes.append(axis)
			current[i].station=axis.q.station
			original[i].station=axis.q.station
		used.append(Vector2.ZERO)
	_seen=[]
	var pos:Vector3=reason.get("pos",current[0].pos)
	var near := 0 if pos.distance_squared_to(current[0].pos)<=pos.distance_squared_to(current[1].pos) else 1
	var hint:String=reason.get("side",reason.get("seam",""))
	if reason.get("other")==current[near].id: hint=SIDE[near]
	if hint in SIDE: near=SIDE.find(hint)
	var run := minf(_range,Align.Draft.Path.STEP)
	var spread := Vector2(-1,1)
	var issue:String=reason.code
	var tight := issue in ["grade_limit","space","mouth_grade"]
	if issue in ["intersection","clearance"]:
		var deficit := maxf(0.0,reason.get("required",_cfg.clearance)-reason.get("gap",0.0))
		run=clampf(deficit*100.0/_limit,run,_range)
	_fixed={}
	if issue in ["intersection","clearance"] and _cfg.radius>0 and _cfg.bend>0:
		# Do not infer an invariant road crossing from movable supports,
		# affected neighbours or a conflict in the changing lead itself.
		for hit in reason.get("failures",[]):
			if hit.code not in ["intersection","clearance"] or hit.get("id")!=hit.get("candidate_id"):continue
			if hit.get("upper_kind")!="road" or hit.get("lower_kind")!="road":continue
			var plan:Dictionary=hit.plan
			# Compare only clear interior hits. Audit uses 3D chord stations
			# while the plan stores horizontal arc length.
			var station:float=hit.station-plan.lead
			var length:=0.0
			for arc in plan.arcs:length+=arc.length
			if station>Path.STEP and station<length-Path.STEP:
				_fixed[plan.reverse_family]={"pos":hit.pos,"other":hit.other,"reverse_family":plan.reverse_family}
	if side=="both" and (issue=="space" or (not _fixed.is_empty() and _cfg.reverse_family==Align.REVERSE_AUTO)):
		var offsets:=_shortfall(current)
		for family in offsets:_try(offsets[family],family)
	for step in [run,_range*0.9,Align.Draft.Path.STEP*0.5]:
		for i in [near,1-near]:
			if side!="both" and side!=SIDE[i]: continue
			if hint in SIDE and side=="both" and i!=near: continue
			var d := Vector2.ZERO
			d[i]=spread[i]*step
			_try(d)
			if not tight: _try(-d)
		if side=="both":
			_try(spread*step)
		if moves.size()>=MAX_OFFERS: break
	moves.sort_custom(func(a,b):return a.cost<b.cost)
	if moves.size()>MAX_OFFERS:
		var both := moves.filter(func(m):return m.side=="both")
		moves.resize(MAX_OFFERS)
		if side=="both" and not both.is_empty() and not moves.has(both[0]):
			moves[-1]=both[0]
	for j in moves.size():
		moves[j].index=j


func _summary(r:Dictionary) -> Dictionary:
	r.moves=moves.duplicate(true)
	r.excluded=excluded.duplicate(true)
	r.probes=_checked
	r.original=original.duplicate(true)
	r.selectable=false
	r.verified=false
	if r.get("remaining",1)<=0:
		r.retry_status="budget"
		r.zh="本次核验次数已用完，保留原选择，请重新点选。"
		r.en="Check budget reached. Your selection is kept. Pick again."
	elif moves.is_empty():
		r.retry_status="no_fit"
		r.zh="附近未找到可用调整，请检查主线长度和转弯空间。"
		r.en="No nearby shift found. Check host length and turning space."
		if excluded.any(func(x):return x.code=="fixed_crossing"):
			r.zh="附近未找到能避开交叉的移点，请检查半径或反弯角。"
			r.en="No nearby shift found to avoid the crossing. Review radius or reverse bend."
	else:
		r.retry_status="pending"
		r.zh=moves[0].zh
		r.en=moves[0].en
	return r


func offer(tool,book,side:String) -> Dictionary:
	var error:Dictionary=tool._check(ticket,book)
	if not error.is_empty(): return error
	if side not in ["source","target","both"]: return {"ok":false,"code":"pick"}
	if not ready:
		if not used.is_empty(): return {"ok":false,"code":"pick"}
		if tool._preview==null or tool._preview._slice.phase!="start": return {"ok":false,"code":"pick"}
		reason={"code":"manual"}
		_generate(tool,side)
	var r:=_summary({"ok":not moves.is_empty(),"ticket":ticket,"remaining":_cfg.budget-spent-reason.get("tried",0)})
	if side!="both":
		r.moves=r.moves.filter(func(m):return m.side==side)
		r.ok=not r.moves.is_empty()
	if not r.ok:
		if r.retry_status=="pending":
			r.retry_status="no_fit"
			r.zh="该端没有单独移点建议，请查看双端调整。"
			r.en="No single shift here. Review both ends."
		r.code="budget" if r.retry_status=="budget" else "no_fit"
		if reason.code=="manual":
			reason={}
			ready=false
			used.clear()
			_axes.clear()
			_checked=0
			excluded=[]
	return r


func advance(tool,book,budget_us:int) -> Dictionary:
	var error:Dictionary=tool._check(ticket,book)
	if not error.is_empty(): return error
	if reason.get("code")=="manual":
		# An offer must be accepted before advancing. Never remap an index
		# under a displayed ticket.
		return {"ok":false,"code":"pick","ticket":ticket,"done":true,"moves":moves.duplicate(true)}
	var r:Dictionary
	if no_plan.is_empty():
		r=tool.advance(ticket,book,budget_us)
	else:
		r=no_plan.duplicate(true)
		r.merge({"done":true,"tried":0,"failures":[no_plan.duplicate(true)],"ticket":ticket,"change":tool._change.duplicate(true)})
	if not r.has("done"): return r
	r.total_tried=spent+r.tried
	r.remaining=_cfg.budget-r.total_tried
	if not r.done: return r
	if r.ok:
		r.retry_status="verified" if r.candidates[0].selectable else "pending"
		r.original=original.duplicate(true)
		return r
	if not ready:
		reason=r.duplicate(true)
		if r.remaining>0 and (str(r.code).begins_with("mouth_") or r.code in ["grade_limit","space","clearance","intersection","join","short"]):
			_generate(tool,"both")
		else:
			ready=true
	if r.code in ["lane","supports","stale","index","invalid"]:
		r.retry_status="unavailable"
		r.moves=[]
		r.erase("zh")
		return describe(r)
	r.exhausted=r.remaining==0
	if not r.exhausted and r.get("stop")=="budget": r.stop="pass_limit"
	return _summary(r)


func accept(tool,book,index:int) -> Dictionary:
	var error:Dictionary=tool._check(ticket,book)
	if not error.is_empty(): return error
	if spent+reason.get("tried",0)>=_cfg.budget: return {"ok":false,"code":"budget"}
	if not ready or index<0 or index>=moves.size(): return {"ok":false,"code":"pick"}
	var selected:Dictionary=moves[index].duplicate(true)
	var old:Dictionary=tool._guide
	var draft=tool._draft
	var previous:=ticket
	tool._guide={"source":{"candidates":[selected.after[0]]},"target":{"candidates":[selected.after[1]]}}
	var req:Dictionary=tool.choose(ticket,book,0,0,true)
	tool._guide=old
	if not req.ok: return req
	assert(previous!=req.ticket and draft==tool._draft)
	ticket=req.ticket
	spent+=reason.get("tried",0)
	current=selected.after.duplicate(true)
	used.append(Vector2(current[0].total,current[1].total))
	tool._change.move=selected
	req.change=tool._change.duplicate(true)
	return _start(tool,req)


static func describe(r:Dictionary) -> Dictionary:
	if r.ok or not r.get("done",true) or r.has("zh"): return r
	var messages := {
		"stale":["路网或选择已变化，请重新点选。","The map or selection changed. Pick again."],
		"busy":["正在提交，请稍候。","A commit is in progress."],
		"lane":["车道不可用，请检查封闭或限行。","Check lane availability and restrictions."],
		"pick":["请先选择两端车道或有效建议。","Select two lanes or an available shift."],
		"budget":["本次核验次数已用完。","Check budget reached."],
		"options":["请检查半径、坡度和净空设置。","Check radius, grade and clearance settings."],
		"supports":["请刷新支撑和地形。","Refresh supports and terrain."]}
	var pair:Array=messages.get(r.get("code"),["请检查标记位置。","Check the marked connection."])
	r.zh=pair[0]
	r.en=pair[1]
	return r
