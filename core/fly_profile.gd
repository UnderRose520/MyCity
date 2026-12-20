extends RefCounted
## One reverse-bend turn between the exact selected anchors. Build a
## piecewise parabolic vertical profile on circular spans, using the
## existing RoadDraft Hermite knots to represent the vertical transitions.
const Align = preload("res://core/ramp_alignment.gd")
const Geo = preload("res://core/clearance_geometry.gd")
const Mouth = preload("res://core/ramp_mouth.gd")
const Draft = preload("res://core/road_draft.gd")


# Preserve the original family first, then offer its mirrored family when
# the caller left that choice automatic. Every option keeps the signed net.
# The middle arc may extend past a semicircle, but never completes a loop.
static func plans(book,solver,original: Dictionary) -> Array:
	var a: Dictionary = book.anchor(solver._from)
	var b: Dictionary = book.anchor(solver._to)
	var cfg: Dictionary = solver._cfg
	var original_family: String = str(original.get("family",Align.REVERSE_OPPOSES))
	var requested_family: String = str(cfg.get("reverse_family",Align.REVERSE_AUTO))
	var families: Array = [original_family]
	if requested_family==Align.REVERSE_AUTO:
		families.append(Align.REVERSE_FOLLOWS if original_family==Align.REVERSE_OPPOSES else Align.REVERSE_OPPOSES)
	else:
		families=[requested_family]
	var base: Array = []
	for family in families:
		for plan in solver._queue:
			if plan.get("reverse_family",Align.REVERSE_OPPOSES)==family:
				base.append(plan)
	if cfg.lift>=0 or cfg.bend>0:
		return base
	var theta := absf(rad_to_deg(Align.flat(a.d).angle_to(Align.flat(b.d))))
	var widest := minf(66.0,(222.0-theta)*0.5)
	var queues := []
	for family in families:
		var first := absf(original.bend) if family==original_family else theta*0.5+2.0
		var angles := [first,lerpf(first,widest,0.57),widest,lerpf(first,widest,0.5),lerpf(first,widest,0.75)]
		var family_queue := []
		var seen := []
		for angle in angles:
			if angle<1.0 or angle>widest or seen.any(func(v):return absf(v-angle)<0.2):
				continue
			seen.append(angle)
			var opt := cfg.duplicate()
			opt.bend = angle
			opt.reverse_family = family
			if original.get("turbine",false):
				opt.style = "turbine"
			var options := Align.proposals(a,b,opt)
			if options.is_empty():
				continue
			var plan: Dictionary = {}
			for candidate in options:
				if candidate.get("reverse_family",Align.REVERSE_OPPOSES)==family:
					plan = candidate
					break
			if plan.is_empty():
				continue
			plan.profile = true
			plan.lift = 0.0
			family_queue.append(plan)
		queues.append(family_queue)
	var queue := []
	for family_queue in queues:
		queue.append_array(family_queue)
	return queue if not queue.is_empty() else base


static func _leg(s: float, h: float, m: float, slope: float, hold: float, ease: float, flat: float) -> Vector2:
	var x := s-hold
	if x<0.0001:
		return Vector2(h+m*s,m)
	var y := h+m*hold
	if x<ease:
		return Vector2(y+x*(m+(slope-m)*x/(2*ease)),lerpf(m,slope,x/ease))
	y += ease*(slope+m)*0.5
	x -= ease
	if x<=flat:
		return Vector2(y+x*slope,slope)
	y += flat*slope
	x = minf(x-flat,ease)
	return Vector2(y+x*slope*(1-x/(2*ease)),slope*(1-x/ease))


