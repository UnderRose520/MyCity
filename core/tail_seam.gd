extends RefCounted
## Optional format-1 endpoint extension. Only an explicit whole-road gesture
## supplies a.tail_v. Never infer this from historical lane=0 references.
const Center=preload("res://core/lane_center.gd")
const Section=preload("res://core/section.gd")
const ANGLE_DEG:=0.5
const LIMIT:=10.0

static func frame(host:Dictionary)->Dictionary:
	var pts:PackedVector3Array=host.points
	return {"p":pts[-1],"d":pts[-2].direction_to(pts[-1])}

static func error(code:String,id:String,pos:Vector3,lane:=0)->Dictionary:
	return {"ok":false,"code":code,"parent":id,"position":pos,"lane":lane,"index":0,"side":"a"}

# One private index per synchronous read pass. Never store it on a document,
# a draft or a transaction: their nested dictionaries can change in place.
# Missing owner = free, String = unique claimant, true = multiple claimants.
class Occupancy:
	var owners:Dictionary
	var marked:Dictionary
	var ready:=false

	func _build(data:Dictionary)->void:
		owners={}
		marked={}
		for item in data.extra:
			if item.a.has("tail_v"):marked[item.id]=true
			for end in [item.a,item.b]:
				if end.t!=1 or end.id=="":continue
				var previous=owners.get(end.id)
				if previous==null:
					owners[end.id]=item.id
				elif previous is String and previous!=item.id:
					owners[end.id]=true

	func used(data:Dictionary,id:String,child:String)->bool:
		if not ready:
			_build(data)
			ready=true
		var owner = owners.get(id)
		return owner!=null and (owner is bool or owner!=child)


static func available(book,id:String,child:="",existing:=false)->Dictionary:
	return _available(book,id,child,existing,null)


# null asks solve to infer a previously marked child. Guard supplies its
# own explicit prior-state decision, even when the new spec is in stage.
static func _available(book,id:String,child:String,existing,index:Occupancy)->Dictionary:
	var host:Dictionary=book.by_id.get(id,{})
	if host.is_empty() or host.points.size()<2:return error("anchor",id,Vector3.ZERO)
	var p:Vector3=host.points[-1]
	if host.role!="custom" or host.get("target","")!="" or (existing==false and host.get("closed",false)):
		return error("tail_end",id,p)
	var occupied:=false
	if index!=null:
		occupied=index.used(book.data,id,child)
		if existing==null:existing=index.marked.has(child)
	else:
		# Unscoped calls must see same-size, same-identity endpoint edits.
		# Fuse the two reads and stop at the first foreign claimant.
		var infer:=existing==null
		if infer:existing=false
		for item in book.data.extra:
			if item.id==child:
				if infer and item.a.has("tail_v"):existing=true
				continue
			for end in [item.a,item.b]:
				if end.id==id and end.t==1:
					occupied=true
					break
			if occupied and (not infer or not host.get("closed",false)):break
	if not existing and host.get("closed",false):return error("tail_end",id,p)
	if occupied:return error("tail_used",id,p)
	if not existing and id in book.data.get("passage",{}).get("blocked",[]):return error("lane",id,p)
	if Section.count_at(host,-1)!=host.lanes or Section.count_at(host,-2)!=host.lanes:
		return error("tail_width",id,p)
	for lane in range(1,host.lanes+1):
		if not existing and (not Section.drivable(host,lane) or (Section.kind(host,lane)=="bus" and book.data.get("passage",{}).get("vehicle","any")=="car")):
			return error("lane",id,p,lane)
	var f:=frame(host)
	if Vector2(f.d.x,f.d.z).length()<0.01:return error("heading",id,p)
	return {"ok":true,"pick":{"id":id,"lane":0,"t":1.0,"tail_v":1,"x":p.x,"y":p.y,"z":p.z},
		"lanes":host.lanes,"p":p,"d":f.d}

static func valid(spec:Dictionary)->bool:
	if not spec.get("a") is Dictionary or not spec.get("b") is Dictionary:return false
	if spec.b.has("tail_v"):return false
	if not spec.a.has("tail_v"):return true
	return spec.a.tail_v==1 and spec.a.lane==0 and spec.a.t==1 and spec.a.id!="" \
		and spec.b.id=="" and spec.b.lane==0 and not spec.has("samples") and not spec.has("parallel") \
		and not spec.has("fork") and not spec.has("mouth_v") and spec.lanes==int(spec.lanes)

static func flat(v:Vector3)->Vector3:
	return Vector3(v.x,0,v.z)

# The render and lane frames use one-sided end chords. Retain the physical
# terminal section and the destination, never move vertices of the parent.
static func fit(host:Dictionary,pts:PackedVector3Array,ordinary:bool)->String:
	if pts.size()<4 or (ordinary and flat(pts[-1]-pts[0]).length()<0.5):return "short"
	var f:=frame(host)
	var d:Vector3=f.d
	var axis:=flat(d).normalized()
	var first:=flat(pts[1]-pts[0])
	if first.dot(axis)<=0 or (ordinary and flat(pts[-1]-pts[0]).normalized().dot(axis)<-0.985):
		return "reverse"
	var step:=first.length()
	if step<0.01:return "short"
	var rise:=step*d.y/maxf(flat(d).length(),0.00001)
	var q:Vector3=f.p+axis*step+Vector3.UP*rise
	if ordinary:
		# Ease the signed difference in slope to zero over the run.
		# The linear correction is exact at the first chord and vanishes
		# with zero derivative at the free end.
		var delta:=q.y-pts[1].y
		var n:=pts.size()-1
		for i in range(2,n):
			var u:=float(i-1)/(n-1)
			pts[i].y+=delta*i*(1.0-u)*(1.0-u)
			if pts[i].y<0:return "below_ground"
	pts[0]=f.p
	pts[1]=q
	if q.y<0:return "below_ground"
	return ""

