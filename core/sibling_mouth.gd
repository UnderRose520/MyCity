extends RefCounted
## Proof for a single pair of spans. Missing or stale bindings are fail-closed.
const Mouth=preload("res://core/ramp_mouth.gd")
const Center=preload("res://core/lane_center.gd")
const Section=preload("res://core/section.gd")
const INSET:=1.05


static func host_at(rd: Dictionary,i: int) -> String:
	return Mouth.section(rd,i).get("host","")


static func opening(rd: Dictionary,i: int,host: Dictionary) -> Dictionary:
	if host.is_empty() or host.get("role")!="custom" or rd.get("role")!="custom" or rd.get("lanes")!=1: return {}
	var c:=Mouth.section(rd,i)
	if c.is_empty() or c.host!=host.id or c.get("cap",false): return {}
	# forward measures away from the bound end. Side and lane still
	# follow traffic, so reverse station traversal only at a merge.
	var step:=1 if c.start else -1
	var field:="source" if c.start else "target"
	if rd.get(field)!=host.id: return {}
	if rd.has("path_warning") or rd.has("fork_side") or host.has("fork_side"): return {}
	var t: float=rd.get(field+"_t",-1.0)
	var lane: int=rd.get(field+"_lane",0)
	if not is_finite(t) or t<=0 or t>=1 or lane<1 or lane>host.lanes or host.lanes<2: return {}
	if c.side not in [-1,1] or not c.normal.is_normalized() or not c.forward.is_normalized(): return {}
	if absf(c.normal.dot(c.forward))>0.00001 or c.normal.dot(c.forward.cross(Vector3.UP))*c.side*step<0.99999: return {}
	if not host.get("widths",[]).is_empty() or not rd.get("widths",[]).is_empty(): return {}
	if not Section.drivable(host,lane) or not Section.drivable(rd,1) or host.get("closed",false) or rd.get("closed",false): return {}
	if lane!=(host.lanes if c.side>0 else 1): return {}
	if not Center.pair(host,t,lane,rd,1,c.start).code.is_empty(): return {}
	var tip:int=0 if c.start else rd.points.size()-1
	if c.tip!=tip or (rd.points[tip]+c.normal*Mouth.HALF).distance_to(c.edge)>Center.JOIN_EPS: return {}
	if i<0 or i+1>=rd.points.size() or c.last<0 or c.last>=rd.points.size() or c.open>=c.close: return {}
	if not is_finite(c.open) or not is_finite(c.close) or not c.edge.is_finite(): return {}
	# Fail closed on a stale cut extending into a folded or returning span.
	var pts: PackedVector3Array=rd.points
	for sign_x in [-1,1]:
		var start:=Center.vertex(pts,i,Mouth.HALF*sign_x)
		var end:=Center.vertex(pts,i+1,Mouth.HALF*sign_x)
		if not start.is_finite() or not end.is_finite() or (end-start).dot(c.forward)*step<=0: return {}
	if (pts[i if c.start else i+1]-c.edge).dot(c.forward)>c.close: return {}
	# Match the actual host mesh stencil, including the inclined beam boundary.
	var points: PackedVector3Array=host.points
	var first:=floori(t*(points.size()-1))+(0 if c.start else 1)
	var width: float=host.lanes*1.8+1.0
	var curved: bool=c.get("curved",false)
	if not c.start and not _merge_rim(pts,c,curved): return {}
	var count:=points.size()-first if c.start else first+1
	var n: int=c.line.size() if curved else count
	if n<2 or n>count or (curved and c.bottom.size()!=n): return {}
	for k in n:
		var v:=Center.vertex(points,first+k*step,width*c.side)
		if not v.is_finite(): return {}
		if curved:
			if k>0 and not c.start and (v-c.edge).dot(c.forward)<=c.close and not c.spans.has(first-k): return {}
			var lower:=Center.vertex(points,first+k*step,(width-INSET)*c.side)
			if not lower.is_finite() or not c.line[k].is_finite() or not c.bottom[k].is_finite(): return {}
			if v.distance_to(c.line[k])>Center.JOIN_EPS or lower.distance_to(c.bottom[k])>Center.JOIN_EPS: return {}
			if k>0 and ((c.line[k]-c.line[k-1]).dot(c.forward)<=0 or (c.bottom[k]-c.bottom[k-1]).dot(c.forward)<=0): return {}
		elif absf((v-c.edge).dot(c.normal))>0.0005 or absf(v.y-c.edge.y)>0.0005:
			return {}
		if k>0 and (v-c.edge).dot(c.forward)>=c.close and not curved: return c
	if curved and (c.line[-1]-c.edge).dot(c.forward)>=c.close: return c
	return {}


