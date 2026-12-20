extends RefCounted
## New point-bound single-lane ramps. Only the terminal patch is shared.
## The horizontal path, intermediate crest and host never move.
const Center = preload("res://core/lane_center.gd")
const EdgePath = preload("res://core/curved_edge.gd")
const HALF := 2.8
const BLEND := 65.0
const EASE := 4.0
const REASON := {
	"mouth_host":"接头需要平顺、等宽的外侧车道，请换一个落点。",
	"mouth_run":"两条路未能在接头内分开，请移开落点或调整弯道。",
	"mouth_grade":"接头过渡坡度过大，请增加距离或减小高差。",
	"mouth_level":"分流口或汇入口高度不匹配，请调整接入位置。"
}


static func fail(p: Dictionary, side: String, pick: Dictionary, i: int, code: String) -> void:
	p.merge({"ok":false,"code":code,"index":0 if side=="a" else p.controls.size()-1,
		"host":pick.id,"host_lane":pick.lane,"host_t":pick.t,"side":side,
		"joint":{"code":code,"pos":p.points[i],"span":i},"hint":REASON.get(code,"")},true)


static func flat(v: Vector3) -> Vector3:
	return Vector3(v.x,0,v.z)


static func solve(p: Dictionary, spec: Dictionary, hosts: Dictionary) -> void:
	if not p.ok or (spec.get("mouth_v")!=1 and spec.get("mouth_v")!=2) or not spec.has("path") or "anchor" in p.warnings:
		return
	p.mouths = []
	for side in ["a","b"]:
		var pick: Dictionary = spec[side]
		if not hosts.has(pick.id): continue
		var host: Dictionary = hosts[pick.id]
		if host.role!="custom": continue
		if spec.mouth_v==2 and EdgePath.needed(host,pick,side=="a",p):
			var error := EdgePath.build(p,spec,host,side)
			if not error.is_empty():
				fail(p,side,pick,error.span,error.code)
				p.joint.merge(error,true)
				p.hint=EdgePath.HINT.get(error.code,REASON.get(error.code,""))
				p.joint.retry=EdgePath.retry(host,pick,side=="a")
				return
		else:
			_straight(p,spec,hosts,side)
			if not p.ok:
				if spec.mouth_v==2: p.joint.retry=EdgePath.retry(host,pick,side=="a")
				return
	p.length=0.0
	for i in range(1,p.points.size()): p.length+=p.points[i].distance_to(p.points[i-1])


