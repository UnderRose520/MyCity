extends RefCounted
## Recommend the next height only. No rendering, sampling of extra alignments,
## clearance decisions, persistent edits or internal candidate search here.
const Alignment = preload("res://core/ramp_alignment.gd")
const RESERVE := 0.05 # aim 5 cm above the requested gap, if grade permits
const MAX_RETRIES := 2


# A decimal JSON round trip can perturb an intermediate Y by one double ULP.
# Near zero grade this changes an endpoint tangent. Only snap affected inner
# elevations on automatic retries to a fine binary grid before any validation.
static func stabilize(draft) -> void:
	for i in range(1,draft.knots.size()-1):
		var knot: Dictionary = draft.knots[i]
		if knot.get("via")=="arc" and JSON.parse_string(JSON.stringify(knot.y,"",true,true))!=knot.y:
			knot.y = snappedf(knot.y,1.0/4096.0)


# Max absolute slope of one rising Hermite leg. End slope at the crest is zero.
static func _peak_grade(run: float, rise: float, start: float) -> float:
	var slope := rise/run
	var b := 3.0*slope-2.0*start
	var c := start-2.0*slope
	var maximum := absf(start)
	if absf(c)>1e-12:
		var u := clampf(-b/(3.0*c),0.0,1.0)
		maximum = maxf(maximum,absf(start+u*(2.0*b+3.0*c*u)))
	return maximum*100.0


static func _grade(shape: Dictionary, lift: float) -> float:
	var summit := maxf(shape.y0,shape.y1)+lift
	var peak := Alignment._peak(shape.length,shape.y0,shape.y1,lift)
	return maxf(_peak_grade(peak,summit-shape.y0,shape.m0),
			_peak_grade(shape.length-peak,summit-shape.y1,-shape.m1))


static func _shape(plan: Dictionary, preview: Dictionary) -> Dictionary:
	var i := 1 if plan.lead>=0.5 else 0
	var j := -2 if plan.tail>=0.5 else -1
	var length := 0.0
	for arc in plan.arcs:
		length += arc.length
	var a: Dictionary = preview.controls[i]
	var b: Dictionary = preview.controls[j]
	return {"length":length,"y0":a.y,"y1":b.y,
			"m0":a.get("grade",0.0)*0.01,"m1":b.get("grade",0.0)*0.01}


# Bound the crest by the grade of both legs, including approach slopes.
# These scalar operations do not generate drafts or consume support queries.
static func _ceiling(shape: Dictionary, limit: float) -> float:
	var lo := 0.0
	var hi := minf(500.0,shape.length*limit/200.0)
	for i in 20:
		var mid := (lo+hi)*0.5
		if _grade(shape,mid)<=limit:
			lo = mid
		else:
			hi = mid
	return lo


# Clearance station is measured in 3D. Interpolate the witness on the
# corresponding horizontal sample span to recover profile chainage.
static func _station(p: Dictionary, hit: Dictionary) -> float:
	var i: int = hit.span
	var a := Alignment.flat(p.points[i])
	var d := Alignment.flat(p.points[i+1])-a
	var t := clampf((Alignment.flat(hit.pos)-a).dot(d)/maxf(1e-9,d.length_squared()),0,1)
	return lerpf(p.chain[i],p.chain[i+1],t)


static func _height(shape: Dictionary, s: float, lift: float) -> float:
	return Alignment._profile(s,shape.length,shape.y0,shape.y1,shape.m0,shape.m1,lift).x


static func suggest(plan: Dictionary, p: Dictionary, failure: Dictionary, cfg: Dictionary) -> Dictionary:
	if failure.code not in ["clearance","intersection","grade_limit"]:
		return {}
	if cfg.lift>=0.0:
		return {"reason":"manual"}
	if plan.get("lift_retry",0)>=MAX_RETRIES:
		return {"reason":"retry_limit"}
	var shape := _shape(plan,p)
	var ceiling := _ceiling(shape,cfg.max_grade)
	var current: float = plan.lift
	var info := {"reason":"grade_bound","ceiling":ceiling}
	# A lower peak may fit a short profile. Never bounce back after a raise.
	if failure.code=="grade_limit":
		if not plan.has("lift_retry") and ceiling>0.01 and ceiling<current:
			info.reason = "lower_to_grade"
			info.next_lift = ceiling
		return info
	var report: Dictionary = failure.clearance
	var required := current
	# Do not recommend a height change for a mixed set of blockers just
	# because the first reported issue is a repairable road crossing.
	for hit in report.issues:
		if hit.id!=report.id and hit.other!=report.id:
			return {"reason":"neighbor","id":hit.id,"other":hit.other,"support":hit.support}
		if hit.upper!=report.id or hit.lower==report.id:
			return {"reason":"not_above","id":hit.id,"other":hit.other}
		if hit.upper_kind!="road" or hit.lower_kind!="road" or hit.id!=report.id:
			return {"reason":"support","support":hit.support}
	for hit in report.issues:
		var s: float = _station(p,hit)-plan.lead
		if s<=0.0 or s>=shape.length:
			return {"reason":"fixed_leg","station":hit.station}
		# Relative sensitivity includes movement of the summit for unequal ends.
		var deficit: float = report.required-hit.gap
		var h := _height(shape,s,current)
		var available := maxf(0.0,_height(shape,s,ceiling)-h)
		if ceiling<=current or available<deficit:
			info.merge({"station":hit.station,"deficit":deficit,"available":available},true)
			return info
		var lo := current
		var hi := ceiling
		var target := h+deficit+RESERVE
		for k in 14:
			var mid := (lo+hi)*0.5
			if _height(shape,s,mid)<target:
				lo = mid
			else:
				hi = mid
		if hi>required:
			required = hi
			info.station = hit.station
			info.deficit = deficit
			info.available = available
	if required>current+0.0001:
		info.reason = "raise"
		info.next_lift = required
	return info
