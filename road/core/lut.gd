extends RefCounted
## 弧长表。见 docs/road/03 §1“弧长表”。
## 由 network 为每个路段懒生成并缓存；路段或其端点变化即失效。

const Bezier = preload("res://road/core/bezier.gd")

var p0: Vector3
var p1: Vector3
var p2: Vector3
var p3: Vector3
var ts := PackedFloat32Array()
var pts := PackedVector3Array()
var dist := PackedFloat32Array()
var length := 0.0
var is_linear := false
var _box := Rect2()


func _init(a: Vector3, b: Vector3, c: Vector3, d: Vector3, step := 2.0) -> void:
	p0 = a
	p1 = b
	p2 = c
	p3 = d
	var rough := a.distance_to(b) + b.distance_to(c) + c.distance_to(d)
	is_linear = b.distance_squared_to(a.lerp(d, 1.0 / 3.0)) < 1e-8 and c.distance_squared_to(a.lerp(d, 2.0 / 3.0)) < 1e-8
	var n := 1 if is_linear else clampi(ceili(rough / step), 8, 512)
	ts.resize(n + 1)
	pts.resize(n + 1)
	dist.resize(n + 1)
	var total := 0.0
	var last := a
	var r := Rect2(Vector2(a.x, a.z), Vector2.ZERO)
	for i in n + 1:
		var t := float(i) / n
		var p := a.lerp(d, t) if is_linear else Bezier.point(a, b, c, d, t)
		if i > 0:
			total += p.distance_to(last)
		ts[i] = t
		pts[i] = p
		dist[i] = total
		r = r.expand(Vector2(p.x, p.z))
		last = p
	length = total
	_box = r


func _index(s: float) -> int:
	var lo := 0
	var hi := dist.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if dist[mid] <= s:
			lo = mid
		else:
			hi = mid
	return lo


## 弧长 s 处的参数 t。
func t_at(s: float) -> float:
	if s <= 0.0:
		return 0.0
	if s >= length:
		return 1.0
	var i := _index(s)
	var span := dist[i + 1] - dist[i]
	var w := (s - dist[i]) / span if span > 1e-9 else 0.0
	return lerpf(ts[i], ts[i + 1], w)


## 参数 t 处的弧长。
func s_at_t(t: float) -> float:
	if t <= 0.0:
		return 0.0
	if t >= 1.0:
		return length
	var lo := 0
	var hi := ts.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if ts[mid] <= t:
			lo = mid
		else:
			hi = mid
	var w := (t - ts[lo]) / (ts[hi] - ts[lo])
	return lerpf(dist[lo], dist[hi], w)


func at_t(t: float) -> Vector3:
	return Bezier.point(p0, p1, p2, p3, t)


func at(s: float) -> Vector3:
	return Bezier.point(p0, p1, p2, p3, t_at(s))


func tangent_t(t: float) -> Vector3:
	return Bezier.flat_tangent(p0, p1, p2, p3, t)


func tangent(s: float) -> Vector3:
	return Bezier.flat_tangent(p0, p1, p2, p3, t_at(s))


## 水平投影上离 q 最近的点。返回 Vector3(t, 水平距离, 弧长)。
func closest(q: Vector3) -> Vector3:
	var q2 := Vector2(q.x, q.z)
	var best_d := INF
	var best_t := 0.0
	var best_s := 0.0
	for i in pts.size() - 1:
		var a := Vector2(pts[i].x, pts[i].z)
		var b := Vector2(pts[i + 1].x, pts[i + 1].z)
		var c := Geometry2D.get_closest_point_to_segment(q2, a, b)
		var d := q2.distance_squared_to(c)
		if d < best_d:
			best_d = d
			var ab := a.distance_to(b)
			var w := a.distance_to(c) / ab if ab > 1e-9 else 0.0
			best_t = lerpf(ts[i], ts[i + 1], w)
			best_s = lerpf(dist[i], dist[i + 1], w)
	return Vector3(best_t, sqrt(best_d), best_s)


## 最大坡度（|dy| / 水平距离）。
func max_grade() -> float:
	var g := 0.0
	for i in pts.size() - 1:
		var h := Vector2(pts[i + 1].x - pts[i].x, pts[i + 1].z - pts[i].z).length()
		if h > 0.05:
			g = maxf(g, absf(pts[i + 1].y - pts[i].y) / h)
	return g


func aabb() -> Rect2:
	return _box
