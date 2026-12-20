extends RefCounted
## 路口几何：裁切距离、切口点、转角曲线、节点多边形。
## 见 docs/road/03 §2。只读访问 network，不修改它。

const Bezier = preload("res://road/core/bezier.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Tuning = preload("res://road/core/tuning.gd")

enum Kind { NONE, END, MIDDLE, TRANSITION, BEND, JUNCTION, FORK, MERGE }


## 路段在节点处的一端。方向一律“从节点向外”。
class End extends RefCounted:
	var seg := 0
	var at_start := true
	var dir := Vector3.RIGHT
	var angle := 0.0
	var left := 0.0        # 外缘到中线距离（向外看的左侧）
	var right := 0.0
	var ileft := 0.0       # 沥青边缘距离
	var iright := 0.0
	var left_kind := ""    # 左侧最外部件类型
	var left_h := 0.0
	var right_kind := ""
	var right_h := 0.0
	var max_trim := 0.0
	var corner := 0.0
	var trim := 0.0
	var L := Vector3.ZERO  # 切口：左外、右外、左内、右内
	var R := Vector3.ZERO
	var l := Vector3.ZERO
	var r := Vector3.ZERO


## 节点形状。outer/inner 为闭合多边形（不重复首点）。strips 每项为 Strip。
class Shape extends RefCounted:
	var node := 0
	var kind := Kind.NONE
	var pos := Vector3.ZERO
	var ends: Array = []
	var trims: Dictionary = {}
	var outer := PackedVector3Array()
	var inner := PackedVector3Array()
	var strips: Array = []
	## 多边形是否有效。false 表示路段太短、裁切到上限仍穿插，校验应拒绝。
	var ok := true
	## 某端需要的裁切超过了路段允许的上限（路段太短，放不下路口）。
	var cramped := false
	## FORK / MERGE 节点的分合流结构：{trunk: End, left: End, right: End, gore_i: int, gore_j: int}
	var fork_info: Dictionary = {}

	func trim_of(sid: int) -> float:
		return trims.get(sid, 0.0)

	func has_mesh() -> bool:
		return kind != Kind.MIDDLE and kind != Kind.NONE


## 转角带：外缘曲线与沥青缘曲线，点数相同。
class Strip extends RefCounted:
	var outer := PackedVector3Array()
	var inner := PackedVector3Array()
	var kind := "sidewalk"
	var h := 0.0


# 沿端 e 离节点 s 米处的中线点与向外切向。
static func _frame(net, e: End, s: float) -> Array:
	var lut = net.lut(e.seg)
	var along: float = s if e.at_start else lut.length - s
	var t: float = lut.t_at(along)
	var p: Vector3 = lut.at_t(t)
	var d: Vector3 = lut.tangent_t(t)
	return [p, d if e.at_start else -d]


static func _edge_line(net, e: End, offset: float, steps: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	out.resize(steps + 1)
	for i in steps + 1:
		var f := _frame(net, e, e.max_trim * float(i) / steps)
		var p: Vector3 = f[0] + Bezier.right_of(f[1]) * offset
		out[i] = Vector2(p.x, p.z)
	return out


static func _fade(angle_deg: float) -> float:
	return 1.0 - clampf((angle_deg - Tuning.CORNER_FADE_START_DEG) / (Tuning.CORNER_FADE_END_DEG - Tuning.CORNER_FADE_START_DEG), 0.0, 1.0)


static func compute(net, nid: int) -> Shape:
	var shape := Shape.new()
	shape.node = nid
	var node = net.nodes.get(nid)
	if node == null or node.segments.is_empty():
		return shape
	var ov: Dictionary = node.overrides
	var corner_ov: float = float(ov.get("corner", -1.0))
	var type_ov: String = str(ov.get("type", "auto"))
	shape.pos = node.pos
	for sid in node.segments:
		var seg = net.segments[sid]
		var prof = Catalog.get_profile(seg.profile)
		var lut = net.lut(sid)
		var e := End.new()
		e.seg = sid
		e.at_start = seg.a == nid
		e.dir = lut.tangent_t(0.0) if e.at_start else -lut.tangent_t(1.0)
		e.angle = atan2(e.dir.z, e.dir.x)
		var first: Dictionary = prof.parts[0]
		var last: Dictionary = prof.parts[-1]
		if e.at_start:
			e.left = -prof.left_edge
			e.right = prof.right_edge
			e.ileft = -prof.inner_left
			e.iright = prof.inner_right
			e.left_kind = first.kind
			e.left_h = first.h
			e.right_kind = last.kind
			e.right_h = last.h
		else:
			e.left = prof.right_edge
			e.right = -prof.left_edge
			e.ileft = prof.inner_right
			e.iright = -prof.inner_left
			e.left_kind = last.kind
			e.left_h = last.h
			e.right_kind = first.kind
			e.right_h = first.h
		e.max_trim = _max_trim(net, seg, nid, lut.length)
		e.corner = corner_ov if corner_ov >= 0.0 else prof.corner_radius
		shape.ends.append(e)
	shape.ends.sort_custom(func(x, y): return x.angle < y.angle)
	var n := shape.ends.size()
	if n == 1:
		shape.kind = Kind.END
	elif n == 2:
		var e0: End = shape.ends[0]
		var e1: End = shape.ends[1]
		var straight := e0.dir.dot(e1.dir) <= cos(deg_to_rad(Tuning.MIDDLE_ANGLE_DEG))
		var same: bool = net.segments[e0.seg].profile == net.segments[e1.seg].profile
		var aligned := absf(e0.left - e1.right) < 0.01 and absf(e0.right - e1.left) < 0.01
		if type_ov == "junction":
			shape.kind = Kind.JUNCTION
		elif type_ov == "bend":
			shape.kind = Kind.BEND
		elif type_ov == "middle" and same and aligned:
			shape.kind = Kind.MIDDLE
		elif straight and same and aligned:
			shape.kind = Kind.MIDDLE
		elif straight:
			shape.kind = Kind.TRANSITION
		else:
			shape.kind = Kind.BEND
	elif n == 3 and type_ov != "junction" and _classify_fork_merge(net, shape):
		pass
	else:
		shape.kind = Kind.JUNCTION
	_solve_trims(net, shape)
	for e in shape.ends:
		shape.trims[e.seg] = e.trim
	if shape.kind == Kind.MIDDLE:
		return shape
	# 裁切过小时切口线会互相穿插（宽窄路以钝角相接最常见）。
	# 逐步加大裁切直到两层多边形都是简单多边形。见 03 §2.2。
	var grow := 2.0
	for e in shape.ends:
		grow = maxf(grow, 0.15 * maxf(e.left, e.right))
	for attempt in 16:
		shape.outer = PackedVector3Array()
		shape.inner = PackedVector3Array()
		shape.strips = []
		_cut_points(net, shape)
		if shape.kind == Kind.END:
			_end_cap(shape)
			break
		_corners(shape)
		shape.ok = is_simple(shape.outer) and is_simple(shape.inner)
		if shape.ok:
			break
		var moved := false
		for e in shape.ends:
			var t := minf(e.max_trim, e.trim + grow)
			moved = moved or t > e.trim
			e.trim = t
		if not moved:
			break
	for e in shape.ends:
		shape.trims[e.seg] = e.trim
	return shape


## 检测高速单向 1 进 2 出（FORK）或 2 进 1 出（MERGE）分合流节点。见 03 §2.1。
static func _classify_fork_merge(net, shape: Shape) -> bool:
	var ins := []
	var outs := []
	for e in shape.ends:
		var prof = net.profile_of(e.seg)
		if not prof.oneway or prof.category != "highway":
			return false
		if e.at_start:
			outs.append(e)
		else:
			ins.append(e)
	var is_fork := ins.size() == 1 and outs.size() == 2
	var is_merge := ins.size() == 2 and outs.size() == 1
	if not is_fork and not is_merge:
		return false
	var trunk: End = ins[0] if is_fork else outs[0]
	var branches: Array = outs if is_fork else ins
	var b0: End = branches[0]
	var b1: End = branches[1]
	# 两支相对于主干流向转角都须 < ~75°（点积 > 0.25）
	if (-trunk.dir).dot(b0.dir) <= 0.25 or (-trunk.dir).dot(b1.dir) <= 0.25:
		return false
	var fwd: Vector3 = -trunk.dir if is_fork else trunk.dir
	var r := Bezier.right_of(fwd)
	var left_b: End = b0 if b0.dir.dot(r) <= b1.dir.dot(r) else b1
	var right_b: End = b1 if left_b == b0 else b0
	# 找出在 ends 排序中相面对的两支对 (gore_i, gore_j)
	var gore_i := -1
	var gore_j := -1
	for i in 3:
		var j := (i + 1) % 3
		if shape.ends[i] != trunk and shape.ends[j] != trunk:
			gore_i = i
			gore_j = j
			break
	shape.kind = Kind.FORK if is_fork else Kind.MERGE
	shape.fork_info = {"trunk": trunk, "left": left_b, "right": right_b, "gore_i": gore_i, "gore_j": gore_j}
	return true


## 裁切上限：另一端不需要裁切（端头或中间节点）时可用几乎整段，
## 否则两端各占一半。见 03 §2。
static func _max_trim(net, seg, nid: int, length: float) -> float:
	var other: int = seg.b if seg.a == nid else seg.a
	if _needs_no_trim(net, other):
		return maxf(0.0, length - 1.0)
	return maxf(0.0, length * 0.5 - 0.5)


## 节点是否为端头或中间节点（不裁切）。与 compute() 的分类一致，但不递归。
static func _needs_no_trim(net, nid: int) -> bool:
	var node = net.nodes[nid]
	var ov: Dictionary = node.overrides
	if float(ov.get("offset", 0.0)) > 0.01:
		return false
	var t_ov: String = str(ov.get("type", "auto"))
	if t_ov == "junction" or t_ov == "bend":
		return false
	var segs: PackedInt32Array = node.segments
	if segs.size() == 1:
		return true
	if segs.size() != 2:
		return false
	var s0 = net.segments[segs[0]]
	var s1 = net.segments[segs[1]]
	if s0.profile != s1.profile:
		return false
	if t_ov == "middle":
		return (s0.a == nid) != (s1.a == nid) or absf(Catalog.get_profile(s0.profile).left_edge + Catalog.get_profile(s0.profile).right_edge) < 0.01
	var d0: Vector3 = net.end_dir(segs[0], nid)
	var d1: Vector3 = net.end_dir(segs[1], nid)
	if d0.dot(d1) > cos(deg_to_rad(Tuning.MIDDLE_ANGLE_DEG)):
		return false
	# 单行资源不对称时，两段方向须一致（一进一出）
	return (s0.a == nid) != (s1.a == nid) or absf(Catalog.get_profile(s0.profile).left_edge + Catalog.get_profile(s0.profile).right_edge) < 0.01


static func _solve_trims(net, shape: Shape) -> void:
	var n := shape.ends.size()
	var offset_ov: float = clampf(float(net.nodes[shape.node].overrides.get("offset", 0.0)), 0.0, 24.0)
	match shape.kind:
		Kind.END, Kind.MIDDLE:
			return
		Kind.TRANSITION:
			for e in shape.ends:
				var prof = Catalog.get_profile(net.segments[e.seg].profile)
				e.trim = minf(prof.transition_length * 0.5 + offset_ov, e.max_trim)
			return
	var cand := []
	cand.resize(n)
	cand.fill(0.0)
	var lines_r := []
	var lines_l := []
	for e in shape.ends:
		# 直线路段的边缘就是直线，两点足够；弯道每 4 m 一点（弦高误差远小于 0.1 m）。
		var steps := 1 if net.is_straight(e.seg) else clampi(ceili(e.max_trim / 4.0), 2, 24)
		lines_r.append(_edge_line(net, e, e.right, steps))
		lines_l.append(_edge_line(net, e, -e.left, steps))
	for i in n:
		var j := (i + 1) % n
		var ei: End = shape.ends[i]
		var ej: End = shape.ends[j]
		var line_i: PackedVector2Array = lines_r[i]
		var line_j: PackedVector2Array = lines_l[j]
		var hit := Bezier.first_intersection(line_i, line_j)
		if hit.x < 0:
			continue
		var si := (hit.x + hit.y) / (line_i.size() - 1) * ei.max_trim
		var sj := (hit.z + hit.w) / (line_j.size() - 1) * ej.max_trim
		var is_gore: bool = (shape.kind == Kind.FORK or shape.kind == Kind.MERGE) and i == int(shape.fork_info.get("gore_i", -1))
		if is_gore:
			# 分/合流鼻端紧贴护栏交点，只留 1.2 m 鼻端圆角。见 03 §2.1。
			cand[i] = maxf(cand[i], si + 1.2)
			cand[j] = maxf(cand[j], sj + 1.2)
		else:
			var between := rad_to_deg(acos(clampf(ei.dir.dot(ej.dir), -1.0, 1.0)))
			var fade := _fade(between)
			cand[i] = maxf(cand[i], si + ei.corner * fade)
			cand[j] = maxf(cand[j], sj + ej.corner * fade)
	if shape.kind == Kind.FORK or shape.kind == Kind.MERGE:
		# 主干端保留平缓导流裁切，使外缘护栏平滑过渡到匝道
		var ti := shape.ends.find(shape.fork_info.trunk)
		if ti >= 0:
			var te: End = shape.ends[ti]
			cand[ti] = maxf(cand[ti], minf(8.0, te.max_trim))
	var floor_trim := Tuning.MIN_JUNCTION_TRIM if shape.kind == Kind.JUNCTION else 0.0
	for i in n:
		var e: End = shape.ends[i]
		if cand[i] > e.max_trim + 1e-4:
			shape.cramped = true
		e.trim = clampf(maxf(cand[i], floor_trim) + offset_ov, 0.0, e.max_trim)


static func _cut_points(net, shape: Shape) -> void:
	var make_flat: bool = bool(net.nodes[shape.node].overrides.get("flat", false))
	for e in shape.ends:
		var f := _frame(net, e, e.trim)
		var c: Vector3 = f[0]
		if make_flat:
			c.y = shape.pos.y
		var rr := Bezier.right_of(f[1])
		e.dir = f[1]
		e.R = c + rr * e.right
		e.L = c - rr * e.left
		e.r = c + rr * e.iright
		e.l = c - rr * e.ileft


# 从 p0（沿 -d0 指向节点）到 p3（沿 d3 离开节点）的转角曲线采样，含两端点。
static func _corner_curve(p0: Vector3, d0: Vector3, p3: Vector3, d3: Vector3, steps: int, reflex: bool) -> PackedVector3Array:
	var dist := Vector2(p3.x - p0.x, p3.z - p0.z).length()
	var k := dist * (0.6 if reflex else 0.39)
	var c1 := p0 - d0 * k
	var c2 := p3 - d3 * k
	c1.y = lerpf(p0.y, p3.y, 1.0 / 3.0)
	c2.y = lerpf(p0.y, p3.y, 2.0 / 3.0)
	var out := PackedVector3Array()
	out.resize(steps + 1)
	for i in steps + 1:
		out[i] = Bezier.point(p0, c1, c2, p3, float(i) / steps)
	return out


static func _corners(shape: Shape) -> void:
	var n := shape.ends.size()
	for i in n:
		var j := (i + 1) % n
		var ei: End = shape.ends[i]
		var ej: End = shape.ends[j]
		# 端 i 右侧到端 j 左侧的水平夹角（逆向扫过的角度），> 180° 为外侧（反射角）。
		var sweep := fposmod(ej.angle - ei.angle, TAU)
		if n == 1:
			sweep = TAU
		var reflex := sweep > PI
		var dist := Vector2(ej.L.x - ei.R.x, ej.L.z - ei.R.z).length()
		var steps := clampi(ceili(dist / 1.5), 2, 24)
		var strip := Strip.new()
		strip.outer = _corner_curve(ei.R, ei.dir, ej.L, ej.dir, steps, reflex)
		strip.inner = _corner_curve(ei.r, ei.dir, ej.l, ej.dir, steps, reflex)
		strip.kind = ei.right_kind if ei.right_kind != "asphalt" else ej.left_kind
		strip.h = maxf(ei.right_h, ej.left_h)
		shape.strips.append(strip)
		shape.outer.append(ei.L)
		shape.outer.append(ei.R)
		shape.inner.append(ei.l)
		shape.inner.append(ei.r)
		for k in range(1, steps):
			shape.outer.append(strip.outer[k])
			shape.inner.append(strip.inner[k])
	shape.outer = dedupe(shape.outer)
	shape.inner = dedupe(shape.inner)


static func _end_cap(shape: Shape) -> void:
	var e: End = shape.ends[0]
	var c := (e.L + e.R) * 0.5
	var rr := Bezier.right_of(e.dir)
	var steps := 12
	var strip := Strip.new()
	strip.kind = e.right_kind
	strip.h = maxf(e.right_h, e.left_h)
	var ro := (e.left + e.right) * 0.5
	var ri := (e.ileft + e.iright) * 0.5
	for i in steps + 1:
		var phi := PI * float(i) / steps
		var cs := cos(phi)
		strip.outer.append(c - e.dir * sin(phi) * ro + rr * cs * (e.right if cs >= 0.0 else e.left))
		strip.inner.append(c - e.dir * sin(phi) * ri + rr * cs * (e.iright if cs >= 0.0 else e.ileft))
	shape.strips.append(strip)
	shape.outer.append(e.L)
	shape.inner.append(e.l)
	for i in steps:
		shape.outer.append(strip.outer[i])
		shape.inner.append(strip.inner[i])
	shape.outer = dedupe(shape.outer)
	shape.inner = dedupe(shape.inner)


## 水平投影是否为简单多边形（边两两不相交，相邻边除外）。
static func is_simple(poly: PackedVector3Array) -> bool:
	var n := poly.size()
	if n < 3:
		return false
	var flat := PackedVector2Array()
	flat.resize(n)
	for i in n:
		flat[i] = Vector2(poly[i].x, poly[i].z)
	for i in n:
		var a0 := flat[i]
		var a1 := flat[(i + 1) % n]
		for j in range(i + 2, n):
			if i == 0 and j == n - 1:
				continue
			if Geometry2D.segment_intersects_segment(a0, a1, flat[j], flat[(j + 1) % n]) != null:
				return false
	return true


## 去掉相邻重合点（水平距离 < 1 cm），包括首尾。
static func dedupe(poly: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for p in poly:
		if out.is_empty() or Vector2(p.x - out[-1].x, p.z - out[-1].z).length() > 0.01:
			out.append(p)
	while out.size() > 2 and Vector2(out[0].x - out[-1].x, out[0].z - out[-1].z).length() <= 0.01:
		out.remove_at(out.size() - 1)
	return out


## 水平三角化。返回三角形索引，保证从上方看为顺时针（Godot 正面）。
## 失败返回空数组，调用方退回扇形三角化。
static func triangulate(poly: PackedVector3Array) -> PackedInt32Array:
	var flat := PackedVector2Array()
	for p in poly:
		flat.append(Vector2(p.x, p.z))
	var idx := Geometry2D.triangulate_polygon(flat)
	# (x, z) 平面上 2D 叉积 > 0 即俯视顺时针；小于 0 的三角形翻转。
	for t in range(0, idx.size(), 3):
		var a := flat[idx[t]]
		var b := flat[idx[t + 1]]
		var c := flat[idx[t + 2]]
		if (b - a).cross(c - a) < 0.0:
			var tmp := idx[t + 1]
			idx[t + 1] = idx[t + 2]
			idx[t + 2] = tmp
	return idx
