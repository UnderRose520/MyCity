extends RefCounted
const Lang = preload("res://core/i18n.gd")

const Tail = preload("res://core/tail_seam.gd")
const Layout = preload("res://core/layout.gd")
const Section = preload("res://core/section.gd")
const Nodes = preload("res://core/nodes.gd")
const RoadPath = preload("res://core/road_path.gd")
const Mouth = preload("res://core/ramp_mouth.gd")
const Center = preload("res://core/lane_center.gd")
const KINDS = ["clover", "stack", "turbine", "panlong", "trumpet", "cross", "empty"]
const LIMITS = {"scale":[0.7,1.6], "height":[7.0,14.0], "lanes":[2,5], "angle":[60,120], "rotation":[-180,180]}
var data: Dictionary = fresh("clover")
var past: Array = []
var future: Array = []
var roads: Array = []
var by_id: Dictionary = {}

static func fresh(kind:String) -> Dictionary:
	return {"format":1, "kind":kind, "params":{"lanes":3, "height":9.0, "scale":1.0, "angle":90.0, "rotation":0.0}, "edits":{}, "extra":[], "serial":1}

func checkpoint() -> void:
	past.push_back(data.duplicate(true))
	if past.size() > 64:
		past.pop_front()
	future.clear()

func undo(redo:bool = false) -> bool:
	var src = future if redo else past
	var dst = past if redo else future
	if src.is_empty(): return false
	dst.push_back(data)
	data = src.pop_back()
	return true

static func frame(road:Dictionary, t:float, lane:int = 0) -> Dictionary:
	var points: PackedVector3Array = road.points
	var f = clampf(t, 0, 1) * (points.size()-1)
	var i = mini(floori(f),points.size()-2)
	var p = points[i].lerp(points[i+1],f-i)
	var d = (points[mini(points.size()-1,i+2)]-points[maxi(0,i-1)]).normalized()
	if road.get("tail_v")==1 and lane==0 and t==0.0:
		d = points[0].direction_to(points[1])
	elif road.has("path_tangents"):
		d = road.path_tangents[i].lerp(road.path_tangents[i+1],f-i).normalized()
	if lane > 0:
		var center := Center.position(road,t,clampi(lane,1,6))
		if center.is_finite():
			p = center
		else:
			d = Vector3.ZERO
	return {"p":p, "d":d}

func anchor(spec:Dictionary) -> Dictionary:
	if by_id.has(spec.id):
		var host: Dictionary = by_id[spec.id]
		if spec.get("tail_v")==1 and spec.lane==0 and spec.t==1 and host.points.size()>=2:
			return Tail.frame(host)
		if spec.get("lane_frame",1)==0 and spec.lane>0:
			var old := frame(host,spec.t)
			old.p += old.d.cross(Vector3.UP).normalized()*Center.offset(host,int(spec.lane))
			return old
		return frame(host,spec.t,int(spec.lane))
	return {"p":Vector3(spec.x,spec.y,spec.z), "d":Vector3.ZERO}

# Preserve unversioned persisted endpoints without rewriting the document.
static func saved_pick(pick: Dictionary) -> Dictionary:
	if pick.id.is_empty() or pick.lane==0 or pick.has("lane_frame"):
		return pick
	var copy := pick.duplicate()
	copy.lane_frame = 0
	return copy

func solve_saved(spec: Dictionary) -> Dictionary:
	return _solve_saved(spec,null)

func _solve_saved(spec: Dictionary, tails: Tail.Occupancy) -> Dictionary:
	var copy := spec.duplicate()
	copy.a = saved_pick(spec.a)
	copy.b = saved_pick(spec.b)
	var sampled := RoadPath._solve(copy,self,tails)
	Mouth.solve(sampled,copy,by_id)
	return sampled

static func custom_label(spec:Dictionary,fork:bool,parallel:bool) -> String:
	if fork:return Lang.tr_text("左侧分支" if spec.offset<0 else "右侧分支")
	return Lang.tr_text("平行道路  " if parallel else "自绘道路  ")+spec.id.trim_prefix("C")

