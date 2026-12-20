extends RefCounted
## Only for an empty tangent-plan queue. No evidence or approval is cached.
const Retry = preload("res://core/fly_retry.gd")
const A = preload("res://core/ramp_alignment.gd")
const Signed = preload("res://core/signed_turn.gd")
const Snap = preload("res://core/repeat_snap.gd")
const Mouth = preload("res://core/ramp_mouth.gd")
var axes := []
var before := []
var moves := []
var excluded := []
var probes := 0
var cfg:Dictionary
var reach:float
var sweep:float
var original:float
var limit:float
var seen := []


func _reject(code:String,delta:Vector2,detail:={}) -> void:
	excluded.append({"code":code,"shift":delta,"detail":detail,"verified":false,"selectable":false})


# Signed tangent legs of a circular turn. Changing the source consumes lead,
# changing the destination adds tail. Re-evaluate on actual lane tangents.
func _legs(ends:Array,radius:float) -> Vector2:
	var a:=A.flat(ends[0].direction).normalized()
	var b:=A.flat(ends[1].direction).normalized()
	if absf(a.cross(b))<0.0001: return Vector2.INF
	var angle:=Signed.sweep(cfg.style,rad_to_deg(a.angle_to(b)))
	return A._legs(A.flat(ends[1].pos-ends[0].pos)-A._arc_delta(a,deg_to_rad(angle),radius),a,b)


func _point(i:int,along:float,proposal_reach:=0.0) -> Dictionary:
	var axis:Retry.Axis=axes[i]
	if along!=0:
		var station:float=before[i].station+along
		var j:=axis.distances.bsearch(station)
		for vertex in [j-1,j]:
			if vertex>=0 and vertex<=axis.lane.last and absf(axis.distances[vertex]-station)<A.EPS:
				along=axis.distances[vertex]-before[i].station
				break
	return axis.point(before[i],along,cfg,maxf(reach,proposal_reach))


func _probe(radius:float,both:bool) -> void:
	var ends:=before
	var shift:=Vector2.ZERO
	# Small local fixed-point correction, bounded even on folded hosts.
	var previous:=Vector2.ZERO
	var last:=Vector2.ZERO
	for step in 6:
		if probes>=Retry.MAX_TRIALS: return
		var residual:=_legs(ends,radius)
		if not residual.is_finite():
			_reject("parallel",shift)
			return
		for j in 2:
			if not both and residual[j]>=A.Draft.Path.MIN_SPAN: residual[j]=0
			if absf(residual[j])<A.EPS*0.25: residual[j]=0
		var correction:=Vector2(residual.x,-residual.y)
		var proposal:=shift+correction
		# A changing tangent alters the effective lead on curved hosts.
		# Apply a bounded secant step when successive residuals converge.
		for i in 2:
			if step>0 and correction[i]!=0 and absf(correction[i]-last[i])>0.00001:
				var adjusted:float=correction[i]*(previous[i]-shift[i])/(correction[i]-last[i])
				if adjusted*correction[i]>0 and absf(adjusted)<2*absf(correction[i]):
					proposal[i]=shift[i]+adjusted
		previous=shift
		last=correction
		shift=proposal
		if shift.length()<A.EPS*0.25: return
		probes+=1
		ends=[]
		for i in 2:
			var q:=_point(i,shift[i])
			if q.has("error"):
				_reject(q.error,shift,{"side":Retry.SIDE[i],"id":before[i].id,"lane":before[i].lane,"pos":q.get("pos",before[i].pos)})
				return
			ends.append(q)
		var angle:=Retry.angle_of(ends)
		if not Signed.compatible(cfg.style,sweep,angle,Snap.MAX_ANGLE) or not Signed.compatible(cfg.style,original,angle,Snap.MAX_ANGLE):
			_reject("direction",shift)
			return
		var legs:=_legs(ends,radius)
		if not legs.is_finite():
			_reject("parallel",shift)
			return
		if both and maxf(absf(legs.x),absf(legs.y))>A.EPS*0.25 and step<5: continue
		var from:={"p":ends[0].pos,"d":ends[0].direction}
		var to:={"p":ends[1].pos,"d":ends[1].direction}
		var plans:=A.proposals(from,to,cfg)
		if plans.is_empty():
			if step<5 and residual.length()>A.EPS*0.25: continue
			_reject("space",shift)
			return
		var actual:=Vector2(ends[0].along,ends[1].along)
		if actual.length()<A.EPS*0.25:return
		if seen.any(func(x):return x.distance_to(actual)<A.EPS):return
		seen.append(actual)
		var needed:=absf(from.p.y-to.p.y)*100.0/limit
		var why:="grade_or_length"
		var fit:Dictionary={}
		for p in plans:
			var length:float=p.lead+p.tail
			for arc in p.arcs:length+=arc.length
			if length<needed or length>cfg.max_length: continue
			if cfg.bounds!=null:
				var area:Rect2=cfg.bounds.grow(-Mouth.HALF)
				if not area.has_point(A.flat(from.p)) or not area.has_point(A.flat(to.p)):
					why="bounds"
					continue
			# Reject clearly insufficient straight host run, retaining
			# end-to-end connections and curved patches for real checks.
			var room:=true
			for i in 2:
				var axis:Retry.Axis=axes[i]
				var run:float=axis.distances[-1]-ends[i].station if i==0 else ends[i].station
				if run>0 and run<Mouth.HALF and not axis.road.has("path_tangents"):
					room=false
					why="host_run"
			if not room:continue
			if fit.is_empty() or absf(p.radius-radius)<absf(fit.radius-radius):fit=p
		if fit.is_empty():
			_reject(why,actual,{"needed":needed})
			return
		var side:="both" if actual.x*actual.y!=0 else ("target" if actual.x==0 else "source")
		moves.append({"before":before.duplicate(true),"after":ends,"shift":actual,"side":side,
			"lines":[ends[0].line,ends[1].line],"cost":absf(actual.x)+absf(actual.y),
			"angle":angle,"sweep":Signed.sweep(cfg.style,angle),"level_delta":to.p.y-from.p.y,
			"radius":fit.radius,"requested_radius":cfg.radius,"required_run":needed,"reason":"space",
			"verified":false,"selectable":false,"status":"pending",
			"zh":"沿所选车道移动接点，留出转弯空间，再核验。","en":"Shift along the selected lanes to fit the turn, then recheck."})
		return


