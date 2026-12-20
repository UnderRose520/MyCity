extends RefCounted
## XZ degrees: a positive sweep turns from +X toward +Z.
const Align = preload("res://core/ramp_alignment.gd")

static func sweep(style: String, angle: float) -> float:
	if style=="loop":
		return rad_to_deg(Align._turns(style,deg_to_rad(angle),1.0,0.0)[0].turn)
	return angle


static func compatible(style: String, original: float, angle: float, tolerance: float) -> bool:
	var desired := sweep(style,angle)
	if absf(original)<0.001:
		return absf(desired)<0.001
	return original*desired>0 and absf(desired-original)<=tolerance


static func reverse_turn(knots: Array) -> Dictionary:
	var runs := []
	for k in knots:
		if k.get("via","line")=="line":
			continue
		if k.via!="arc":
			return {}
		if runs.is_empty() or signf(runs[-1])!=signf(k.turn):
			runs.append(0.0)
		runs[-1] += k.turn
	if runs.size()!=3:
		return {}
	var net: float = runs[0]+runs[1]+runs[2]
	if absf(net)<1 or absf(net)>=180 or runs[0]*runs[2]<=0 or runs[0]*runs[1]>=0 or absf(runs[1])>=360:
		return {}
	var family := Align.REVERSE_OPPOSES if runs[0]*net<0 else Align.REVERSE_FOLLOWS
	return {"net":net,"bend":absf(runs[0]),"turns":runs,"family":family}


static func reject(ticket: int) -> Dictionary:
	return {"ok":false,"code":"direction","ticket":ticket,"zh":"接入方向与原转向不符，请检查两端行驶箭头。",
			"en":"The turn would change. Check the direction arrows at both ends."}
