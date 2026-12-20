extends RefCounted
## Local shape handles and persistent cuts for the station convention in
## Blueprint.frame(). These operations mutate only blueprint data. The editor
## owns undo snapshots and the single regeneration after each transaction.

const MAX_NODES := 128
const MAX_SAMPLES := 65536
const END_A := {"t":0.0, "x":0.0, "y":0.0, "z":0.0}
const END_B := {"t":1.0, "x":0.0, "y":0.0, "z":0.0}


static func _finite(x, limit:float) -> bool:
	return (x is int or x is float) and is_finite(x) and absf(x) <= limit


static func valid_nodes(nodes) -> bool:
	if not nodes is Array or nodes.size() > MAX_NODES:
		return false
	var last := 0.0
	for item in nodes:
		if not item is Dictionary or not _finite(item.get("t"), 1.0):
			return false
		if item.t <= last or item.t >= 1.0:
			return false
		for key in ["x","y","z"]:
			if not _finite(item.get(key), 2000.0) or not _finite(item.get("d"+key, 0), 1e8):
				return false
		last = item.t
	return true


static func valid_samples(spec:Dictionary) -> bool:
	if not spec.has("samples"):
		return true
	if spec.has("parallel") or spec.has("fork"):
		return false
	var samples = spec.samples
	if not samples is Array or samples.size() < 2 or samples.size() > MAX_SAMPLES:
		return false
	for p in samples:
		if not p is Array or p.size() != 3:
			return false
		for v in p:
			if not _finite(v, 100000.0):
				return false
	return true


static func _node(t:float, p:Vector3, d:Vector3) -> Dictionary:
	return {"t":t, "x":p.x, "y":p.y, "z":p.z, "dx":d.x, "dy":d.y, "dz":d.z}


static func _velocity(k:Dictionary) -> Vector3:
	return Vector3(k.get("dx",0.0), k.get("dy",0.0), k.get("dz",0.0))


# Cubic Hermite offsets with implicit stationary end handles. Inserting a
# handle on a deformed span stores its derivative as well as position, so the
# two resulting cubics exactly reproduce the old span before the first drag.
static func _interpolate(a:Dictionary,b:Dictionary,t:float,derivative:bool=false) -> Vector3:
	var span:float = b.t-a.t
	var u:float = clampf((t-a.t)/span,0,1)
	var p := Vector3(a.x,a.y,a.z)
	var q := Vector3(b.x,b.y,b.z)
	var va := _velocity(a)
	var vb := _velocity(b)
	if derivative:
		return (q-p)*(6.0*u*(1.0-u)/span) + va*((3.0*u-4.0)*u+1.0) + vb*(u*(3.0*u-2.0))
	return p.lerp(q, u*u*(3.0-2.0*u)) + (va*(1.0-u)-vb*u)*(u*(1.0-u)*span)


static func insert(book,id:String,t:float) -> bool:
	if not book.by_id.has(id) or not is_finite(t) or t<=0 or t>=1:
		return false
	var last:int = book.by_id[id].points.size()-1
	if last < 2:
		return false
	# Shape handles must sit on actual samples so a drag moves them exactly.
	t = float(clampi(roundi(t*last), 1, last-1))/last
	var nodes:Array = book.data.edits.get(id,{}).get("nodes",[])
	if nodes.size() >= MAX_NODES:
		return false
	var i := 0
	for node in nodes:
		if absf(node.t-t)*last < 0.5:
			return false
		if node.t > t:
			break
		i += 1
	var a:Dictionary = nodes[i-1] if i else END_A
	var b:Dictionary = nodes[i] if i<nodes.size() else END_B
	var knot := _node(t,_interpolate(a,b,t),_interpolate(a,b,t,true))
	if not valid_nodes([knot]):
		return false
	nodes.insert(i,knot)
	book.edit(id).nodes = nodes
	return true


static func erase(book,id:String,t:float) -> bool:
	var edit:Dictionary = book.data.edits.get(id,{})
	var nodes:Array = edit.get("nodes",[])
	if nodes.is_empty() or not is_finite(t):
		return false
	var best := 0
	for j in range(1,nodes.size()):
		if absf(nodes[j].t-t)<absf(nodes[best].t-t):
			best = j
	nodes.remove_at(best)
	if nodes.is_empty():
		edit.erase("nodes")
		if edit.is_empty():
			book.data.edits.erase(id)
	return true


static func deform(pts:PackedVector3Array,nodes:Array) -> PackedVector3Array:
	if nodes.is_empty() or pts.size()<3:
		return pts
	var output := pts.duplicate()
	var a := END_A
	var b:Dictionary = nodes[0]
	var j := 0
	for i in range(1,pts.size()-1):
		var t := float(i)/(pts.size()-1)
		while t>b.t:
			a = b
			j += 1
			b = nodes[j] if j<nodes.size() else END_B
		var p := pts[i]+_interpolate(a,b,t)
		p.y = maxf(p.y,0.0)
		output[i] = p
	return output


static func _sample(p:Array) -> Vector3:
	return Vector3(p[0],p[1],p[2])


