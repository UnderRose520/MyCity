extends RefCounted
const Lang = preload("res://core/i18n.gd")
## Parametric right-hand interchanges. Work in an orthogonal XZ frame first,
## shear to the crossing angle while preserving the normal width of both roads,
## then fit elevations by accumulated horizontal chainage.

const KEYS := ["W", "N", "E", "S"]
const WORD := ["西", "北", "东", "南"]
const SPACING := 3.0
const LANE := 3.6

var axis := Transform2D.IDENTITY
var height := 9.0
var count := 3
var median := 7.4
var edge := 11.0
var unit := 1.0
var output := []

static func generate(kind:String, params:Dictionary) -> Array:
	if kind == "empty":
		return []
	var plan := new()
	plan.height = clampf(params.get("height",9.0),7.0,14.0)
	plan.count = clampi(params.get("lanes",3),2,5)
	plan.median = plan.count * LANE * 0.5 + 2.0
	plan.edge = plan.median + (plan.count-1)*LANE*0.5
	plan.unit = clampf(params.get("scale",1.0),0.7,1.6)
	var skew := deg_to_rad(clampf(params.get("angle",90.0),60,120))
	var turn := deg_to_rad(params.get("rotation",0.0))
	plan.axis = Transform2D(Vector2.RIGHT.rotated(turn), Vector2.RIGHT.rotated(turn+skew), Vector2.ZERO).scaled(Vector2.ONE/sin(skew))
	plan._build(kind)
	return plan.output

func _build(kind:String) -> void:
	var outside := 246.0 * unit + edge * 2.0
	match kind:
		"stack": outside = 456.0 * unit + edge
		"turbine": outside = 504.0 * unit + edge
		"panlong": outside = 548.0 * unit + edge
		"trumpet": outside = 280.0 * unit + edge * 2.0
		"cross": outside = 160.0 * unit
	var limit := outside + (162.0 if kind=="panlong" else 52.0)*unit
	for i in 4:
		if kind == "trumpet" and i%2 == 1:
			continue
		var p := Vector2(-limit,median)
		var q := Vector2(limit,median)
		_add(i, (i+2)%4, "main", count, _line(p,q), i, "主线")
	if kind == "cross": return
	if kind == "trumpet":
		_trumpet(outside, limit)
		return
	for i in 4:
		_add(i,(i+3)%4,"ramp",1,_corner(outside, edge, edge, 0.353 if kind=="clover" else 0.44),i,"右转")
		match kind:
			"clover":
				_add(i,(i+1)%4,"loop",1,_loop(49.0*unit,edge,edge),i,"环道")
			"stack","turbine":
				var fan := kind == "turbine"
				_add(i,(i+1)%4,"ramp",1,_flyover(outside-78.0*unit,fan),i,
					"涡轮" if fan else "飞跨",height+(7.2 if i%2==0 else 14.4),"fan" if fan else "direct")
			"panlong":
				_add(i,(i+1)%4,"ramp",2 if i%2==0 else 1,_flyover(outside-108.0*unit,false),i,
					"盘龙飞跨",height+(7.2 if i%2==0 else 14.4),"direct")
	if kind == "panlong":
		# 5th-tier wide outer elevated express arcs (zero ground crossings).
		for i in [0, 2]:
			_add(i,(i+3)%4,"ramp",1,_corner(outside+110.0*unit,edge,edge,0.36),i,"五层外环",height+21.6,"simple","_5F")

func _trumpet(outside:float, limit:float) -> void:
	# One inbound and one outbound stem, each feeding two ramps.
	var side := 5.0
	var fork := outside - 82.0*unit
	var radius := 49.0*unit
	_add(3,-1,"main",1,_line(Vector2(-limit,side),Vector2(-fork,side)),3,"南进口")
	_add(-1,3,"main",1,_line(Vector2(-radius-edge,side),Vector2(limit,side)),1,"南出口")
	_add(0,3,"ramp",1,_corner(outside, edge, side,0.42),0,"右转")
	_add(3,2,"ramp",1,_corner(outside, side, edge,0.42),3,"右转")
	_add(2,3,"loop",1,_loop(radius,edge,side),2,"环道")
	var a := Vector2(-fork,side)
	var b := Vector2(edge,-fork)
	var centre := Vector2(edge+radius,-side-radius)
	var trace := PackedVector2Array([a])
	for j in 81:
		trace.append(centre+Vector2.DOWN.rotated(-0.5*PI*j/80.0)*(radius+2.0*side))
	var shoulder := trace[-1]
	trace.append_array(_cubic(shoulder,shoulder-Vector2(0.0,82.0*unit),b+Vector2(0.0,72.0*unit),b).slice(1))
	_add(3,0,"ramp",1,trace,3,"左转",-1.0,"return")

func _line(a:Vector2,b:Vector2) -> PackedVector2Array:
	return PackedVector2Array([a,b])

