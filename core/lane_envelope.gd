extends RefCounted
## One index per committed renderer. Query once per chosen lane or movement.
const Roads=preload("res://view/roads.gd")
const Trace=preload("res://core/passage_trace.gd")
const Lane=preload("res://core/custom_lane.gd")
const Cars=preload("res://view/cars.gd")
const CELL := 12.0
const UP := Vector3.UP
const LIFT := 0.055
var _renderer: WeakRef
var _rev := -1
var _grid := {}
var _owners := {}
var _models := {}
var stats := {}


# Main thread only. One live ticket per tool. The caller advances its epoch
# on document/access changes that have not reached the renderer yet.
class Slice:
	signal resume
	var deadline := 0
	var cancelled := false
	var phase := "prepare"
	var active_us := 0
	var started := 0
	var work := 0
	var last := 0
	var longest := 0
	var stage := ""
	func mark(now: int) -> void:
		if now-last>longest:
			longest=now-last
			stage=phase
		last=now

	func due(label: String, reserve := 0) -> bool:
		var now:=Time.get_ticks_usec()
		mark(now)
		phase=label
		work+=1
		return work>1 and now+reserve>=deadline

static var _serial := 0
var _ticket := -1
var _job := {}
var _slice: Slice
var _answer := {}
var _index_terrain
var _index_height := -1


static func _ready_view(view) -> bool:
	return is_instance_valid(view) and view is Roads and not view.is_queued_for_deletion() \
		and view._support_ready and view.terrain==view._support_terrain \
		and view._height_revision==Roads.Supports.terrain_version(view.terrain)


func begin_refresh(view,epoch: int,force := false) -> Dictionary:
	return _begin(view,epoch,{"type":"refresh","force":force})


func begin_lane(view,epoch: int,id: String,number: int,model := "car",a := 0.0,b := 1.0,blocked := {}) -> Dictionary:
	return _begin(view,epoch,{"type":"lane","id":id,"lane":number,"model":model,"a":a,"b":b,"blocked":blocked})


func begin_branch(view,epoch: int,id: String,model := "car",blocked := {}) -> Dictionary:
	return _begin(view,epoch,{"type":"branch","id":id,"model":model,"blocked":blocked})


func begin_movement(view,epoch: int,reader: Trace,key: String,model := "car") -> Dictionary:
	if reader==null:
		cancel()
		return _stop("invalid_path",-1)
	return _begin(view,epoch,{"type":"movement","reader":reader,"key":key,"model":model,
		"binding":reader.binding_revision,"blocked":reader._blocked})


# Watch the selected path only. Packed arrays are immutable between committed
# revisions. Keep a value copy of mutable lane rules and endpoint bindings.
func _stamp(view,job: Dictionary) -> Array:
	var path: Array=[]
	if job.type=="lane":
		path=[{"id":job.id}]
	elif job.type=="branch":
		path=[{"id":job.id}]
		var branch_road: Dictionary=view._source.get(job.id,{})
		for side in ["source","target"]:
			var host=branch_road.get(side,"")
			if host is String and not host.is_empty(): path.append({"id":host})
	else:
		var reader: Trace=job.reader
		var paths=reader._report.get("paths",{})
		var steps=paths.get(job.key) if paths is Dictionary else null
		if steps is Array: path=steps
	var state: Array=[path.duplicate(true)]
	for step in path:
		if not step is Dictionary or not step.get("id") is String: continue
		var id: String=step.id
		var road: Dictionary=view._source.get(id,{})
		var kinds=road.get("kinds",{})
		state.append([id,job.blocked.has(id),road.get("closed",false),kinds.duplicate() if kinds is Dictionary else null,
			road.get("lanes"),road.get("source"),road.get("source_t"),road.get("source_lane"),
			road.get("target"),road.get("target_t"),road.get("target_lane"),road.get("points"),road.get("widths")])
	return state


func _begin(view,epoch: int,job: Dictionary) -> Dictionary:
	cancel()
	if not _ready_view(view): return _stop("stale_rails",-1)
	if job.type!="refresh":
		if not current(view): return _stop("stale_rails",-1)
		job.stamp=_stamp(view,job)
	_serial+=1
	_ticket=_serial
	_slice=Slice.new()
	_job=job
	job.view=weakref(view)
	job.epoch=epoch
	job.revision=view.support_revision
	job.terrain=view.terrain
	job.height=view._height_revision
	_drive(_slice)
	return _pending()


