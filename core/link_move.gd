extends "res://core/link_retry.gd"
## Geometry-only proposals after an actual failed plan. Never a commit token.
const Outside = preload("res://core/outer_turn.gd")
var cause:Dictionary
var _grade_book
var _deficit := 0.0


func _offer(delta:Vector2) -> void:
	if probes>=Retry.MAX_TRIALS:return
	if delta.length()<0.01 or (_grade_book==null and maxf(absf(delta.x),absf(delta.y))>reach):return
	probes+=1
	var ends:=[]
	for i in 2:
		var q:Dictionary
		if _grade_book==null or absf(delta[i])<=reach:
			q=_point(i,delta[i])
		else:
			# Only a proposed station change, never a larger pick radius.
			# Keep the same vertex rounding and obstruction tests as a local shift.
			q=_point(i,delta[i],absf(delta[i])+A.EPS)
		if q.has("error"):
			_reject(q.error,delta,{"side":Retry.SIDE[i],"id":before[i].id,"lane":before[i].lane,"pos":q.get("pos",before[i].pos)})
			return
		ends.append(q)
	var angle:=Retry.angle_of(ends)
	if not Signed.compatible(cfg.style,sweep,angle,Snap.MAX_ANGLE) or not Signed.compatible(cfg.style,original,angle,Snap.MAX_ANGLE):
		_reject("direction",delta)
		return
	var a:={"p":ends[0].pos,"d":ends[0].direction}
	var b:={"p":ends[1].pos,"d":ends[1].direction}
	var plans:=A.proposals(a,b,cfg)
	if plans.is_empty():
		_reject("space",delta)
		return
	var shift:=Vector2(ends[0].along,ends[1].along)
	if shift.length()<0.01 or seen.any(func(x):return x.distance_to(shift)<0.01):return
	seen.append(shift)
	var need:=absf(a.p.y-b.p.y)*100/limit
	var grade:={}
	if _grade_book!=null:
		# As in LoopRefit._start, a nonempty alignment queue is required
		# even when the split bend will be tried first.
		plans=Outside.plans(_grade_book,{"_from":ends[0],"_to":ends[1],"_cfg":cfg})
		if plans.is_empty():
			_reject("space",shift)
			return
		var p:Dictionary=plans[0]
		grade=_profile(a,b,p)
		if not grade.ok:
			_reject(grade.code,shift,grade)
			return
		if cfg.bounds!=null:
			var area:Rect2=cfg.bounds.grow(-Mouth.HALF)
			if not area.has_point(A.flat(a.p)) or not area.has_point(A.flat(b.p)):
				_reject("bounds",shift)
				return
		plans=[p]
	for p in plans:
		var length:float=p.lead+p.tail+p.get("middle",0.0)
		for arc in p.arcs:length+=arc.length
		if length<need or length>cfg.max_length:continue
		moves.append({"before":before.duplicate(true),"after":ends,"shift":shift,
			"lines":[ends[0].line,ends[1].line],"cost":absf(shift.x)+absf(shift.y),
			"angle":angle,"sweep":Signed.sweep(cfg.style,angle),"level_delta":b.p.y-a.p.y,
			"radius":p.radius,"requested_radius":cfg.radius,"required_run":need,
			"verified":false,"selectable":false,"status":"pending"})
		if not grade.is_empty():
			var far:=maxf(absf(shift.x),absf(shift.y))>reach
			moves[-1].merge({"estimated_grade":grade.peak,"grade_limit":limit,"middle":p.middle,
				"far_move":far,"snap_radius":reach,"requires_confirmation":true})
		return
	_reject("grade_or_length",delta,{"needed":need})


# Outside.build holds each host slope through its arc. Only the middle
# tangent can absorb the remaining rise. Use the same continuous Hermite
# extrema as RoadPath, without sampling or certifying either mouth.
func _profile(a:Dictionary,b:Dictionary,p:Dictionary) -> Dictionary:
	var profile:=Outside.tangent_knots(a,b,p)
	if not profile.ok:return profile
	for i in 2:
		if p.arcs[i].length<A.Draft.Path.MIN_SPAN:return {"ok":false,"code":"short"}
		if absf(profile.knots[i].grade)>limit:return {"ok":false,"code":"host_grade"}
	var out:={"stations":PackedFloat64Array([0.0,p.middle]),"points":PackedVector3Array(),
		"tangents":PackedVector3Array(),"chain":PackedFloat64Array()}
	var code:=A.Draft.Path.Profile.apply(out,profile.knots,limit)
	var peak:float=out.get("max_grade",0.0)
	if code=="grade_limit":_deficit=p.middle*(peak/limit-1.0)
	return {"ok":code.is_empty(),"code":code,"peak":peak,"middle":p.middle,"limit":limit}


