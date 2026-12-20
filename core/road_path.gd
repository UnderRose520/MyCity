extends RefCounted
## Editable horizontal alignment. Each knot after the first describes the
## incoming span. XZ is the map plane. Positive angles turn right (+X to +Z).
## All persistent values are ordinary JSON scalars, arrays and dictionaries.

const Tail = preload("res://core/tail_seam.gd")
const Profile = preload("res://core/road_profile.gd")
const Section = preload("res://core/section.gd")
const MIN_SPAN := 0.5
const MAX_KNOTS := 128
const MAX_SAMPLES := 16384
const STEP := 2.5
const MODES := ["line", "smooth", "s", "arc"]
const HINT := {
	"tail_width":"续画须保持末端原车道数和宽度。",
	"tail_end":"请选择未连接的自绘路末端，终点留空。",
	"tail_used":"此末端已连接，请从下一段自由末端续画。",
	"lane":"请先恢复末端车道通行。",
	"joint_gap":"请核对续画接缝。",
	"undefined_heading":"末端方向不明确，请拉开控制点。",
	"wrong_direction":"请顺行延长道路。",
	"lateral_gap":"请核对车道横向接缝。",
	"level_gap":"请核对末端高差。",
	"controls":"请通过控制点改线，保持末端断面。",
	"incomplete":"请再点一个位置。",
	"invalid":"控制数据格式或数值范围有误。",
	"limit":"这条路太长或控制点过多，请分段绘制。",
	"short":"相邻点至少相距 0.5 米，请拉开两点。",
	"reverse":"行驶方向折返，请移开控制点或用圆弧调头。",
	"handle":"手柄过长或接近折返，请缩短或转动手柄。",
	"fixed":"该点受锚点、直线或圆弧约束，请先解除约束。",
	"heading":"请拖出圆弧的起始方向，或先选择车道。",
	"radius":"圆弧半径需在 1 到 5000 米之间，转角绝对值需在 1 到 359 度之间。",
	"corner":"圆角需要两条相邻直线，请减小半径或拉长直线。",
	"anchor":"找不到前置道路，或车道在此处不可通行。",
	"join":"方向与固定线段不符，请在接入处加一段平滑线。",
	"below_ground":"纵坡会穿过地面，请抬高控制点或减小坡度。",
	"grade_limit":"超过设定纵坡，请降低高差或增加长度。",
	"offset":"平行距离会造成内侧翻折，请减小间距。",
	"conflict":"道路已变化或叠加了变形，请重新选路或先撤销变形。",
	"parallel":"请先选一条现有道路，再设置非零的平行间距。"
}

var _knots: Array
var _pos := PackedVector2Array()
var _fixed := {}  # Exact directions imposed by an anchor, arc, line or handle.
var _out := {
	"ok":false, "code":"", "hint":"", "index":-1, "controls":[],
	"points":PackedVector3Array(), "tangents":PackedVector3Array(),
	"chain":PackedFloat64Array(), "stations":PackedFloat64Array([0.0]),
	"arcs":[], "warnings":[], "min_radius":0.0
}


static func error(code: String, index := -1) -> Dictionary:
	return {"ok":false, "code":code, "hint":HINT[code], "index":index}


## Match Guard.encode before sampling a new input. Loading and rebuilding
## existing curves must never rewrite their controls. The final cache check
## still rejects a curve if the bounded conversion has not converged.
static func stable_parameter(value: float) -> float:
	var current := value
	for _i in 4:
		var decoded = JSON.parse_string(JSON.stringify(current,"",true,true))
		if not (decoded is float or decoded is int) or not is_finite(decoded):
			return value
		var parsed := float(decoded)
		if parsed == current:
			break
		current = parsed
	return current


static func stable_station(value: float) -> float:
	return stable_parameter(value)


static func number(n, low: float, high: float) -> bool:
	return (n is float or n is int) and is_finite(n) and n >= low and n <= high


static func valid(shape) -> bool:
	if not shape is Dictionary or shape.get("v") != 1 or not shape.get("knots") is Array:
		return false
	if not number(shape.get("grade_limit",0), 0, 100) or shape.knots.size() < 2 or shape.knots.size() > MAX_KNOTS:
		return false
	var i := 0
	for k in shape.knots:
		if not k is Dictionary or not number(k.get("x"),-20000,20000) or not number(k.get("z"),-20000,20000):
			return false
		if not number(k.get("y"),0,20000) or not number(k.get("grade",0),-100,100):
			return false
		if k.has("hx") or k.has("hz"):
			if not number(k.get("hx"),-10000,10000) or not number(k.get("hz"),-10000,10000):
				return false
			if Vector2(k.hx,k.hz).length() < 0.05:
				return false
		if i > 0 and k.get("via") not in MODES:
			return false
		if i == 0 and k.has("via"):
			return false
		if k.has("round") and (i == 0 or i == shape.knots.size()-1 or not number(k.round,1,5000)):
			return false
		if k.has("run") and (k.get("via") != "line" or not number(k.run,MIN_SPAN,60000)):
			return false
		if k.get("via") == "arc":
			if not number(k.get("radius"),1,5000) or not number(k.get("turn"),-359,359) or absf(k.turn) < 1.0:
				return false
		if k.get("via") == "s" and (not number(k.get("sway"),-5000,5000) or absf(k.sway) < 0.1):
			return false
		i += 1
	return true


