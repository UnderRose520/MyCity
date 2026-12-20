extends RefCounted

const KINDS={"normal":"普通","bus":"公交","shoulder":"应急","closed":"封闭"}

static func count_at(road:Dictionary,index:int)->float:
	var widths:PackedFloat32Array=road.get("widths",PackedFloat32Array())
	if widths.is_empty():return float(road.lanes)
	return widths[clampi(index if index>=0 else widths.size()+index,0,widths.size()-1)]

static func kind(road:Dictionary,lane:int)->String:
	return road.get("kinds",{}).get(str(lane),"normal")

static func drivable(road:Dictionary,lane:int)->bool:
	return kind(road,lane) in ["normal","bus"]

static func apply(road:Dictionary,e:Dictionary):
	road.erase("widths")
	# The live editor may change the same source dictionary before commit.
	road.kinds=e.get("kinds",{}).duplicate()
	var taper=e.get("taper",{})
	if taper.is_empty():return
	var widths=PackedFloat32Array()
	var pts:PackedVector3Array=road.points
	var chain=PackedFloat32Array([0.0])
	for i in range(1,pts.size()):
		chain.append(chain[-1]+pts[i-1].distance_to(pts[i]))
	var start=chain[-1]*taper.start/100.0
	var end=chain[-1]*taper.end/100.0
	var fade=minf(taper.fade,(end-start)*0.48)
	for d in chain:
		var factor=smoothstep(0.0,maxf(fade,0.001),minf(d-start,end-d))
		widths.append(lerpf(road.lanes,taper.lanes,factor))
	road.widths=widths

static func valid(e:Dictionary)->bool:
	if not e.get("kinds",{}) is Dictionary:return false
	for k in e.get("kinds",{}):
		if str(k) not in ["1","2","3","4","5","6"] or not e.kinds[k] in KINDS:return false
	var taper=e.get("taper",{})
	if not taper is Dictionary:return false
	if taper.is_empty():return true
	for key in ["start","end","fade","lanes"]:
		if not (taper.get(key) is int or taper.get(key) is float) or not is_finite(taper[key]):return false
	return taper.start>=0 and taper.end<=100 and taper.end-taper.start>=5 and taper.lanes>=1 and taper.lanes<=6 and taper.fade>=1 and taper.fade<=200
