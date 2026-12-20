extends RefCounted
## 一键环岛施工：空地建标准圆环，或在已有路口节点处裁切引道改建环岛。
## 见 docs/road/04 §3.8（E-06）。

const Plan = preload("res://road/build/plan.gd")
const Validator = preload("res://road/build/validator.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Junction = preload("res://road/core/junction.gd")
const Lut = preload("res://road/core/lut.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")


class Spec extends RefCounted:
	var center := Vector3.ZERO
	var radius := Tuning.ROUNDABOUT_DEFAULT
	var profile: StringName = &"oneway_small"
	var elev_mode: StringName = &"auto"
	var target_node := 0
	var anarchy := false


static func preview(net, spec: Spec, during := Callable()) -> Plan:
	var plan := Plan.new()
	plan.profile = spec.profile
	plan.elev_mode = spec.elev_mode
	plan.anarchy = spec.anarchy
	net.begin("roundabout_preview", true)
	apply(net, spec, plan)
	var d: Array = net.trial_dirty()
	plan.dirty_nodes = d[0]
	plan.dirty_segments = d[1]
	if during.is_valid():
		during.call(plan)
	net.rollback()
	return plan


static func build(net, spec: Spec, label := "环岛") -> Plan:
	var plan := Plan.new()
	plan.profile = spec.profile
	plan.elev_mode = spec.elev_mode
	plan.anarchy = spec.anarchy
	net.begin(label)
	apply(net, spec, plan)
	if not plan.ok:
		net.rollback()
		return plan
	net.commit()
	return plan


## 找路段 lut 从节点 at_start 端出发、水平距 center 等于 radius 的参数 t；找不到返回 -1。
static func _circle_hit_t(lut, center: Vector3, radius: float, from_start: bool) -> float:
	var c2 := Vector2(center.x, center.z)
	var samples := 64
	var prev_t := 0.0 if from_start else 1.0
	var prev_p: Vector3 = lut.at_t(prev_t)
	var prev_d := Vector2(prev_p.x, prev_p.z).distance_to(c2) - radius
	for i in range(1, samples + 1):
		var t := float(i) / samples if from_start else 1.0 - float(i) / samples
		var p: Vector3 = lut.at_t(t)
		var d := Vector2(p.x, p.z).distance_to(c2) - radius
		if prev_d <= 0.0 and d >= 0.0:
			var lo := prev_t
			var hi := t
			for _iter in 12:
				var mid := (lo + hi) * 0.5
				var mp: Vector3 = lut.at_t(mid)
				if Vector2(mp.x, mp.z).distance_to(c2) < radius:
					lo = mid
				else:
					hi = mid
			return (lo + hi) * 0.5
		prev_t = t
		prev_d = d
	return -1.0


static func apply(net, spec: Spec, plan: Plan) -> void:
	plan.errors = []
	plan.warnings = []
	plan.new_segments = PackedInt32Array()
	plan.new_nodes = PackedInt32Array()
	plan.ok = false
	var prof = Catalog.get_profile(spec.profile)
	if prof == null:
		plan.add_error("missing")
		return
	var r := clampf(spec.radius, Tuning.ROUNDABOUT_MIN, Tuning.ROUNDABOUT_MAX)
	var center := spec.center
	if spec.target_node != 0:
		if not net.nodes.has(spec.target_node):
			plan.add_error("missing")
			return
		center = net.nodes[spec.target_node].pos
	var rel_y: float = center.y - Terrain.height_at(center)
	if rel_y < Tuning.ELEVATION_MIN - 0.01 or (rel_y < -0.01 and spec.elev_mode in [&"ground", &"elevated", &"bridge"]):
		plan.add_error("below_ground")
	var first_id: int = net.next_id

	# 收集既有引道（若为改建路口）：遇自动切分的中间节点自动跨过或吸收，避免留短桩。见 04 §3.8。
	var arms := []   # {angle, pos, far, profile, mode, from_start, sub}
	var drop_nodes := {}
	var drop_segs := {}
	if spec.target_node != 0:
		drop_nodes[spec.target_node] = true
		for start_sid in net.nodes[spec.target_node].segments.duplicate():
			var arm_info := _trace_arm(net, spec.target_node, start_sid, center, r, prof, drop_nodes, drop_segs)
			if arm_info.is_empty():
				plan.add_error("too_short")
				return
			arms.append(arm_info)
		for sid in drop_segs:
			net.remove_segment(sid)
		for nid in drop_nodes:
			if net.nodes.has(nid):
				net.remove_node(nid)

	# 构造圆环节点列表（逆时针 = 角度递减，符合右侧通行）
	var ring_entries := []   # {angle: float, arm: Dictionary or null}
	if arms.is_empty():
		var count := 4 if (TAU * r / 4.0) <= prof.max_segment_length else 8
		for k in count:
			ring_entries.append({"angle": -float(k) * TAU / count, "arm": null})
	else:
		# 按角度降序排列（逆时针）
		arms.sort_custom(func(x, y): return x.angle > y.angle)
		var m := arms.size()
		for i in m:
			var cur: Dictionary = arms[i]
			var nxt: Dictionary = arms[(i + 1) % m]
			ring_entries.append({"angle": cur.angle, "arm": cur})
			var gap := fposmod(cur.angle - nxt.angle, TAU)
			if m == 1:
				gap = TAU
			elif gap < 1e-4:
				plan.add_error("too_short")
				return
			var arc_len := gap * r
			if arc_len < prof.min_length:
				plan.add_error("too_short")
				return
			var pieces := maxi(1, maxi(ceili(gap / (PI * 0.5 + 0.01)), ceili(arc_len / prof.max_segment_length)))
			for k in range(1, pieces):
				var ang: float = float(cur.angle) - gap * float(k) / pieces
				ring_entries.append({"angle": ang, "arm": null})

	# 创建环上节点并接回引道
	var ring_nodes := PackedInt32Array()
	for entry in ring_entries:
		var ang: float = entry.angle
		var p := Vector3(center.x + cos(ang) * r, center.y, center.z + sin(ang) * r)
		var nid: int = net.add_node(p)
		ring_nodes.append(nid)
		plan.new_nodes.append(nid)
		if entry.arm != null:
			var arm: Dictionary = entry.arm
			var sub: Array = arm.sub
			var arm_prof = Catalog.get_profile(arm.profile)
			var pts_dir: Array = sub.duplicate() if arm.from_start else [sub[3], sub[2], sub[1], sub[0]]
			var dy_p: float = p.y - pts_dir[0].y
			pts_dir[0] = p
			if absf(dy_p) > 1e-4:
				pts_dir[1] = Vector3(pts_dir[1].x, pts_dir[1].y + dy_p * (2.0 / 3.0), pts_dir[1].z)
				pts_dir[2] = Vector3(pts_dir[2].x, pts_dir[2].y + dy_p * (1.0 / 3.0), pts_dir[2].z)
			# 若吸收中间节点后单段超过最大长度，按弧长等分接回
			var sl := Lut.new(pts_dir[0], pts_dir[1], pts_dir[2], pts_dir[3], 2.0)
			var pieces := maxi(1, ceili(sl.length / arm_prof.max_segment_length - 1e-6))
			var prev_t := 0.0
			var prev_n := nid
			for k in range(1, pieces + 1):
				var tk := 1.0 if k == pieces else sl.t_at(sl.length * k / pieces)
				var q := Bezier.sub_curve(pts_dir[0], pts_dir[1], pts_dir[2], pts_dir[3], prev_t, tk)
				var next_n: int = arm.far if k == pieces else net.add_node(q[3])
				if k < pieces:
					plan.new_nodes.append(next_n)
				var sid: int
				if arm.from_start:
					sid = net.add_segment(prev_n, next_n, q[1] - q[0], q[2] - q[3], arm.profile, arm.mode)
				else:
					sid = net.add_segment(next_n, prev_n, q[2] - q[3], q[1] - q[0], arm.profile, arm.mode)
				if sid != 0:
					plan.new_segments.append(sid)
				prev_t = tk
				prev_n = next_n

	# 连接圆环各段（精确圆弧三次贝塞尔）
	var rn := ring_nodes.size()
	plan.length = TAU * r
	for i in rn:
		var j := (i + 1) % rn
		var a_id := ring_nodes[i]
		var b_id := ring_nodes[j]
		var ang_a: float = ring_entries[i].angle
		var ang_b: float = ring_entries[j].angle
		var dtheta := fposmod(ang_a - ang_b, TAU)
		if dtheta < 1e-4:
			dtheta = TAU
		var dir_a := Vector3(sin(ang_a), 0.0, -cos(ang_a))
		var dir_b := Vector3(sin(ang_b), 0.0, -cos(ang_b))
		var k_arc := (4.0 / 3.0) * tan(dtheta * 0.25) * r
		var sid: int = net.add_segment(a_id, b_id, dir_a * k_arc, -dir_b * k_arc, spec.profile, spec.elev_mode)
		if sid != 0:
			plan.new_segments.append(sid)

	Validator.validate(net, plan, first_id)
	plan.ok = plan.errors.is_empty()


## 沿一条引道向外寻找与半径 r 圆周的交点；遇自动切分的中间节点若被圈吞入或离圆周太近则一并吸收。
static func _trace_arm(net, start_node: int, first_sid: int, center: Vector3, r: float, ring_prof, drop_nodes: Dictionary, drop_segs: Dictionary) -> Dictionary:
	var cur_node := start_node
	var cur_sid := first_sid
	var c2 := Vector2(center.x, center.z)
	for _guard in 16:
		var s = net.segments[cur_sid]
		var arm_prof = net.profile_of(cur_sid)
		var lut = net.lut(cur_sid)
		var from_start: bool = s.a == cur_node
		var far: int = s.b if from_start else s.a
		var far_p: Vector3 = net.nodes[far].pos
		drop_segs[cur_sid] = true
		var hit_t := _circle_hit_t(lut, center, r, from_start)
		if hit_t < 0.0:
			# 整段仍在圆内：若远端是中间节点则继续向外走
			if net.nodes[far].segments.size() == 2 and net.shape(far).kind == Junction.Kind.MIDDLE:
				drop_nodes[far] = true
				var next_sid := 0
				for os in net.nodes[far].segments:
					if os != cur_sid:
						next_sid = os
				if next_sid == 0:
					return {}
				cur_node = far
				cur_sid = next_sid
				continue
			return {}
		var sub := Bezier.sub_curve(lut.p0, lut.p1, lut.p2, lut.p3, hit_t, 1.0) if from_start else Bezier.sub_curve(lut.p0, lut.p1, lut.p2, lut.p3, 0.0, hit_t)
		var hit_p: Vector3 = sub[0] if from_start else sub[3]
		var rem_len := Vector2(far_p.x - hit_p.x, far_p.z - hit_p.z).length()
		var need_margin: float = ring_prof.half_width() + arm_prof.corner_radius + arm_prof.min_length + 6.0
		# 若远端是自动切分的中间节点且剩余段太短，合并下一段避免留短桩
		if rem_len < need_margin and net.nodes[far].segments.size() == 2 and net.shape(far).kind == Junction.Kind.MIDDLE:
			var next_sid := 0
			for os in net.nodes[far].segments:
				if os != cur_sid:
					next_sid = os
			if next_sid != 0:
				var ns = net.segments[next_sid]
				var nfar: int = ns.other(far)
				var nfar_p: Vector3 = net.nodes[nfar].pos
				var d_in: Vector3 = lut.tangent_t(hit_t) if from_start else -lut.tangent_t(hit_t)
				var d_out: Vector3 = -net.end_dir(next_sid, nfar)
				var span := nfar_p - hit_p
				var chord := Vector2(span.x, span.z).length()
				var k := Bezier.arc_handle(chord, Bezier.signed_angle(d_in, d_out))
				var h0 := Vector3(d_in.x * k, span.y / 3.0, d_in.z * k)
				var h1 := Vector3(-d_out.x * k, -span.y / 3.0, -d_out.z * k)
				drop_nodes[far] = true
				drop_segs[next_sid] = true
				far = nfar
				sub = [hit_p, hit_p + h0, nfar_p + h1, nfar_p] if from_start else [nfar_p, nfar_p + h1, hit_p + h0, hit_p]
		return {
			"angle": atan2(hit_p.z - center.z, hit_p.x - center.x),
			"pos": Vector3(hit_p.x, center.y, hit_p.z),
			"far": far,
			"profile": s.profile,
			"mode": s.mode,
			"from_start": from_start,
			"sub": sub,
		}
	return {}