static func valid_spec(s: Dictionary) -> bool:
	if not s.has("path"):
		return true
	if not valid(s.path) or s.has("samples") or s.has("fork") or s.has("parallel"):
		return false
	for key in ["a","b"]:
		var e = s.get(key)
		if not e is Dictionary or not e.get("id") is String or not number(e.get("t"),0,1):
			return false
		if not number(e.get("lane"),0,6) or int(e.lane) != e.lane:
			return false
	return number(s.get("lanes"),1,6) and int(s.lanes) == s.lanes


static func deformed(edit: Dictionary) -> bool:
	for key in ["pose","moves","nodes","grade","bend","lift","deleted"]:
		if edit.get(key):
			return true
	return false


static func solve(spec: Dictionary, book = null) -> Dictionary:
	return _solve(spec,book,null)


static func _solve(spec: Dictionary, book, tails: Tail.Occupancy) -> Dictionary:
	if not spec.has("path") or not valid_spec(spec):
		return error("invalid")
	return new()._build(spec, book, tails)


func _fail(code: String, i: int) -> Dictionary:
	_out.merge(error(code, i), true)
	return _out


func _bind(s: Dictionary, i: int, book) -> String:
	if s.id.is_empty():
		return ""
	if book == null or not book.by_id.has(s.id):
		return "anchor"
	var parent: Dictionary = book.by_id[s.id]
	var lane := int(s.lane)
	var station: float = s.t * (parent.points.size()-1)
	var width := lerpf(Section.count_at(parent,floori(station)), Section.count_at(parent,ceili(station)), station-floorf(station))
	if lane > 0 and (lane > width+0.0001 or not Section.drivable(parent,lane)):
		_out.warnings.append("anchor")
		_out.anchor_index = i
	var a: Dictionary = book.anchor(s)
	var dir := Vector2(a.d.x,a.d.z)
	if dir.length() < 0.01:
		return "anchor"
	_pos[i] = Vector2(a.p.x,a.p.z)
	_knots[i].y = a.p.y
	_knots[i].grade = a.d.y/dir.length()*100.0
	_fixed[i] = dir.normalized()
	return ""


func _build(spec: Dictionary, book, tails: Tail.Occupancy) -> Dictionary:
	_knots = spec.path.knots.duplicate(true)
	_out.controls = _knots
	var last := _knots.size()-1
	for k in _knots:
		_pos.append(Vector2(k.x,k.z))
	for i in [0,last]:
		var failure := _bind(spec.a if i == 0 else spec.b, i, book)
		if failure != "":
			return _fail(failure,i)
	for i in _knots.size():
		var k: Dictionary = _knots[i]
		if k.has("hx"):
			if _fixed.has(i):
				return _fail("fixed",i)
			_fixed[i] = Vector2(k.hx,k.hz).normalized()
		if i == 0:
			continue
		if k.has("run"):
			if i == last and not spec.b.id.is_empty():
				return _fail("fixed",i)
			if not _fixed.has(i-1):
				if i == 1:
					return _fail("heading",i)
				_fixed[i-1] = _pos[i-2].direction_to(_pos[i-1])
			_pos[i] = _pos[i-1] + _fixed[i-1]*k.run
		if k.via == "arc":
			var code := _resolve_arc(i, i == last and not spec.b.id.is_empty())
			if code != "":
				return _fail(code,i)
		elif _pos[i].distance_to(_pos[i-1]) < MIN_SPAN:
			return _fail("short",i)
		if maxf(absf(_pos[i].x),absf(_pos[i].y)) > 20000.0:
			return _fail("invalid",i)
	for i in _knots.size():
		_knots[i].x = _pos[i].x
		_knots[i].z = _pos[i].y
		var code := _junction(i)
		if code != "":
			return _fail(code,i)
	var cursor := _pos[0]
	for i in range(1,last+1):
		var k: Dictionary = _knots[i]
		var code := ""
		match k.via:
			"arc":
				code = _arc(i, cursor, _fixed[i-1], k.radius, deg_to_rad(k.turn))
			"line":
				code = _line(i,cursor)
			_:
				code = _curve(i)
		if code != "":
			return _fail(code,i)
		cursor = _flat(_out.points[-1])
		if not k.has("round"):
			_out.stations.append(_out.chain[-1])
	_out.plan_length = _out.chain[-1]
	if "sharp" in _out.warnings:
		_out.min_radius = 0.0
	for i in range(1,_out.points.size()):
		if _out.points[i].distance_squared_to(_out.points[i-1]) < 0.000001:
			return _fail("short",-1)
	var issue := Profile.apply(_out, _knots, spec.path.get("grade_limit",0.0))
	if issue != "":
		return _fail(issue,-1)
	if spec.a.has("tail_v"):
		if _out.chain.size()<3 or _out.chain[1]>=_out.stations[1]:
			return _fail("short",1)
		var first_sample:Vector3=_out.points[1]
		var seam:=Tail._solve(book,spec,_out.points,tails)
		if not seam.ok:
			_out.merge(seam,true)
			return _fail(seam.code,0)
		if _out.max_grade>Tail.LIMIT:return _fail("grade_limit",0)
		seam.first_adjustment=_out.points[1]-first_sample
		_out.tail=seam
		_out.max_grade=maxf(_out.max_grade,seam.peak)
		_out.length=0.0
		for i in range(1,_out.points.size()):
			_out.length+=_out.points[i].distance_to(_out.points[i-1])
	_out.ok = true
	return _out


