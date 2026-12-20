extends RefCounted
## 路段、节点、桥墩的网格生成。只读 network。见 docs/road/03 §3。

const Bezier = preload("res://road/core/bezier.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Junction = preload("res://road/core/junction.gd")
const Lanes = preload("res://road/core/lanes.gd")
const Mat = preload("res://road/view/materials.gd")
const Batch = preload("res://road/view/batch.gd")

const UP := Vector3.UP
const MARK_LIFT := 0.025
const PARAPET_W := 0.4
const PARAPET_H := 1.0
const PORTAL_DEPTH := -5.2   # 隧道顶板起始埋深 m


## 收集所有下沉隧道引道（resolve_mode == &"slope" 且穿过地面至 PORTAL_DEPTH）的地表挖洞定向矩形。
## 返回 [Array[Vector4] pos(cx,cz,dx,dz), Array[Vector4] size(half_len,half_w,0,0)]，最多 32 个。见 03 §2.8。
static func collect_cutouts(net, max_count := 32) -> Array:
	var pos_arr: Array[Vector4] = []
	var size_arr: Array[Vector4] = []
	for sid in net.segments:
		if pos_arr.size() >= max_count:
			break
		if resolve_mode(net, sid) != &"slope":
			continue
		var seg = net.segments[sid]
		var ha_end := node_height(net, seg.a)
		var hb_end := node_height(net, seg.b)
		if ha_end >= -0.08 and hb_end >= -0.08:
			continue
		var prof = net.profile_of(sid)
		var lut = net.lut(sid)
		var s0: float = net.trim(sid, seg.a)
		var s1: float = lut.length - net.trim(sid, seg.b)
		if s1 - s0 <= 0.1:
			continue
		var frames := _frames(net, sid, lut, s0, s1, &"slope")
		var cs: PackedVector3Array = frames[0]
		var hw: float = prof.half_width() + 0.15
		# 收集该段上所有落入 [PORTAL_DEPTH, -0.08] 的连续区间（与 -0.04 起墙的护壁无缝衔接）
		var span_a := Vector3.ZERO
		var span_b := Vector3.ZERO
		var span_dir := Vector2.ZERO
		var has_span := false
		for i in cs.size() - 1:
			var a := cs[i]
			var b := cs[i + 1]
			var ha := a.y - Terrain.height_at(a)
			var hb := b.y - Terrain.height_at(b)
			if maxf(ha, hb) <= PORTAL_DEPTH or minf(ha, hb) >= -0.08:
				if has_span:
					_push_cutout(pos_arr, size_arr, span_a, span_b, hw, max_count)
					has_span = false
				continue
			var t0 := 0.0
			var t1 := 1.0
			var dh := hb - ha
			if absf(dh) > 1e-5:
				var t_top := clampf((-0.08 - ha) / dh, 0.0, 1.0)
				var t_bot := clampf((PORTAL_DEPTH - ha) / dh, 0.0, 1.0)
				if dh < 0.0:
					t0 = maxf(0.0, t_top)
					t1 = minf(1.0, t_bot)
				else:
					t0 = maxf(0.0, t_bot)
					t1 = minf(1.0, t_top)
			if t1 - t0 < 1e-4:
				continue
			var pa := a.lerp(b, t0)
			var pb := a.lerp(b, t1)
			var seg_v := Vector2(pb.x - pa.x, pb.z - pa.z)
			if seg_v.length() < 0.1:
				continue
			var d := seg_v.normalized()
			if has_span and span_dir.dot(d) > 0.998 and Vector2(pa.x - span_b.x, pa.z - span_b.z).length() < 0.3:
				span_b = pb
			else:
				if has_span:
					_push_cutout(pos_arr, size_arr, span_a, span_b, hw, max_count)
				span_a = pa
				span_b = pb
				span_dir = d
				has_span = true
		if has_span:
			_push_cutout(pos_arr, size_arr, span_a, span_b, hw, max_count)
	return [pos_arr, size_arr]


static func _push_cutout(pos_arr: Array[Vector4], size_arr: Array[Vector4], pa: Vector3, pb: Vector3, hw: float, max_count: int) -> void:
	if pos_arr.size() >= max_count:
		return
	var v := Vector2(pb.x - pa.x, pb.z - pa.z)
	var length := v.length()
	if length < 0.2:
		return
	var d := v / length
	var mid := (pa + pb) * 0.5
	pos_arr.append(Vector4(mid.x, mid.z, d.x, d.y))
	size_arr.append(Vector4(length * 0.5 + 0.15, hw, 0.0, 0.0))


static func node_height(net, nid: int) -> float:
	var p: Vector3 = net.nodes[nid].pos
	return p.y - Terrain.height_at(p)


## 解析路段最终形态：&"ground" | &"slope" | &"elevated" | &"bridge" | &"tunnel"。见 03 §3.1。
static func resolve_mode(net, sid: int) -> StringName:
	var s = net.segments[sid]
	if s.mode != &"auto":
		return s.mode
	var ha := node_height(net, s.a)
	var hb := node_height(net, s.b)
	var hi := maxf(ha, hb)
	var lo := minf(ha, hb)
	if hi <= -Tuning.TUNNEL_MIN:
		return &"tunnel"
	if lo <= -Tuning.TUNNEL_MIN:
		return &"slope"
	if hi >= Tuning.BRIDGE_AUTO_MIN:
		return &"bridge"
	if hi >= Tuning.ELEVATED_MIN:
		return &"elevated"
	return &"ground"


static func segment_elevated(net, sid: int) -> bool:
	var m := resolve_mode(net, sid)
	return m == &"elevated" or m == &"bridge"


static func node_elevated(net, nid: int) -> bool:
	var segs: PackedInt32Array = net.nodes[nid].segments
	if segs.is_empty():
		return false
	if node_height(net, nid) >= Tuning.ELEVATED_MIN:
		for sid in segs:
			if segment_elevated(net, sid):
				return true
		return false
	for sid in segs:
		var m: StringName = net.segments[sid].mode
		if m != &"elevated" and m != &"bridge":
			return false
	return true


## 高架形态的部件：没有护栏的资源在两侧外缘加护栏。见 05 §3。
static func effective_parts(prof, elevated: bool) -> Array:
	if not elevated or prof.has_barrier():
		return prof.parts
	var parts: Array = prof.parts.duplicate(true)
	var first: Dictionary = parts[0]
	var last: Dictionary = parts[-1]
	var out := [{"kind": "barrier", "x0": first.x0, "x1": first.x0 + PARAPET_W, "h": PARAPET_H}]
	first.x0 += PARAPET_W
	last.x1 -= PARAPET_W
	out.append_array(parts)
	out.append({"kind": "barrier", "x0": last.x1, "x1": last.x1 + PARAPET_W, "h": PARAPET_H})
	return out


# ---------------------------------------------------------------- 路段

static func build_segment(net, sid: int, lit: Batch, mark: Batch, with_marks := true) -> void:
	var seg = net.segments[sid]
	var prof = net.profile_of(sid)
	var lut = net.lut(sid)
	var s0: float = net.trim(sid, seg.a)
	var s1: float = lut.length - net.trim(sid, seg.b)
	var rmode := resolve_mode(net, sid)
	var elevated := rmode == &"elevated" or rmode == &"bridge"
	if s1 - s0 > 0.05:
		var highway: bool = prof.category == "highway"
		var parts := effective_parts(prof, elevated)
		var frames := _frames(net, sid, lut, s0, s1, rmode)
		var cs: PackedVector3Array = frames[0]
		var rs: PackedVector3Array = frames[1]
		var n := cs.size()
		var thickness: float = prof.deck_thickness + (0.6 if rmode == &"bridge" else 0.0)
		for pi in parts.size():
			var part: Dictionary = parts[pi]
			var color := Mat.part_color(part.kind, highway)
			var lift: Vector3 = UP * float(part.h)
			var x0: float = part.x0
			var x1: float = part.x1
			for i in n - 1:
				lit.quad(cs[i] + rs[i] * x0 + lift, cs[i + 1] + rs[i + 1] * x0 + lift,
					cs[i + 1] + rs[i + 1] * x1 + lift, cs[i] + rs[i] * x1 + lift, color, UP)
			# 部件之间的立面
			if pi > 0:
				var prev: Dictionary = parts[pi - 1]
				if absf(prev.h - part.h) > 0.01:
					var face := -1.0 if part.h < prev.h else 1.0  # 朝向较低一侧
					_side(lit, cs, rs, part.x0, maxf(prev.h, part.h), minf(prev.h, part.h), face, Mat.CURB)
		# 外侧立面：高架/桥到梁底，坡道到地面（地上挡墙/地下护壁），地面到路基
		var left: Dictionary = parts[0]
		var right: Dictionary = parts[-1]
		_outer_side(lit, cs, rs, left.x0, left.h, -1.0, rmode, thickness)
		_outer_side(lit, cs, rs, right.x1, right.h, 1.0, rmode, thickness)
		if elevated:
			var down := UP * -thickness
			var soffit := Mat.BRIDGE_STEEL if rmode == &"bridge" else Mat.CONCRETE
			for i in n - 1:
				lit.quad(cs[i] + rs[i] * left.x0 + down, cs[i + 1] + rs[i + 1] * left.x0 + down,
					cs[i + 1] + rs[i + 1] * right.x1 + down, cs[i] + rs[i] * right.x1 + down, soffit, -UP)
		if rmode == &"bridge":
			_bridge_arches(lit, cs, rs, left.x0, right.x1, left.h, right.h)
		elif rmode == &"tunnel":
			_tunnel_shell(lit, cs, rs, left.x0, right.x1, 0, n - 1)
		elif rmode == &"slope":
			_slope_portals(lit, cs, rs, left.x0, right.x1)
		if with_marks:
			_markings(mark, frames, s0, s1, prof, net, sid)
	if elevated:
		_segment_pillars(lit, net, sid, rmode)


# 采样中线点、右向量与弧长。直线路段只需两端（桥梁/坡道加密以便画拱肋与隧道口）。见 03 §3.1。
static func _frames(net, sid: int, lut, s0: float, s1: float, rmode: StringName = &"ground") -> Array:
	var length := s1 - s0
	var n := 1
	if rmode == &"bridge":
		n = maxi(8, ceili(length / 8.0))
	elif rmode == &"slope":
		n = maxi(4, ceili(length / 8.0))
	if not net.is_straight(sid):
		var turn := 0.0
		var prev: Vector3 = lut.tangent(s0)
		var probes := maxi(2, ceili(length / 8.0))
		for k in range(1, probes + 1):
			var d: Vector3 = lut.tangent(lerpf(s0, s1, float(k) / probes))
			turn += absf(Bezier.signed_angle(prev, d))
			prev = d
		n = maxi(n, maxi(1, ceili(rad_to_deg(turn) / 3.0)))
		if _vertical_curved(net, sid):
			n = maxi(n, ceili(length / 4.0))
		n = maxi(n, ceili(length / 24.0))
	var seg = net.segments[sid]
	var flat_a: bool = bool(net.nodes[seg.a].overrides.get("flat", false)) and s0 > 0.01
	var flat_b: bool = bool(net.nodes[seg.b].overrides.get("flat", false)) and (lut.length - s1) > 0.01
	if flat_a or flat_b:
		n = maxi(n, ceili(length / 8.0))
	var cs := PackedVector3Array()
	var rs := PackedVector3Array()
	var ss := PackedFloat32Array()
	cs.resize(n + 1)
	rs.resize(n + 1)
	ss.resize(n + 1)
	var ya: float = net.nodes[seg.a].pos.y
	var yb: float = net.nodes[seg.b].pos.y
	var blend_len := minf(12.0, length * 0.5)
	for i in n + 1:
		var s := lerpf(s0, s1, float(i) / n)
		var t: float = lut.t_at(s)
		var pt: Vector3 = lut.at_t(t)
		if flat_a and blend_len > 0.01 and s - s0 < blend_len:
			var w := clampf((s - s0) / blend_len, 0.0, 1.0)
			pt.y = lerpf(ya, pt.y, w * w * (3.0 - 2.0 * w))
		elif flat_b and blend_len > 0.01 and s1 - s < blend_len:
			var w := clampf((s1 - s) / blend_len, 0.0, 1.0)
			pt.y = lerpf(yb, pt.y, w * w * (3.0 - 2.0 * w))
		cs[i] = pt
		rs[i] = Bezier.right_of(lut.tangent_t(t))
		ss[i] = s
	return [cs, rs, ss]


static func _vertical_curved(net, sid: int) -> bool:
	var s = net.segments[sid]
	var dy: float = net.nodes[s.b].pos.y - net.nodes[s.a].pos.y
	return absf(s.ha.y - dy / 3.0) > 0.01 or absf(s.hb.y + dy / 3.0) > 0.01


static func _side(lit: Batch, cs: PackedVector3Array, rs: PackedVector3Array, x: float, top: float, bottom: float, face: float, color: Color) -> void:
	for i in cs.size() - 1:
		var a := cs[i] + rs[i] * x
		var b := cs[i + 1] + rs[i + 1] * x
		lit.quad(a + UP * top, b + UP * top, b + UP * bottom, a + UP * bottom, color, rs[i] * face)


static func _outer_side(lit: Batch, cs: PackedVector3Array, rs: PackedVector3Array, x: float, h: float, face: float, rmode: StringName, thickness: float) -> void:
	var elevated := rmode == &"elevated" or rmode == &"bridge"
	for i in cs.size() - 1:
		var a := cs[i] + rs[i] * x
		var b := cs[i + 1] + rs[i + 1] * x
		var ga := Terrain.height_at(a)
		var gb := Terrain.height_at(b)
		if rmode == &"slope" and (a.y < ga - 0.04 or b.y < gb - 0.04):
			# 下沉坡道：埋深未到隧道顶板前画混凝土护壁，精确在 PORTAL_DEPTH 截断进入隧道管廊。见 03 §3.1。
			var ha := a.y - ga
			var hb := b.y - gb
			if ha <= PORTAL_DEPTH and hb <= PORTAL_DEPTH:
				continue
			var pa := a
			var pb := b
			var ra := rs[i]
			var rb := rs[i + 1]
			var g_a := ga
			var g_b := gb
			if (ha <= PORTAL_DEPTH) != (hb <= PORTAL_DEPTH):
				var w := (PORTAL_DEPTH - ha) / (hb - ha)
				var mid := a.lerp(b, w)
				var r_mid := ra.lerp(rb, w).normalized()
				var g_mid := Terrain.height_at(mid)
				if ha <= PORTAL_DEPTH:
					pa = mid
					ra = r_mid
					g_a = g_mid
				else:
					pb = mid
					rb = r_mid
					g_b = g_mid
			var ta := maxf(h, g_a - pa.y + 0.4)
			var tb := maxf(h, g_b - pb.y + 0.4)
			lit.quad(pa + UP * ta, pb + UP * ta, pb, pa, Mat.CONCRETE, -ra * face)
			var cap_out := ra * (face * 0.5)
			var cap_out_b := rb * (face * 0.5)
			lit.quad(pa + UP * ta, pb + UP * ta, pb + cap_out_b + UP * ta, pa + cap_out + UP * ta, Mat.DECK_SIDE, UP)
			continue
		var ba := -thickness if elevated else minf(0.0, ga - a.y)
		var bb := -thickness if elevated else minf(0.0, gb - b.y)
		var color := Mat.BRIDGE_STEEL if rmode == &"bridge" else (Mat.DECK_SIDE if elevated else (Mat.CONCRETE if rmode == &"slope" else (Mat.EMBANKMENT if ba < -0.05 or bb < -0.05 else Mat.CURB)))
		if h - ba < 0.01 and h - bb < 0.01:
			continue
		lit.quad(a + UP * h, b + UP * h, b + UP * bb, a + UP * ba, color, rs[i] * face)


# 桥梁形态：两侧抛物线拱肋 + 竖直吊杆。见 03 §3.1（E-02）。
static func _bridge_arches(lit: Batch, cs: PackedVector3Array, rs: PackedVector3Array, x_left: float, x_right: float, h_left: float, h_right: float) -> void:
	var n := cs.size()
	if n < 3:
		return
	var span := cs[0].distance_to(cs[n - 1])
	var rise := clampf(span * 0.14, 3.0, 11.0)
	for side_pair in [[x_left + 0.2, h_left, -1.0], [x_right - 0.2, h_right, 1.0]]:
		var x: float = side_pair[0]
		var base_h: float = side_pair[1]
		var prev_top := Vector3.ZERO
		for i in n:
			var u := float(i) / (n - 1)
			var arch_y := base_h + 4.0 * rise * u * (1.0 - u)
			var base := cs[i] + rs[i] * x
			var top := base + UP * arch_y
			if i > 0:
				var f := (top - prev_top).normalized()
				var mid := (prev_top + top) * 0.5
				lit.box(mid, rs[i] * 0.22, UP * 0.3, f * (prev_top.distance_to(top) * 0.5 + 0.1), Mat.BRIDGE_ARCH)
			if i > 0 and i < n - 1:
				var rod_h := arch_y - base_h
				if rod_h > 0.6:
					var fh := Vector3(cs[i + 1].x - cs[i - 1].x, 0.0, cs[i + 1].z - cs[i - 1].z)
					fh = fh.normalized() if fh.length_squared() > 1e-8 else Vector3.FORWARD
					lit.box(base + UP * (base_h + rod_h * 0.5), rs[i] * 0.12, UP * (rod_h * 0.5), fh * 0.12, Mat.BRIDGE_STEEL)
			prev_top = top


# 隧道管廊：两侧墙体与拱顶（地下段可视化）。见 03 §3.1（E-02）。
static func _tunnel_shell_seg(lit: Batch, c0: Vector3, r0: Vector3, c1: Vector3, r1: Vector3, x_left: float, x_right: float) -> void:
	const WALL_H := 5.2
	const ROOF_H := 6.4
	var cl := c0 + r0 * x_left
	var cr := c0 + r0 * x_right
	var nl := c1 + r1 * x_left
	var nr := c1 + r1 * x_right
	var cm := (cl + cr) * 0.5
	var nm := (nl + nr) * 0.5
	lit.quad(cl + UP * WALL_H, nl + UP * WALL_H, nl, cl, Mat.TUNNEL_WALL, -r0)
	lit.quad(cr + UP * WALL_H, nr + UP * WALL_H, nr, cr, Mat.TUNNEL_WALL, r0)
	lit.quad(cl + UP * WALL_H, nl + UP * WALL_H, nm + UP * ROOF_H, cm + UP * ROOF_H, Mat.TUNNEL_WALL, UP)
	lit.quad(cm + UP * ROOF_H, nm + UP * ROOF_H, nr + UP * WALL_H, cr + UP * WALL_H, Mat.TUNNEL_WALL, UP)


static func _tunnel_shell(lit: Batch, cs: PackedVector3Array, rs: PackedVector3Array, x_left: float, x_right: float, i0: int, i1: int) -> void:
	for i in range(i0, i1):
		_tunnel_shell_seg(lit, cs[i], rs[i], cs[i + 1], rs[i + 1], x_left, x_right)


# 隧道洞门：在地面与地下交界处竖立混凝土洞门框与暗色洞口。
static func _tunnel_portal(lit: Batch, pos: Vector3, dir: Vector3, x_left: float, x_right: float) -> void:
	var f := Vector3(dir.x, 0.0, dir.z)
	f = f.normalized() if f.length_squared() > 1e-8 else Vector3.FORWARD
	var r := Bezier.right_of(f)
	var ground := Terrain.height_at(pos)
	var wall_top := maxf(pos.y + 6.6, ground + 1.4)
	var width := x_right - x_left
	var center := pos + r * ((x_left + x_right) * 0.5)
	# 左右边墩
	var pier_h := maxf(1.0, wall_top - pos.y)
	for side_x: float in [x_left - 0.7, x_right + 0.7]:
		var p: Vector3 = pos + r * side_x
		lit.box(Vector3(p.x, pos.y + pier_h * 0.5, p.z), r * 0.7, UP * (pier_h * 0.5), f * 0.9, Mat.CONCRETE)
	# 洞门过梁
	var beam_y := pos.y + 5.2
	var beam_h := maxf(1.2, wall_top - beam_y)
	lit.box(Vector3(center.x, beam_y + beam_h * 0.5, center.z), r * (width * 0.5 + 1.4), UP * (beam_h * 0.5), f * 0.9, Mat.DECK_SIDE)


# 下沉坡道中自动在埋深穿过 PORTAL_DEPTH 处无缝切换为隧道并立洞门（无顶板缺口）。
static func _slope_portals(lit: Batch, cs: PackedVector3Array, rs: PackedVector3Array, x_left: float, x_right: float) -> void:
	for i in cs.size() - 1:
		var ha := cs[i].y - Terrain.height_at(cs[i])
		var hb := cs[i + 1].y - Terrain.height_at(cs[i + 1])
		if ha <= PORTAL_DEPTH and hb <= PORTAL_DEPTH:
			_tunnel_shell_seg(lit, cs[i], rs[i], cs[i + 1], rs[i + 1], x_left, x_right)
		elif (ha <= PORTAL_DEPTH) != (hb <= PORTAL_DEPTH):
			var w := (PORTAL_DEPTH - ha) / (hb - ha)
			var p := cs[i].lerp(cs[i + 1], w)
			var rp := rs[i].lerp(rs[i + 1], w).normalized()
			var dir := cs[i + 1] - cs[i]
			_tunnel_portal(lit, p, dir, x_left, x_right)
			if ha <= PORTAL_DEPTH:
				_tunnel_shell_seg(lit, cs[i], rs[i], p, rp, x_left, x_right)
			else:
				_tunnel_shell_seg(lit, p, rp, cs[i + 1], rs[i + 1], x_left, x_right)


# 标线：同向车道白虚线，对向双黄实线，外缘白实线。复用路面采样帧。见 03 §3.1。
static func _markings(mark: Batch, frames: Array, s0: float, s1: float, prof, net, sid: int) -> void:
	var lanes: Array = prof.lanes
	if lanes.is_empty():
		return
	var w := Tuning.LINE_WIDTH
	for i in lanes.size():
		var lane: Dictionary = lanes[i]
		var lo: float = lane.x - lane.w * 0.5
		var hi: float = lane.x + lane.w * 0.5
		if i == 0:
			_line(mark, frames, s0, s1, lo + w, w, Mat.WHITE, false)
		else:
			var prev: Dictionary = lanes[i - 1]
			var prev_hi: float = prev.x + prev.w * 0.5
			if lo - prev_hi > 0.5:
				_line(mark, frames, s0, s1, prev_hi - w, w, Mat.WHITE, false)
				_line(mark, frames, s0, s1, lo + w, w, Mat.WHITE, false)
			elif prev.dir != lane.dir:
				_line(mark, frames, s0, s1, lo - 0.15, w, Mat.YELLOW, false)
				_line(mark, frames, s0, s1, lo + 0.15, w, Mat.YELLOW, false)
			else:
				_line(mark, frames, s0, s1, lo, w, Mat.WHITE, true)
		if i == lanes.size() - 1:
			_line(mark, frames, s0, s1, hi - w, w, Mat.WHITE, false)
	if prof.oneway:
		_arrows(mark, frames, s0, s1, lanes)
	if s1 - s0 < 14.0:
		return
	var seg = net.segments[sid]
	for nid: int in [seg.a, seg.b]:
		if net.shape(nid).kind != Junction.Kind.JUNCTION:
			continue
		var turns := Lanes.lane_turns(net, sid, nid)
		var sign_dir := 1.0 if nid == seg.b else -1.0
		var station := s1 - 4.5 if nid == seg.b else s0 + 4.5
		for idx: int in turns:
			var offset: float = lanes[idx].x
			var frame := _frame_at(frames, station)
			var origin: Vector3 = frame[0] + frame[1] * offset + UP * MARK_LIFT
			var right: Vector3 = frame[1] * sign_dir
			var tip := _frame_at(frames, station + sign_dir * 1.8)
			var forward: Vector3 = (tip[0] + tip[1] * offset + UP * MARK_LIFT - origin).normalized()
			var tail := origin - forward * 1.8
			var half := right * 0.13
			mark.quad(tail - half, tail + half, origin + half, origin - half, Mat.WHITE)
			for kind: String in turns[idx]:
				var straight := kind == "straight"
				var axis := forward if straight else (right if kind == "right" else -right)
				var side := right if straight else forward
				var base := origin + axis * (0.85 if straight else 0.55)
				mark.quad(origin - side * 0.13, base - side * 0.13, base + side * 0.13, origin + side * 0.13, Mat.WHITE)
				mark.tri(base - side * 0.43, base + side * 0.43, base + axis * (1.0 if straight else 0.65), Mat.WHITE)


static func _line(mark: Batch, frames: Array, s0: float, s1: float, x: float, w: float, color: Color, dashed: bool) -> void:
	if not dashed:
		_strip(mark, frames, s0, s1, x, w, color)
		return
	var period := Tuning.DASH_ON + Tuning.DASH_OFF
	var s := s0 + Tuning.DASH_OFF * 0.5
	while s < s1:
		_strip(mark, frames, s, minf(s + Tuning.DASH_ON, s1), x, w, color)
		s += period


# 在帧之间线性插值取点：返回 [中心, 右向量]。
static func _frame_at(frames: Array, s: float) -> Array:
	var ss: PackedFloat32Array = frames[2]
	var cs: PackedVector3Array = frames[0]
	var rs: PackedVector3Array = frames[1]
	var n := ss.size()
	if s <= ss[0]:
		return [cs[0], rs[0]]
	if s >= ss[n - 1]:
		return [cs[n - 1], rs[n - 1]]
	var lo := 0
	var hi := n - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if ss[mid] <= s:
			lo = mid
		else:
			hi = mid
	var w := (s - ss[lo]) / (ss[hi] - ss[lo])
	return [cs[lo].lerp(cs[hi], w), rs[lo].lerp(rs[hi], w).normalized()]


static func _strip(mark: Batch, frames: Array, s0: float, s1: float, x: float, w: float, color: Color) -> void:
	if s1 - s0 < 0.05:
		return
	var ss: PackedFloat32Array = frames[2]
	var cs: PackedVector3Array = frames[0]
	var rs: PackedVector3Array = frames[1]
	var stations := PackedFloat32Array([s0])
	for k in ss.size():
		if ss[k] > s0 + 0.01 and ss[k] < s1 - 0.01:
			stations.append(ss[k])
	stations.append(s1)
	var lift := UP * MARK_LIFT
	var prev_l := Vector3.ZERO
	var prev_r := Vector3.ZERO
	for i in stations.size():
		var f := _frame_at(frames, stations[i])
		var c: Vector3 = f[0] + lift
		var r: Vector3 = f[1]
		var l := c + r * (x - w * 0.5)
		var rr := c + r * (x + w * 0.5)
		if i > 0:
			mark.quad(prev_l, l, rr, prev_r, color, UP)
		prev_l = l
		prev_r = rr


# 单行路车道箭头：每 40 m 一组。
static func _arrows(mark: Batch, frames: Array, s0: float, s1: float, lanes: Array) -> void:
	var length := s1 - s0
	if length < 20.0:
		return
	var count := maxi(1, floori(length / 40.0))
	for k in count:
		var s := s0 + length * (k + 0.5) / count
		var f := _frame_at(frames, s)
		var c: Vector3 = f[0] + UP * MARK_LIFT
		var r: Vector3 = f[1]
		var fwd := r.cross(UP).normalized() * -1.0
		for lane in lanes:
			var o: Vector3 = c + r * float(lane.x)
			var tail := o - fwd * 2.5
			var head := o + fwd * 2.5
			mark.quad(tail - r * 0.12, head - r * 0.12, head + r * 0.12, tail + r * 0.12, Mat.WHITE, UP)
			mark.tri(head + fwd * 1.6, head - r * 0.7, head + r * 0.7, Mat.WHITE, UP)


# ---------------------------------------------------------------- 节点

static func build_node(net, nid: int, lit: Batch, mark: Batch) -> void:
	var sh = net.shape(nid)
	var elevated := node_elevated(net, nid)
	var imt_raw = net.nodes[nid].overrides.get("imt", {})
	var imt: Dictionary = imt_raw if imt_raw is Dictionary else {}
	var control: String = Lanes.traffic_control(net, nid).control
	if control in ["lights", "yield"]:
		_stop_bars(mark, net, sh, control)
	var highway := true
	var thickness := 0.0
	var width := 0.0
	var has_tunnel := false
	var has_open := false
	for e in sh.ends:
		var prof = net.profile_of(e.seg)
		var rm := resolve_mode(net, e.seg)
		highway = highway and prof.category == "highway"
		thickness = maxf(thickness, prof.deck_thickness + (0.6 if rm == &"bridge" else 0.0))
		width = maxf(width, prof.width())
		has_tunnel = has_tunnel or rm == &"tunnel"
		has_open = has_open or rm != &"tunnel"
	if sh.has_mesh() and sh.inner.size() >= 3:
		var asphalt := Mat.part_color("asphalt", highway)
		_fill(lit, sh.inner, asphalt, 0.0, UP)
		for strip in sh.strips:
			_corner_strip(lit, strip, asphalt, elevated, thickness)
		if elevated and sh.outer.size() >= 3:
			_fill(lit, sh.outer, Mat.CONCRETE, -thickness, -UP)
		if sh.kind == Junction.Kind.JUNCTION:
			_crosswalks(mark, sh, imt.get("crosswalks", "auto"))
		elif sh.kind == Junction.Kind.FORK or sh.kind == Junction.Kind.MERGE:
			_fork_markings(mark, net, sh)
		elif sh.kind == Junction.Kind.TRANSITION:
			_transition_markings(mark, net, sh)
		if imt.get("guide_lines", false) and sh.kind in [Junction.Kind.JUNCTION, Junction.Kind.BEND]:
			for edge: Lanes.Conn in Lanes.connect_node(net, nid):
				if edge.p0.distance_to(edge.p3) < 1.0:
					continue
				var path := _bezier_pts(edge.p0, edge.p1, edge.p2, edge.p3, 0.65)
				_mark_poly(mark, path, 0.14, Mat.WHITE, true, 1.5, 1.5)
		if sh.kind in [Junction.Kind.JUNCTION, Junction.Kind.FORK, Junction.Kind.MERGE] and imt.get("filler", "none") in ["solid", "chevron"]:
			_corner_filler(mark, sh, imt.filler == "solid")
	# 隧道与明路在浅埋处交接节点立洞门（深埋处由坡道段在 PORTAL_DEPTH 自动立洞门）
	if has_tunnel and has_open and node_height(net, nid) > PORTAL_DEPTH and not sh.ends.is_empty():
		for e in sh.ends:
			if resolve_mode(net, e.seg) == &"tunnel":
				_tunnel_portal(lit, net.nodes[nid].pos, e.dir, -e.left, e.right)
				break
	if elevated and node_height(net, nid) >= Tuning.PILLAR_MIN and not sh.ends.is_empty():
		var dir := Vector3.ZERO
		var skip := {}
		for e in sh.ends:
			skip[e.seg] = true
			dir += e.dir if e.dir.dot(sh.ends[0].dir) >= 0.0 else -e.dir
		_pillar(lit, net, net.nodes[nid].pos, dir, width, thickness, skip)


static func _fill(lit: Batch, poly: PackedVector3Array, color: Color, dy: float, facing: Vector3) -> void:
	var idx := Junction.triangulate(poly)
	var off := UP * dy
	if idx.is_empty():
		# 退回扇形
		var c := Vector3.ZERO
		for p in poly:
			c += p
		c /= poly.size()
		for i in poly.size():
			lit.tri(c + off, poly[i] + off, poly[(i + 1) % poly.size()] + off, color, facing)
		return
	for t in range(0, idx.size(), 3):
		lit.tri(poly[idx[t]] + off, poly[idx[t + 1]] + off, poly[idx[t + 2]] + off, color, facing)


static func _corner_strip(lit: Batch, strip, asphalt: Color, elevated: bool, thickness: float) -> void:
	var o: PackedVector3Array = strip.outer
	var q: PackedVector3Array = strip.inner
	var h: float = strip.h
	var color := asphalt if strip.kind == "asphalt" else Mat.part_color(strip.kind)
	var lift := UP * h
	for k in o.size() - 1:
		lit.quad(o[k] + lift, o[k + 1] + lift, q[k + 1] + lift, q[k] + lift, color, UP)
	for k in o.size() - 1:
		var inward := Vector3(q[k].x - o[k].x, 0.0, q[k].z - o[k].z)
		if inward.length_squared() < 1e-8:
			inward = Vector3(q[k + 1].x - o[k + 1].x, 0.0, q[k + 1].z - o[k + 1].z)
		inward = inward.normalized()
		if h > 0.01:
			lit.quad(q[k] + lift, q[k + 1] + lift, q[k + 1], q[k], Mat.CURB, inward)
		var ba := -thickness if elevated else minf(0.0, Terrain.height_at(o[k]) - o[k].y)
		var bb := -thickness if elevated else minf(0.0, Terrain.height_at(o[k + 1]) - o[k + 1].y)
		if h - ba > 0.01 or h - bb > 0.01:
			lit.quad(o[k] + lift, o[k + 1] + lift, o[k + 1] + UP * bb, o[k] + UP * ba,
				Mat.DECK_SIDE if elevated else Mat.CURB, -inward)


# 斑马线：路口每个有人行道的端口，在切口内侧画横道。
static func _stop_bars(mark: Batch, net, sh, control: String) -> void:
	for arm in sh.ends:
		if control == "yield" and not Lanes.is_yield_arm(net, sh.node, arm.seg):
			continue
		for idx: int in Lanes.end_lanes(net, arm.seg, sh.node, true):
			var cut := Lanes.lane_cut(net, arm.seg, idx, sh.node, true)
			var center: Vector3 = cut[0] - cut[1] * 0.4
			var half: Vector3 = Bezier.right_of(cut[1]) * (net.profile_of(arm.seg).lanes[idx].w * 0.5)
			_mark_poly(mark, PackedVector3Array([center - half, center + half]), 0.45, Mat.WHITE, control == "yield", 0.65, 0.4)


static func _corner_filler(mark: Batch, sh, solid: bool) -> void:
	for strip in sh.strips:
		var points: PackedVector3Array = strip.inner
		if points.size() < 3 or points[0].distance_to(points[-1]) < 3.0:
			continue
		var center := points[points.size() >> 1]
		var inward: Vector3 = (sh.pos - center).normalized()
		var tip := center + inward * minf(2.5, center.distance_to(sh.pos) * 0.24)
		var lift := UP * MARK_LIFT
		var left := center.lerp(points[0], 0.42) + inward * 0.6
		var right := center.lerp(points[-1], 0.42) + inward * 0.6
		if solid:
			mark.tri(left + lift, tip + lift, right + lift, Mat.WHITE)
		else:
			for weight: float in [0.0, 0.38]:
				var apex := center.lerp(tip, weight + 0.45)
				var bar := PackedVector3Array([left.lerp(tip, weight), apex, right.lerp(tip, weight)])
				_mark_poly(mark, bar, 0.24, Mat.WHITE)


static func _crosswalks(mark: Batch, sh, mode: String) -> void:
	if mode == "none":
		return
	for e in sh.ends:
		if mode != "all" and (e.left_kind != "sidewalk" or e.right_kind != "sidewalk"):
			continue
		var across: Vector3 = e.r - e.l
		var span := Vector2(across.x, across.z).length()
		if span < 2.0:
			continue
		var u := across / span
		var back: Vector3 = -e.dir
		var count := floori(span / 1.0)
		var start := (span - (count - 1) * 1.0) * 0.5
		for k in count:
			var c: Vector3 = e.l + u * (start + k * 1.0) + back * 0.6 + UP * MARK_LIFT
			var p0 := c - u * 0.25
			var p1 := c + u * 0.25
			mark.quad(p0, p1, p1 + back * 3.0, p0 + back * 3.0, Mat.WHITE, UP)


# ---------------------------------------------------------------- 分合流与过渡标线（E-03、E-04）

static func _bezier_pts(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, step := 1.5) -> PackedVector3Array:
	var rough := p0.distance_to(p1) + p1.distance_to(p2) + p2.distance_to(p3)
	var n := clampi(ceili(rough / step), 4, 48)
	var pts := PackedVector3Array()
	pts.resize(n + 1)
	for i in n + 1:
		pts[i] = Bezier.point(p0, p1, p2, p3, float(i) / n)
	return pts


static func _mark_poly(mark: Batch, pts: PackedVector3Array, w: float, color: Color, dashed := false, on_len := 3.0, off_len := 4.0) -> void:
	if pts.size() < 2:
		return
	var lift := UP * MARK_LIFT
	var period := on_len + off_len
	var acc := 0.0
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var seg_len := Vector2(b.x - a.x, b.z - a.z).length()
		if seg_len < 0.02:
			continue
		var r := Bezier.right_of(b - a) * (w * 0.5)
		if not dashed:
			mark.quad(a + lift - r, b + lift - r, b + lift + r, a + lift + r, color, UP)
		else:
			var s := 0.0
			while s < seg_len - 0.00001:
				var phase := fmod(acc + s, period)
				if absf(phase - on_len) < 0.00001:
					phase = on_len
				elif period - phase < 0.00001:
					phase = 0.0
				if phase < on_len:
					var take := minf(on_len - phase, seg_len - s)
					var p0 := a.lerp(b, s / seg_len) + lift
					var p1 := a.lerp(b, (s + take) / seg_len) + lift
					mark.quad(p0 - r, p1 - r, p1 + r, p0 + r, color, UP)
					s += take
				else:
					s += minf(period - phase, seg_len - s)
		acc += seg_len


static func _offset_strip_inward(strip, inset: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	var n: int = strip.inner.size()
	out.resize(n)
	for k in n:
		var o: Vector3 = strip.outer[k]
		var q: Vector3 = strip.inner[k]
		var d := Vector3(q.x - o.x, 0.0, q.z - o.z)
		out[k] = q + (d.normalized() * inset if d.length_squared() > 1e-8 else Vector3.ZERO)
	return out


static func _offset_curve(pts: PackedVector3Array, lateral: float) -> PackedVector3Array:
	var n := pts.size()
	var out := PackedVector3Array()
	out.resize(n)
	for i in n:
		var a := pts[maxi(0, i - 1)]
		var b := pts[mini(n - 1, i + 1)]
		out[i] = pts[i] + Bezier.right_of(b - a) * lateral
	return out


## 高速分合流节点标线：外缘白实线、连续弯曲车道虚线、V 形导流区与斜纹。见 03 §2.6。
static func _fork_markings(mark: Batch, net, sh) -> void:
	var fi: Dictionary = sh.fork_info
	var gore_i: int = fi.get("gore_i", -1)
	var w := Tuning.LINE_WIDTH
	# 1. 外侧路缘白实线
	for si in sh.strips.size():
		if si != gore_i:
			_mark_poly(mark, _offset_strip_inward(sh.strips[si], 0.25), w, Mat.WHITE, false)
	# 2. 按车道映射画连续弯曲车道分界线
	var conns: Array = Lanes.connect_node(net, sh.node)
	var is_fork: bool = sh.kind == Junction.Kind.FORK
	var left_s: int = fi.left.seg
	var right_s: int = fi.right.seg
	var left_conns := []
	var right_conns := []
	for c in conns:
		var bseg: int = c.out_seg if is_fork else c.in_seg
		if bseg == left_s:
			left_conns.append(c)
		elif bseg == right_s:
			right_conns.append(c)
	# 左支/右支各自内部相邻车道的分界虚线（共享同一进/出车道的合并/分叉不画坍缩线）
	for group in [left_conns, right_conns]:
		for i in group.size() - 1:
			var a = group[i]
			var b = group[i + 1]
			if (a.in_seg == b.in_seg and a.in_lane == b.in_lane) or (a.out_seg == b.out_seg and a.out_lane == b.out_lane):
				continue
			var pts := _bezier_pts((a.p0 + b.p0) * 0.5, (a.p1 + b.p1) * 0.5, (a.p2 + b.p2) * 0.5, (a.p3 + b.p3) * 0.5)
			_mark_poly(mark, pts, w, Mat.WHITE, true)
	# 3. V 形导流区（左支最右道右侧边界 与 右支最左道左侧边界 之间的楔形区）
	if left_conns.is_empty() or right_conns.is_empty():
		return
	var cl = left_conns[-1]
	var cr = right_conns[0]
	var lw_l: float = float(net.profile_of(cl.out_seg if is_fork else cl.in_seg).lanes[cl.out_lane if is_fork else cl.in_lane].w) * 0.5
	var lw_r: float = float(net.profile_of(cr.out_seg if is_fork else cr.in_seg).lanes[cr.out_lane if is_fork else cr.in_lane].w) * 0.5
	var n := 20
	var el := PackedVector3Array()
	var er := PackedVector3Array()
	el.resize(n + 1)
	er.resize(n + 1)
	var raw_l := PackedVector3Array()
	var raw_r := PackedVector3Array()
	raw_l.resize(n + 1)
	raw_r.resize(n + 1)
	for i in n + 1:
		var u := float(i) / n
		raw_l[i] = Bezier.point(cl.p0, cl.p1, cl.p2, cl.p3, u)
		raw_r[i] = Bezier.point(cr.p0, cr.p1, cr.p2, cr.p3, u)
	el = _offset_curve(raw_l, lw_l)
	er = _offset_curve(raw_r, -lw_r)
	# 只取两边界分离（左边界确实在右边界左侧、间距 ≥ 0.25 m）的区间形成导流三角
	var gl := PackedVector3Array()
	var gr := PackedVector3Array()
	for i in n + 1:
		var fwd := (raw_l[mini(n, i + 1)] - raw_l[maxi(0, i - 1)])
		var rr := Bezier.right_of(fwd)
		var sep := (er[i] - el[i]).dot(rr)
		if sep >= 0.25:
			gl.append(el[i])
			gr.append(er[i])
	if gl.size() < 2:
		return
	_mark_poly(mark, gl, 0.22, Mat.WHITE, false)
	_mark_poly(mark, gr, 0.22, Mat.WHITE, false)
	# 导流区内部白色斜纹（chevron）
	var lift := UP * MARK_LIFT
	var dist_acc := 0.0
	var next_bar := 2.0
	for i in range(1, gl.size()):
		var mid_prev := (gl[i - 1] + gr[i - 1]) * 0.5
		var mid_cur := (gl[i] + gr[i]) * 0.5
		var step_d := Vector2(mid_cur.x - mid_prev.x, mid_cur.z - mid_prev.z).length()
		dist_acc += step_d
		if dist_acc < next_bar:
			continue
		var width_here := Vector2(gr[i].x - gl[i].x, gr[i].z - gl[i].z).length()
		if width_here < 0.9:
			continue
		next_bar = dist_acc + 3.2
		var dir := Vector3(mid_cur.x - mid_prev.x, 0.0, mid_cur.z - mid_prev.z).normalized()
		if not is_fork:
			dir = -dir
		var p_l := gl[i].lerp(gr[i], 0.08) + lift
		var p_r := gr[i].lerp(gl[i], 0.08) + lift
		var apex := mid_cur - dir * minf(1.4, width_here * 0.35) + lift
		var bar_w := 0.45
		mark.quad(p_l, apex, apex + dir * bar_w, p_l + dir * bar_w, Mat.WHITE, UP)
		mark.quad(apex, p_r, p_r + dir * bar_w, apex + dir * bar_w, Mat.WHITE, UP)


## 变宽/过渡节点标线：S 形外缘实线与平滑车道分界线。见 03 §2.6。
static func _transition_markings(mark: Batch, net, sh) -> void:
	var w := Tuning.LINE_WIDTH
	for strip in sh.strips:
		_mark_poly(mark, _offset_strip_inward(strip, 0.25), w, Mat.WHITE, false)
	var conns: Array = Lanes.connect_node(net, sh.node)
	var by_dir := {}
	for c in conns:
		var key := Vector2i(c.in_seg, c.out_seg)
		if not by_dir.has(key):
			by_dir[key] = []
		by_dir[key].append(c)
	for key in by_dir:
		var group: Array = by_dir[key]
		for i in group.size() - 1:
			var a = group[i]
			var b = group[i + 1]
			if (a.in_seg == b.in_seg and a.in_lane == b.in_lane) or (a.out_seg == b.out_seg and a.out_lane == b.out_lane):
				continue
			var pts := _bezier_pts((a.p0 + b.p0) * 0.5, (a.p1 + b.p1) * 0.5, (a.p2 + b.p2) * 0.5, (a.p3 + b.p3) * 0.5)
			_mark_poly(mark, pts, w, Mat.WHITE, true)
	# 双向无中央绿化分隔带时在过渡节点画对向双黄线
	var has_median := false
	for e in sh.ends:
		for part in net.profile_of(e.seg).parts:
			if part.kind == "median":
				has_median = true
				break
	if by_dir.size() == 2 and not has_median:
		var keys := by_dir.keys()
		var c0 = by_dir[keys[0]][0]
		var c1 = by_dir[keys[1]][0]
		var pts := _bezier_pts((c0.p0 + c1.p3) * 0.5, (c0.p1 + c1.p2) * 0.5, (c0.p2 + c1.p1) * 0.5, (c0.p3 + c1.p0) * 0.5)
		_mark_poly(mark, _offset_curve(pts, -0.15), w, Mat.YELLOW, false)
		_mark_poly(mark, _offset_curve(pts, 0.15), w, Mat.YELLOW, false)


# ---------------------------------------------------------------- 桥墩与门式墩避让（E-01）

## 判断水平位置 pos 的立柱（半径 col_r）是否侵入任一下层路面。见 03 §3.3。
static func column_blocked(net, pos: Vector3, deck_bottom: float, skip_segs: Dictionary, col_r := 0.9) -> bool:
	var ground := Terrain.height_at(pos)
	for oid in net.segments_near(pos, col_r + Tuning.PORTAL_CLEARANCE + 2.0):
		if skip_segs.has(oid) or not net.segments.has(oid):
			continue
		var olut = net.lut(oid)
		var ohw: float = net.profile_of(oid).half_width()
		var c: Vector3 = olut.closest(pos)
		if c.y >= ohw + col_r + Tuning.PORTAL_CLEARANCE:
			continue
		var q: Vector3 = olut.at_t(c.x)
		if q.y < deck_bottom - 0.4 and q.y >= ground - 1.5:
			return true
	return false


static func _cols_blocked(net, base: Vector3, r: Vector3, width: float, deck_bottom: float, skip_segs: Dictionary, col_r: float) -> bool:
	var cols: Array = [0.0] if width <= 20.0 else [-width * 0.27, width * 0.27]
	for x in cols:
		if column_blocked(net, base + r * float(x), deck_bottom, skip_segs, col_r):
			return true
	return false


## 规划墩位：无遮挡用标准墩，撞到下层路面时向两侧扩跨生成门式墩。返回 {kind, offsets, cap_min, cap_max}。
static func plan_pillar(net, top: Vector3, dir: Vector3, width: float, thickness: float, skip_segs: Dictionary = {}) -> Dictionary:
	var ground := Terrain.height_at(top)
	var deck_bottom := top.y - thickness
	if deck_bottom - 1.0 - ground < 0.5:
		return {"kind": "none", "offsets": []}
	var f := Vector3(dir.x, 0.0, dir.z)
	f = f.normalized() if f.length_squared() > 1e-8 else Vector3.FORWARD
	var r := Bezier.right_of(f)
	var defaults := [0.0] if width <= 20.0 else [-width * 0.27, width * 0.27]
	if not _cols_blocked(net, top, r, width, deck_bottom, skip_segs, 0.9):
		var half := maxf(1.5, width * 0.5 - 0.6)
		return {"kind": "standard", "offsets": defaults, "cap_min": -half, "cap_max": half, "cap_h": 1.0, "col_r": 0.9}
	# 门式墩：沿横轴向左右两侧扫描避开所有下层路面的最近落柱点。见 03 §3.3。
	var max_span := maxf(width * 0.5 + 18.0, Tuning.PORTAL_MAX_HALF)
	var left_x := INF
	var x_scan := -maxf(2.5, width * 0.25)
	while x_scan >= -max_span:
		if not column_blocked(net, top + r * x_scan, deck_bottom, skip_segs, 1.05):
			left_x = x_scan
			break
		x_scan -= 1.5
	var right_x := -INF
	x_scan = maxf(2.5, width * 0.25)
	while x_scan <= max_span:
		if not column_blocked(net, top + r * x_scan, deck_bottom, skip_segs, 1.05):
			right_x = x_scan
			break
		x_scan += 1.5
	if left_x < 0.0 and right_x > 0.0 and right_x - left_x >= maxf(4.0, width * 0.5):
		var cmin := minf(-width * 0.5 + 0.6, left_x - 1.1)
		var cmax := maxf(width * 0.5 - 0.6, right_x + 1.1)
		return {"kind": "portal", "axis": "lateral", "offsets": [left_x, right_x], "cap_min": cmin, "cap_max": cmax, "cap_h": 1.4, "col_r": 1.05}
	# 正交跨线（下层路沿横轴 r 延伸导致横跨无落脚点）：沿纵轴 f 跨过下层路，在下层两侧各立一墩（同步检查双柱位）。见 03 §3.3。
	var back_z := INF
	var z_scan := -3.0
	while z_scan >= -max_span:
		if not _cols_blocked(net, top + f * z_scan, r, width, deck_bottom, skip_segs, 1.0):
			back_z = z_scan
			break
		z_scan -= 1.5
	var fwd_z := -INF
	z_scan = 3.0
	while z_scan <= max_span:
		if not _cols_blocked(net, top + f * z_scan, r, width, deck_bottom, skip_segs, 1.0):
			fwd_z = z_scan
			break
		z_scan += 1.5
	if back_z < 0.0 and fwd_z > 0.0:
		var half := maxf(1.5, width * 0.5 - 0.6)
		return {"kind": "portal", "axis": "longitudinal", "offsets": [back_z, fwd_z], "cap_min": -half, "cap_max": half, "cap_h": 1.1, "col_r": 0.95}
	return {"kind": "blocked", "offsets": []}


static func _pillar(lit: Batch, net, top: Vector3, dir: Vector3, width: float, thickness: float, skip_segs: Dictionary, lut = null, at_s := -1.0) -> bool:
	var p := plan_pillar(net, top, dir, width, thickness, skip_segs)
	if p.kind == "none" or p.kind == "blocked":
		return false
	var ground := Terrain.height_at(top)
	var deck_bottom := top.y - thickness
	var cap_h: float = p.cap_h
	var col_top := deck_bottom - cap_h
	if col_top - ground < 0.4:
		return false
	var f := Vector3(dir.x, 0.0, dir.z)
	f = f.normalized() if f.length_squared() > 1e-8 else Vector3.FORWARD
	var r := Bezier.right_of(f)
	var cmin: float = p.cap_min
	var cmax: float = p.cap_max
	var col_r: float = p.col_r
	var col_h := col_top - ground
	if p.get("axis", "lateral") == "longitudinal":
		# 正交门式跨距：在下层路面两侧按实际曲线与纵坡放带盖梁的标准桥墩
		var placed := false
		for dz in p.offsets:
			var fdz := float(dz)
			var base: Vector3 = top + f * fdz
			var bf := f
			var br := r
			if lut != null and at_s >= 0.0:
				var ns := at_s + fdz
				if ns < 2.0 or ns > lut.length - 2.0:
					continue
				base = lut.at(ns)
				bf = lut.tangent(ns)
				br = Bezier.right_of(bf)
				if _cols_blocked(net, base, br, width, base.y - thickness, skip_segs, col_r):
					continue
			var db_here := base.y - thickness
			var g_here := Terrain.height_at(base)
			var h_here := db_here - cap_h - g_here
			if h_here < 0.4:
				continue
			lit.box(Vector3(base.x, db_here - cap_h * 0.5, base.z),
				br * ((cmax - cmin) * 0.5), UP * (cap_h * 0.5), bf * col_r, Mat.CONCRETE)
			var cols: Array = [0.0] if width <= 20.0 else [-width * 0.27, width * 0.27]
			for x in cols:
				var c: Vector3 = base + br * float(x)
				lit.box(Vector3(c.x, g_here + h_here * 0.5, c.z), br * col_r, UP * (h_here * 0.5), bf * col_r, Mat.CONCRETE)
			placed = true
		return placed
	var cap_center := top + r * ((cmin + cmax) * 0.5)
	lit.box(Vector3(cap_center.x, deck_bottom - cap_h * 0.5, cap_center.z),
		r * ((cmax - cmin) * 0.5), UP * (cap_h * 0.5), f * col_r, Mat.CONCRETE)
	for x in p.offsets:
		var c: Vector3 = top + r * float(x)
		lit.box(Vector3(c.x, ground + col_h * 0.5, c.z), r * col_r, UP * (col_h * 0.5), f * col_r, Mat.CONCRETE)
	return true


static func _segment_pillars(lit: Batch, net, sid: int, rmode: StringName) -> void:
	var lut = net.lut(sid)
	var spacing := Tuning.BRIDGE_PILLAR_SPACING if rmode == &"bridge" else Tuning.PILLAR_SPACING
	var count := floori(lut.length / spacing)
	if count < 1:
		return
	var prof = net.profile_of(sid)
	var thickness: float = prof.deck_thickness + (0.6 if rmode == &"bridge" else 0.0)
	var skip := {sid: true}
	for k in range(1, count + 1):
		var base_s: float = lut.length * k / (count + 1)
		for shift: float in [0.0, 8.0, -8.0]:
			var s := base_s + shift
			if s < 6.0 or s > lut.length - 6.0:
				continue
			var pos: Vector3 = lut.at(s)
			if pos.y - Terrain.height_at(pos) < Tuning.PILLAR_MIN:
				break
			if _pillar(lit, net, pos, lut.tangent(s), prof.width(), thickness, skip, lut, s):
				break
