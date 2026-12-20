extends RefCounted
## Directed XZ alignments made of tangent straights and signed circular arcs.
## Solve the two remaining straight lengths in the endpoint tangent basis.
const Draft = preload("res://core/road_draft.gd")
const EPS := 0.002
const REVERSE_OPPOSES := "outer_opposes_net"
const REVERSE_FOLLOWS := "outer_follows_net"
const REVERSE_AUTO := "auto"


static func flat(p: Vector3) -> Vector2:
	return Vector2(p.x,p.z)


static func _right(d: Vector2) -> Vector2:
	return Vector2(-d.y,d.x)


static func _arc_delta(d: Vector2, angle: float, radius: float) -> Vector2:
	return (_right(d)-_right(d.rotated(angle)))*(signf(angle)*radius)


static func _legs(delta: Vector2, a: Vector2, b: Vector2) -> Vector2:
	var det := a.cross(b)
	if absf(det)<0.0001:
		if absf(delta.cross(a))>EPS:
			return Vector2(-1,-1)
		var axial := delta.dot(a)
		if a.dot(b)>0:
			return Vector2(axial,0)
		return Vector2(maxf(0,axial),maxf(0,-axial))
	return Vector2(delta.cross(b),a.cross(delta))/det


static func _bend(angle: float, radius: float) -> Dictionary:
	return {"turn":angle,"radius":radius,"length":absf(angle)*radius}


static func _turns(style: String, theta: float, r: float, bend: float, reverse_family := REVERSE_OPPOSES) -> Array:
	if style=="loop":
		return [_bend(theta-signf(theta)*TAU,r)]
	if style in ["flyover","turbine"]:
		var side := signf(theta) if reverse_family==REVERSE_FOLLOWS else -signf(theta)
		var reverse := side*deg_to_rad(bend)
		return [_bend(reverse,r),_bend(theta-2*reverse,r),_bend(reverse,r)]
	return [_bend(theta,r)]


## Compute the scale window from the two forward-length inequalities.
## This works for a right or left quadrant and for non-orthogonal tangents.
static func proposals(start: Dictionary, finish: Dictionary, cfg: Dictionary) -> Array:
	var a := flat(start.d).normalized()
	var b := flat(finish.d).normalized()
	var delta := flat(finish.p-start.p)
	var theta := a.angle_to(b)
	var plans := []
	if absf(theta)<deg_to_rad(1):
		if cfg.style in ["auto","direct"] and delta.dot(a)>0 and absf(delta.cross(a))<EPS:
			plans.append({"style":"direct","radius":0.0,"bend":0.0,"lift":0.0,
					"lead":0.0,"tail":delta.length(),"arcs":[]})
		return plans
	var styles: Array = ["direct","loop","flyover"] if cfg.style=="auto" else [cfg.style]
	var families := []
	for style in styles:
		if style=="loop" and absf(theta)>deg_to_rad(145):
			continue
		var is_fly: bool = style in ["flyover","turbine"]
		var bends: Array = [cfg.bend] if is_fly and cfg.bend>0 else ([44.0,54.0,34.0,62.0] if style=="turbine" else ([32.0,43.0,24.0,38.0] if style=="flyover" else [0.0]))
		var reverse_families: Array = [REVERSE_OPPOSES]
		if is_fly:
			var requested: String = str(cfg.get("reverse_family",REVERSE_AUTO))
			if requested not in [REVERSE_AUTO,REVERSE_OPPOSES,REVERSE_FOLLOWS]:
				return []
			reverse_families = [REVERSE_OPPOSES] if style=="turbine" and requested==REVERSE_AUTO else ([REVERSE_OPPOSES,REVERSE_FOLLOWS] if requested==REVERSE_AUTO else [requested])
		for reverse_family in reverse_families:
			var family_bends: Array = bends.duplicate()
			if is_fly and reverse_family==REVERSE_FOLLOWS and cfg.bend<=0:
				var first_bend := absf(rad_to_deg(theta))*0.5+2.0
				family_bends = [first_bend,minf(first_bend+8.0,70.0),minf(first_bend+16.0,70.0),70.0] if first_bend<=70.0 else []
			var reverse_choices := []
			var unique_bends := []
			for candidate_bend in family_bends:
				if not unique_bends.any(func(v):return absf(v-candidate_bend)<0.2):
					unique_bends.append(candidate_bend)
			for bend in unique_bends:
				var offset := Vector2.ZERO
				var dir := a
				var turns := _turns(style,theta,1.0,bend,reverse_family)
				if is_fly:
					var middle: float = turns[1].turn
					if absf(middle)<deg_to_rad(1.0) or absf(middle)>=TAU:
						continue
					if reverse_family==REVERSE_FOLLOWS and middle*theta>=0:
						continue
					if reverse_family==REVERSE_OPPOSES and middle*theta<=0:
						continue
				for arc in turns:
					offset += _arc_delta(dir,arc.turn,1.0)
					dir = dir.rotated(arc.turn)
				var low: float = maxf(cfg.min_radius, 35.0) if style=="turbine" and cfg.radius<=0 else cfg.min_radius
				var high: float = maxf(cfg.max_radius, 220.0) if style=="turbine" and cfg.radius<=0 else cfg.max_radius
				if absf(a.cross(b))>0.0001:
					var base := _legs(delta,a,b)
					var scale := _legs(offset,a,b)
					for j in 2:
						if scale[j]>0.00001:
							high = minf(high,base[j]/scale[j])
						elif scale[j]<-0.00001:
							low = maxf(low,base[j]/scale[j])
				elif absf(offset.cross(a))>EPS:
					low = maxf(low,delta.cross(a)/offset.cross(a))
					high = minf(high,delta.cross(a)/offset.cross(a))
				if high+0.0001<low:
					continue
				var choices := []
				var span := high-low
				var radii := [high,low+span*0.6,low+span*0.25,low]
				if style=="loop":
					radii = [low+span*0.25,low+span*0.55,low,high]
				elif style=="turbine" and cfg.radius<=0:
					var max_r := high
					var check_legs := _legs(delta-offset*max_r,a,b).max(Vector2.ZERO)
					if (check_legs.x>EPS and check_legs.x<0.5) or (check_legs.y>EPS and check_legs.y<0.5):
						var scale_v := _legs(offset,a,b)
						var denom := maxf(absf(scale_v.x),absf(scale_v.y))
						if denom>EPS:
							max_r = maxf(low,high-0.6/denom)
					radii = [max_r,lerpf(low,max_r,0.82),lerpf(low,max_r,0.6),low]
				if cfg.radius>0:
					radii = [cfg.radius]
				var last := []
				for radius in radii:
					if last.any(func(v):return absf(v-radius)<0.5):
						continue
					last.append(radius)
					var legs := _legs(delta-offset*radius,a,b)
					if minf(legs.x,legs.y)<-EPS:
						continue
					legs = legs.max(Vector2.ZERO)
					if (legs.x>EPS and legs.x<0.5) or (legs.y>EPS and legs.y<0.5):
						continue
					var lift: float = cfg.lift
					if lift<0.0:
						lift = cfg.clearance+1.95 if is_fly else 0.0
					var plan := {"style":style,"radius":radius,"bend":bend,"lift":lift,
						"lead":legs.x,"tail":legs.y,"arcs":_turns(style,theta,radius,bend,reverse_family)}
					if is_fly:
						plan.reverse_family=reverse_family
					if style=="turbine":
						plan.turbine=true
					choices.append(plan)
				if not choices.is_empty():
					reverse_choices.append(choices)
			# Keep the established bend groups of the primary family ahead of
			# alternate-family groups, preserving first-choice ordering.
			families.append_array(reverse_choices)
	# Round-robin across families, so a small budget can still try a reverse bend.
	for i in 4:
		for family in families:
			if i<family.size():
				plans.append(family[i])
	return plans