# Turn to the right. Local traffic always enters from the west. Local positive
# offsets lie to the driver's right, including at the far end of a ramp.
func _corner(run:float, departure:float, arrival:float, handle:float) -> PackedVector2Array:
	var a := Vector2(-run,departure)
	var b := Vector2(-arrival,run)
	return _cubic(a,a+Vector2((run-arrival)*handle,0.0),b-Vector2(0.0,(run-departure)*handle),b)

func _loop(radius:float, departure:float, arrival:float) -> PackedVector2Array:
	var result := PackedVector2Array()
	var centre := Vector2(arrival+radius,departure+radius)
	for i in 161:
		result.append(centre+Vector2.UP.rotated(1.5*PI*i/160.0)*radius)
	return result

# Sweep across both mainlines on a diagonal (stack), or make a wide outer
# arc then return to the receiving carriageway (turbine).
func _flyover(run:float, fan:bool) -> PackedVector2Array:
	var a := Vector2(-run,edge)
	var mid := Vector2.ONE * (edge+104.0*unit if fan else -12.0*unit)
	var side := Vector2(-132.0*unit,edge+unit*(77.0 if fan else 33.0))
	var arm := Vector2(74.0*unit,0.0)
	var diag := Vector2(1.0,-1.0) * (84.0*unit if fan else 54.0*unit)
	var path := _cubic(a,a+Vector2((run+side.x)*(0.39 if fan else 0.29),0),side-arm,side)
	var inner := _cubic(side,side+arm,mid-diag,mid)
	path.append_array(inner.slice(1))
	for i in range(path.size()-2,-1,-1):
		path.append(Vector2(path[i].y,path[i].x))
	return path

func _add(src:int, dst:int, role:String, lanes:int, path:PackedVector2Array, quadrant:int,
		title:String, top:float = -1.0, curve:String = "simple", id_suffix:String = "") -> void:
	var from_id:String = KEYS[src] if src>=0 else ""
	var to_id:String = KEYS[dst] if dst>=0 else ""
	var code := from_id + "_" + to_id + id_suffix
	var label := Lang.tr_text(title)
	if src>=0 and dst>=0:
		label = "%s → %s  %s"%[Lang.tr_text(WORD[src]),Lang.tr_text(WORD[dst]),label]
	var flat := PackedVector3Array()
	for p in path:
		var v := axis * p.rotated(PI*0.5*quadrant)
		flat.append(Vector3(v.x,0.0,v.y))
	var pts := _sample(flat)
	var a := height if (src if src>=0 else dst)%2 != 0 else 0.0
	var b := height if (dst if dst>=0 else src)%2 != 0 else 0.0
	if curve=="fan":
		_turbine_profile(pts,src)
	elif curve=="return":
		for j in pts.size():
			var f := float(j)/(pts.size()-1)
			pts[j].y = height*(1.0-_ease_grade(clampf((f-0.53)/0.37,0,1)))
	else:
		_profile(pts,a,b,top,role)
	output.append({"id":code,"name":label,"role":role,"lanes":lanes,"points":pts,"from":from_id,"to":to_id})

# In a turbine, each ramp passes the other three and the two main axes.
# Establish stations in the unsheared frame so skew cannot move a crossing
# onto a different vertical transition. Two opposite arms climb to the top,
# the other pair cross between mainlines then drop to ground level.
func _turbine_profile(pts:PackedVector3Array,src:int) -> void:
	var original := axis.affine_inverse()
	var chain := PackedFloat64Array([0.0])
	var last := original*Vector2(pts[0].x,pts[0].z)
	for j in range(1,pts.size()):
		var q := original*Vector2(pts[j].x,pts[j].z)
		chain.append(chain[-1]+q.distance_to(last))
		last=q
	for j in pts.size():
		var f := chain[j]/chain[-1]
		if src%2==0:
			pts[j].y = (height+6.65)*_ease_grade(clampf((f-0.05)/0.20,0,1))-6.65*_ease_grade(clampf((f-0.620)/0.073,0,1))
		else:
			var more := (height-7.0)*0.0038
			pts[j].y = height*(1.0-_ease_grade(clampf((f-0.410+more)/(0.112+more*2.0),0,1)))

static func _profile(pts:PackedVector3Array,a:float,b:float,top:float,role:String) -> void:
	var length := 0.0
	for i in range(1,pts.size()):
		length += pts[i-1].distance_to(pts[i])
	var buffer := minf(length*0.16,31.0 if role=="loop" else 52.0)
	# On long, skewed entries let the turning lane clear the shoulder before
	# the bridge starts to rise. The ramp starts on the outside lane centre;
	# both shoulders and both half lanes occupy 5.6 m together.
	if top>0.0:
		for side in [1,-1]:
			var entry := 0 if side==1 else pts.size()-1
			var lateral := (pts[entry+side]-pts[entry]).cross(Vector3.UP).normalized()
			for i in range(1,pts.size()/3):
				if absf(lateral.dot(pts[entry+i*side]-pts[entry]))>5.6:
					buffer = maxf(buffer,length*i/(pts.size()-1)-10.0)
					break
	for i in pts.size():
		var t := float(i)/(pts.size()-1)
		var h := a
		if top>0.0:
			var distance := (t if t < 0.5 else 1.0-t)*length
			var u := clampf((distance-buffer)/(length*0.435-buffer),0,1)
			h = lerpf(a if t < 0.5 else b, top,_ease_grade(u))
		elif a != b:
			h = lerpf(a,b,_ease_grade(clampf((length*t-buffer)/(length-2*buffer),0,1)))
		pts[i].y = h