func make_custom(spec:Dictionary) -> Dictionary:
	return _make_custom(spec,null)

func _make_custom(spec:Dictionary,tails:Tail.Occupancy) -> Dictionary:
	if spec.has("fork") and by_id.has(spec.fork):
		var parent=by_id[spec.fork]
		var at=frame(parent,1.0)
		var d=Vector3(at.d.x,0,at.d.z).normalized()
		var right=d.cross(Vector3.UP)
		var a=at.p+right*spec.offset
		var side=signf(spec.offset)
		var b=a+d*115.0+right*side*30.0
		var line=Layout.connect_points(a,b,d,(d+right*side*0.36).normalized(),0,0)
		return {"id":spec.id, "name":custom_label(spec,true,false), "role":"custom","lanes":int(spec.lanes),"points":line,"from":parent.from,"to":"","source":spec.fork,"source_lane":0,"source_t":1.0}
	if spec.has("parallel") and by_id.has(spec.parallel):
		var base=by_id[spec.parallel]
		var line:PackedVector3Array=base.points
		var base_w:=float(base.lanes)
		for wn in base.get("widths",[]): base_w=maxf(base_w,float(wn))
		var self_edit:Dictionary=data.edits.get(spec.id,{})
		var self_w:=float(self_edit.get("lanes",spec.lanes))
		if self_edit.has("taper"):
			self_w=maxf(self_w,float(self_edit.taper.get("lanes",self_w)))
		var orig_base_w:=float(base.lanes)
		for bs in data.extra:
			if bs.id==spec.parallel:
				orig_base_w=float(bs.lanes)
				break
		var orig_self_w:=float(spec.lanes)
		var eff_offset:float=spec.offset
		var widened:bool=(base_w>orig_base_w+0.001) or (self_w>orig_self_w+0.001)
		if widened:
			var orig_gap:=maxf(0.5,absf(spec.offset)-(orig_base_w+orig_self_w)*0.5*3.6-2.0)
			var needed:=(base_w+self_w)*0.5*3.6+2.0+orig_gap
			if absf(eff_offset)<needed:
				eff_offset=(signf(eff_offset) if absf(eff_offset)>0.001 else 1.0)*needed
		else:
			var min_dist:=(base_w+self_w)*0.5*3.6+2.05
			if absf(eff_offset)<min_dist:
				eff_offset=(signf(eff_offset) if absf(eff_offset)>0.001 else 1.0)*min_dist
		var copy=PackedVector3Array()
		for i in line.size():
			var tangent=line[mini(i+1,line.size()-1)]-line[maxi(i-1,0)]
			if base.has("path_tangents"): tangent=base.path_tangents[i]
			copy.append(line[i]+tangent.cross(Vector3.UP).normalized()*eff_offset)
		if spec.get("reverse",true):copy.reverse()
		var opposite=spec.parallel if spec.get("reverse",true) else ""
		return {"id":spec.id,"name":custom_label(spec,false,true),"role":"custom","lanes":int(spec.lanes),"points":copy,"from":"","to":"","opposite":opposite,"parallel_of":spec.parallel}
	if spec.a.has("tail_v") and not by_id.has(spec.a.id):
		return {"id":spec.id,"points":PackedVector3Array(),"tail_error":Tail.error("anchor",spec.a.id,Vector3.ZERO)}
	var pts: PackedVector3Array
	var solved := {}
	if spec.has("path"):
		solved = _solve_saved(spec,tails)
		if not solved.ok:
			return {"id":spec.id,"points":PackedVector3Array(),"path_error":solved.code}
		pts = solved.points
	else:
		var a = anchor(saved_pick(spec.a))
		var b = anchor(saved_pick(spec.b))
		var direction = (b.p-a.p).normalized()
		var da = direction if a.d.is_zero_approx() else a.d
		var db = direction if b.d.is_zero_approx() else b.d
		pts = Nodes.restore_samples(spec,a.p,b.p) if spec.has("samples") else Layout.connect_points(a.p,b.p,da,db,spec.bend,spec.lift)
	var road = {"id":spec.id, "name":custom_label(spec,false,false),"role":"custom","lanes":int(spec.lanes),"points":pts, "from":"","to":""}
	if spec.get("grade_override",false):road.grade_override=true
	if spec.a.has("tail_v"):
		road.tail_v=1
		if not spec.has("path"):
			var seam:=Tail._solve(self,spec,pts,tails)
			if not seam.ok:road.tail_error=seam
	if spec.has("path"):
		road.path_tangents = solved.tangents
		if solved.has("mouths"): road.mouths = solved.mouths
		if solved.has("anchor_index"): road.path_warning = "anchor"
	for side in ["source","target"]:
		var s = spec.a if side=="source" else spec.b
		road[side]=s.id
		road[side+"_t"]=s.t
		road[side+"_lane"]=int(s.lane)
		if by_id.has(s.id):
			var k = "from" if side == "source" else "to"
			road[k] = by_id[s.id][k]
	return road