static func _build_glide(book, from: Dictionary, to: Dictionary, plan: Dictionary, cfg: Dictionary, limit: float) -> Dictionary:
	var a: Dictionary = book.anchor(from)
	var b: Dictionary = book.anchor(to)
	var slope := minf(cfg.max_grade, limit if limit > 0 else cfg.max_grade) * 0.0096
	var r: float = plan.radius
	var m := Vector2(a.d.y / Align.flat(a.d).length(), -b.d.y / Align.flat(b.d).length())
	var y := Vector2(a.p.y + m.x * plan.lead, b.p.y + m.y * plan.tail)
	if y.x <= y.y + 0.5 or y.x < 0.0 or y.y < 0.0:
		return {"ok":false,"code":"grade_limit"}
	var length := 0.0
	var cuts := []
	for arc in plan.arcs:
		length += arc.length
		cuts.append(length)
	var ease := clampf(r * 0.15, 10.0, 20.0)
	var separation := r * acos(clampf(1.0 - (2.0 * Mouth.HALF + 0.02) / r, -1.0, 1.0))
	var hold := maxf(0.0, separation + Align.Draft.Path.STEP + Mouth.EASE * 0.5)
	var drop_h: float = y.x - y.y
	var ramp_run := drop_h / slope + ease
	var avail := length - 2.0 * hold
	if avail < ramp_run + 4.0:
		return {"ok":false,"code":"grade_limit"}
	var center_frac: float = clampf(float(plan.get("drop_at", 0.48)), 0.25, 0.75)
	var s0 := clampf(length * center_frac - ramp_run * 0.5, hold, length - hold - ramp_run)
	var s1 := s0 + ramp_run
	var flat_run := maxf(0.0, ramp_run - 2.0 * ease)
	plan.lift = 0.0
	plan.crown = y.x
	plan.peak = s0
	var targets := [s0, s0 + ease, s0 + ease + flat_run, s1]
	var marks: Array = cuts.duplicate()
	marks.append(0.0)
	var pad := maxf(0.6, r * deg_to_rad(1.1))
	for t in targets:
		if t > pad and t < length - pad and not marks.any(func(k): return absf(k - t) < pad):
			marks.append(t)
	marks.sort()
	var d := Draft.new()
	if not d.add_point(a.p).ok or not d.bind_end(book, true, from).ok:
		return {"ok":false,"code":"anchor"}
	if plan.lead >= 0.5:
		var begin := d.extend_line(plan.lead, y.x, book)
		if not begin.ok:
			return begin
		if not d.set_height(1, y.x, 100.0 * m.x).ok:
			return {"ok":false,"code":"grade_limit"}
	var arc_index := 0
	for i in range(1, marks.size()):
		var s: float = marks[i]
		var h_y := y.x
		var h_m := 0.0
		if s <= s0:
			h_y = y.x
			h_m = 0.0
		elif s >= s1:
			h_y = y.y
			h_m = 0.0
		else:
			var u := s - s0
			var eff_ease := minf(ease, ramp_run * 0.5)
			var eff_flat := maxf(0.0, ramp_run - 2.0 * eff_ease)
			var eff_slope := drop_h / (eff_ease + eff_flat)
			if u < eff_ease:
				h_y = y.x - eff_slope * u * u / (2.0 * eff_ease)
				h_m = -eff_slope * (u / eff_ease)
			elif u <= eff_ease + eff_flat:
				h_y = y.x - eff_slope * (eff_ease * 0.5 + (u - eff_ease))
				h_m = -eff_slope
			else:
				var w := s1 - s
				h_y = y.y + eff_slope * w * w / (2.0 * eff_ease)
				h_m = -eff_slope * (w / eff_ease)
		var angle := snappedf(rad_to_deg((s - marks[i - 1]) / r) * signf(plan.arcs[arc_index].turn), 1.0 / 1048576.0)
		if h_y < -0.001:
			return {"ok":false,"code":"below_ground"}
		var added := d.add_arc(r, angle, maxf(0.0, h_y))
		if not added.ok:
			return added
		if not d.set_height(d.selected, maxf(0.0, h_y), h_m * 100.0).ok:
			return {"ok":false,"code":"grade_limit"}
		if s == cuts[arc_index]:
			arc_index += 1
	if plan.tail >= 0.5:
		var end := d.add_point(b.p, "line")
		if not end.ok:
			return end
	var bind := d.bind_end(book, false, to)
	if not bind.ok:
		return bind
	return {"ok":true,"draft":d}