func _valid(view,epoch: int) -> bool:
	if not _ready_view(view) or _job.view.get_ref()!=view or epoch!=_job.epoch \
			or view.support_revision!=_job.revision or view.terrain!=_job.terrain or view._height_revision!=_job.height:
		return false
	if _job.type=="refresh": return true
	if not current(view): return false
	if _job.type=="movement":
		if _job.reader.binding_revision!=_job.binding: return false
		for step in _job.stamp[0]:
			if step is Dictionary and step.get("id") is String and _job.reader._roads.get(step.id)!=view._source.get(step.id):
				return false
	return _stamp(view,_job)==_job.stamp


func _pending() -> Dictionary:
	return {"ticket":_ticket,"phase":_slice.phase,"done":false,"verified":false,"ok":false,"code":"pending",
		"zh":"正在核验，请稍候。","en":"Checking the selected path."}


static func _stop(code: String,ticket: int) -> Dictionary:
	var r:=invalid(code)
	r.merge({"ticket":ticket,"done":true})
	if code=="cancelled":
		r.zh="已取消检查，草稿已保留。"
		r.en="Check cancelled. Your draft is unchanged."
	return r


func cancel(ticket=null) -> Dictionary:
	if ticket!=null and (ticket<0 or ticket!=_ticket): return _stop("stale",ticket)
	var previous:=_ticket
	if _slice!=null and _answer.is_empty():
		_slice.cancelled=true
		_slice.resume.emit()
	_ticket=-1
	_slice=null
	_job={}
	_answer={}
	return _stop("cancelled",previous)


func advance(ticket: int,view,epoch: int,budget_us := 4000) -> Dictionary:
	var start:=Time.get_ticks_usec()
	if ticket<0 or ticket!=_ticket: return _stop("stale",ticket)
	if not _valid(view,epoch):
		cancel(ticket)
		return _stop("stale",ticket)
	if _answer.is_empty() and budget_us>0:
		_slice.started=start
		_slice.work=0
		_slice.last=start
		_slice.longest=0
		_slice.deadline=start+maxi(1,budget_us-mini(530,budget_us/5))
		_slice.resume.emit()
		_slice.mark(Time.get_ticks_usec())
		_slice.active_us+=Time.get_ticks_usec()-start
	if _answer.is_empty(): return _pending()
	if not _valid(view,epoch):
		cancel(ticket)
		return _stop("stale",ticket)
	var reply:=_answer.duplicate(true)
	reply.merge({"ticket":ticket,"phase":_slice.phase,"done":true,"active_us":_slice.active_us})
	return reply


func _drive(slice: Slice) -> void:
	await slice.resume
	if slice.cancelled: return
	var view=_job.view.get_ref()
	var result: Dictionary
	match _job.type:
		"refresh":
			var ok:=await _refresh(view,_job.force,slice)
			if not ok: result=invalid("stale_rails")
			else: result={"ok":true,"verified":false,"code":"indexed","stats":stats.duplicate()}
		"lane":
			result=await _lane(_job.id,_job.lane,_job.model,_job.a,_job.b,_job.blocked,slice)
		"branch":
			result=await _branch(_job.id,_job.model,_job.blocked,slice)
		"movement":
			result=await _movement(_job.reader,_job.key,_job.model,slice)
	if not slice.cancelled: _answer=result


func _init() -> void:
	var cars := Cars.new()
	for key in {"car":0,"bus":6,"truck":7}:
		var mesh := cars._model({"car":0,"bus":6,"truck":7}[key])
		_models[key]=mesh.get_aabb()
	cars.free()


func _cell(p: Vector3) -> Vector2i:
	return Vector2i(floori(p.x/CELL),floori(p.z/CELL))


# Each bucket is owned by one road. Reuse the same record across cells.
enum Face { Q, KIND, LO, HI, FIRST }


