extends RefCounted
## Capability query shared by buttons and transaction conversion. Pure data.
const Path = preload("res://core/road_path.gd")
const OPS := ["split","pose","grade","bend","lift","moves","nodes","lanes","kinds","taper","remove"]


static func _blocked(id: String, op: String, hint: String) -> Dictionary:
	return {"ok":false,"code":"controls","id":id,"op":op,"hint":hint,"index":-1}


static func capability(book, id: String, op: String, knot := -1) -> Dictionary:
	if not book.by_id.has(id) or op not in OPS:
		return _blocked(id,op,"请先选择现有道路和可用工具。")
	for s in book.data.extra:
		if s.id==id and s.has("path"):
			if op=="split" and knot>=0:
				return _cut_plan(book,s,knot)
			return _path_tool(s,op)
	if op=="split":
		var r: Dictionary = book.by_id[id]
		if r.role!="custom" or not book.data.edits.get(id,{}).get("taper",{}).is_empty():
			return _blocked(id,op,"仅可切割无渐变的普通自绘路。")
		for s in book.data.extra:
			if s.get("parallel","")==id or (s.id==id and (s.has("fork") or s.has("parallel"))):
				return _blocked(id,op,"请先处理分支或平行跟随关系。")
	return {"ok":true,"mode":"legacy"}


static func _path_tool(s: Dictionary, op: String) -> Dictionary:
	if op in ["lanes","kinds","taper","remove"]:
		return {"ok":true,"mode":"legacy"}
	if op=="split":
		return _blocked(s.id,op,"请选中已有的内部控制点再切割，或从指定车道另接支路。")
	if op=="pose":
		if not s.a.id.is_empty() or not s.b.id.is_empty():
			return _blocked(s.id,op,"此路已锚定，请移动宿主或先解除绑定再整体变换。")
		return {"ok":true,"mode":"controls"}
	if op=="grade":
		if not s.a.id.is_empty() or not s.b.id.is_empty():
			return _blocked(s.id,op,"锚点指定了接入坡度，请先解除绑定再匀坡。")
		for k in s.path.knots:
			if k.has("round"):
				return _blocked(s.id,op,"圆角的标高位于弧中点，请用控制点调整纵坡。")
		return {"ok":true,"mode":"controls"}
	if op in ["nodes","moves"]:
		return _blocked(s.id,op,"旧节点基于采样序号，请改用曲线控制点和切线手柄。")
	return _blocked(s.id,op,"旧工具会改变参数线形，请调整控制点、标高或半径。")


static func _pose(s: Dictionary, pose: Dictionary) -> Dictionary:
	var rot := Basis(Vector3.UP,deg_to_rad(pose.yaw))
	var shift := Vector3(pose.dx,pose.dy,pose.dz)
	for k in s.path.knots:
		var p := rot*Vector3(k.x,k.y,k.z)+shift
		if p.y < -0.00001 or p.y>20000.0 or maxf(absf(p.x),absf(p.z))>20000.0:
			return _blocked(s.id,"pose","移动将超出地图或压低到地面以下，请减小移动距离。")
		k.merge({"x":p.x,"y":maxf(p.y,0.0),"z":p.z},true)
		if k.has("hx"):
			var dir := rot*Vector3(k.hx,0,k.hz)
			k.hx = dir.x
			k.hz = dir.z
	return {"ok":true}


static func _grade(s: Dictionary) -> Dictionary:
	var result := Path.solve(s)
	if not result.ok:
		return _blocked(s.id,"grade","请先修正线形及当前标高。")
	var knots: Array = s.path.knots
	var rise: float = knots[-1].y-knots[0].y
	var grade: float = rise*100.0/result.plan_length
	if absf(grade)>100.0:
		return _blocked(s.id,"grade","坡度超出控制点范围，请减小高差。")
	for i in knots.size():
		knots[i].grade = grade
		if i>0 and i<knots.size()-1:
			knots[i].y = knots[0].y + rise*result.stations[i]/result.plan_length
	return {"ok":true}


## Only the candidate is mutated. Do not silently flatten an old shape
## overlay or bake an unknown legacy offset into sampled points.
static func convert(data: Dictionary, before: Dictionary) -> Dictionary:
	var ids := []
	for s in data.extra:
		if not s.has("path"):
			continue
		var edit: Dictionary = data.edits.get(s.id,{})
		if edit.get("deleted",false):
			continue
		var changed := false
		for op in ["nodes","moves","bend","lift","pose","grade"]:
			if not edit.get(op):
				continue
			var allowed := _path_tool(s,op)
			if not allowed.ok:
				return allowed
			if Path.deformed(before.edits.get(s.id,{})):
				return _blocked(s.id,op,"请先清除或撤销原来叠加的形变。")
			var result := _pose(s,edit.pose) if op=="pose" else _grade(s)
			if not result.ok:
				return result
			changed = true
			edit.erase(op)
		if changed:
			ids.append(s.id)
			var knots: Array = s.path.knots
			for key in ["x","y","z"]:
				s.a[key] = knots[0][key]
				s.b[key] = knots[-1][key]
			if edit.is_empty():
				data.edits.erase(s.id)
	return {"ok":true,"ids":ids}