func _prepare_axes(tool) -> bool:
	cfg=tool._cfg
	before=tool._anchors.duplicate(true)
	reach=tool._range
	sweep=tool._change.sweep
	original=sweep if tool._pair else tool._original_sweep
	limit=minf(cfg.max_grade,tool._draft.grade_limit if tool._draft.grade_limit>0 else cfg.max_grade)
	for i in 2:
		var axis:=Retry.Axis.new()
		if not axis.build(tool._book,before[i],tool._guide[Retry.SIDE[i]],i==0):
			_reject("degenerate",Vector2.ZERO,{"side":Retry.SIDE[i]})
			return false
		axes.append(axis)
		before[i].station=axis.q.station
	return true


func search(tool) -> void:
	if not _prepare_axes(tool):return
	var radii:=[]
	if cfg.radius>0:
		radii.append(cfg.radius)
	else:
		var legs:=_legs(before,0)
		if legs.is_finite():
			var scale:=legs-_legs(before,1)
			for i in 2:
				if absf(scale[i])>0.00001:
					radii.append(clampf(legs[i]/scale[i],cfg.min_radius,cfg.max_radius))
		radii.append(cfg.min_radius if cfg.style=="direct" else cfg.max_radius)
	var tested:=[]
	for radius in radii:
		if radius in tested:continue
		tested.append(radius)
		_probe(radius,true)
		_probe(radius,false)
	moves.sort_custom(func(x,y):return x.cost<y.cost)
	if moves.size()>Retry.MAX_OFFERS:moves.resize(Retry.MAX_OFFERS)
	for i in moves.size():moves[i].index=i


func report(failure:Dictionary,change:Dictionary,remaining:int) -> Dictionary:
	var r:=failure.duplicate(true)
	r.merge({"done":true,"phase_name":"adjust","tried":0,"total_tried":cfg.budget-remaining,
		"remaining":remaining,"candidates":[],"failures":[failure],"probes":probes,
		"moves":moves,"excluded":excluded,"original":before,"change":change,
		"verified":false,"selectable":false,"stop":"space","exhausted":false})
	r.retry_status="pending" if not moves.is_empty() else "no_fit"
	r.search_limited=probes>=Retry.MAX_TRIALS
	if not moves.is_empty():
		r.zh=moves[0].zh
		r.en=moves[0].en
	elif r.search_limited:
		r.zh="已达到移点试算上限，请重新点选附近位置。"
		r.en="Shift search limit reached. Pick a nearby position."
	elif excluded.any(func(x):return x.code in ["host_end","host_run","range"]):
		r.zh="所需移点超出车道或吸附范围，请重新选点或调整半径。"
		r.en="The shift exceeds the lane or snap range. Pick again or adjust radius."
	elif excluded.any(func(x):return x.code in ["grade_or_length","bounds"]):
		r.zh="距离或范围不足，请检查高差、坡度和可用空间。"
		r.en="Check the height difference, grade and available space."
	else:
		r.zh="有限尝试未找到合适落点，请检查切线方向和半径。"
		r.en="No fit in this limited search. Check tangents and radius."
	return r