static func _straight(p: Dictionary,spec: Dictionary,hosts: Dictionary,side: String) -> void:
	var pick: Dictionary = spec[side]
	if pick.id.is_empty() or not hosts.has(pick.id): return
	var host: Dictionary = hosts[pick.id]
	if host.role!="custom": return
	var start: bool = side=="a"
	if (start and pick.t==1.0) or (not start and pick.t==0.0):
		return
	var n: int = p.points.size()-1
	var tip := 0 if start else n
	var step := 1 if start else -1
	var hp: PackedVector3Array = host.points
	var u: float = pick.t*(hp.size()-1)
	var j := mini(floori(u),hp.size()-2)
	var dir := flat(hp[j+1]-hp[j]).normalized()
	var axis := dir.cross(Vector3.UP)
	var origin: Vector3 = p.points[tip]
	if spec.lanes!=1 or pick.get("lane_frame",0)!=1 or int(pick.lane) not in [1,host.lanes] or not host.get("widths",[]).is_empty() or dir.is_zero_approx():
		fail(p,side,pick,tip,"mouth_host")
		return
	# Require a locally straight, level outer edge. Use mesh vertices,
	# never the analytic design tangent, to define the cut.
	var last := tip
	var sign_x := 1 if int(pick.lane)==host.lanes else -1
	for k in range(1,n+1):
		var i := tip+k*step
		var along: float = absf(p.chain[i]-p.chain[tip])
		if along>minf(170.0,p.plan_length*0.5-5.0): break
		var delta: Vector3 = p.points[i]-origin
		var offset := delta.dot(axis)
		if host.lanes==1 and absf(offset)>0.01: sign_x=int(signf(offset))
		if offset*sign_x < -0.05 or delta.dot(dir)*step < -0.005:
			fail(p,side,pick,i,"mouth_host")
			return
		if offset*sign_x>=HALF*2.0+0.02:
			last=i
			break
	if last==tip:
		fail(p,side,pick,tip,"mouth_run")
		return
	var stop: float = (p.points[last]-origin).dot(dir)*step
	var half: float = 1.0+host.lanes*1.8
	var normal := axis*sign_x
	var opening := {"host":pick.id,"start":start,"tip":tip,"last":last,"side":sign_x,
		"edge":origin+normal*HALF,"normal":normal,"forward":dir*step,"length":stop,
		"open":INF,"close":INF}
	for i in range(tip,last+step,step):
		if absf(p.points[i].y-origin.y)>1.10:
			fail(p,side,pick,i,"mouth_level")
			p.joint.actual=absf(p.points[i].y-origin.y)
			p.joint.required=1.10
			return
		if i==tip: continue
		for edge_side in [1,-1]:
			var x := Center.vertex(p.points,i-step,HALF*sign_x*edge_side)
			var y := Center.vertex(p.points,i,HALF*sign_x*edge_side)
			var lo := (x-origin).dot(normal)-HALF
			var hi := (y-origin).dot(normal)-HALF
			if not x.is_finite() or not y.is_finite() or (y-x).dot(dir)*step<=0 or hi<lo-0.001:
				fail(p,side,pick,i,"mouth_run")
				return
			var field := "open" if edge_side==1 else "close"
			if hi>0.001 and opening[field]==INF:
				var meet := x.lerp(y,clampf(-lo/(hi-lo),0,1))
				opening[field]=(meet-origin).dot(dir)*step
	if not is_finite(opening.close) or opening.open>=opening.close:
		fail(p,side,pick,last,"mouth_run")
		return
	# Check only the contiguous host sections that actually carry the patch.
	var covered := false
	var host_index := j if start else j+1
	while host_index>=0 and host_index<hp.size():
		var edge := Center.vertex(hp,host_index,half*sign_x)
		var at := (edge-origin).dot(dir)*step
		if not edge.is_finite() or absf(edge.y-origin.y)>0.0005 or absf((edge-origin).dot(normal)-HALF)>0.0005:
			break
		if at>=opening.close:
			covered=true
			break
		host_index+=step
	if not covered:
		fail(p,side,pick,tip,"mouth_host")
		return
	p.mouths.append(opening)
	var end := last
	var room: float = minf(BLEND,p.plan_length*0.5-1.0-absf(p.chain[last]-p.chain[tip]))
	while end+step>=0 and end+step<=n and absf(p.chain[end+step]-p.chain[last])<=room:
		end+=step
	var run: float = absf(p.chain[end]-p.chain[last])
	if run<=2.0*EASE:
		fail(p,side,pick,last,"mouth_run")
		return
	var final: Vector3 = p.tangents[end]
	var m := step*final.y/maxf(flat(final).length(),0.000001)
	var rise: float = p.points[end].y-origin.y
	var slope := (rise-0.5*EASE*m)/(run-EASE)
	for i in range(tip,end,step):
		var s: float = absf(p.chain[i]-p.chain[tip])-absf(p.chain[last]-p.chain[tip])
		var h := 0.0
		var g := 0.0
		if s>0:
			if s<EASE:
				g=slope*s/EASE
				h=g*s*0.5
			else:
				g=slope
				h=slope*(s-0.5*EASE)
				if s>run-EASE:
					var t := (s-run+EASE)/EASE
					h+=(m-slope)*EASE*t*t*0.5
					g=lerpf(slope,m,t)
		if origin.y+h < -0.00001:
			fail(p,side,pick,i,"mouth_level")
			return
		p.points[i].y=maxf(0,origin.y+h)
		p.grades[i]=step*g*100.0
		p.tangents[i]=(flat(p.tangents[i]).normalized()+Vector3.UP*(g*step)).normalized()
	p.max_grade=maxf(p.max_grade,absf(slope)*100.0)
	if spec.path.get("grade_limit",0)>0 and p.max_grade>spec.path.grade_limit+0.00001:
		fail(p,side,pick,last,"mouth_grade")
		return



static func section(road: Dictionary, span: int) -> Dictionary:
	for cut in road.get("mouths",[]):
		if (cut.start and span<cut.last) or (not cut.start and span>=cut.last):
			return cut
	return {}


static func depth(v: Vector3, cut: Dictionary, inset: float, web: bool) -> float:
	if web and cut.get("curved",false): return EdgePath.web_depth(cut,v)
	if web: inset=1.05*clampf((cut.edge.y-0.045-v.y-0.42)/0.68,0,1)
	return (v-cut.edge).dot(cut.normal)+inset


static func clip(q: PackedVector3Array, cut: Dictionary, inset := 0.0, web := false) -> PackedVector3Array:
	var result := PackedVector3Array()
	var a := q[-1]
	var d := depth(a,cut,inset,web)
	for b in q:
		var e := depth(b,cut,inset,web)
		if (d<0)!=(e<0):
			result.append(a.lerp(b,d/(d-e)))
		if e>=0: result.append(b)
		a=b
		d=e
	return result
