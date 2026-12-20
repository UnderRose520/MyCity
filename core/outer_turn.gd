extends RefCounted
## Two equal-radius signed bends with a common forward tangent. The residual
## after subtracting the circular displacement determines that tangent.
const A = preload("res://core/ramp_alignment.gd")

static func plans(book, solver) -> Array:
	var a: Dictionary = book.anchor(solver._from)
	var b: Dictionary = book.anchor(solver._to)
	var start := A.flat(a.d).normalized()
	var end := A.flat(b.d).normalized()
	var turn := start.angle_to(end)
	var delta := A.flat(b.p-a.p)
	var cfg: Dictionary = solver._cfg
	var out := []
	if cfg.lift>0 or absf(turn)<deg_to_rad(1) or absf(turn)>=PI:
		return out
	var fits := A._legs(delta,start,end)
	var scale := minf(fits.x,fits.y)/tan(absf(turn)*0.5)
	var seen := []
	for fraction in [0.58,0.38,0.24,0.16]:
		var radius := float(cfg.radius) if cfg.radius>0 else clampf(scale*fraction,cfg.min_radius,cfg.max_radius)
		if seen.any(func(x):return absf(x-radius)<0.5):
			continue
		seen.append(radius)
		var line := delta-A._arc_delta(start,turn,radius)
		var angle := start.angle_to(line)
		if minf(angle*signf(turn),(turn-angle)*signf(turn))<deg_to_rad(1.1) or line.length()<1.0:
			continue
		var arcs := [A._bend(angle,radius),A._bend(turn-angle,radius)]
		out.append({"style":"direct","radius":radius,"bend":0.0,"lift":0.0,"lead":0.0,"tail":0.0,
				"arcs":arcs,"middle":line.length()})
	return out


# End grades continue across the arcs. Share their exact tangent heights
# between the early grade estimate and the actual editable draft.
static func tangent_knots(a:Dictionary,b:Dictionary,plan:Dictionary) -> Dictionary:
	var knots:=[]
	for i in 2:
		var f:Dictionary=a if i==0 else b
		var run:=A.flat(f.d).length()
		if run<0.01:return {"ok":false,"code":"direction"}
		var slope:float=f.d.y/run
		var height:float=f.p.y+slope*plan.arcs[i].length*(1 if i==0 else -1)
		if height<0:return {"ok":false,"code":"below_ground"}
		knots.append({"y":height,"grade":100*slope})
	return {"ok":true,"knots":knots}


static func build(book, from: Dictionary, to: Dictionary, plan: Dictionary) -> Dictionary:
	var a: Dictionary = book.anchor(from)
	var b: Dictionary = book.anchor(to)
	var d := A.Draft.new()
	if not d.add_point(a.p).ok or not d.bind_end(book,true,from).ok:
		return {"ok":false,"code":"anchor"}
	var profile:=tangent_knots(a,b,plan)
	if not profile.ok:return profile
	var y:float=profile.knots[0].y
	var z:float=profile.knots[1].y
	var first := d.add_arc(plan.radius,rad_to_deg(plan.arcs[0].turn),y)
	if not first.ok:
		return first
	if not d.set_height(1,y,profile.knots[0].grade).ok:
		return {"ok":false,"code":"grade_limit"}
	var mid := d.extend_line(plan.middle,z,book)
	if not mid.ok:
		return mid
	if not d.set_height(2,z,profile.knots[1].grade).ok:
		return {"ok":false,"code":"grade_limit"}
	var second := d.add_arc(plan.radius,rad_to_deg(plan.arcs[1].turn),b.p.y)
	if not second.ok:
		return second
	var bind := d.bind_end(book,false,to)
	return {"ok":true,"draft":d} if bind.ok else bind