static func _flat(p: Vector3) -> Vector2:
	return Vector2(p.x,p.z)


static func _right(d: Vector2) -> Vector2:
	return Vector2(-d.y,d.x)


func _resolve_arc(i: int, bound: bool) -> String:
	var k: Dictionary = _knots[i]
	if not _fixed.has(i-1):
		if i == 1:
			return "heading"
		_fixed[i-1] = _pos[i-2].direction_to(_pos[i-1])
	var dir: Vector2 = _fixed[i-1]
	var end := dir.rotated(deg_to_rad(k.turn))
	var p: Vector2 = _pos[i-1] + (_right(dir)-_right(end)) * (signf(k.turn)*k.radius)
	if bound and p.distance_to(_pos[i]) > 0.001:
		return "join"
	if _fixed.has(i) and end.dot(_fixed[i]) < 0.999999:
		return "join"
	if not bound:
		_pos[i] = p
	_fixed[i] = end
	return "" if absf(deg_to_rad(k.turn)*k.radius) >= MIN_SPAN else "short"


func _junction(i: int) -> String:
	var before: bool = i > 0 and _knots[i].via == "line"
	var after: bool = i+1 < _knots.size() and _knots[i+1].via == "line"
	var a := _pos[i-1].direction_to(_pos[i]) if i else Vector2.ZERO
	var b := _pos[i].direction_to(_pos[i+1]) if i+1 < _knots.size() else Vector2.ZERO
	if a.dot(b) < -0.995 and _knots[i].get("via") != "arc" and _knots[i+1].via != "arc":
		return "reverse"
	if _knots[i].has("round"):
		if not before or not after or absf(a.cross(b)) < 0.001 or _fixed.has(i):
			return "corner"
	if _fixed.has(i):
		if (before and a.dot(_fixed[i]) < 0.999999) or (after and b.dot(_fixed[i]) < 0.999999):
			return "join"
	elif before and after:
		if not _knots[i].has("round") and a.dot(b) < 0.99999:
			_out.warnings.append("sharp")
			_out.min_radius = 0.0
	else:
		_fixed[i] = a if before else (b if after else (a+b).normalized())
	return ""


func _point(p: Vector2, d: Vector2, ds: float) -> void:
	_out.points.append(Vector3(p.x,0,p.y))
	_out.tangents.append(Vector3(d.x,0,d.y))
	var s: float = _out.chain[-1] if not _out.chain.is_empty() else 0.0
	_out.chain.append(s+ds)


func _radius(r: float) -> void:
	if r > 0.0 and (_out.min_radius == 0.0 or r < _out.min_radius):
		_out.min_radius = r


func _arc(i: int, p: Vector2, dir: Vector2, radius: float, turn: float) -> String:
	var length := radius*absf(turn)
	var n := maxi(ceili(length/STEP),ceili(absf(turn)/deg_to_rad(4.0)))
	n = maxi(2,n)
	if _out.points.size()+n+1 > MAX_SAMPLES:
		return "limit"
	var center := p + _right(dir)*radius*signf(turn)
	if _out.points.is_empty():
		_point(p,dir,0.0)
	_out.arcs.append({"index":i,"center":center,"radius":radius,"turn":rad_to_deg(turn),
			"first":_out.points.size()-1,"last":_out.points.size()-1+n,"length":length})
	_radius(radius)
	for j in range(1,n+1):
		var tangent := dir.rotated(turn*j/n)
		var q := center - _right(tangent)*radius*signf(turn)
		if j == n and _knots[i].via == "arc":
			q = _pos[i]
		_point(q,tangent,length/n)
	return ""


