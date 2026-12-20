extends RefCounted
## Local coordinates follow the selected lane, pointing away from the binding.
## All boundary vectors are physical mesh vertices, in logical elevation.
const C = preload("res://core/lane_center.gd")
const UP := Vector3.UP
const HINT := {
	"mouth_fold":"接头边界折回，请沿本车道移动接入点。",
	"mouth_inside":"匝道侵入相邻车道，请换外侧接入点。",
	"mouth_end":"端面与匝道斜交过大，请沿本车道移动接入点。",
	"mouth_width":"接头需要等宽外侧车道，请避开渐变区。"
}


static func flat(v: Vector3) -> Vector3:
	return Vector3(v.x,0,v.z)


static func needed(host: Dictionary,pick: Dictionary,start: bool,p: Dictionary) -> bool:
	if pick.t==(1.0 if start else 0.0): return false
	var hp: PackedVector3Array=host.points
	var j := mini(floori(pick.t*(hp.size()-1)),hp.size()-2)
	var step := 1 if start else -1
	var axis := flat(hp[j+1]-hp[j]).normalized().cross(UP)
	var origin: Vector3=p.points[0 if start else -1]
	var i := j if start else j+1
	var dist := 0.0
	while i>=0 and i<hp.size() and dist<minf(180,p.plan_length*0.5+10):
		var v := C.vertex(hp,i,C.offset(host,int(pick.lane)))-origin
		if absf(v.y)>0.0005 or absf(v.dot(axis))>0.0005: return true
		dist=flat(v).length()
		i+=step
	return false


# Suggestions only. Distances follow this physical lane and t is a sample
# fraction. The UI must request a fresh verified candidate before committing.
static func retry(host: Dictionary,pick: Dictionary,start: bool) -> Array:
	var result := []
	var pts: PackedVector3Array=host.points
	var n := pts.size()-1
	for direction in ([-1,1] if start else [1,-1]):
		var u: float=pick.t*n
		var a := C.position(host,pick.t,int(pick.lane))
		var distance := 0.0
		var limit := minf(24.0,3.6*maxi(host.lanes,2))
		while distance<limit:
			var i := floori(u)+1 if direction>0 else ceili(u)-1
			if i<0 or i>n: break
			var b := C.vertex(pts,i,C.offset(host,int(pick.lane)))
			var d := a.distance_to(b)
			if not b.is_finite() or d<0.00001: break
			var w := minf(1,(limit-distance)/d)
			u=lerpf(u,i,w)
			distance+=d*w
			a=b
			if w<1.0: break
		if distance>0.1:
			result.append({"id":host.id,"lane":pick.lane,"direction":direction,"from_t":pick.t,
				"to_t":u/n,"meters":distance,"pos":C.position(host,u/n,int(pick.lane)),"verified":false})
	return result


static func error(code: String,i: int,pt: Vector3) -> Dictionary:
	return {"code":code,"span":i,"pos":pt}


static func station(c: Dictionary,x: Vector3) -> float:
	return (x-c.edge).dot(c.forward)


static func at(c: Dictionary,x: Vector3,lower := false) -> Vector3:
	var line: PackedVector3Array=c.bottom if lower else c.line
	var s := station(c,x)
	var j := 1
	while j<line.size()-1 and station(c,line[j])<s: j+=1
	var a := line[j-1]
	var b := line[j]
	return a.lerp(b,inverse_lerp(station(c,a),station(c,b),s))


static func depth(c: Dictionary,x: Vector3,lower := false) -> float:
	return (x-at(c,x,lower)).dot(c.normal)


static func crossing(c: Dictionary,a: Vector3,b: Vector3) -> float:
	var l := 0.0
	var h := 1.0
	for k in 22:
		var t := (l+h)*0.5
		if depth(c,a.lerp(b,t))>0: h=t
		else: l=t
	return station(c,a.lerp(b,h))