## A cut is lossless only if the two parameterized halves reproduce every
## original sample and tangent. No fallback to Nodes' baked sample format.
static func _cut_plan(book, s: Dictionary, knot: int) -> Dictionary:
	var original: Array = s.path.knots
	var edit: Dictionary = book.data.edits.get(s.id,{})
	if knot<1 or knot>=original.size()-1 or original[knot].has("round"):
		return _blocked(s.id,"split","请选择内部控制点，圆角交点不能直接切割。")
	if Path.deformed(edit) or not edit.get("taper",{}).is_empty():
		return _blocked(s.id,"split","请先处理叠加形变或渐变车道。")
	if book.data.serial>=10000000 or book.data.extra.size()>=500:
		return _blocked(s.id,"split","道路数量已达上限。")
	for child in book.data.extra:
		if child.get("parallel","")==s.id:
			return _blocked(s.id,"split","请先处理该路的平行跟随关系。")
	var whole: Dictionary = book.solve_saved(s)
	if not whole.ok:
		return _blocked(s.id,"split","请先修正整条线的约束。")
	var cut: int = whole.chain.find(whole.stations[knot])
	if cut<=0 or cut>=whole.points.size()-1 or absf(whole.grades[cut])>100.0:
		return _blocked(s.id,"split","该控制点的切向或坡度无法保留。")
	var joint: Vector3 = whole.points[cut]
	var a := s.duplicate(true)
	var b := s.duplicate(true)
	b.id = "C%d"%int(book.data.serial)
	a.path.knots = a.path.knots.slice(0,knot+1,true)
	b.path.knots = b.path.knots.slice(knot,original.size(),true)
	a.b = {"id":"","lane":0,"t":0.0,"x":joint.x,"y":joint.y,"z":joint.z}
	b.a = a.b.duplicate()
	b.a.id = a.id
	b.a.t = 1.0
	var head: Dictionary = a.path.knots[-1]
	head.grade = whole.grades[cut]
	head.merge({"x":joint.x,"y":joint.y,"z":joint.z},true)
	b.path.knots[0] = {"x":joint.x,"y":joint.y,"z":joint.z}
	if head.via in ["smooth","s"] and not head.has("hx"):
		# Freeze the implicit bisector and its original one-third chord arm.
		var prev: Dictionary = whole.controls[knot-1]
		var length := Vector2(joint.x-prev.x,joint.z-prev.z).length()/3.0
		var dir := Vector2(whole.tangents[cut].x,whole.tangents[cut].z).normalized()*length
		head.hx = dir.x
		head.hz = dir.y
	var probe = book.get_script().new()
	probe.data = book.data
	probe.by_id = book.by_id.duplicate()
	var left: Dictionary = probe.make_custom(a)
	if not probe.apply_edit(left):
		return _blocked(s.id,"split","切点前的约束无法保留，请另选控制点。")
	probe.by_id[a.id] = left
	var right: Dictionary = probe.make_custom(b)
	if right.has("path_error") or not _matches(whole,left,0,cut+1) or not _matches(whole,right,cut,whole.points.size()-cut):
		return _blocked(s.id,"split","切割会改变原有采样、手柄或纵坡，请另选控制点。")
	return {"ok":true,"mode":"controls","head":a,"tail":b,"cut":cut,"last":whole.points.size()-1}


static func _matches(whole: Dictionary, part: Dictionary, start: int, count: int) -> bool:
	if part.points.size()!=count or not part.has("path_tangents"):
		return false
	for i in count:
		if part.points[i].distance_to(whole.points[start+i])>0.0002:
			return false
		if part.path_tangents[i].distance_to(whole.tangents[start+i])>0.00002:
			return false
	return true


static func cut_control(book, id: String, knot: int) -> Dictionary:
	var plan := capability(book,id,"split",knot)
	if not plan.ok:
		return plan
	if plan.mode != "controls":
		return _blocked(id,"split","普通自绘路请按里程切割。")
	var index: int = book.data.extra.find_custom(func(s):return s.id==id)
	var next: String = plan.tail.id
	book.data.extra[index] = plan.head
	book.data.extra.insert(index+1,plan.tail)
	book.data.serial += 1
	if book.data.edits.has(id):
		book.data.edits[next] = book.data.edits[id].duplicate(true)
	# Remap downstream lane bindings by the original sample index.
	for i in range(index+2,book.data.extra.size()):
		var s: Dictionary = book.data.extra[i]
		if s.get("fork","")==id:
			s.fork = next
		for key in ["a","b"]:
			if s[key].id!=id:
				continue
			var pick: Dictionary = s[key].duplicate()
			var position: float = pick.t*plan.last
			if position>plan.cut:
				pick.id = next
				pick.t = (position-plan.cut)/(plan.last-plan.cut)
			else:
				pick.t = position/plan.cut
			s[key] = pick
	var policy: Dictionary = book.data.get("passage",{})
	for port in policy.get("ports",[]):
		if port.exit==id:
			port.exit = next
	for key in ["blocked","mainlines"]:
		if id in policy.get(key,[]) and next not in policy[key]:
			policy[key].append(next)
	return {"ok":true,"id":next,"index":knot}