func _remove(id: String,slice=null) -> void:
	if not _owners.has(id): return
	var cells: Array=_owners[id]
	while not cells.is_empty():
		if slice!=null and slice.due("remove"):
			await slice.resume
			if slice.cancelled: return
		var cell: Vector2i=cells.back()
		var owners: Dictionary=_grid[cell]
		if slice!=null:
			var bucket: Array=owners[id]
			while bucket.size()>32:
				bucket.resize(bucket.size()-32)
				if slice.due("remove"):
					await slice.resume
					if slice.cancelled: return
		owners.erase(id)
		if owners.is_empty(): _grid.erase(cell)
		cells.pop_back()
	_owners.erase(id)


func _add(id: String,q: PackedVector3Array,kind: String) -> void:
	var low := q[0].min(q[1]).min(q[2]).min(q[3])
	var high := q[0].max(q[1]).max(q[2]).max(q[3])
	var a := _cell(low)
	var b := _cell(high)
	var face := [q,kind,low,high,a]
	stats.faces+=1
	if not _owners.has(id): _owners[id]=[]
	var cells: Array=_owners[id]
	for x in range(a.x,b.x+1):
		for z in range(a.y,b.y+1):
			var cell := Vector2i(x,z)
			if not _grid.has(cell): _grid[cell]={}
			var owners: Dictionary=_grid[cell]
			if not owners.has(id):
				owners[id]=[]
				cells.append(cell)
			owners[id].append(face)


# Recognise only the renderer's edge assemblies. A post or steel lamp on
# its own is not a guardrail. Reject unknown cap patterns or missing uploads.
func _read(id: String,verts: PackedVector3Array,colors: PackedColorArray,slice=null) -> bool:
	var i := 0
	while i<verts.size():
		if slice!=null and slice.due("index",0):
			await slice.resume
			if slice.cancelled: return false
		if colors[i]==Roads.CURB_END:
			if i+8>verts.size() or colors[i+4]!=Roads.RAIL_END: return false
			_add(id,verts.slice(i,i+4),"curb")
			_add(id,verts.slice(i+4,i+8),"rail")
			i+=8
			continue
		if colors[i]==Roads.RAIL_END: return false
		if colors[i]!=Roads.COPING:
			i+=4
			continue
		if i<12 or colors[i-12]!=Roads.CONCRETE or colors[i-8]!=Roads.STEEL or colors[i-4]!=Roads.CONCRETE: return false
		for j in [-12,-8,-4,0]:
			_add(id,verts.slice(i+j,i+j+4),"curb")
		i+=4
		if i<verts.size() and colors[i]==Roads.WEB: i+=4
		if i+12>verts.size() or colors[i]!=Roads.STEEL or colors[i+4]!=Roads.STEEL or colors[i+8]!=Roads.COPING: return false
		for j in [0,4,8]:
			_add(id,verts.slice(i+j,i+j+4),"rail")
		i+=12
		if i+8<=verts.size() and colors[i]==Roads.POST and colors[i+4]==Roads.POST:
			_add(id,verts.slice(i,i+4),"post")
			i+=8
	return true


func refresh(view,force := false) -> bool:
	cancel()
	return _refresh.call(view,force,null)