static func deform(original:PackedVector3Array, edit:Dictionary) -> PackedVector3Array:
	var pts = original.duplicate()
	var bend = edit.get("bend",0.0)
	var lift = edit.get("lift",0.0)
	for i in range(1,pts.size()-1):
		var t = float(i)/(pts.size()-1)
		var weight = pow(sin(t*PI),2)
		var right = (original[i+1]-original[i-1]).cross(Vector3.UP).normalized()
		pts[i] += (right*bend+Vector3.UP*lift)*weight
		for move in edit.get("moves",[]):
			var x = absf(t-move.t) / maxf(0.01,minf(move.t if t<move.t else 1-move.t,0.38))
			if x < 1.0:
				pts[i] += Vector3(move.x,move.y,move.z)*(0.5+0.5*cos(x*PI))
		pts[i].y = maxf(0.0,pts[i].y)
	return pts

func add_road(road:Dictionary) -> void:
	if not apply_edit(road): return
	by_id[road.id] = road
	roads.append(road)

func apply_edit(road:Dictionary) -> bool:
	if road.has("path_error") or road.has("tail_error"): return false
	var edit:Dictionary = data.edits.get(road.id,{})
	if edit.get("deleted",false): return false
	if not road.get("mouths",[]).is_empty() and (RoadPath.deformed(edit) or edit.get("lanes",1)!=1 or not edit.get("taper",{}).is_empty()):
		return false
	if road.has("path_tangents") and RoadPath.deformed(edit): road.erase("path_tangents")
	if edit.has("lanes"): road.lanes = int(edit.lanes)
	if not edit.is_empty():
		road.points = deform(road.points,edit)
		road.points = Nodes.deform(road.points,edit.get("nodes",[]))
		if edit.has("pose") and road.role not in ["ramp","loop"]:apply_pose(road,edit.pose)
		if edit.get("grade",false):even_grade(road.points)
	Section.apply(road,edit)
	return road.points.size() >= 2

static func even_grade(points:PackedVector3Array):
	var chain=PackedFloat64Array([0.0])
	for i in range(1,points.size()):
		var delta=points[i]-points[i-1]
		chain.append(chain[-1]+Vector2(delta.x,delta.z).length())
	for i in range(1,points.size()-1):
		points[i].y=lerpf(points[0].y,points[-1].y,chain[i]/maxf(0.0001,chain[-1]))

static func apply_pose(road:Dictionary,pose:Dictionary):
	var pts:PackedVector3Array=road.points
	var rotation=Basis(Vector3.UP,deg_to_rad(pose.yaw))
	var shift=Vector3(pose.dx,pose.dy,pose.dz)
	var locked_start=road.role in ["loop","ramp"] or not road.get("source","").is_empty()
	var locked_end=road.role in ["loop","ramp"] or not road.get("target","").is_empty()
	for i in pts.size():
		var f=float(i)/(pts.size()-1)
		var influence=1.0
		if locked_start:influence*=smoothstep(0.0,0.23,f)
		if locked_end:influence*=smoothstep(0.0,0.23,1.0-f)
		pts[i]=pts[i].lerp(rotation*pts[i]+shift,influence)
		pts[i].y=maxf(0.0,pts[i].y)
	road.points=pts