# Recheck both crossings against the current approach, including the last
# span of the cut. A stale opening must not excuse a nominal overlap.
static func _merge_rim(pts: PackedVector3Array,c: Dictionary,curved: bool) -> bool:
	if curved and (c.line.size()<2 or c.bottom.size()!=c.line.size() or c.get("spans",{}).is_empty()): return false
	var opened:=false
	var closed:=false
	for k in range(c.tip,c.last,-1):
		# Straight mouths stop at the first separated centre section.
		# The inside corner may have crossed one span earlier.
		if not curved and ((pts[k-1]-pts[c.tip]).dot(c.normal)>=Mouth.HALF*2.0+0.02)!=(k-1==c.last): return false
		for outer in [true,false]:
			var offset:float=c.side*Mouth.HALF*(1 if outer else -1)
			var a:=Center.vertex(pts,k,offset)
			var b:=Center.vertex(pts,k-1,offset)
			if not a.is_finite() or not b.is_finite() or (b-a).dot(c.forward)<=0: return false
			var lo:float=Mouth.EdgePath.depth(c,a) if curved else (a-c.edge).dot(c.normal)
			var hi:float=Mouth.EdgePath.depth(c,b) if curved else (b-c.edge).dot(c.normal)
			if (outer and opened) or (not outer and closed):
				if hi< -0.001: return false
				continue
			if hi<=0.001: continue
			var meet:=a.lerp(b,clampf(-lo/(hi-lo),0,1))
			var station:float=Mouth.EdgePath.crossing(c,a,b) if curved else (meet-c.edge).dot(c.forward)
			if not is_finite(station) or absf(station-(c.open if outer else c.close))>Center.JOIN_EPS: return false
			if outer: opened=true
			else:
				if not opened or (curved and k-1!=c.last): return false
				closed=true
	return opened and closed


# Project the uncut span onto a separating axis, clipped conservatively
# against the innermost host boundary reached from top to soffit. A curved
# opening is piecewise linear, so extrema occur at knots or interval ends.
static func extent(rd: Dictionary,i: int,c: Dictionary,axis: Vector3) -> float:
	var p: PackedVector3Array=rd.points
	var low:=INF
	var high:=-INF
	for k in [i,i+1]:
		for sign_x in [-1,1]:
			var x:=Center.vertex(p,k,sign_x*Mouth.HALF)
			if not x.is_finite(): return -INF
			var s: float=(x-c.edge).dot(c.forward)
			low=minf(low,s)
			high=maxf(high,s)
	if axis.dot(c.normal)<=0: return -INF
	var bound:=INF
	if c.get("curved",false):
		for lower in [false,true]:
			var line: PackedVector3Array=c.bottom if lower else c.line
			for point in line:
				var s: float=(point-c.edge).dot(c.forward)
				if s>=low and s<=high: bound=minf(bound,point.dot(axis))
			for s in [low,high]:
				var point:=Mouth.EdgePath.at(c,c.edge+c.forward*s,lower)
				bound=minf(bound,point.dot(axis))
	else:
		for s in [low,high]:
			var point: Vector3=c.edge+c.forward*s-c.normal*INSET
			bound=minf(bound,point.dot(axis))
	return bound


static func separated(a: Dictionary,i: int,b: Dictionary,j: int,host: Dictionary) -> bool:
	if host.is_empty() or host_at(a,i)!=host.id or host_at(b,j)!=host.id: return false
	var ca:=opening(a,i,host)
	var cb:=opening(b,j,host)
	if ca.is_empty() or cb.is_empty() or ca.start!=cb.start or ca.side==cb.side: return false
	var axis: Vector3=(ca.normal-cb.normal).normalized()
	if not axis.is_finite() or axis.is_zero_approx(): return false
	return extent(a,i,ca,axis)+extent(b,j,cb,-axis)>Center.JOIN_EPS