func _refresh(view,force: bool,slice) -> bool:
	var t := Time.get_ticks_usec()
	if not _ready_view(view):
		_rev=-1
		return false
	if not force and current(view): return true
	var partial: bool=not force and _renderer!=null and _renderer.get_ref()==view and _rev>=0 and _rev+1==view.support_revision
	if partial and view._support_changed.size()>=view._source.size():
		# A complete replacement may omit old IDs. A reported deletion,
		# however, is removed below even when every survivor is affected.
		for old in _owners:
			if slice!=null and slice.due("membership"):
				await slice.resume
				if slice.cancelled: return false
			if not view._source.has(old) and not view._support_changed.has(old):
				partial=false
				break
	if view._source.is_empty(): partial=false
	var ids: Array=view._support_changed if partial else view._source.keys()
	_rev=-1
	_renderer=weakref(view)
	stats={"partial":partial,"owners":ids.size(),"faces":0,"uploads":0}
	if not partial:
		# Drain in small units; cancellation leaves _rev invalid, so a later
		# refresh always restarts from a known full rebuild.
		for old in _owners.keys():
			await _remove(old,slice)
			if slice!=null and slice.cancelled: return false
	var cache := {}
	for id in ids:
		if slice!=null and slice.due("owners",0):
			await slice.resume
			if slice.cancelled: return false
		if partial: await _remove(id,slice)
		if slice!=null and slice.cancelled: return false
		if not view._source.has(id): continue
		if not view._parts.has(id) or view._parts[id].is_empty(): return false
		for cell in view._parts[id]:
			var batch=view._parts[id][cell][0]
			var count: int=batch.vertices.size()
			if count==0: continue
			if not cache.has(cell):
				if slice!=null and slice.due("readback",1800):
					await slice.resume
					if slice.cancelled: return false
				if not view._nodes.get(cell,{}).has(0): return false
				var node=view._nodes[cell][0]
				if not is_instance_valid(node) or not node.mesh is ArrayMesh or node.mesh.get_surface_count()!=1: return false
				var arrays=node.mesh.surface_get_arrays(0)
				if slice!=null and slice.due("validate"):
					await slice.resume
					if slice.cancelled: return false
				var verts: PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
				var idx: PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
				if idx!=Roads.Batch.pattern.slice(0,verts.size()*3/2): return false
				var owners: Array=view._blocks[cell].keys()
				owners.sort()
				var offset := 0
				var starts := {}
				for owner in owners:
					starts[owner]=offset
					offset+=view._blocks[cell][owner][0].vertices.size()
				if offset!=verts.size(): return false
				cache[cell]={"verts":verts,"starts":starts}
				stats.uploads+=1
			var at: int=cache[cell].starts[id]
			var actual: PackedVector3Array=cache[cell].verts.slice(at,at+count)
			if actual!=batch.vertices or not await _read(id,actual,batch.colors,slice): return false
	_index_terrain=view.terrain
	_index_height=view._height_revision
	_rev=view.support_revision
	stats.refresh_us=Time.get_ticks_usec()-t
	return true


func current(view) -> bool:
	return _rev>=0 and _renderer!=null and _renderer.get_ref()==view and _ready_view(view) and view.support_revision==_rev \
		and _index_terrain==view.terrain and _index_height==view._height_revision


static func invalid(code: String,detail := {}) -> Dictionary:
	return {"ok":false,"verified":false,"code":code,"detail":detail,
		"zh":"请保留草稿，核对车道限制或刷新道路后重试。","en":"Keep the draft and check lane access or refresh the roads."}


func lane(id: String,number: int,model := "car",a := 0.0,b := 1.0,blocked := {}) -> Dictionary:
	return _lane.call(id,number,model,a,b,blocked,null)


func _lane(id: String,number: int,model: String,a: float,b: float,blocked: Dictionary,slice) -> Dictionary:
	var view=_renderer.get_ref() if _renderer!=null else null
	if not current(view): return invalid("stale_rails")
	if not view._source.has(id) or not _models.has(model) or number<1 or number>6 or not Trace._fraction(a) or not Trace._fraction(b) or b<=a:
		return invalid("invalid_path")
	var rd: Dictionary=view._source[id]
	if not Trace._usable(rd): return invalid("invalid_road")
	var fail := Lane.new(rd).obstruction(number,a,b,"bus" if model=="bus" else "car",blocked)
	if not fail.is_empty(): return invalid(fail.code,fail)
	var reader := Trace.new()
	reader.stats={"segments":0,"samples":0}
	var part: Dictionary=await reader._segment_sliced(rd,{"id":id,"lane":number,"from_t":a,"to_t":b},0,slice)
	if slice!=null and slice.cancelled: return {}
	if part.has("error"): return invalid(part.error.code,part.error)
	return await _scan([part],model,slice)


# A free branch end is not a network port. Follow only the actual directed
# connection, from the source carriageway's start to the branch end, or
# from the branch start to the target carriageway's end for a merge.
# The result concerns access, seams and barriers. Occupancy and full
# clearance remain separate gates even when this sweep succeeds.
func branch(id: String,model := "car",blocked := {}) -> Dictionary:
	return _branch.call(id,model,blocked,null)