static func restore_samples(spec:Dictionary,a:Vector3,b:Vector3) -> PackedVector3Array:
	var samples:Array = spec.samples
	var points := PackedVector3Array()
	points.resize(samples.size())
	var delta_a := a-_sample(samples[0])
	var delta_b := b-_sample(samples[-1])
	for i in samples.size():
		var weight := smoothstep(0.0,1.0,float(i)/(samples.size()-1))
		points[i] = _sample(samples[i])+delta_a.lerp(delta_b,weight)
	points[0] = a
	points[-1] = b
	return points


static func _encode(points:PackedVector3Array) -> Array:
	var samples := []
	for p in points:
		samples.append([p.x,p.y,p.z])
	return samples


static func _endpoint(id:String,t:float,p:Vector3) -> Dictionary:
	return {"id":id,"t":t,"lane":0,"x":p.x,"y":p.y,"z":p.z}


# Only the interval that contains the cut changes its sample spacing. A simple
# old_t / cut_t would slide *every* dependent ramp on a fractional cut.
static func _station(position:float,cut:float,last:int,tail:bool) -> float:
	var low := floori(cut)
	var high := ceili(cut)
	if tail:
		if position < high:
			return (position-cut)/(high-cut)/(last-low)
		return (position-low)/(last-low)
	if position > low:
		return (low+(position-low)/(cut-low))/high
	return position/high


static func split(book,id:String,t:float) -> String:
	if not book.by_id.has(id) or not is_finite(t) or t<=0.0 or t>=1.0:
		return ""
	var road:Dictionary = book.by_id[id]
	var data:Dictionary = book.data
	var edit:Dictionary = data.edits.get(id,{})
	if road.role!="custom" or data.extra.size()>=500 or data.serial>=10000000:
		return ""
	if not edit.get("taper",{}).is_empty():
		return ""
	var index := -1
	for i in data.extra.size():
		var link:Dictionary = data.extra[i]
		if link.get("parallel","")==id:
			return ""
		if link.id==id:
			if link.has("fork") or link.has("parallel") or link.has("path"):
				return ""
			index = i
	if index<0:
		return ""
	var path:PackedVector3Array = road.points
	var last := path.size()-1
	var cut := t*last
	if absf(cut-roundf(cut))<0.001:
		cut = roundf(cut)
	if cut < 2 or cut > last-2:
		return ""
	var head := path.slice(0,ceili(cut))
	var tail := path.slice(floori(cut)+1)
	var joint := path[floori(cut)].lerp(path[floori(cut)+1],cut-floori(cut))
	if not joint.is_finite() or joint.abs()[joint.abs().max_axis_index()]>20000.0:
		return ""
	head.append(joint)
	tail.insert(0,joint)
	var next_id := "C%d"%int(data.serial)
	var first:Dictionary = data.extra[index].duplicate(true)
	first.lanes = int(road.lanes)
	first.bend = 0.0
	first.lift = 0.0
	var second:Dictionary = first.duplicate(true)
	# Free endpoints must retain their final world positions after any bulk
	# move or rotation has been baked. Bound endpoints keep the parent lane.
	if first.a.id.is_empty():
		first.a = _endpoint("",0.0,head[0])
	if second.b.id.is_empty():
		second.b = _endpoint("",0.0,tail[-1])
	first.b = _endpoint("",0.0,joint)
	first.samples = _encode(head)
	second.id = next_id
	second.a = _endpoint(id,1.0,joint)
	second.samples = _encode(tail)
	if not valid_samples(first) or not valid_samples(second):
		return ""
	# Bake all existing offsets once. The old knots stay editable at their new
	# stations, but with neutral offsets relative to the baked geometry.
	var edits := [{},{}]
	for e in edits:
		if edit.has("kinds"):
			e.kinds = edit.kinds.duplicate(true)
	for node in edit.get("nodes",[]):
		var pos:float = node.t*last
		if absf(pos-cut)<0.001:
			continue
		var e:Dictionary = edits[int(pos>cut)]
		if not e.has("nodes"):
			e.nodes = []
		e.nodes.append(_node(_station(pos,cut,last,pos>cut),Vector3.ZERO,Vector3.ZERO))
	# Insert before all dependents so a single forward rebuild sees both halves.
	data.extra[index] = first
	data.extra.insert(index+1,second)
	data.serial += 1
	data.edits.erase(id)
	if not edits[0].is_empty(): data.edits[id] = edits[0]
	if not edits[1].is_empty(): data.edits[next_id] = edits[1]
	for i in range(index+2,data.extra.size()):
		var child:Dictionary = data.extra[i]
		if child.get("fork","")==id:
			child.fork = next_id
		for side in ["a","b"]:
			if child[side].id!=id:
				continue
			var anchor:Dictionary = child[side].duplicate(true)
			var pos:float = anchor.t*last
			var after := pos>cut
			anchor.id = next_id if after else id
			anchor.t = clampf(_station(pos,cut,last,after),0,1)
			child[side] = anchor
	var policy: Dictionary=data.get("passage",{})
	for port in policy.get("ports",[]):
		if port.exit==id:port.exit=next_id
	for key in ["blocked","mainlines"]:
		if id in policy.get(key,[]) and next_id not in policy[key]:policy[key].append(next_id)
	return next_id
