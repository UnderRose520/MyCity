extends RefCounted
## 路段、节点、桥墩的网格生成。只读 network。见 docs/road/03 §3。

const Bezier = preload("res://road/core/bezier.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Junction = preload("res://road/core/junction.gd")
const Mat = preload("res://road/view/materials.gd")
const Batch = preload("res://road/view/batch.gd")

const UP := Vector3.UP
const MARK_LIFT := 0.025
const PARAPET_W := 0.4
const PARAPET_H := 1.0
const PILLAR_SPACING := 48.0


static func node_height(net, nid: int) -> float:
	var p: Vector3 = net.nodes[nid].pos
	return p.y - Terrain.height_at(p)


static func segment_elevated(net, sid: int) -> bool:
	var s = net.segments[sid]
	return maxf(node_height(net, s.a), node_height(net, s.b)) >= Tuning.ELEVATED_MIN


static func node_elevated(net, nid: int) -> bool:
	return node_height(net, nid) >= Tuning.ELEVATED_MIN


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
	var elevated := segment_elevated(net, sid)
	if s1 - s0 > 0.05:
		var highway: bool = prof.category == "highway"
		var parts := effective_parts(prof, elevated)
		var frames := _frames(net, sid, lut, s0, s1)
		var cs: PackedVector3Array = frames[0]
		var rs: PackedVector3Array = frames[1]
		var n := cs.size()
		var thickness: float = prof.deck_thickness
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
		# 外侧立面：到梁底或地面
		var left: Dictionary = parts[0]
		var right: Dictionary = parts[-1]
		_outer_side(lit, cs, rs, left.x0, left.h, -1.0, elevated, thickness)
		_outer_side(lit, cs, rs, right.x1, right.h, 1.0, elevated, thickness)
		if elevated:
			var down := UP * -thickness
			for i in n - 1:
				lit.quad(cs[i] + rs[i] * left.x0 + down, cs[i + 1] + rs[i + 1] * left.x0 + down,
					cs[i + 1] + rs[i + 1] * right.x1 + down, cs[i] + rs[i] * right.x1 + down, Mat.CONCRETE, -UP)
		if with_marks:
			_markings(mark, frames, s0, s1, prof)
	if elevated:
		_segment_pillars(lit, net, sid)


# 采样中线点、右向量与弧长。直线路段只需两端；弯道按转角每 3° 一段，
# 竖向非线性时另按 4 m 加密。见 03 §3.1。
static func _frames(net, sid: int, lut, s0: float, s1: float) -> Array:
	var length := s1 - s0
	var n := 1
	if not net.is_straight(sid):
		var turn := 0.0
		var prev: Vector3 = lut.tangent(s0)
		var probes := maxi(2, ceili(length / 8.0))
		for k in range(1, probes + 1):
			var d: Vector3 = lut.tangent(lerpf(s0, s1, float(k) / probes))
			turn += absf(Bezier.signed_angle(prev, d))
			prev = d
		n = maxi(maxi(1, ceili(rad_to_deg(turn) / 3.0)), ceili(length / 4.0) if _vertical_curved(net, sid) else 1)
		n = maxi(n, ceili(length / 24.0))
	var cs := PackedVector3Array()
	var rs := PackedVector3Array()
	var ss := PackedFloat32Array()
	cs.resize(n + 1)
	rs.resize(n + 1)
	ss.resize(n + 1)
	for i in n + 1:
		var s := lerpf(s0, s1, float(i) / n)
		var t: float = lut.t_at(s)
		cs[i] = lut.at_t(t)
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


static func _outer_side(lit: Batch, cs: PackedVector3Array, rs: PackedVector3Array, x: float, h: float, face: float, elevated: bool, thickness: float) -> void:
	for i in cs.size() - 1:
		var a := cs[i] + rs[i] * x
		var b := cs[i + 1] + rs[i + 1] * x
		var ba := -thickness if elevated else minf(0.0, Terrain.height_at(a) - a.y)
		var bb := -thickness if elevated else minf(0.0, Terrain.height_at(b) - b.y)
		var color := Mat.DECK_SIDE if elevated else (Mat.EMBANKMENT if ba < -0.05 or bb < -0.05 else Mat.CURB)
		if h - ba < 0.01 and h - bb < 0.01:
			continue
		lit.quad(a + UP * h, b + UP * h, b + UP * bb, a + UP * ba, color, rs[i] * face)


# 标线：同向车道白虚线，对向双黄实线，外缘白实线。复用路面采样帧。见 03 §3.1。
static func _markings(mark: Batch, frames: Array, s0: float, s1: float, prof) -> void:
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
	var highway := true
	var thickness := 0.0
	var width := 0.0
	for e in sh.ends:
		var prof = net.profile_of(e.seg)
		highway = highway and prof.category == "highway"
		thickness = maxf(thickness, prof.deck_thickness)
		width = maxf(width, prof.width())
	if sh.has_mesh() and sh.inner.size() >= 3:
		var asphalt := Mat.part_color("asphalt", highway)
		_fill(lit, sh.inner, asphalt, 0.0, UP)
		for strip in sh.strips:
			_corner_strip(lit, strip, asphalt, elevated, thickness)
		if elevated and sh.outer.size() >= 3:
			_fill(lit, sh.outer, Mat.CONCRETE, -thickness, -UP)
		if sh.kind == Junction.Kind.JUNCTION:
			_crosswalks(mark, net, sh)
	if elevated and node_height(net, nid) >= Tuning.PILLAR_MIN and not sh.ends.is_empty():
		var dir := Vector3.ZERO
		for e in sh.ends:
			dir += e.dir if e.dir.dot(sh.ends[0].dir) >= 0.0 else -e.dir
		_pillar(lit, net.nodes[nid].pos, dir, width, thickness)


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
static func _crosswalks(mark: Batch, net, sh) -> void:
	for e in sh.ends:
		if e.left_kind != "sidewalk" or e.right_kind != "sidewalk":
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


# ---------------------------------------------------------------- 桥墩

static func _pillar(lit: Batch, top: Vector3, dir: Vector3, width: float, thickness: float) -> void:
	var ground := Terrain.height_at(top)
	var deck_bottom := top.y - thickness
	var cap_h := 1.0
	var col_top := deck_bottom - cap_h
	if col_top - ground < 0.5:
		return
	var f := Vector3(dir.x, 0.0, dir.z)
	f = f.normalized() if f.length_squared() > 1e-8 else Vector3.FORWARD
	var r := Bezier.right_of(f)
	var half := maxf(1.5, width * 0.5 - 0.6)
	lit.box(Vector3(top.x, deck_bottom - cap_h * 0.5, top.z), r * half, UP * (cap_h * 0.5), f * 0.9, Mat.CONCRETE)
	var offsets := [0.0] if width <= 20.0 else [-width * 0.27, width * 0.27]
	var col_h := col_top - ground
	for x in offsets:
		var c: Vector3 = top + r * x
		lit.box(Vector3(c.x, ground + col_h * 0.5, c.z), r * 0.9, UP * (col_h * 0.5), f * 0.9, Mat.CONCRETE)


static func _segment_pillars(lit: Batch, net, sid: int) -> void:
	var lut = net.lut(sid)
	var count := floori(lut.length / PILLAR_SPACING)
	if count < 1:
		return
	var prof = net.profile_of(sid)
	for k in range(1, count + 1):
		var s: float = lut.length * k / (count + 1)
		var p: Vector3 = lut.at(s)
		if p.y - Terrain.height_at(p) >= Tuning.PILLAR_MIN:
			_pillar(lit, p, lut.tangent(s), prof.width(), prof.deck_thickness)