static func verify(host:Dictionary,pts:PackedVector3Array,n:int,limit:=LIMIT)->Dictionary:
	var id:String=host.id
	var p:Vector3=host.points[-1]
	if n!=host.lanes:return error("tail_width",id,p)
	if pts.size()<4:return error("short",id,p)
	var rd:={"points":pts,"lanes":n}
	var peak:=0.0
	var half:=1.0+n*Center.WIDTH*0.5
	for i in range(1,pts.size()):
		var v:=pts[i]-pts[i-1]
		var run:=flat(v).length()
		if run<0.001:return error("short",id,pts[i])
		var grade:=absf(v.y)*100.0/run
		peak=maxf(peak,grade)
		if grade>limit+0.00001:
			var bad:=error("grade_limit",id,pts[i])
			bad.actual=grade
			bad.required=limit
			return bad
		for side in [-half,half]:
			var edge:=Center.vertex(pts,i,side)-Center.vertex(pts,i-1,side)
			if not edge.is_finite() or edge.dot(flat(v))<=0:return error("offset",id,pts[i])
	var pairs:=[]
	for lane in range(1,n+1):
		var pair:=Center.pair(host,1.0,lane,rd,lane,true)
		if pair.code!="":return error(pair.code,id,p,lane)
		pair.angle_3d=rad_to_deg(pair.in_dir.angle_to(pair.out_dir))
		if pair.angle_3d>ANGLE_DEG:return error("join",id,p,lane)
		pairs.append(pair)
	var parent:PackedVector3Array=host.points
	for side in [-half,half]:
		var a:=Center.vertex(parent,parent.size()-1,side)
		var b:=Center.vertex(pts,0,side)
		var u:=a-Center.vertex(parent,parent.size()-2,side)
		var v:=Center.vertex(pts,1,side)-b
		if not u.is_finite() or not v.is_finite() or u.is_zero_approx() or v.is_zero_approx() \
				or a.distance_to(b)>Center.JOIN_EPS or rad_to_deg(u.angle_to(v))>ANGLE_DEG:
			return error("join",id,p)
	return {"ok":true,"peak":peak,"pairs":pairs}

static func overlay(edit:Dictionary,n:int)->bool:
	if edit.get("lanes",n)!=n or not edit.get("taper",{}).is_empty():return true
	for key in ["pose","moves","nodes","grade","bend","lift"]:
		if edit.get(key):return true
	return false

static func solve(book,spec:Dictionary,pts:PackedVector3Array)->Dictionary:
	return _solve(book,spec,pts,null)


static func _solve(book,spec:Dictionary,pts:PackedVector3Array,index:Occupancy)->Dictionary:
	if not valid(spec):return error("tail_end",spec.a.id,pts[0])
	if overlay(book.data.edits.get(spec.id,{}),spec.lanes):return error("controls",spec.a.id,pts[0])
	var start:=_available(book,spec.a.id,spec.id,null,index)
	if not start.ok:return start
	var host:Dictionary=book.by_id[spec.a.id]
	var issue:=fit(host,pts,not spec.has("path"))
	if issue!="":return error(issue,host.id,host.points[-1])
	var limit:float=spec.get("path",{}).get("grade_limit",0.0)
	return verify(host,pts,spec.lanes,minf(limit,LIMIT) if limit>0 else LIMIT)

# For edge paint / crash rail occlusion only. Return individual adjacent
# grid segments, never an owner-wide exemption or a clearance exception.
static func edge_neighbors(roads:Dictionary,segments:Array,id:String,pos:Vector3)->Dictionary:
	var here:Dictionary=roads.get(id,{})
	if here.is_empty() or here.role!="custom":return {}
	var line:PackedVector3Array=here.points
	var half:float=1+Center.WIDTH*0.5*here.lanes
	for s in segments:
		if s.owner_id==id:continue
		var other:Dictionary=roads.get(s.owner_id,{})
		if other.is_empty() or other.lanes!=here.lanes:continue
		var start:bool=here.get("tail_v")==1 and here.source==s.owner_id
		if not start and not (other.get("tail_v")==1 and other.source==id):continue
		var opposite:PackedVector3Array=other.points
		if s.span!=(opposite.size()-2 if start else 0):continue
		var j:=0 if start else line.size()-1
		var k:=opposite.size()-1 if start else 0
		if line[j]!=opposite[k]:continue
		for offset in [-half,half]:
			var tip:=Center.vertex(line,j,offset)
			if tip.distance_to(Center.vertex(opposite,k,offset))>Center.JOIN_EPS:continue
			var next:=Center.vertex(line,1 if start else j-1,offset)
			if flat(pos-(tip+next)*0.5).length()<=Center.JOIN_EPS:
				return {s:true}
	return {}