static func build(p: Dictionary,spec: Dictionary,host: Dictionary,side: String) -> Dictionary:
	var pick: Dictionary=spec[side]
	var hp: PackedVector3Array=host.points
	var start := side=="a"
	var step := 1 if start else -1
	var pts: PackedVector3Array=p.points
	var tip := 0 if start else pts.size()-1
	var origin := pts[tip]
	var lane := int(pick.lane)
	if spec.lanes!=1 or lane not in [1,host.lanes] or pick.get("lane_frame",0)!=1 or not host.get("widths",[]).is_empty():
		return error("mouth_width",tip,origin)
	var dir := flat(p.tangents[tip]).normalized()
	var right := dir.cross(UP)
	var sign_x := 1 if lane==host.lanes else -1
	var u: float=pick.t*(hp.size()-1)
	var j := mini(floori(u),hp.size()-2)
	if host.lanes==1:
		var mid := tip+step
		while mid>0 and mid<pts.size()-1:
			var delta := pts[mid]-origin
			if absf(delta.dot(right))>0.02:
				sign_x=int(signf(delta.dot(right)))
				break
			mid+=step
	var half: float=1.0+host.lanes*1.8
	var c := {"host":host.id,"tip":tip,"start":start,"side":sign_x,"curved":true,
		"normal":right*sign_x,"forward":dir*step,"edge":origin+right*sign_x*2.8,
		"line":PackedVector3Array(),"bottom":PackedVector3Array(),"spans":{},
		"open":INF,"close":INF,"last":tip,"cap":false}
	var h := j if start else j+1
	var terminal := hp.size()-1 if start else 0
	var max_run := minf(170,p.plan_length*0.5-5)
	while true:
		var v := C.vertex(hp,h,half*sign_x)
		var b := C.vertex(hp,h,(half-1.05)*sign_x)
		if not v.is_finite() or not b.is_finite(): return error("mouth_fold",tip,hp[h])
		if c.line.size()>0:
			if station(c,v)-station(c,c.line[-1])<=0.001 or station(c,b)-station(c,c.bottom[-1])<=0.001: break
			c.spans[mini(h,h-step)]=true
		c.line.append(v)
		c.bottom.append(b)
		if h==terminal or station(c,v)>max_run+6: break
		h+=step
	if c.line.size()<2: return error("mouth_fold",tip,origin)
	# At the exact binding the neighbour behind it may also touch the
	# first outside rail. Restrict this to its immediately adjacent span.
	var previous := j-step
	if previous>=0 and previous<hp.size()-1: c.spans[previous]=true
	var end: Vector3=c.line[-1]
	var f := flat(hp[terminal]-hp[terminal-step]).normalized()
	var terminal_s := station(c,end)
	var last_h := origin.y
	var gradient := 0.0
	var heights := PackedFloat64Array([origin.y])
	for k in range(1,pts.size()):
		var i := tip+k*step
		if absf(p.chain[i]-p.chain[tip])>max_run: break
		var x := pts[i]
		var outer := C.vertex(pts,i,2.8*sign_x)
		var inner := C.vertex(pts,i,-2.8*sign_x)
		var before := C.vertex(pts,i-step,2.8*sign_x)
		var prev := C.vertex(pts,i-step,-2.8*sign_x)
		if not inner.is_finite() or not outer.is_finite() or minf(station(c,outer)-station(c,before),station(c,inner)-station(c,prev))<=0:
			return error("mouth_fold",i,x)
		var height := at(c,x).y
		var dz := absf(height-x.y)
		if dz>1.10:
			var problem := error("mouth_level",i,x)
			problem.merge({"actual":dz,"required":1.10})
			return problem
		if depth(c,x)<-2.8-C.WIDTH*0.25: return error("mouth_inside",i,x)
		if depth(c,outer)>0.001 and c.open==INF:
			c.open=crossing(c,before,outer)
		if c.open!=INF and depth(c,outer)<-0.001: return error("mouth_fold",i,outer)
		if depth(c,inner)>0.001 and c.close==INF:
			c.close=crossing(c,prev,inner)
		var ds: float=absf(p.chain[i]-p.chain[i-step])
		gradient=(height-last_h)/ds
		last_h=height
		heights.append(height)
		if c.close!=INF and c.close<terminal_s:
			c.last=i
			break
		if maxf(station(c,inner),station(c,outer))>=terminal_s:
			if h!=terminal or f.dot(c.forward)<0.995 or c.open!=INF or maxf((before-end).dot(f),(prev-end).dot(f))>0.0001:
				return error("mouth_end",i,end)
			if minf((inner-end).dot(f),(outer-end).dot(f))<=0: return error("mouth_end",i,end)
			c.cap=true
			c.face=f
			c.open=terminal_s
			c.close=terminal_s
			c.last=i
			# The renderer uses circular span ends for decoration blocking.
			# Only spans physically behind this end face can over-block.
			c.guard_limit=half+0.25
			var idx := terminal
			while idx-step>=0 and idx-step<hp.size():
				var edge_a := C.vertex(hp,idx,half*sign_x)
				var edge_b := C.vertex(hp,idx,-half*sign_x)
				if maxf((edge_a-end).dot(f),(edge_b-end).dot(f))>0.0001: break
				if minf((edge_a-end).dot(f),(edge_b-end).dot(f)) < -c.guard_limit: break
				idx-=step
				c.spans[mini(idx,idx+step)]=true
			c.exit=[]
			for pair in [[before,outer],[prev,inner]]:
				var a: Vector3=pair[0]
				var b: Vector3=pair[1]
				var point := a.lerp(b,(end-a).dot(f)/(b-a).dot(f))
				var width := (end-point).dot(c.normal)
				if width< -0.005 or width>5.6+0.005: return error("mouth_end",i,point)
				c.exit.append(station(c,point))
			break
	if c.last==tip or not is_finite(c.open): return error("mouth_run",tip,origin)
	# Keep only the host spans that touch the shared run plus the
	# immediate cross-section neighbour. This never exempts collisions.
	for index in c.spans.keys():
		var a := C.vertex(hp,index,half*sign_x)
		var b := C.vertex(hp,index+1,half*sign_x)
		if minf(station(c,a),station(c,b))>c.close+2.8: c.spans.erase(index)
	c.length=station(c,pts[c.last])
	if not c.cap and c.open>=c.close: return error("mouth_fold",c.last,pts[c.last])
	var end_index: int=c.last
	var room: float=minf(65.0,p.plan_length*0.5-1.0-absf(p.chain[c.last]-p.chain[tip]))
	while end_index+step>=0 and end_index+step<pts.size() and absf(p.chain[end_index+step]-p.chain[c.last])<=room:
		end_index+=step
	var run: float=absf(p.chain[end_index]-p.chain[c.last])
	if run<=8.0: return error("mouth_run",c.last,pts[c.last])
	var final: Vector3=p.tangents[end_index]
	var m := step*final.y/flat(final).length()
	var slope := (pts[end_index].y-last_h-2*(gradient+m))/(run-4)
	for i in range(tip+step,end_index,step):
		var s: float=absf(p.chain[i]-p.chain[tip])-absf(p.chain[c.last]-p.chain[tip])
		var y := last_h
		var g := gradient
		if s<=0:
			var n := absi(i-tip)
			y=heights[n]
			g=(y-heights[n-1])/absf(p.chain[i]-p.chain[i-step])
		elif s<4:
			g=lerpf(gradient,slope,s/4)
			y+=s*(gradient+g)*0.5
		else:
			g=slope
			y+=2*gradient+slope*(s-2)
			if s>run-4:
				var t := (s-run+4)/4
				g=lerpf(slope,m,t)
				y+=2*(m-slope)*t*t
		if y<0: return error("mouth_level",i,pts[i])
		p.points[i].y=y
		p.grades[i]=step*g*100
		p.tangents[i]=(flat(p.tangents[i]).normalized()+UP*g*step).normalized()
		p.max_grade=maxf(p.max_grade,absf(g)*100)
	p.max_grade=maxf(p.max_grade,absf(slope)*100)
	if spec.path.grade_limit>0 and p.max_grade>spec.path.grade_limit+0.00001:
		return error("mouth_grade",c.last,pts[c.last])
	p.mouths.append(c)
	return {}