func transform_group(ids:Array,shift:Vector3,angle:float):
	var specs={}
	for s in data.extra:specs[s.id]=s
	var group={}
	for id in ids:group[id]=true
	var center=Vector3.ZERO
	var lowest=INF
	for id in ids:
		var line=by_id[id].points
		center+=line[line.size()>>1]
		var r=by_id[id]
		if r.role=="main" or (r.role=="custom" and r.get("source","")=="" and r.get("target","")==""):
			for p in line:lowest=minf(lowest,p.y)
		else:
			lowest=minf(lowest,line[line.size()>>1].y)
	shift.y=maxf(-lowest,shift.y)
	center/=ids.size()
	var rot=Basis(Vector3.UP,deg_to_rad(angle))
	for id in ids:
		if specs.has(id):
			var s=specs[id]
			if s.get("parallel","") in group or s.get("fork","") in group or (s.a.id in group and s.b.id in group):continue
		var e=edit(id)
		var old=e.get("pose",{"dx":0,"dy":0,"dz":0,"yaw":0})
		var v=rot*(Vector3(old.dx,old.dy,old.dz)-center)+center+shift
		e.pose={"dx":v.x,"dy":v.y,"dz":v.z,"yaw":wrapf(old.yaw+angle,-180,180)}

func parallel_spec(rd:Dictionary,offset:float,reverse:bool)->Dictionary:
	var empty={"id":"","t":0.0,"lane":0,"x":0.0,"y":0.0,"z":0.0}
	return {"id":"parallel","a":empty,"b":empty,"parallel":rd.id,"offset":offset,"reverse":reverse,"bend":0.0,"lift":0.0,"lanes":rd.lanes}

func generate() -> void:
	generate_base()
	var tails:=Tail.Occupancy.new()
	for spec in data.extra:
		add_road(_make_custom(spec,tails))

func generate_base() -> void:
	roads.clear()
	by_id.clear()
	if data.kind != "empty":
		var bases=Layout.generate(data.kind,data.params)
		var variants={}
		var originals={}
		for road in bases:
			var e=data.edits.get(road.id,{})
			if e.has("variant") and e.variant!=data.kind:
				if not variants.has(e.variant):
					var alternate:Dictionary={}
					for alt in Layout.generate(e.variant,data.params):alternate[alt.id]=alt
					variants[e.variant]=alternate
				road=variants[e.variant].get(road.id,road)
			if road.role=="main":
				originals[road.id]=road.duplicate()
			else:
				var pose=e.get("pose",{})
				var original=road.points.duplicate()
				if not pose.is_empty():
					var rotation=Basis(Vector3.UP,deg_to_rad(pose.yaw))
					var shift=Vector3(pose.dx,pose.dy,pose.dz)
					for i in road.points.size():
						road.points[i]=rotation*road.points[i]+shift
						road.points[i].y=maxf(0.0,road.points[i].y)
				_follow(road,originals,true,original,pose)
				_follow(road,originals,false,original,pose)
			add_road(road)
func split_tail(id:String, left:int):
	var lanes:int=by_id[id].lanes
	if lanes==1 and left<=1:
		return split_y(id)
	if left<1 or left>=lanes:return
	var anchor={"id":id,"t":1.0,"lane":0,"x":0.0,"y":0.0,"z":0.0}
	var end={"id":"","t":0.0,"lane":0,"x":0.0,"y":0.0,"z":0.0}
	for side in [-1,1]:
		var count=left if side<0 else lanes-left
		var position=side*((lanes-count)*1.8+1.0)
		add_link({"a":anchor,"b":end,"fork":id,"offset":position,"bend":0.0,"lift":0.0,"lanes":count})

