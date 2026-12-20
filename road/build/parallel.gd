extends RefCounted
## 平行路曲线拟合：根据主路三次贝塞尔计算等距伴随三次贝塞尔（支持双向反向与竖向错层）。
## 见 docs/road/04 §3.7（E-05）。

const Bezier = preload("res://road/core/bezier.gd")


## 计算主曲线 (p0..p3) 向水平右侧偏移 lateral、竖向偏移 dy 的伴随曲线。
## 若 reverse 为 true，返回反转后的四点（对应单行路对向车道）。
## 返回 {ok: bool, pts: Array[Vector3], q0: Vector3, q3: Vector3, dir_end: Vector3}（q0/q3 始终为正向起终点）。
static func offset_curve(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, lateral: float, dy := 0.0, reverse := false) -> Dictionary:
	var t0 := Bezier.flat_tangent(p0, p1, p2, p3, 0.0)
	var t1 := Bezier.flat_tangent(p0, p1, p2, p3, 1.0)
	var r0 := Bezier.right_of(t0)
	var r1 := Bezier.right_of(t1)
	var up := Vector3(0.0, dy, 0.0)
	var q0 := p0 + r0 * lateral + up
	var q3 := p3 + r1 * lateral + up
	var chord_p := Vector2(p3.x - p0.x, p3.z - p0.z).length()
	var chord_q := Vector2(q3.x - q0.x, q3.z - q0.z).length()
	if chord_p < 0.05 or chord_q < 0.5:
		return {"ok": false}
	# 检查偏移后是否翻转方向（弯道内侧偏移超过曲率半径）
	var p_flat := Vector2(p3.x - p0.x, p3.z - p0.z)
	var q_flat := Vector2(q3.x - q0.x, q3.z - q0.z)
	if p_flat.dot(q_flat) <= 0.0:
		return {"ok": false}
	var scale := chord_q / chord_p
	var h0_len := Vector2(p1.x - p0.x, p1.z - p0.z).length() * scale
	var h1_len := Vector2(p3.x - p2.x, p3.z - p2.z).length() * scale
	var q1 := q0 + t0 * h0_len
	var q2 := q3 - t1 * h1_len
	# 竖向保持与主路一致的线性或平滑分布
	q1.y = q0.y + (p1.y - p0.y)
	q2.y = q3.y + (p2.y - p3.y)
	# 用中点偏移微调柄长（对非对称曲线提高等距精度）
	var tm := Bezier.flat_tangent(p0, p1, p2, p3, 0.5)
	var target_mid := Bezier.point(p0, p1, p2, p3, 0.5) + Bezier.right_of(tm) * lateral + up
	var cur_mid := Bezier.point(q0, q1, q2, q3, 0.5)
	var err_vec := Vector3(target_mid.x - cur_mid.x, 0.0, target_mid.z - cur_mid.z)
	var dir_sum := t0 - t1
	if dir_sum.length_squared() > 0.05:
		var delta_k := err_vec.dot(dir_sum) / (0.375 * dir_sum.length_squared())
		var nk0 := maxf(0.1, h0_len + delta_k)
		var nk1 := maxf(0.1, h1_len + delta_k)
		q1 = Vector3(q0.x + t0.x * nk0, q1.y, q0.z + t0.z * nk0)
		q2 = Vector3(q3.x - t1.x * nk1, q2.y, q3.z - t1.z * nk1)
	var pts := [q3, q2, q1, q0] if reverse else [q0, q1, q2, q3]
	return {"ok": true, "pts": pts, "q0": q0, "q3": q3, "dir_end": t1}