func _branch(id: String,model: String,blocked: Dictionary,slice) -> Dictionary:
	var view=_renderer.get_ref() if _renderer!=null else null
	if not current(view): return invalid("stale_rails")
	if not _models.has(model) or not view._source.has(id): return invalid("invalid_path")
	var road: Dictionary=view._source[id]
	if road.get("lanes")!=1 or not Trace._usable(road): return invalid("invalid_road",{"id":id})
	var lanes:={id:Lane.new(road)}
	var path:=[{"id":id,"lane":1,"from_t":0.0,"to_t":1.0}]
	for side in ["source","target"]:
		var host=road.get(side,"")
		if host=="": continue
		if not host is String or not view._source.has(host): return invalid("missing_host",{"id":id,"side":side})
		if lanes.has(host): return invalid("repeated_road",{"id":host})
		var rd: Dictionary=view._source[host]
		if not Trace._usable(rd): return invalid("invalid_road",{"id":host})
		lanes[host]=Lane.new(rd)
		var link: Dictionary=lanes[id].binding(side,lanes)
		if not link.error.is_empty(): return invalid(link.error.code,link.error)
		# Lane zero on an older plan denotes a group. Require a measured
		# mapping for the single branch lane, never the closest lane.
		if link.pairs.size()!=1 or link.pairs[0][1]!=1:
			return invalid("lane_mismatch",{"id":id,"host":host,"side":side})
		var number: int=link.pairs[0][0]
		if side=="source":
			path.push_front({"id":host,"lane":number,"from_t":0.0,"to_t":link.at})
		else:
			path.append({"id":host,"lane":number,"from_t":link.at,"to_t":1.0})
	if path.size()<2: return invalid("unbound_joint",{"id":id})
	var reader:=Trace.new()
	reader._roads=view._source
	reader.stats={"segments":0,"samples":0}
	var parts:=[]
	var joints:=[]
	var length:=0.0
	for step in path:
		if slice!=null and slice.due("binding"):
			await slice.resume
			if slice.cancelled: return {}
		if step.from_t>=step.to_t: return invalid("zero_run",step)
		var err: Dictionary=lanes[step.id].obstruction(step.lane,step.from_t,step.to_t,"bus" if model=="bus" else "car",blocked)
		if not err.is_empty(): return invalid(err.code,err)
		var part: Dictionary=await reader._segment_sliced(view._source[step.id],step,length,slice)
		if slice!=null and slice.cancelled: return {}
		if part.has("error"): return invalid(part.error.code,part.error)
		if not parts.is_empty():
			var joint:=reader._joint(parts.back(),part,lanes)
			if not joint.code.is_empty(): return invalid(joint.code,joint)
			joints.append(joint)
		parts.append(part)
		length=part.end_m
	var result:=await _scan(parts,model,slice)
	if slice!=null and slice.cancelled: return {}
	var first: PackedVector3Array=parts.front().points
	var last: PackedVector3Array=parts.back().points
	result.merge(Trace.classify(first[1]-first[0],last[-1]-last[-2]))
	result.merge({"path":path,"joints":joints,"length":length})
	return result


# Use the caller's bound PassageTrace, never an unverified list of positions.
func movement(reader,key: String,model := "car") -> Dictionary:
	return _movement.call(reader,key,model,null)


func _movement(reader,key: String,model: String,slice) -> Dictionary:
	var view=_renderer.get_ref() if _renderer!=null else null
	if not current(view): return invalid("stale_rails")
	if not _models.has(model) or not reader is Trace: return invalid("invalid_path")
	var trace: Dictionary=await reader.trace_sliced(key,slice)
	if slice!=null and slice.cancelled: return {}
	if not trace.ok: return invalid(trace.error.get("code","invalid_path"),trace.error)
	for part in trace.segments:
		if slice!=null and slice.due("access",0):
			await slice.resume
			if slice.cancelled: return {}
		if view._source.get(part.id)!=reader._roads[part.id]: return invalid("stale_path")
		var err := Lane.new(reader._roads[part.id]).obstruction(part.lane,part.from_t,part.to_t,"bus" if model=="bus" else "car",reader._blocked)
		if not err.is_empty(): return invalid(err.code,err)
	return await _scan(trace.segments,model,slice)