static func build(book, from: Dictionary, to: Dictionary, plan: Dictionary, cfg: Dictionary, limit: float) -> Dictionary:
	if plan.get("glide", false):
		return _build_glide(book, from, to, plan, cfg, limit)
	var a: Dictionary = book.anchor(from)
	var b: Dictionary = book.anchor(to)
	var slope := minf(cfg.max_grade,limit if limit>0 else cfg.max_grade)*0.00995
	var r: float = plan.radius
	var m := Vector2(a.d.y/Align.flat(a.d).length(),-b.d.y/Align.flat(b.d).length())
	var y := Vector2(a.p.y+m.x*plan.lead,b.p.y+m.y*plan.tail)
	var length := 0.0
	var cuts := []
	for arc in plan.arcs:
		length += arc.length
		cuts.append(length)
	# Estimate lateral separation with the small-angle sagitta and keep
	# the endpoint grade over the shared pavement. Only the subsequent
	# renderer and affected audit can approve either connection.
	var ease := clampf(r*0.15,10,20)
	# Version 2 holds the grade through the first separated sample.
	# Reserve a sampling interval and the easing used by the joint.
	var separation := r*acos(clampf(1.0-(2*Mouth.HALF+0.02)/r,-1.0,1.0))
	var hold := maxf(0,separation+Align.Draft.Path.STEP+Mouth.EASE*0.5-ease*0.5)
	var start := y+m*(hold+ease*0.5)
	var crown := (start.x+start.y+(length-2*hold-2*ease)*slope)*0.5
	crown = minf(crown,maxf(y.x,y.y)+2.0*(cfg.clearance+Geo.BEAM)+2.0)
	# Split each circular arc only where the grade law changes. A flat
	# crown avoids unnecessary height when the available run is long.
	if plan.get("low",false):
		var margin := 0.65 if plan.get("turbine",false) else 0.35
		crown = maxf(y.x,y.y)+cfg.clearance+Geo.BEAM+margin
		if length<2*(hold+ease)+(2*crown-start.x-start.y)/slope:
			return {"ok":false,"code":"grade_limit"}
	var flat := (Vector2.ONE*crown-start)/slope-Vector2.ONE*ease
	if flat.x<0 or flat.y<0 or y.x<0 or y.y<0:
		return {"ok":false,"code":"grade_limit"}
	plan.lift = crown-maxf(y.x,y.y)
	plan.crown = crown
	plan.peak = hold+ease*2+flat.x
	var lead_out := 0.0
	# Shorten only the flat exit-side plateau. Keep the host grade
	# exact and let the real clearance check reject an early descent.
	if plan.get("low",false) and is_zero_approx(m.y):
		if plan.get("turbine",false):
			var s_drop := maxf(plan.peak+ease,length*0.575)
			lead_out = maxf(0.0,length-hold-2*ease-flat.y-s_drop)
		else:
			lead_out = maxf(0.0,length-hold-2*ease-flat.y-plan.peak-2*ease)
	plan.exit_run = lead_out
	var targets := [hold,hold+ease,hold+ease+flat.x,plan.peak,length-lead_out-hold-2*ease-flat.y,length-lead_out-hold-ease-flat.y,length-lead_out-hold-ease,length-lead_out-hold]
	var marks: Array = cuts.duplicate()
	marks.append(0.0)
	var pad := maxf(0.6,r*deg_to_rad(1.1))
	for t in targets:
		if not marks.any(func(k):return absf(k-t)<pad):
			marks.append(t)
	marks.sort()
	var d := Draft.new()
	if not d.add_point(a.p).ok or not d.bind_end(book,true,from).ok:
		return {"ok":false,"code":"anchor"}
	if plan.lead>=0.5:
		var begin := d.extend_line(plan.lead,y.x,book)
		if not begin.ok:
			return begin
		if not d.set_height(1,y.x,100*m.x).ok:
			return {"ok":false,"code":"grade_limit"}
	var arc_index := 0
	for i in range(1,marks.size()):
		var s: float = marks[i]
		var h: Vector2
		if s<=plan.peak:
			h = _leg(s,y.x,m.x,slope,hold,ease,flat.x)
		else:
			h = _leg(length-lead_out-s,y.y,m.y,slope,hold,ease,flat.y)
			h.y = -h.y
		# Quantize the turn before validation so JSON keeps its value.
		var angle := snappedf(rad_to_deg((s-marks[i-1])/r)*signf(plan.arcs[arc_index].turn),1.0/1048576.0)
		if h.x<0:
			return {"ok":false,"code":"below_ground"}
		var added := d.add_arc(r,angle,h.x)
		if not added.ok:
			return added
		if not d.set_height(d.selected,h.x,h.y*100).ok:
			return {"ok":false,"code":"grade_limit"}
		if s==cuts[arc_index]:
			arc_index += 1
	if plan.tail>=0.5:
		var end := d.add_point(b.p,"line")
		if not end.ok:
			return end
	var bind := d.bind_end(book,false,to)
	if not bind.ok:
		return bind
	return {"ok":true,"draft":d}
