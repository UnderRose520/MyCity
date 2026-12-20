extends RefCounted
## 三次贝塞尔工具与弧长表。见 docs/road/03 §1。
## 纯数学，不依赖场景树。

const UP := Vector3.UP


static func point(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return u*u*u*p0 + 3.0*u*u*t*p1 + 3.0*u*t*t*p2 + t*t*t*p3


static func derivative(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return 3.0*u*u*(p1 - p0) + 6.0*u*t*(p2 - p1) + 3.0*t*t*(p3 - p2)


## 水平单位切向。导数退化时依次退回到相邻控制点差、弦方向。
static func flat_tangent(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var d := derivative(p0, p1, p2, p3, t)
	d.y = 0.0
	if d.length_squared() > 1e-10:
		return d.normalized()
	var alt := (p2 - p0) if t < 0.5 else (p3 - p1)
	alt.y = 0.0
	if alt.length_squared() > 1e-10:
		return alt.normalized()
	var chord := p3 - p0
	chord.y = 0.0
	return chord.normalized() if chord.length_squared() > 1e-10 else Vector3.RIGHT


## 司机右手方向（水平）。
static func right_of(dir: Vector3) -> Vector3:
	var r := Vector3(dir.x, 0.0, dir.z).cross(UP)
	return r.normalized() if r.length_squared() > 1e-12 else Vector3.RIGHT


## de Casteljau 拆分，返回 [左段四点, 右段四点]。
static func split(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Array:
	var q0 := p0.lerp(p1, t)
	var q1 := p1.lerp(p2, t)
	var q2 := p2.lerp(p3, t)
	var r0 := q0.lerp(q1, t)
	var r1 := q1.lerp(q2, t)
	var m := r0.lerp(r1, t)
	return [[p0, q0, r0, m], [m, r1, q2, p3]]


## 圆弧柄长：转角 theta（弧度，绝对值），弦长 chord。见 03 §1。
static func arc_handle(chord: float, theta: float) -> float:
	theta = absf(theta)
	if theta < 1e-4:
		return chord / 3.0
	var radius := chord / (2.0 * sin(theta * 0.5))
	return 4.0 / 3.0 * tan(theta * 0.25) * radius


## 有符号水平转角（从 a 转到 b，弧度）。
static func signed_angle(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x, a.z).angle_to(Vector2(b.x, b.z))


## 两条折线（水平投影）的全部交点，元素格式同 first_intersection。
static func all_intersections(a: PackedVector2Array, b: PackedVector2Array) -> Array:
	var out := []
	var nb := b.size()
	if a.size() < 2 or nb < 2:
		return out
	var bmin := b[0]
	var bmax := b[0]
	for q in b:
		bmin = bmin.min(q)
		bmax = bmax.max(q)
	for i in a.size() - 1:
		var a0 := a[i]
		var a1 := a[i + 1]
		if maxf(a0.x, a1.x) < bmin.x or minf(a0.x, a1.x) > bmax.x or maxf(a0.y, a1.y) < bmin.y or minf(a0.y, a1.y) > bmax.y:
			continue
		for j in nb - 1:
			var hit = Geometry2D.segment_intersects_segment(a0, a1, b[j], b[j + 1])
			if hit != null:
				var la := a0.distance_to(a1)
				var lb := b[j].distance_to(b[j + 1])
				out.append(Vector4(i, a0.distance_to(hit) / la if la > 1e-9 else 0.0, j, b[j].distance_to(hit) / lb if lb > 1e-9 else 0.0))
	return out


## 曲线在 [t0, t1] 上的子段，返回四个控制点。
static func sub_curve(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t0: float, t1: float) -> Array:
	var right: Array = [p0, p1, p2, p3]
	if t1 < 1.0 - 1e-9:
		right = split(p0, p1, p2, p3, t1)[0]
	if t0 > 1e-9:
		var u := t0 / t1
		right = split(right[0], right[1], right[2], right[3], u)[1]
	return right


static func flat2(points: PackedVector3Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = Vector2(points[i].x, points[i].z)
	return out


## 两条折线（水平投影）的第一个交点，按 a 的顺序。
## 返回 Vector4(ia, ua, ib, ub)：a 的第 ia 段参数 ua，b 的第 ib 段参数 ub；无交点返回 Vector4(-1,0,-1,0)。
static func first_intersection(a: PackedVector2Array, b: PackedVector2Array) -> Vector4:
	var nb := b.size()
	if a.size() < 2 or nb < 2:
		return Vector4(-1, 0, -1, 0)
	var bmin := b[0]
	var bmax := b[0]
	for q in b:
		bmin = bmin.min(q)
		bmax = bmax.max(q)
	for i in a.size() - 1:
		var a0 := a[i]
		var a1 := a[i + 1]
		if maxf(a0.x, a1.x) < bmin.x or minf(a0.x, a1.x) > bmax.x or maxf(a0.y, a1.y) < bmin.y or minf(a0.y, a1.y) > bmax.y:
			continue
		for j in nb - 1:
			var hit = Geometry2D.segment_intersects_segment(a0, a1, b[j], b[j + 1])
			if hit != null:
				var la := a0.distance_to(a1)
				var lb := b[j].distance_to(b[j + 1])
				var ua := a0.distance_to(hit) / la if la > 1e-9 else 0.0
				var ub := b[j].distance_to(hit) / lb if lb > 1e-9 else 0.0
				return Vector4(i, ua, j, ub)
	return Vector4(-1, 0, -1, 0)