# A constant central grade with parabolic end curves, continuous in slope.
static func _ease_grade(t:float) -> float:
	const ROUNDING := 0.14
	var q := minf(t,1.0-t)
	var v := (q*q/(2.0*ROUNDING) if q<ROUNDING else q-ROUNDING*0.5)/(1.0-ROUNDING)
	return v if t<=0.5 else 1.0-v

static func _cubic(a:Vector2,c:Vector2,d:Vector2,b:Vector2) -> PackedVector2Array:
	var data := PackedVector2Array()
	var n := maxi(36,ceili((a.distance_to(c)+c.distance_to(d)+d.distance_to(b))/1.5))
	for i in n+1:
		data.append(a.bezier_interpolate(c,d,b,float(i)/n))
	return data

# Arc-length sampling keeps the editor's normalised handle positions stable.
static func _sample(raw:PackedVector3Array) -> PackedVector3Array:
	var chain := PackedFloat64Array([0.0])
	for i in range(1,raw.size()):
		chain.append(chain[-1]+raw[i].distance_to(raw[i-1]))
	var out := PackedVector3Array([raw[0]])
	var n := maxi(2,ceili(chain[-1]/SPACING))
	var k := 1
	for i in range(1,n):
		var d := chain[-1]*i/n
		while k < chain.size()-1 and d>chain[k]: k+=1
		var w := (d-chain[k-1])/maxf(0.00001,chain[k]-chain[k-1])
		out.append(raw[k-1].lerp(raw[k],w))
	out.append(raw[-1])
	return out

static func connect_points(a:Vector3,b:Vector3,dir_a:Vector3,dir_b:Vector3,bend:float,lift:float) -> PackedVector3Array:
	var delta := b-a
	var flat := Vector3(delta.x,0,delta.z)
	var distance := flat.length()
	if distance < 0.05: return PackedVector3Array([a,b])
	var normal := flat.cross(Vector3.UP).normalized()
	var da := Vector3(dir_a.x,0,dir_a.z).normalized()
	var db := Vector3(dir_b.x,0,dir_b.z).normalized()
	if da.is_zero_approx(): da = flat.normalized()
	if db.is_zero_approx(): db = flat.normalized()
	var arm := distance * clampf(0.35+0.14*(1-da.dot(db)),0.33,0.64)
	# Opposing tangents on the extension of a single line form a cusp. Give
	# the return a lateral radius even when the handle is centred.
	if absf(da.dot(normal))+absf(db.dot(normal)) < 0.05 and minf(da.dot(flat),db.dot(flat)) < 0.0 and absf(bend)<0.01:
		bend = maxf(15.0,0.35*distance)
	var num := maxi(48,ceili((distance+absf(bend)*2.0+absf(lift)*2.0)/1.4))
	var raw := PackedVector3Array()
	for i in num+1:
		var t := float(i)/num
		var w := 16.0*t*t*(1.0-t)*(1.0-t)
		var p := a.bezier_interpolate(a+da*arm,b-db*arm,b,t)
		p += normal*bend*w
		p.y = 0.0
		raw.append(p)
	var pts := _sample(raw)
	# Allocate height by distance, not Bezier t. In particular a tight bend
	# should not produce a grade spike when its parameter speed falls.
	var departure := _departure_buffer(pts,da,1,flat)
	var arrival := _departure_buffer(pts,db,-1,flat)
	for i in pts.size():
		var t := float(i)/(pts.size()-1)
		var u := clampf((t-departure)/(1.0-departure-arrival),0.0,1.0)
		var w := 16.0*u*u*(1.0-u)*(1.0-u)
		pts[i].y = maxf(0.0,lerpf(a.y,b.y,_ease_grade(u))+lift*w)
	pts[0] = a
	pts[-1] = b
	return pts

static func _departure_buffer(pts:PackedVector3Array,dir:Vector3,step:int,chord:Vector3) -> float:
	if dir.dot(chord.normalized())>0.9999: return 0.0
	var end := 0 if step==1 else pts.size()-1
	var side := dir.cross(Vector3.UP)
	var n := pts.size()-1
	for i in range(1,ceili(n*0.19)):
		if absf(side.dot(pts[end+i*step]-pts[end]))>=5.6:
			return float(i)/n
	return 0.19