# Intersect a convex face with one half space. Retain exact edge heights
# at new vertices. In particular, never extrapolate the host past its cap.
static func halfspace(q: PackedVector3Array,base: Vector3,axis: Vector3,snap := false) -> PackedVector3Array:
	var out := PackedVector3Array()
	if q.is_empty(): return out
	var a := q[-1]
	var da := (a-base).dot(axis)
	for b in q:
		var db := (b-base).dot(axis)
		if (da<0)!=(db<0):
			var pt := a.lerp(b,da/(da-db))
			if snap:
				pt.y=base.y
			out.append(pt)
		if db>=0: out.append(b)
		a=b
		da=db
	return out


static func fan(result: Array,ring: PackedVector3Array) -> void:
	for i in range(1,ring.size()-1):
		if flat(ring[i]-ring[0]).cross(flat(ring[i+1]-ring[0])).length_squared()>1e-14:
			result.append(PackedVector3Array([ring[0],ring[i],ring[i+1],ring[i+1]]))


static func pieces(q: PackedVector3Array,c: Dictionary,lower: bool) -> Array:
	var line: PackedVector3Array=c.bottom if lower else c.line
	var bias := UP*(1.145 if lower else 0.045)
	var result := []
	if c.cap:
		fan(result,halfspace(q,line[-1]-bias,c.face,true))
		return result
	var lo := INF
	var hi := -INF
	for x in q:
		lo=minf(lo,station(c,x))
		hi=maxf(hi,station(c,x))
	for j in range(1,line.size()):
		var a := line[j-1]-bias
		var b := line[j]-bias
		if j>1 and station(c,a)>=hi: break
		if j<line.size()-1 and station(c,b)<=lo: continue
		var section := q
		if j>1: section=halfspace(section,a,c.forward)
		if j<line.size()-1: section=halfspace(section,b,-c.forward)
		var axis := flat(b-a).cross(UP).normalized()
		if axis.dot(c.normal)<0: axis=-axis
		var ring := halfspace(section,a,axis)
		for k in ring.size():
			if absf((ring[k]-a).dot(axis))<0.00005:
				ring[k].y=lerpf(a.y,b.y,(ring[k]-a).dot(c.forward)/(b-a).dot(c.forward))
		fan(result,ring)
	return result

# Measure side webs against the local sloping host profile, including
# the different plan offset of its lower edge.
static func web_depth(c: Dictionary,x: Vector3) -> float:
	var a := at(c,x)
	var b := at(c,x,true)
	var w := clampf((a.y-0.465-x.y)/maxf(0.001,a.y-b.y+0.68),0,1)
	return (x-a.lerp(b,w)).dot(c.normal)

# Past the terminal plane both sides of the ramp are exterior. Only
# replace the host's circular end test within the physical half width.
static func cap_at(road: Dictionary,x: Vector3) -> Dictionary:
	for c in road.get("mouths",[]):
		if not c.get("cap",false): continue
		var dist: float=(x-c.line[-1]).dot(c.face)
		if dist>=0 and dist<=c.guard_limit: return c
	return {}