# A host crosshead can lie under the removed part of a nominal strip.
# Compare its entire footprint with the retaining half-space, never its centre.
static func outside_cap(rd: Dictionary,i: int,body,host: Dictionary) -> bool:
	if body.kind!="cap" or body.envelope or body.owner!=host_at(rd,i) or body.mount<0: return false
	var c:=opening(rd,i,host)
	if c.is_empty() or body.mount>=host.points.size()-1: return false
	var axis: Vector3=c.normal
	if c.get("curved",false):
		var mid: Vector3=(rd.points[i]+rd.points[i+1])*0.5
		var a:=Mouth.EdgePath.at(c,mid-c.forward,true)
		var b:=Mouth.EdgePath.at(c,mid+c.forward,true)
		axis=(b-a).cross(Vector3.UP).normalized()*c.side*(1 if c.start else -1)
	var far:=-INF
	for face in body.top+body.bottom:
		for p in face.outline:
			far=maxf(far,axis.x*p.x+axis.z*p.y)
	return is_finite(far) and extent(rd,i,c,axis)-far>Center.JOIN_EPS


static func station(rd: Dictionary,p: Vector3) -> float:
	var along:=0.0
	var best:=INF
	var at:=0.0
	for i in range(1,rd.points.size()):
		var a: Vector3=rd.points[i-1]
		var b: Vector3=rd.points[i]
		var q:=Geometry3D.get_closest_point_to_segment(p,a,b)
		if q.distance_squared_to(p)<best:
			best=q.distance_squared_to(p)
			at=along+a.distance_to(q)
		along+=a.distance_to(b)
	return at


static func lane_near(rd: Dictionary,p: Vector3) -> int:
	if rd.lanes==1 and rd.get("widths",[]).is_empty(): return 1
	var best:=INF
	var number:=0
	for i in range(1,rd.points.size()):
		for lane in range(1,1+floori(Section.count_at(rd,i))):
			var offset:=Center.offset(rd,lane)
			var a:=Center.vertex(rd.points,i-1,offset)
			var b:=Center.vertex(rd.points,i,offset)
			var dist:=Geometry3D.get_closest_point_to_segment(p,a,b).distance_squared_to(p)
			if dist<best:
				best=dist
				number=lane
	return number


static func describe(a: Dictionary,b: Dictionary,point: Vector3,sa: float,sb: float) -> Dictionary:
	var code:="crossing"
	var zh:="两路相交，请调整弯道或留足上下层净空。"
	var en:="Roads cross. Adjust the curve or provide vertical clearance."
	if a.get("source","")!="" and a.source==b.get("source") and a.get("source_lane",0)>0 and b.get("source_lane",0)>0:
		if a.get("source_lane")==b.get("source_lane"):
			code="same_lane"
			zh="两条支路占用同一车道，请改选另一条可用车道或错开分流点。"
			en="Both branches use the same lane. Select another open lane or stagger the exits."
		elif a.get("mouths",[]).is_empty() or b.get("mouths",[]).is_empty():
			code="uncut"
			zh="路面仍有重叠，请预览接头裁切或调整分流位置。"
			en="Pavements overlap. Preview a trimmed junction or move the exits."
	if a.get("target","")!="" and a.target==b.get("target") and a.get("target_lane",0)>0 and b.get("target_lane",0)>0:
		if a.target_lane==b.target_lane:
			code="same_lane"
			zh="两支汇入同一车道，请改选另一条开放车道或错开汇入点。"
			en="Both approaches merge into one lane. Select another open lane or stagger the merges."
		elif not [a,b].all(func(rd):return rd.get("mouths",[]).any(func(c):return not c.start and c.host==rd.target)):
			code="uncut"
			zh="汇入口未裁切，请调整目标点并复核重叠。"
			en="Untrimmed merge. Adjust the target and check the overlap again."
	return {"code":code,"id":a.id,"other":b.id,"pos":point,"station":sa,"other_station":sb,
		"target_lane":a.get("target_lane",0),"other_target_lane":b.get("target_lane",0),
		"lane":lane_near(a,point),"other_lane":lane_near(b,point),"source_lane":a.get("source_lane",0),"other_source_lane":b.get("source_lane",0),
		"zh":zh,"en":en}