func _grade_moves(tool) -> void:
	_grade_book=tool._book
	var p:Dictionary=cause.plan
	var u:=A.flat(before[0].direction).normalized()
	var v:=A.flat(before[1].direction).normalized()
	var line:=A.flat(before[1].pos-before[0].pos)-A._arc_delta(u,u.angle_to(v),p.radius)
	var room:=Vector2(before[0].station,axes[1].distances[-1]-before[1].station)
	var pad:=A.Draft.Path.MIN_SPAN
	room=(room-Vector2.ONE*pad).clamp(Vector2.ZERO,Vector2.ONE*cfg.max_length)
	var target:float=p.middle*cause.actual/limit+pad
	# Solve |line + run * velocity| = target, then correct for changes
	# in automatic radius, actual host tangent, elevation and grade.
	for mask in [Vector2.LEFT,Vector2.DOWN,Vector2(-1,1)]:
		var cap:=minf(room.x if mask.x else INF,room.y if mask.y else INF)
		var velocity:Vector2=v*mask.y-u*mask.x
		var speed:=velocity.length()
		if cap<=0 or speed<=A.EPS:
			_reject("host_run",mask*cap)
			continue
		var projection:=line.dot(velocity/speed)
		var extra_sq:=maxf(0,target*target-line.length_squared())
		var run:=minf(cap,(sqrt(projection*projection+extra_sq)-projection)/speed)
		var upper:=cap
		var lower:=0.0
		for _step in floori(float(Retry.MAX_TRIALS)/Retry.MAX_OFFERS):
			if probes>=Retry.MAX_TRIALS or run<0.01:break
			var n:=moves.size()
			_deficit=0.0
			_offer(mask*run)
			if moves.size()>n:break
			if _deficit>0:
				lower=run
				if upper-lower<A.EPS:break
				run=minf(upper,run+(_deficit+pad)/speed)
			else:
				upper=run
				if upper-lower<A.EPS:break
				run=(upper+lower)*0.5


func _collect(tool) -> void:
	# A rotated copy retains its original snap envelope. A new lane pair can
	# explicitly trade more usable station distance for a gentler grade.
	if tool._pair and cfg.style=="direct" and cause.code=="grade_limit" and cause.get("plan",{}).has("middle") and cause.get("actual",0)>limit:
		_grade_moves(tool)
		return
	if cfg.style=="loop":
		var legs:=_legs(before,0)
		if not legs.is_finite():
			_reject("parallel",Vector2.ZERO)
			return
		var scale:=legs-_legs(before,1)
		var radii:=[]
		if cfg.radius>0:
			radii.append(cfg.radius)
		else:
			if not tool._pair:
				for k in tool._draft.knots:
					if k.get("via")=="arc":
						radii.append(k.radius)
						break
			for i in 2:
				if absf(scale[i])>0.00001:radii.append(legs[i]/scale[i])
		for radius in radii:
			if radius<cfg.min_radius or radius>cfg.max_radius:continue
			_probe(radius,true)
	else:
		# A failed short tangent may fit by removing its residual lead.
		if cfg.radius>0:_probe(cfg.radius,true)
		for factor in [0.5,0.95]:
			var run:float=reach*factor
			_offer(Vector2(-run,run))
			_offer(Vector2(-run,0))
			_offer(Vector2(0,run))


func _decorate(tool) -> void:
	var valid:=[]
	for m in moves:
		var side:="both"
		var bad:=false
		for i in 2:
			var q:Dictionary=m.after[i]
			var old:Dictionary=before[i]
			var d:Vector3=q.pos-old.pos
			if _grade_book!=null:
				if absf(q.total)>cfg.max_length+A.EPS or (q.t!=old.t and (q.t<=0 or q.t>=1)):bad=true
			elif q.t<=0 or q.t>=1 or d.length()>reach or q.distance>reach or absf(q.total)>reach+0.0001:
				bad=true
			if q.t==old.t:side=Retry.SIDE[1-i]
			q.rise=d.y
			q.turn_delta=rad_to_deg(A.flat(old.direction).angle_to(A.flat(q.direction)))
		if bad or not tool._valid_turn(m.sweep):
			_reject("range" if bad else "direction",m.shift)
			continue
		m.side=side
		m.reason=cause.code
		m.pos=cause.get("pos")
		m.other=cause.get("other")
		m.zh="沿原车道调整后，重新核验接缝。"
		m.en="Shift along the same lane and recheck the joint."
		if m.has("estimated_grade"):
			var values:=[m.shift.x,m.shift.y,m.estimated_grade,limit]
			m.zh="同道调整待验 · 出发 %+.2f m 目标 %+.2f m · 预计 %.2f%%，上限 %.2f%%"%values
			m.en="Pending lane shift · From %+.2f m, to %+.2f m · Est. %.2f%%, limit %.2f%%"%values
		elif cause.code in ["clearance","intersection"]:
			m.zh="沿原车道调整后，复查标记处的净空和碰撞。"
			m.en="Shift along the same lane and recheck the marked conflict."
		elif cause.code in ["grade_limit","mouth_grade","mouth_level"]:
			m.zh="沿原车道调整后，复查高差和坡度。"
			m.en="Shift along the same lane and recheck height and grade."
		valid.append(m)
	valid.sort_custom(func(a,b):return [a.cost,a.shift.x,a.shift.y]<[b.cost,b.shift.x,b.shift.y])
	# Keep the nearest option for each available end, then fill spare slots.
	moves=[]
	var sides:=[]
	for m in valid:
		if not m.side in sides:
			moves.append(m)
			sides.append(m.side)
	for m in valid:
		if moves.size()>=Retry.MAX_OFFERS:break
		if not m in moves:moves.append(m)
	moves.sort_custom(func(a,b):return valid.find(a)<valid.find(b))
	for i in moves.size():moves[i].index=i


func after_failure(tool,r:Dictionary) -> Dictionary:
	cause=r
	if _prepare_axes(tool):
		_collect(tool)
		_decorate(tool)
	var out:={"moves":moves,"probes":probes,"excluded":excluded,"original":before,
		"retry_status":"pending" if not moves.is_empty() else "no_fit","search_limited":probes>=Retry.MAX_TRIALS,
		"verified":false,"selectable":false,"remaining":r.remaining,"reason":r.code,"pos":r.get("pos"),"other":r.get("other")}
	if moves.is_empty():
		out.zh="有限试算未找到合适移点，请检查标记处或重新选点。"
		out.en="No fit in this limited search. Check the marked location or pick again."
	else:
		out.zh=moves[0].zh
		out.en=moves[0].en
	return out