## Split the free end of a 1-lane (or elevated) road into two diverging 1-lane branches (1 -> 1+1 Y-fork).
func split_y(id:String) -> Array:
	if not by_id.has(id): return []
	var parent: Dictionary = by_id[id]
	var at := frame(parent,1.0)
	var d := Vector3(at.d.x,0.0,at.d.z).normalized()
	if d.length()<0.01: return []
	var right := d.cross(Vector3.UP).normalized()
	var grade: float = 100.0 * at.d.y / maxf(0.01, Vector2(at.d.x, at.d.z).length())
	var start_g: float = clampf(grade, -8.0, 8.0)
	if start_g < 0.0 and at.p.y + start_g * 0.01 * 25.0 < 0.05:
		start_g = 0.0
	var created := []
	for side in [-1.0, 1.0]:
		var a_pos: Vector3 = at.p + right * (side * 2.0)
		var b_pos: Vector3 = a_pos + d * 88.0 + right * (side * 26.0)
		b_pos.y = maxf(0.0, at.p.y)
		var k0 := {"x":a_pos.x,"y":at.p.y,"z":a_pos.z,"hx":d.x*28.0,"hz":d.z*28.0,"grade":start_g}
		var end_dir: Vector3 = (d + right * (side * 0.42)).normalized()
		var k1 := {"x":b_pos.x,"y":b_pos.y,"z":b_pos.z,"via":"smooth","hx":end_dir.x*28.0,"hz":end_dir.z*28.0,"grade":0.0}
		var empty_a := {"id":"","t":0.0,"lane":0,"x":a_pos.x,"y":at.p.y,"z":a_pos.z}
		var empty_b := {"id":"","t":0.0,"lane":0,"x":b_pos.x,"y":b_pos.y,"z":b_pos.z}
		var spec := {"a":empty_a,"b":empty_b,"bend":0.0,"lift":0.0,"lanes":1,"path":{"v":1,"knots":[k0,k1]}}
		created.append(add_link(spec))
	return created

## Flip travel direction of an unbound custom road in-place (preserving geometry).
func reverse_road(id:String) -> bool:
	var idx: int = data.extra.find_custom(func(s): return s.id == id)
	if idx < 0: return false
	var spec: Dictionary = data.extra[idx]
	if spec.has("parallel") or spec.has("fork") or spec.a.has("tail_v"): return false
	if not spec.a.id.is_empty() or not spec.b.id.is_empty(): return false
	var old_a: Dictionary = spec.a.duplicate(true)
	spec.a = spec.b.duplicate(true)
	spec.b = old_a
	spec.bend = -float(spec.get("bend",0.0))
	if spec.has("samples"):
		var s: Array = spec.samples.duplicate(true)
		s.reverse()
		spec.samples = s
	if spec.has("path"):
		var knots: Array = spec.path.knots.duplicate(true)
		var n := knots.size()
		if knots.any(func(k): return k.get("via","")=="arc" or k.has("run")):
			# Convert parametric arcs into equivalent smooth reversed knots using sampled points.
			var rd: Dictionary = by_id.get(id,{})
			if rd.is_empty() or rd.points.size()<2: return false
			var pts: PackedVector3Array = rd.points.duplicate()
			pts.reverse()
			var simplified := preload("res://core/road_stroke.gd").simplify(pts, 0.8)
			if simplified.size()<2: return false
			var rev_knots := []
			for pi in simplified.size():
				var p: Vector3 = simplified[pi]
				var kn := {"x":p.x,"y":maxf(0.0,p.y),"z":p.z}
				if pi > 0:
					kn.via = "smooth"
				rev_knots.append(kn)
			spec.path = {"v":1,"knots":rev_knots}
		else:
			var out_knots := []
			for i in range(n - 1, -1, -1):
				var k: Dictionary = knots[i].duplicate(true)
				if k.has("hx"): k.hx = -float(k.hx)
				if k.has("hz"): k.hz = -float(k.hz)
				if k.has("grade"): k.grade = -float(k.grade)
				if k.has("sway"): k.sway = -float(k.sway)
				if i == n - 1:
					k.erase("via")
					k.erase("sway")
					k.erase("round")
				else:
					var next_k: Dictionary = knots[i + 1]
					k.via = next_k.get("via","smooth")
					if next_k.has("sway"): k.sway = -float(next_k.sway)
					else: k.erase("sway")
					if next_k.has("round"): k.round = next_k.round
					else: k.erase("round")
				out_knots.append(k)
			spec.path.knots = out_knots
	if data.edits.has(id):
		var e: Dictionary = data.edits[id]
		if e.has("bend"): e.bend = -float(e.bend)
		for m in e.get("moves",[]): m.t = 1.0 - float(m.t)
		for nd in e.get("nodes",[]): nd.t = 1.0 - float(nd.t)
	return true

