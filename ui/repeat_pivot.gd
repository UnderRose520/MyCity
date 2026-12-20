extends RefCounted
## A ground-plane guide only. No endpoint edits, lane decisions or verification.
## A parallel copy keeps the base sample order (reversed for opposing traffic).
const Snap=preload("res://core/repeat_snap.gd")
const PAIR_BUDGET=16384

static func _axis(book,host:String,other:String)->PackedVector2Array:
	var line:PackedVector3Array=book.by_id[host].points
	var partner:PackedVector3Array
	var reverse=false
	for spec in book.data.extra:
		if not spec.has("parallel"):continue
		if host!=spec.parallel and host!=spec.id:continue
		var id=spec.parallel if host==spec.id else spec.id
		if not book.by_id.has(id):continue
		# Multiple reference axes, or two sides of the very same pair.
		if id==other or not partner.is_empty():return PackedVector2Array()
		partner=book.by_id[id].points
		if partner.size()!=line.size():return PackedVector2Array()
		reverse=spec.get("reverse",true)
	if partner.is_empty() and book.by_id[host].get("role")=="main":
		var mate:String={"W_E":"E_W","E_W":"W_E","N_S":"S_N","S_N":"N_S"}.get(host,"")
		if mate!="" and mate!=other and book.by_id.has(mate):
			partner=book.by_id[mate].points
			if partner.size()!=line.size():partner=PackedVector3Array()
			reverse=true
	var axis=PackedVector2Array()
	for i in line.size():
		var p=line[i]
		if not partner.is_empty():p=p.lerp(partner[-1-i if reverse else i],0.5)
		axis.append(Snap.flat(p))
	return axis

static func crossing(book,road:Dictionary)->Dictionary:
	var a=road.get("source","")
	var b=road.get("target","")
	if a==b or not book.by_id.has(a) or not book.by_id.has(b):return {}
	var u=_axis(book,a,b)
	var v=_axis(book,b,a)
	if u.size()<2 or v.size()<2:return {}
	# Narrow each span against the opposite bounds first. If either path is
	# very dense, decline the optional hint instead of blocking the editor.
	var bounds=Rect2(v[0],Vector2.ZERO)
	for p in v:bounds=bounds.expand(p)
	var remaining=PAIR_BUDGET
	var result={}
	for i in range(1,u.size()):
		var span=Rect2(u[i-1],Vector2.ZERO).expand(u[i])
		if not bounds.intersects(span,true):continue
		remaining-=v.size()-1
		if remaining<0:return {}
		var ray=u[i]-u[i-1]
		for j in range(1,v.size()):
			var other=v[j]-v[j-1]
			var det=ray.cross(other)
			if is_zero_approx(det):continue
			var d=v[j-1]-u[i-1]
			var t=d.cross(other)/det
			var k=d.cross(ray)/det
			if t<0 or t>1 or k<0 or k>1:continue
			var p=u[i-1]+t*ray
			var pos=Vector3(p.x,0,p.y)
			if not result.is_empty() and not pos.is_equal_approx(result.pos):return {}
			result={"pos":pos,"axes":[ray.normalized(),other.normalized()]}
	return result