static func _height(s: float, length: float, y0: float, y1: float, m0: float, m1: float) -> Vector2:
	var u := clampf(s/length,0,1)
	var slope := (y1-y0)/length
	var b := 3.0*slope-2*m0-m1
	var c := m0+m1-2.0*slope
	return Vector2(y0+length*u*(m0+u*(b+u*c)),100.0*(m0+u*(2*b+3*c*u)))


static func _peak(length: float, y0: float, y1: float, lift: float) -> float:
	var crown := maxf(y0,y1)+lift
	# Allocate more length to the larger climb without pushing the high point
	# beyond the middle of the reverse curve.
	return length*clampf((crown-y0)/maxf(0.001,2*crown-y0-y1),0.48,0.52)


static func _profile(s: float, length: float, y0: float, y1: float, m0: float, m1: float, lift: float) -> Vector2:
	if lift<=0:
		return _height(s,length,y0,y1,m0,m1)
	var crown := maxf(y0,y1)+lift
	var peak := _peak(length,y0,y1,lift)
	if s<=peak:
		return _height(s,peak,y0,crown,m0,0.0)
	return _height(s-peak,length-peak,crown,y1,0.0,m1)


## Preserve the endpoint grades along the parallel legs. Fit one Hermite
## profile over the curved interval, splitting an arc at a flyover crest.
static func draft(book, from: Dictionary, to: Dictionary, plan: Dictionary) -> Dictionary:
	var a: Dictionary = book.anchor(from)
	var b: Dictionary = book.anchor(to)
	var d := Draft.new()
	var initial := d.add_point(a.p)
	if not initial.ok:
		return initial
	var start := d.bind_end(book,true,from)
	if not start.ok:
		return start
	var m0: float = a.d.y/flat(a.d).length()
	var m1: float = b.d.y/flat(b.d).length()
	var y0: float = a.p.y+plan.lead*m0
	var y1: float = b.p.y-plan.tail*m1
	if minf(y0,y1)<-0.0001:
		return {"ok":false,"code":"below_ground"}
	# Draft.preview stores coordinates via Vector3. Match that precision
	# before solving so an unrounded lead height cannot perturb the reload.
	var heights := Vector2(maxf(y0,0),maxf(y1,0))
	y0 = heights.x
	y1 = heights.y
	if plan.lead>=0.5:
		var add := d.extend_line(plan.lead,y0,book)
		if not add.ok:
			return add
		add = d.set_height(1,y0,m0*100.0)
		if not add.ok:
			return add
	var length := 0.0
	for arc in plan.arcs:
		length += arc.length
	var s := 0.0
	for arc in plan.arcs:
		var stations := [s+arc.length]
		var peak := _peak(length,y0,y1,plan.lift)
		var pad := maxf(0.5,deg_to_rad(1.01)*arc.radius)
		if plan.lift>0 and s+pad<peak and stations[0]>peak+pad:
			stations.push_front(peak)
		for stop in stations:
			var h := _profile(stop,length,y0,y1,m0,m1,plan.lift)
			if h.x < -0.0001:
				return {"ok":false,"code":"below_ground"}
			var deg := rad_to_deg(signf(arc.turn)*(stop-s)/arc.radius)
			var add := d.add_arc(arc.radius,deg,maxf(h.x,0.0))
			if not add.ok:
				return add
			add = d.set_height(d.selected,maxf(h.x,0.0),h.y)
			if not add.ok:
				return add
			s = stop
	if plan.tail>=0.5:
		var add := d.add_point(b.p,"line")
		if not add.ok:
			return add
	var bind := d.bind_end(book,false,to)
	if not bind.ok:
		return bind
	return {"ok":true,"draft":d}