# Recover the original lane anchor and blend only the change over the approach.
# This keeps a user-modified mainline joined to its generated branches.
func _follow(r:Dictionary, originals:Dictionary, at_start:bool, unposed:PackedVector3Array, pose:Dictionary) -> void:
	var end=0 if at_start else -1
	var key="from" if at_start else "to"
	var p:Vector3=unposed[end]
	for host in originals.values():
		if host[key]!=r[key] or not by_id.has(host.id) or (not data.edits.has(host.id) and pose.is_empty()):continue
		var line:PackedVector3Array=host.points
		var axis=line[-1]-line[0]
		var t=clampf((p-line[0]).dot(axis)/maxf(0.01,axis.length_squared()),0,1)
		var ref=frame(host,t,host.lanes)
		if ref.p.distance_to(p)>2.1:continue
		var updated=by_id[host.id]
		var dest=frame(updated,t,updated.lanes)
		if not pose.is_empty():
			ref.p=r.points[end]
			ref.d=ref.d.rotated(Vector3.UP,deg_to_rad(pose.yaw))
		var dist=0.0
		var prev=r.points[end]
		for n in r.points.size()-1:
			var i=n if at_start else r.points.size()-1-n
			var original:Vector3=r.points[i]
			dist+=prev.distance_to(original)
			prev=original
			var reach=minf(100.0,r.points.size()*1.25)
			if dist>reach:break
			var blend=1.0-smoothstep(0.0,reach,dist)
			var offset=(dest.p-ref.p)+(dest.d-ref.d)*dist*(1 if at_start else -1)
			r.points[i]=original+offset*blend
			r.points[i].y=maxf(0.0,r.points[i].y)
		return

func can_swap(road:Dictionary) -> bool:
	return data.kind in ["stack","turbine"] and road.role in ["ramp","loop"] and road.id in ["W_N","N_E","E_S","S_W"]

func edit(id:String) -> Dictionary:
	if not data.edits.has(id): data.edits[id]={}
	return data.edits[id]

func dependents(id:String) -> Array:
	var result = {id:true}
	for spec in data.extra:
		if spec.a.id in result or spec.b.id in result or spec.get("parallel","") in result or spec.get("fork","") in result:
			result[spec.id]=true
	return result.keys()

func remove(id:String) -> void:
	for s in data.extra:
		if s.has("samples") and s.a.id==id and s.a.t==1 and s.a.lane==0:
			var p=by_id[s.id].points[0]
			s.a={"id":"","t":0.0,"lane":0,"x":p.x,"y":p.y,"z":p.z}
	var removed={}
	for rid in dependents(id):
		if rid.begins_with("C"):
			removed[rid]=true
			data.edits.erase(rid)
		else:
			edit(rid).deleted = true
	if not removed.is_empty():
		data.extra = data.extra.filter(func(s):return not removed.has(s.id))

# Use the same explicit policy for an ordinary unsaved preview and add_link.
static func new_link_spec(spec:Dictionary) -> Dictionary:
	var item = spec.duplicate(true)
	for key in ["a","b"]:
		var pick: Dictionary = item[key]
		if not pick.id.is_empty() and pick.lane>0:
			if numeric(pick.get("t"),0,1):
				pick.t = RoadPath.stable_station(float(pick.t))
			if not pick.has("lane_frame"):
				pick.lane_frame = 1
	return item

