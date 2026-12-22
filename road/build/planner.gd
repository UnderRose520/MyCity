extends RefCounted
## 施工方案：把工具输入变成路网修改。预览时在试算事务中执行并回滚，确认时正式提交。
## 见 docs/road/01“数据流”、03 §1 与 §4、04 §3.6。

const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Parallel = preload("res://road/build/parallel.gd")
const Validator = preload("res://road/build/validator.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Lut = preload("res://road/core/lut.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Junction = preload("res://road/core/junction.gd")


## 预览：试算后回滚。during 在回滚前调用（用于生成幽灵网格），参数为 plan。
static func preview(net, plan: Plan, during := Callable()) -> void:
	net.begin("preview", true)
	apply(net, plan)
	var d: Array = net.trial_dirty()
	plan.dirty_nodes = d[0]
	plan.dirty_segments = d[1]
	if during.is_valid():
		during.call(plan)
	net.rollback()


## 建造。成功返回 true（plan.end_node 等结果可用）。
static func build(net, plan: Plan, label := "画路") -> bool:
	net.begin(label)
	apply(net, plan)
	if not plan.ok:
		net.rollback()
		return false
	net.commit()
	return true


## 计算整条新路的控制点。见 03 §1。
static func shape_curve(plan: Plan, a: Vector3, b: Vector3) -> void:
	plan.p0 = a
	plan.p3 = b
	var span := b - a
	var ha := span / 3.0
	var hb := -span / 3.0
	var flat := Vector3(span.x, 0.0, span.z)
	var chord := flat.length()
	if plan.mode == Plan.Mode.COMPLEX:
		ha = plan.elbow - a
		hb = plan.exit_handle - b
	elif plan.mode == Plan.Mode.ARC:
		var length := 4.0 / 3.0 * tan(plan.sweep / 4.0) * plan.radius
		ha = Vector3(plan.center.z - a.z, 0, a.x - plan.center.x).normalized() * length
		hb = Vector3(b.z - plan.center.z, 0, plan.center.x - b.x).normalized() * length
	elif plan.mode == Plan.Mode.CURVE and plan.has_elbow:
		ha = plan.elbow - a
		hb = plan.elbow - b
		ha.y = 0.0
		hb.y = 0.0
		var longer := maxf(ha.length(), hb.length())
		var balance := smoothstep(0.5, 1.0, minf(ha.length(), hb.length()) / longer) if longer > 0 else 0.0
		var half_cos := cos(Bezier.signed_angle(ha, -hb) * 0.5)
		var factor := lerpf(2.0 / 3.0, 4.0 / 3.0 * half_cos / (1.0 + half_cos), balance)
		ha *= factor
		hb *= factor
	elif plan.mode == Plan.Mode.FREEFORM and plan.start_dir.length_squared() > 1e-8 and chord > 0.01:
		var d0 := Vector3(plan.start_dir.x, 0.0, plan.start_dir.z).normalized()
		var alpha := Bezier.signed_angle(d0, flat / chord)
		alpha = clampf(alpha, -PI * 0.5, PI * 0.5)
		var theta := 2.0 * alpha
		var d1v := Vector2(d0.x, d0.z).rotated(theta)
		var d1 := Vector3(d1v.x, 0.0, d1v.y)
		var k := Bezier.arc_handle(chord, theta)
		ha = d0 * k
		hb = -d1 * k
	ha.y = span.y / 3.0
	hb.y = -span.y / 3.0
	plan.p1 = a + ha
	plan.p2 = b + hb


static func _find_segment_at(net, pos: Vector3, hint: int) -> int:
	if hint != 0 and net.segments.has(hint):
		var c: Vector3 = net.lut(hint).closest(pos)
		if c.y < 0.5:
			return hint
	var best := 0
	var best_d := 0.5
	for sid in net.segments_near(pos, 1.0):
		var c: Vector3 = net.lut(sid).closest(pos)
		var q: Vector3 = net.lut(sid).at_t(c.x)
		if c.y < best_d and absf(q.y - pos.y) < Tuning.SAME_LEVEL_DY:
			best_d = c.y
			best = sid
	return best


## 在路段上 pos 处取得节点：靠近端点直接用端点；靠近“中间节点”时把它滑到 pos，
## 避免切出放不下路口的短段；否则拆分。new_hw 为接入道路的半宽。见 03 §4。
static func _node_on_segment(net, sid: int, pos: Vector3, new_hw := 8.0, rebalance := true) -> int:
	var l = net.lut(sid)
	var c: Vector3 = l.closest(pos)
	var s = net.segments[sid]
	if c.z < Tuning.MERGE_RADIUS:
		return s.a
	if l.length - c.z < Tuning.MERGE_RADIUS:
		return s.b
	var prof = net.profile_of(sid)
	var reach: float = new_hw + prof.corner_radius + prof.min_length
	var ends := [[s.a, c.z, l.length - c.z], [s.b, l.length - c.z, c.z]]
	ends.sort_custom(func(x, y): return x[1] < y[1])
	for e in ends:
		if e[1] <= reach and e[2] >= prof.min_length and _is_middle(net, e[0]):
			return _slide_middle(net, e[0], sid, c.x)
	var m: int = net.split_segment(sid, c.x)
	# 若拆分后的某侧短于 60 m 且远端为自动切分的中间节点，重新平分该侧与相邻段，
	# 使小角度高速分合流始终有足够导流空间。见 03 §4。
	if rebalance and net.nodes.has(m):
		for child_sid in net.nodes[m].segments.duplicate():
			_rebalance_middle(net, m, child_sid)
	return m


static func _rebalance_middle(net, junction_node: int, sid: int) -> void:
	if not net.segments.has(sid):
		return
	var s = net.segments[sid]
	var l1 = net.lut(sid)
	if l1.length >= 60.0:
		return
	var mid: int = s.other(junction_node)
	if not _is_middle(net, mid):
		return
	var oid := 0
	for other in net.nodes[mid].segments:
		if other != sid:
			oid = other
	if oid == 0:
		return
	var l2 = net.lut(oid)
	var total: float = l1.length + l2.length
	var prof = net.profile_of(sid)
	if total <= prof.max_segment_length:
		# 两段合起来不超过最大段长，且均为直线时，直接移除多余中间节点
		if net.is_straight(sid) and net.is_straight(oid):
			var far: int = net.segments[oid].other(mid)
			var a_n: int = junction_node if s.a == junction_node else far
			var b_n: int = far if s.a == junction_node else junction_node
			var mode: StringName = s.mode
			net.remove_segment(sid)
			net.remove_segment(oid)
			net.remove_node(mid)
			net.add_straight(a_n, b_n, s.profile, mode)
		return
	# 把中间节点 mid 滑到两段总长的中点（在较长的 oid 一侧）
	var target: float = total * 0.5 - l1.length
	if target > 4.0 and target < l2.length - 4.0:
		var o = net.segments[oid]
		var t_on_o: float = l2.t_at(target) if o.a == mid else l2.t_at(l2.length - target)
		_slide_middle(net, mid, oid, t_on_o)


static func _is_middle(net, nid: int) -> bool:
	return net.nodes[nid].segments.size() == 2 and net.shape(nid).kind == Junction.Kind.MIDDLE


## 把中间节点 m 沿路滑到路段 sid 的参数 t 处。sid 保留剩余部分（精确子曲线），
## m 另一侧的路段延长到新位置（圆弧近似，保持两端切向）。
static func _slide_middle(net, m: int, sid: int, t: float) -> int:
	var lut = net.lut(sid)
	var seg = net.segments[sid]
	var rem: Array
	var away: Vector3
	if seg.a == m:
		rem = Bezier.sub_curve(lut.p0, lut.p1, lut.p2, lut.p3, t, 1.0)
		away = lut.tangent_t(t)
	else:
		rem = Bezier.sub_curve(lut.p0, lut.p1, lut.p2, lut.p3, 0.0, t)
		away = -lut.tangent_t(t)
	var x: Vector3 = lut.at_t(t)
	var oid := 0
	for other in net.nodes[m].segments:
		if other != sid:
			oid = other
	var o = net.segments[oid]
	var far: int = o.other(m)
	var p: Vector3 = net.nodes[far].pos
	var hp: Vector3 = o.ha if o.a == far else o.hb
	net.move_node(m, x, false)
	net.set_handles(sid, rem[1] - rem[0], rem[2] - rem[3])
	var span := x - p
	var chord := Vector2(span.x, span.z).length()
	var dir_p := Vector3(hp.x, 0.0, hp.z)
	dir_p = dir_p.normalized() if dir_p.length_squared() > 1e-8 else Vector3(span.x, 0.0, span.z).normalized()
	var k := Bezier.arc_handle(chord, Bezier.signed_angle(dir_p, away))
	var h_p := dir_p * k
	var h_x := -away * k
	h_p.y = span.y / 3.0
	h_x.y = -span.y / 3.0
	if o.a == far:
		net.set_handles(oid, h_p, h_x)
	else:
		net.set_handles(oid, h_x, h_p)
	return m


static func _resolve(net, anchor: Anchor, new_hw: float) -> int:
	match anchor.kind:
		Anchor.Kind.NODE:
			return anchor.node if net.nodes.has(anchor.node) else 0
		Anchor.Kind.SEGMENT:
			var sid := _find_segment_at(net, anchor.pos, anchor.seg)
			if sid == 0:
				return 0
			return _node_on_segment(net, sid, anchor.pos, new_hw)
	return net.add_node(anchor.pos)


static func _long_arc(net, plan: Plan) -> void:
	var first_id: int = net.next_id
	var parts := ceili(absf(plan.sweep) / (PI * 0.5) - 0.00001)
	var offset := plan.start.pos - plan.center
	var previous := plan.start
	var companion := plan.companion_start
	for index in range(1, parts + 1):
		var piece := Plan.new()
		piece.profile = plan.profile
		piece.elev_mode = plan.elev_mode
		piece.mode = Plan.Mode.ARC
		piece.anarchy = plan.anarchy
		piece.parallel = plan.parallel
		piece.parallel_gap = plan.parallel_gap
		piece.parallel_reverse = plan.parallel_reverse
		piece.parallel_dy = plan.parallel_dy
		piece.companion_start = companion
		piece.center = plan.center
		piece.radius = plan.radius
		piece.sweep = plan.sweep / parts
		piece.start = previous
		piece.end = plan.end
		if index < parts:
			var seam := plan.center + offset.rotated(Vector3.DOWN, piece.sweep * index)
			seam.y = lerpf(plan.start.pos.y, plan.end.pos.y, float(index) / parts)
			piece.end = Anchor.free_at(seam)
		apply(net, piece)
		for code in piece.errors + piece.warnings:
			plan.add_error(code)
		if piece.end_node == 0:
			return
		if index == 1:
			plan.start_angle = piece.start_angle
			plan.p0 = piece.p0
			plan.p1 = piece.p1
		plan.p2 = piece.p2
		plan.p3 = piece.p3
		plan.length += piece.length
		plan.grade = piece.grade
		plan.new_segments.append_array(piece.new_segments)
		plan.new_nodes.append_array(piece.new_nodes)
		plan.companion_segments.append_array(piece.companion_segments)
		plan.end_dir = piece.end_dir
		plan.end_node = piece.end_node
		plan.companion_end_node = piece.companion_end_node
		plan.companion_end_dir = piece.companion_end_dir
		previous = Anchor.new()
		previous.kind = Anchor.Kind.NODE
		previous.node = piece.end_node
		previous.pos = piece.p3
		if piece.companion_end_node != 0:
			companion = Anchor.new()
			companion.kind = Anchor.Kind.NODE
			companion.node = piece.companion_end_node
			companion.pos = net.nodes[companion.node].pos
	Validator.validate(net, plan, first_id)
	plan.ok = plan.errors.is_empty()


## 在已开启的事务中执行方案并校验。
static func apply(net, plan: Plan) -> void:
	plan.errors = []
	plan.warnings = []
	plan.new_segments = PackedInt32Array()
	plan.new_nodes = PackedInt32Array()
	plan.companion_segments = PackedInt32Array()
	plan.max_grade = 0.0
	plan.length = 0.0
	plan.end_node = 0
	plan.grade = 0.0
	plan.start_angle = -1.0
	plan.ok = false
	var prof = Catalog.get_profile(plan.profile)
	if prof == null or plan.start == null or plan.end == null:
		plan.add_error("missing")
		return
	if plan.start.same_place(plan.end):
		plan.add_error("same_point")
		return
	if plan.mode == Plan.Mode.ARC and absf(plan.sweep) > PI * 0.5 + 0.00002:
		_long_arc(net, plan)
		return
	for anchor in [plan.start, plan.end]:
		if anchor.kind == Anchor.Kind.FREE:
			var rel_y: float = anchor.pos.y - Terrain.height_at(anchor.pos)
			if rel_y < Tuning.ELEVATION_MIN - 0.01:
				plan.add_error("below_ground")
			elif rel_y < -0.01 and plan.elev_mode in [&"ground", &"elevated", &"bridge"]:
				plan.add_error("below_ground")
	var first_id: int = net.next_id
	var a := _resolve(net, plan.start, prof.half_width())
	var b := _resolve(net, plan.end, prof.half_width())
	if a == 0 or b == 0:
		plan.add_error("missing")
		return
	if a == b:
		plan.add_error("same_point")
		return
	shape_curve(plan, net.nodes[a].pos, net.nodes[b].pos)
	if plan.mode == Plan.Mode.ARC:
		var offset := plan.p0 - plan.center
		var expected := Vector2(offset.x, offset.z).normalized().rotated(plan.sweep) * plan.radius
		if absf(Vector2(offset.x, offset.z).length() - plan.radius) > 0.001 or expected.distance_to(Vector2(plan.p3.x - plan.center.x, plan.p3.z - plan.center.z)) > 0.001:
			plan.add_error("arc_target")
			return
		for tip in [a, b]:
			if net.nodes[tip].segments.size() == 1:
				var handle := plan.p1 - plan.p0 if tip == a else plan.p2 - plan.p3
				handle.y = 0
				if handle.normalized().dot(net.end_dir(net.nodes[tip].segments[0], tip)) > -0.999999:
					plan.add_error("arc_tangent")
	if plan.mode == Plan.Mode.COMPLEX and (Vector2(plan.p1.x - plan.p0.x, plan.p1.z - plan.p0.z).is_zero_approx() or Vector2(plan.p2.x - plan.p3.x, plan.p2.z - plan.p3.z).is_zero_approx()):
		plan.add_error("zero_arm")
		return
	var whole := Lut.new(plan.p0, plan.p1, plan.p2, plan.p3, 1.0)
	plan.length = whole.length
	if not is_equal_approx(plan.p0.y, plan.p3.y):
		var run := 0.0
		for index in range(1, whole.pts.size()):
			var delta := whole.pts[index] - whole.pts[index - 1]
			run += Vector2(delta.x, delta.z).length()
		if run > 0.0:
			plan.grade = (plan.p3.y - plan.p0.y) / run
	var cuts := []
	if not plan.anarchy:
		cuts = _crossings(net, plan, whole, a, b, first_id)
	var marks := [[0.0, a]]
	marks.append_array(cuts)
	marks.append([1.0, b])
	for i in marks.size() - 1:
		var t0: float = marks[i][0]
		var t1: float = marks[i + 1][0]
		var n0: int = marks[i][1]
		var n1: int = marks[i + 1][1]
		if n0 == n1 or t1 - t0 < 1e-6:
			continue
		var sub := Bezier.sub_curve(plan.p0, plan.p1, plan.p2, plan.p3, t0, t1)
		_add_pieces(net, plan, sub, n0, n1, prof)
	plan.end_node = b
	plan.end_dir = Bezier.flat_tangent(plan.p0, plan.p1, plan.p2, plan.p3, 1.0)
	plan.companion_end_node = 0
	plan.companion_end_dir = Vector3.ZERO
	var comp_start := plan.new_segments.size()
	if plan.parallel:
		_add_parallel(net, plan, prof, first_id)
	for ci in range(comp_start, plan.new_segments.size()):
		plan.companion_segments.append(plan.new_segments[ci])
	if not plan.new_segments.is_empty():
		var first_seg := plan.new_segments[0]
		var d0: Vector3 = net.end_dir(first_seg, a)
		for sid in net.nodes[a].segments:
			if sid != first_seg and not plan.new_segments.has(sid):
				var ang := rad_to_deg(acos(clampf(d0.dot(net.end_dir(sid, a)), -1.0, 1.0)))
				plan.start_angle = ang if plan.start_angle < 0.0 else minf(plan.start_angle, ang)
	Validator.validate(net, plan, first_id)
	plan.ok = plan.errors.is_empty()


## 平行伴随道路（E-05）：生成偏移三次曲线并一起拆分、分段与校验。
static func _add_parallel(net, plan: Plan, prof, first_id: int) -> void:
	var lateral: float = 0.0 if (absf(plan.parallel_dy) > 0.01 and plan.parallel_gap <= 0.0) else -(prof.width() + plan.parallel_gap)
	var rev: bool = plan.parallel_reverse and prof.oneway
	var off := Parallel.offset_curve(plan.p0, plan.p1, plan.p2, plan.p3, lateral, plan.parallel_dy, rev)
	if not off.ok:
		plan.add_error("too_short")
		return
	var q0: Vector3 = off.q0
	var q3: Vector3 = off.q3
	var n_q0 := 0
	if plan.companion_start != null and plan.companion_start.kind == Anchor.Kind.NODE and net.nodes.has(plan.companion_start.node):
		n_q0 = plan.companion_start.node
	else:
		n_q0 = _snap_or_add(net, q0, plan)
	var n_q3 := _snap_or_add(net, q3, plan)
	if n_q0 == n_q3:
		plan.add_error("same_point")
		return
	var pts: Array = off.pts
	var ca := n_q3 if rev else n_q0
	var cb := n_q0 if rev else n_q3
	var pa: Vector3 = net.nodes[ca].pos
	var pb: Vector3 = net.nodes[cb].pos
	var p1: Vector3 = pa + (pts[1] - pts[0])
	var p2: Vector3 = pb + (pts[2] - pts[3])
	var c_whole := Lut.new(pa, p1, p2, pb, 1.0)
	var c_cuts := []
	if not plan.anarchy:
		c_cuts = _crossings(net, plan, c_whole, ca, cb, first_id)
	var marks := [[0.0, ca]]
	marks.append_array(c_cuts)
	marks.append([1.0, cb])
	for i in marks.size() - 1:
		var t0: float = marks[i][0]
		var t1: float = marks[i + 1][0]
		var n0: int = marks[i][1]
		var n1: int = marks[i + 1][1]
		if n0 == n1 or t1 - t0 < 1e-6:
			continue
		var sub := Bezier.sub_curve(pa, p1, p2, pb, t0, t1)
		_add_pieces(net, plan, sub, n0, n1, prof)
	plan.companion_end_node = n_q3
	plan.companion_end_dir = off.dir_end


static func _snap_or_add(net, pos: Vector3, plan: Plan) -> int:
	for nid in net.nodes_near(pos, 2.5):
		if absf(net.nodes[nid].pos.y - pos.y) < 0.5:
			return nid
	var id: int = net.add_node(pos)
	plan.new_nodes.append(id)
	return id


# 子曲线按最大路段长度等弧长切分后加入路网。
static func _add_pieces(net, plan: Plan, sub: Array, n0: int, n1: int, prof) -> void:
	var sl := Lut.new(sub[0], sub[1], sub[2], sub[3], 1.0)
	var pieces := maxi(1, ceili(sl.length / prof.max_segment_length - 1e-6))
	var prev_t := 0.0
	var prev_node := n0
	for k in range(1, pieces + 1):
		var t := 1.0 if k == pieces else sl.t_at(sl.length * k / pieces)
		var q := Bezier.sub_curve(sub[0], sub[1], sub[2], sub[3], prev_t, t)
		var next_node := n1
		if k < pieces:
			next_node = net.add_node(q[3])
			plan.new_nodes.append(next_node)
		var sid: int = net.add_segment(prev_node, next_node, q[1] - q[0], q[2] - q[3], plan.profile, plan.elev_mode)
		if sid != 0:
			plan.new_segments.append(sid)
		prev_t = t
		prev_node = next_node


# 与已有路段的交叉：平交返回拆分点 [[t, node], ...]（按 t 升序）；介于平交和立交之间的报净空不足。
static func _crossings(net, plan: Plan, whole: Lut, a: int, b: int, first_id: int) -> Array:
	var hw: float = Catalog.get_profile(plan.profile).half_width()
	var pa: Vector3 = net.nodes[a].pos
	var pb: Vector3 = net.nodes[b].pos
	var mine := Bezier.flat2(whole.pts)
	var hits := []
	for sid in net.segments_in(whole.aabb().grow(hw)):
		if sid >= first_id:
			continue
		var s = net.segments[sid]
		if s.a == a or s.b == a or s.a == b or s.b == b:
			continue
		var ol = net.lut(sid)
		for h in Bezier.all_intersections(mine, Bezier.flat2(ol.pts)):
			var i := int(h.x)
			var j := int(h.z)
			var t_new := lerpf(whole.ts[i], whole.ts[i + 1], h.y)
			var p_new := whole.pts[i].lerp(whole.pts[i + 1], h.y)
			var p_old: Vector3 = ol.pts[j].lerp(ol.pts[j + 1], h.w)
			var flat_a := Vector2(p_new.x - pa.x, p_new.z - pa.z).length()
			var flat_b := Vector2(p_new.x - pb.x, p_new.z - pb.z).length()
			if flat_a < Tuning.MERGE_RADIUS or flat_b < Tuning.MERGE_RADIUS:
				continue
			var dy := absf(p_new.y - p_old.y)
			if dy < Tuning.SAME_LEVEL_DY:
				hits.append([t_new, sid, p_old])
			elif dy < Tuning.CLEARANCE:
				plan.add_error("clearance")
	hits.sort_custom(func(x, y): return x[0] < y[0])
	var out := []
	for h in hits:
		var sid := _find_segment_at(net, h[2], h[1])
		if sid == 0:
			continue
		var node := _node_on_segment(net, sid, h[2], hw, false)
		if node == a or node == b:
			continue
		if not out.is_empty() and out[-1][1] == node:
			continue
		out.append([h[0], node])
	for item in out:
		var m: int = item[1]
		if net.nodes.has(m):
			for child_sid in net.nodes[m].segments.duplicate():
				_rebalance_middle(net, m, child_sid)
	return out