func _line(i: int, cursor: Vector2) -> String:
	var dir := _pos[i-1].direction_to(_pos[i])
	var stop := _pos[i]
	var turn := 0.0
	var k: Dictionary = _knots[i]
	if k.has("round"):
		turn = dir.angle_to(stop.direction_to(_pos[i+1]))
		stop -= dir * (k.round*tan(absf(turn)*0.5))
	var dist := (stop-cursor).dot(dir)
	if dist < -0.001:
		return "corner"
	if _out.points.is_empty():
		_point(cursor,dir,0.0)
	if dist > 0.001:
		var n := maxi(1 if dist < MIN_SPAN else 2,ceili(dist/STEP))
		if _out.points.size()+n > MAX_SAMPLES:
			return "limit"
		for j in range(1,n+1):
			_point(cursor.lerp(stop,float(j)/n),dir,dist/n)
	if k.has("round"):
		_out.stations.append(_out.chain[-1]+absf(turn)*k.round*0.5)
		return _arc(i,stop,dir,k.round,turn)
	return ""


func _arm(i: int, distance: float) -> float:
	var k: Dictionary = _knots[i]
	return Vector2(k.hx,k.hz).length() if k.has("hx") else distance/3.0


func _curve(i: int) -> String:
	var p := _pos[i-1]
	var q := _pos[i]
	var axis := p.direction_to(q)
	var dist := p.distance_to(q)
	var da: Vector2 = _fixed[i-1]
	var db: Vector2 = _fixed[i]
	if minf(da.dot(axis),db.dot(axis)) < -0.985:
		return "reverse"
	var a := _arm(i-1,dist)
	var b := _arm(i,dist)
	if maxf(a,b) > dist*1.5:
		return "handle"
	var c := p+da*a
	var d := q-db*b
	var sway: float = _knots[i].get("sway",0.0) if _knots[i].via == "s" else 0.0
	if absf(sway) > dist*0.75:
		return "handle"
	var shift := _right(axis)*sway
	# Densify the cubic to build an inverse arc-length table. Re-evaluate
	# analytically at the selected parameters, including both exact endpoints.
	var count := maxi(32,ceili((a+b+c.distance_to(d)+4.0*absf(sway))*2.0))
	if count > MAX_SAMPLES*8:
		return "limit"
	var chain := PackedFloat64Array([0.0])
	var prev := p
	var dir := da
	for j in range(1,count+1):
		var u := float(j)/count
		var point := _at(p,c,d,q,shift,u)
		var tangent := _velocity(p,c,d,q,shift,u)
		if tangent.length() < dist*0.005 or tangent.normalized().dot(dir) < 0.5:
			return "handle"
		dir = tangent.normalized()
		chain.append(chain[-1]+point.distance_to(prev))
		prev = point
	var n := maxi(6,ceili(chain[-1]/STEP))
	if _out.points.size()+n+1 > MAX_SAMPLES:
		return "limit"
	if _out.points.is_empty():
		_point(p,da,0.0)
	var h := 1
	prev = p
	dir = da
	for j in range(1,n+1):
		var s := chain[-1]*j/n
		while h < count and chain[h] < s:
			h += 1
		if chain[h] <= chain[h-1]:
			return "short"
		var u := (h-1+inverse_lerp(chain[h-1],chain[h],s))/count if j < n else 1.0
		var point := _at(p,c,d,q,shift,u) if j < n else q
		var tangent := _velocity(p,c,d,q,shift,u).normalized() if j < n else db
		var chord := prev.direction_to(point)
		if minf(chord.dot(dir),chord.dot(tangent)) < 0.55:
			return "handle"
		var angle := absf(dir.angle_to(tangent))
		if angle > 0.00001:
			_radius(chain[-1]/n/angle)
		_point(point,tangent,chain[-1]/n)
		prev = point
		dir = tangent
	return ""


# 25 sqrt(5) u²(1-u)² (1-2u) gives unit lobes and zero endpoint derivatives.
static func _at(p: Vector2, c: Vector2, d: Vector2, q: Vector2, shift: Vector2, u: float) -> Vector2:
	var v := u*(1.0-u)
	return p.bezier_interpolate(c,d,q,u)+shift*(25.0*sqrt(5.0)*v*v*(1.0-2.0*u))


static func _velocity(p: Vector2, c: Vector2, d: Vector2, q: Vector2, shift: Vector2, u: float) -> Vector2:
	var v := u*(1.0-u)
	return p.bezier_derivative(c,d,q,u)+shift*(50.0*sqrt(5.0)*v*(1.0-5.0*v))