func add_link(spec:Dictionary) -> String:
	var item := new_link_spec(spec)
	item.id = "C%d"%int(data.serial)
	data.serial += 1
	data.extra.append(item)
	return item.id

static func numeric(n, low:float, high:float) -> bool:
	return (n is int or n is float) and is_finite(n) and n>=low and n<=high

static func valid(obj) -> bool:
	if obj is Dictionary and not preload("res://core/custom_ports.gd").valid(obj.get("passage",{})):return false
	if not (obj is Dictionary and obj.get("format")==1 and obj.get("kind") in KINDS):return false
	if not (obj.get("params") is Dictionary and obj.get("edits") is Dictionary and obj.get("extra") is Array):return false
	if not numeric(obj.get("serial"),1,1e7) or obj.extra.size()>500:return false
	for k in LIMITS:
		if not numeric(obj.params.get(k),LIMITS[k][0],LIMITS[k][1]):return false
	for e in obj.edits.values():
		if not e is Dictionary or not e.get("moves",[]) is Array:return false
		if not Section.valid(e) or not Nodes.valid_nodes(e.get("nodes",[])):return false
		if not e.get("grade",false) is bool:return false
		if e.has("pose"):
			if not e.pose is Dictionary:return false
			for k in ["dx","dy","dz","yaw"]:
				if not numeric(e.pose.get(k),-100000,100000):return false
		if not e.get("variant","clover") in ["clover","turbine","stack"]:return false
		if not e.get("deleted",false) is bool:return false
		if not numeric(e.get("lanes",1),1,6) or not numeric(e.get("lift",0),-100,100) or not numeric(e.get("bend",0),-300,300):return false
		for m in e.get("moves",[]):
			if not m is Dictionary or not numeric(m.get("t"),0,1):return false
			for k in ["x","y","z"]:
				if not numeric(m.get(k),-2000,2000):return false
	var ids = {}
	for spec in obj.extra:
		if not spec is Dictionary or not (spec.get("id") is String and spec.id.begins_with("C")) or ids.has(spec.id):return false
		if not spec.id.substr(1).is_valid_int() or int(spec.id.substr(1))>=obj.serial:return false
		ids[spec.id] = true
		if spec.has("mouth_v") and ((spec.mouth_v!=1 and spec.mouth_v!=2) or not spec.has("path") or spec.get("lanes")!=1):return false
		if spec.has("grade_override") and not spec.grade_override is bool:return false
		if not Nodes.valid_samples(spec) or not RoadPath.valid_spec(spec):return false
		if spec.has("parallel") and not (spec.parallel is String and numeric(spec.get("offset"),-360,360) and spec.get("reverse") is bool):return false
		if spec.has("fork") and not (spec.fork is String and numeric(spec.get("offset"),-20,20)):return false
		if not numeric(spec.get("lanes"),1,6) or not numeric(spec.get("lift"),-100,100) or not numeric(spec.get("bend"),-300,300):return false
		for end in ["a","b"]:
			var s = spec.get(end)
			if not s is Dictionary or not s.get("id") is String or not numeric(s.get("t"),0,1) or not numeric(s.get("lane"),0,6):return false
			var mode = s.get("lane_frame",1)
			if not numeric(mode,0,1) or int(mode)!=mode:return false
			for k in ["x","y","z"]:
				if not numeric(s.get(k),-20000,20000):return false
		if not Tail.valid(spec):return false
	return true

func load_json(text:String) -> bool:
	var decoded = JSON.parse_string(text)
	if not valid(decoded):return false
	decoded.params.lanes=int(decoded.params.lanes)
	decoded.serial=int(decoded.serial)
	if decoded.extra.any(func(s):return s.has("path") or s.a.has("tail_v")):
		var probe = get_script().new()
		probe.data = decoded
		probe.generate()
		for s in decoded.extra:
			if (s.has("path") or s.a.has("tail_v")) and not probe.by_id.has(s.id): return false
	checkpoint()
	data=decoded
	return true
