extends RefCounted
## Vertical Hermite profile over horizontal chainage in metres.
## Grades on controls and in the return value are signed percentages.


static func _slopes(knots: Array, stations: PackedFloat64Array) -> PackedFloat64Array:
	var grades := PackedFloat64Array()
	for i in knots.size():
		if knots[i].has("grade"):
			grades.append(knots[i].grade * 0.01)
		elif i == 0 or i == knots.size() - 1:
			grades.append(0.0)
		else:
			# The harmonic mean goes flat at an extremum and avoids overshoot.
			var a: float = (knots[i].y - knots[i-1].y) / (stations[i] - stations[i-1])
			var b: float = (knots[i+1].y - knots[i].y) / (stations[i+1] - stations[i])
			grades.append(2.0*a*b/(a+b) if a*b > 0.0 else 0.0)
	return grades


static func _height(y: float, span: float, slope: float, b: float, c: float, u: float) -> float:
	return y + span*u*(slope + u*(b + u*c))


static func apply(out: Dictionary, knots: Array, limit: float) -> String:
	var stations: PackedFloat64Array = out.stations
	var slopes := _slopes(knots, stations)
	var pts: PackedVector3Array = out.points
	var dirs: PackedVector3Array = out.tangents
	var grades := PackedFloat64Array()
	var peak := 0.0
	var length_3d := 0.0
	var j := 0
	for i in range(knots.size()-1):
		var y: float = knots[i].y
		var span := stations[i+1] - stations[i]
		var secant: float = (knots[i+1].y-y)/span
		var m := slopes[i]
		var b := 3.0*secant - 2.0*m - slopes[i+1]
		var c := m + slopes[i+1] - 2.0*secant
		# Check the extrema between samples as well, even on a short span.
		peak = maxf(peak, maxf(absf(m), absf(slopes[i+1])))
		var roots := []
		if absf(c) > 1e-10:
			var u := clampf(-b/(3.0*c), 0.0, 1.0)
			peak = maxf(peak, absf(m+u*(2.0*b+3.0*c*u)))
			var disc := b*b-3.0*c*m
			if disc >= 0.0:
				roots = [(-b+sqrt(disc))/(3.0*c), (-b-sqrt(disc))/(3.0*c)]
		elif absf(b) > 1e-10:
			roots = [-m/(2.0*b)]
		for u in roots:
			if u > 0.0 and u < 1.0 and _height(y, span, m, b, c, u) < -0.002:
				return "below_ground"
		while j < pts.size() and out.chain[j] <= stations[i+1]:
			var u: float = clampf((out.chain[j]-stations[i])/span, 0.0, 1.0)
			# At a knot the Hermite derivative is the prescribed slope.
			# Evaluating the polynomial there can leave a JSON-dependent residual.
			var dy := slopes[i+1] if out.chain[j] == stations[i+1] else m + u*(2.0*b+3.0*c*u)
			pts[j].y = maxf(0.0, _height(y, span, m, b, c, u))
			dirs[j] = (dirs[j] + Vector3.UP*dy).normalized()
			grades.append(dy*100.0)
			if j > 0:
				length_3d += pts[j].distance_to(pts[j-1])
			j += 1
	out.grades = grades
	out.max_grade = peak*100.0
	out.length = length_3d
	return "grade_limit" if limit > 0.0 and out.max_grade > limit + 0.00001 else ""