# Clip a triangle in the vehicle frame. A straight translation of an oriented
# box sweeps a longer prism exactly, without sampling away a thin post.
static func clip(poly: Array,axis: int,bound: float,sign_x: float) -> Array:
	if poly.is_empty(): return []
	var out := []
	var a: Vector3=poly[-1]
	var da := (a[axis]-bound)*sign_x
	for b: Vector3 in poly:
		var db := (b[axis]-bound)*sign_x
		if (da<0)!=(db<0): out.append(a.lerp(b,da/(da-db)))
		if db>=0: out.append(b)
		a=b
		da=db
	return out


static func closest(poly: Array) -> Vector3:
	var best := Vector3.INF
	if poly.is_empty(): return best
	var a: Vector3=poly[-1]
	for b: Vector3 in poly:
		if a.x*b.x<0: return a.lerp(b,-a.x/(b.x-a.x))
		if absf(b.x)<absf(best.x): best=b
		a=b
	return best


func _scan(parts: Array,model: String,slice=null) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var body: AABB=_models[model]
	var half := body.size.z*0.5
	var radius := body.size.x*0.5
	var result := {"ok":true,"verified":true,"code":"clear","model":model,"size":body.size,
		"nearest":{},"terminal":{},"issues":[],"spans":0,"tested":0,"layers":0}
	var seen := {}
	var length: float=parts[-1].end_m
	var first: PackedVector3Array=parts[0].points
	var last: PackedVector3Array=parts[-1].points
	var entry := (first[1]-first[0]).normalized()
	var exit := (last[-1]-last[-2]).normalized()
	var view=_renderer.get_ref()
	if parts[0].from_t==0:
		var road_start: PackedVector3Array=view._source[parts[0].id].points
		entry=road_start[1]-road_start[0]
	if parts[-1].to_t==1:
		var road_end: PackedVector3Array=view._source[parts[-1].id].points
		exit=road_end[-1]-road_end[-2]
	entry.y=0
	exit.y=0
	entry=entry.normalized()
	exit=exit.normalized()
	var cursor:=0
	var layers:=0
	var tested:=0
	var nearest:=INF
	for part in parts:
		for i in range(1,part.points.size()):
			if slice!=null and slice.due("sweep",0):
				await slice.resume
				if slice.cancelled: return {}
			var p: Vector3=part.points[i-1]
			var q: Vector3=part.points[i]
			var f := (q-p).normalized()
			var side := f.cross(UP).normalized()
			var basis := Basis(side,side.cross(f),f)
			var inv := basis.transposed()
			var origin := p+UP*LIFT
			var span := p.distance_to(q)
			var base: float=part.start_m+part.meters[i-1]
			var reach := side.abs()*(radius+2.0)+basis.y.abs()*body.size.y+f.abs()*half
			var low := p.min(q)+UP*LIFT-reach
			var high := p.max(q)+UP*LIFT+reach
			var a := _cell(low)
			var b := _cell(high)
			result.spans+=1
			for x in range(a.x,b.x+1):
				for z in range(a.y,b.y+1):
					var cell:=Vector2i(x,z)
					if not _grid.has(cell): continue
					var owners: Dictionary=_grid[cell]
					for owner in owners:
						for face: Array in owners[owner]:
							cursor+=1
							if slice!=null and cursor%8==0 and slice.due("faces"):
								await slice.resume
								if slice.cancelled: return {}
							var hi: Vector3=face[Face.HI]
							var lo: Vector3=face[Face.LO]
							if hi.x<low.x or lo.x>high.x or hi.z<low.z or lo.z>high.z: continue
							if hi.y<low.y or lo.y>high.y:
								layers+=1
								continue
							# Both cell ranges are filled rectangles. Visit the face at
							# their first shared cell, preserving order and layer counts.
							var start_cell: Vector2i=face[Face.FIRST]
							if x!=maxi(a.x,start_cell.x) or z!=maxi(a.y,start_cell.y): continue
							tested+=1
							var quad: PackedVector3Array=face[Face.Q]
							var v0:=inv*(quad[0]-origin)
							var v1:=inv*(quad[1]-origin)
							var v2:=inv*(quad[2]-origin)
							var v3:=inv*(quad[3]-origin)
							var min_v:=v0.min(v1).min(v2).min(v3)
							var max_v:=v0.max(v1).max(v2).max(v3)
							if max_v.z < -half or min_v.z>span+half or max_v.y<0 or min_v.y>body.size.y: continue
							var margin := maxf(min_v.x,-max_v.x)-radius
							if margin>0 and (margin>2 or margin>nearest): continue
							for tri in [[v0,v1,v2],[v0,v2,v3]]:
								var poly := clip(clip(tri,1,0,1),1,body.size.y,-1)
								poly=clip(clip(poly,2,-half,1),2,span+half,-1)
								if poly.is_empty(): continue
								var near := closest(poly)
								var gap := absf(near.x)-radius
								if gap>2 or (gap>0 and gap>=nearest): continue
								var hit := {"id":part.id,"lane":part.lane,"owner":owner,"kind":face[Face.KIND],
									"side":_side(near.x),"gap":gap,"point":origin+basis*near,
									"station":base+clampf(near.z,0,span),"local_m":part.meters[i-1]+clampf(near.z,0,span),
									"t":lerpf(part.t[i-1],part.t[i],clampf(near.z/span,0,1))}
								if gap<nearest:
									nearest=gap
									result.nearest=hit
								if gap>0: continue
								var inside := clip(clip(poly,0,-radius,1),0,radius,-1)
								if inside.is_empty(): continue
								var front := INF
								var rear := -INF
								for pt in inside:
									front=minf(front,pt.z)
									rear=maxf(rear,pt.z)
								var enter := base+maxf(0,front-half)
								var leave := base+minf(span,rear+half)
								var key := [part.id,part.lane,owner,hit.side]
								hit.merge({"enter_m":enter,"leave_m":leave,"face":quad})
								# Physical end planes, not a virtual continuation of a curved chord.
								var bounded := inside
								if parts[0].from_t==0 and base<half+body.size.y:
									bounded=_plane(bounded,inv*(first[0]-origin),inv*entry)
								if parts[-1].to_t==1 and base+span>length-half-body.size.y:
									bounded=_plane(bounded,inv*(last[-1]-origin),inv*(-exit))
								hit.past_end_m=maxf(0,(hit.point-last[-1]).dot(exit)) if parts[-1].to_t==1 and base+span>length-half-body.size.y else 0.0
								hit.before_start_m=maxf(0,(first[0]-hit.point).dot(entry)) if parts[0].from_t==0 and base<half+body.size.y else 0.0
								if bounded.is_empty():
									if result.terminal.is_empty() or gap<result.terminal.gap: result.terminal=hit
								else:
									var witness := closest(bounded)
									hit=hit.duplicate()
									hit.point=origin+basis*witness
									hit.side=_side(witness.x)
									key[3]=hit.side
									hit.past_end_m=0.0
									hit.before_start_m=0.0
									hit.station=base+clampf(witness.z,0,span)
									hit.local_m=hit.station-part.start_m
									hit.t=lerpf(part.t[i-1],part.t[i],clampf(witness.z/span,0,1))
									hit.gap=absf(witness.x)-radius
									if not seen.has(key) or hit.gap<seen[key].gap: seen[key]=hit
	result.layers=layers
	result.tested=tested
	result.issues=seen.values()
	if not result.issues.is_empty():
		result.merge({"ok":false,"code":"rail_intrusion","zh":"护栏占用车道，请沿原车道移动接点再试。","en":"A barrier enters the lane. Move the connection along this lane and retry."},true)
	elif not result.terminal.is_empty():
		result.merge({"ok":false,"code":"terminal_overhang","zh":"车头或车尾越过端面时触栏，请预留停车距离。","en":"The vehicle overhang reaches a barrier beyond the end. Allow stopping room."},true)
	result.elapsed_us=Time.get_ticks_usec()-t0
	if slice!=null: result.elapsed_us=slice.active_us+Time.get_ticks_usec()-slice.started
	return result


static func _side(x: float) -> String:
	return "center" if absf(x)<0.00001 else ("right" if x>0 else "left")


static func _plane(poly: Array,origin: Vector3,normal: Vector3) -> Array:
	if poly.is_empty(): return []
	var out := []
	var a: Vector3=poly[-1]
	var da := (a-origin).dot(normal)
	for b: Vector3 in poly:
		var db := (b-origin).dot(normal)
		if (da<0)!=(db<0): out.append(a.lerp(b,da/(da-db)))
		if db>=0: out.append(b)
		a=b
		da=db
	return out
