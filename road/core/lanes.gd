extends RefCounted
## 车道图：节点处的车道连接、三次贝塞尔轨迹与全网车道可达性。
## 见 docs/road/03 §2.5（E-03、E-04）。只读访问 network。

const Bezier = preload("res://road/core/bezier.gd")
const Junction = preload("res://road/core/junction.gd")


## 一条节点内的车道连接轨迹：从输入车道切口到输出车道切口。
class Conn extends RefCounted:
	var node := 0
	var in_seg := 0
	var in_lane := 0
	var out_seg := 0
	var out_lane := 0
	var p0 := Vector3.ZERO
	var p1 := Vector3.ZERO
	var p2 := Vector3.ZERO
	var p3 := Vector3.ZERO
	var kind := "straight"   # "straight" | "left" | "right" | "fork" | "merge" | "transition"


## 返回路段 sid 在节点 nid 处、按“司机视角从左到右”排序的车道下标数组。
## incoming = true 表示驶入 nid 的车道；false 表示驶离 nid 的车道。
static func end_lanes(net, sid: int, nid: int, incoming: bool) -> PackedInt32Array:
	var s = net.segments[sid]
	var prof = net.profile_of(sid)
	var at_start: bool = s.a == nid
	# 驶离 a 端或驶入 b 端：正向 (dir == 1)，从左到右为 x 升序。
	# 驶入 a 端或驶离 b 端：反向 (dir == -1)，从左到右为 x 降序。
	var want_dir := -1 if (at_start == incoming) else 1
	var pairs := []
	for i in prof.lanes.size():
		if int(prof.lanes[i].dir) == want_dir:
			pairs.append([float(prof.lanes[i].x), i])
	if want_dir == 1:
		pairs.sort_custom(func(x, y): return x[0] < y[0])
	else:
		pairs.sort_custom(func(x, y): return x[0] > y[0])
	var out := PackedInt32Array()
	for p in pairs:
		out.append(p[1])
	return out


## 车道在节点 nid 处切口位置与行车方向（水平单位向量）。返回 [pos, flow_dir]。
static func lane_cut(net, sid: int, lane_idx: int, nid: int, incoming: bool) -> Array:
	var s = net.segments[sid]
	var prof = net.profile_of(sid)
	var lut = net.lut(sid)
	var at_start: bool = s.a == nid
	var trim: float = net.trim(sid, nid)
	var along: float = trim if at_start else lut.length - trim
	var t: float = lut.t_at(along)
	var center: Vector3 = lut.at_t(t)
	var seg_tan: Vector3 = lut.tangent_t(t)
	var seg_right := Bezier.right_of(seg_tan)
	var x: float = float(prof.lanes[lane_idx].x)
	var pos := center + seg_right * x
	var out_dir := seg_tan if at_start else -seg_tan
	var flow_dir := -out_dir if incoming else out_dir
	return [pos, flow_dir]


static func _make_conn(net, nid: int, in_seg: int, in_lane: int, out_seg: int, out_lane: int, kind: String) -> Conn:
	var a := lane_cut(net, in_seg, in_lane, nid, true)
	var b := lane_cut(net, out_seg, out_lane, nid, false)
	var p0: Vector3 = a[0]
	var d0: Vector3 = a[1]
	var p3: Vector3 = b[0]
	var d3: Vector3 = b[1]
	var dist := Vector2(p3.x - p0.x, p3.z - p0.z).length()
	var k := maxf(0.5, dist * 0.42)
	var p1 := p0 + d0 * k
	var p2 := p3 - d3 * k
	p1.y = lerpf(p0.y, p3.y, 1.0 / 3.0)
	p2.y = lerpf(p0.y, p3.y, 2.0 / 3.0)
	var c := Conn.new()
	c.node = nid
	c.in_seg = in_seg
	c.in_lane = in_lane
	c.out_seg = out_seg
	c.out_lane = out_lane
	c.p0 = p0
	c.p1 = p1
	c.p2 = p2
	c.p3 = p3
	c.kind = kind
	return c


## 映射一组输入车道到一组输出车道（按 align: "left" | "center" | "right"）。返回 [[in_i, out_i], ...]。
static func map_counts(m: int, k: int, align := "center") -> Array:
	var pairs := []
	if m <= 0 or k <= 0:
		return pairs
	if m == k:
		for i in m:
			pairs.append([i, i])
		return pairs
	if m < k:
		var shift := 0 if align == "left" else (k - m if align == "right" else (k - m) / 2)
		for j in range(0, shift):
			pairs.append([0, j])
		for i in m:
			pairs.append([i, i + shift])
		for j in range(shift + m, k):
			pairs.append([m - 1, j])
		return pairs
	# m > k
	var shift := 0 if align == "left" else (m - k if align == "right" else (m - k) / 2)
	for i in range(0, shift):
		pairs.append([i, 0])
	for j in k:
		pairs.append([j + shift, j])
	for i in range(shift + k, m):
		pairs.append([i, k - 1])
	return pairs


## 计算节点 nid 的全部车道连接。见 03 §2.5。
static func connect_node(net, nid: int) -> Array:
	var out := []
	var sh = net.shape(nid)
	if sh.ends.size() < 2:
		return out
	match sh.kind:
		Junction.Kind.MIDDLE, Junction.Kind.TRANSITION:
			var align: String = str(net.nodes[nid].overrides.get("align", "center"))
			var s0: int = sh.ends[0].seg
			var s1: int = sh.ends[1].seg
			var kname := "straight" if sh.kind == Junction.Kind.MIDDLE else "transition"
			for dir_pair in [[s0, s1], [s1, s0]]:
				var ins := end_lanes(net, dir_pair[0], nid, true)
				var outs := end_lanes(net, dir_pair[1], nid, false)
				for pair in map_counts(ins.size(), outs.size(), align):
					out.append(_make_conn(net, nid, dir_pair[0], ins[pair[0]], dir_pair[1], outs[pair[1]], kname))
		Junction.Kind.FORK:
			var fi: Dictionary = sh.fork_info
			var trunk: int = fi.trunk.seg
			var left_s: int = fi.left.seg
			var right_s: int = fi.right.seg
			var ins := end_lanes(net, trunk, nid, true)
			var ol := end_lanes(net, left_s, nid, false)
			var orr := end_lanes(net, right_s, nid, false)
			var m := ins.size()
			var l := ol.size()
			var r := orr.size()
			if m == l + r:
				for i in l:
					out.append(_make_conn(net, nid, trunk, ins[i], left_s, ol[i], "fork"))
				for j in r:
					out.append(_make_conn(net, nid, trunk, ins[l + j], right_s, orr[j], "fork"))
			elif m < l + r:
				for i in l:
					out.append(_make_conn(net, nid, trunk, ins[mini(i, m - 1)], left_s, ol[i], "fork"))
				for j in r:
					var src := clampi(m - r + j, 0, m - 1)
					out.append(_make_conn(net, nid, trunk, ins[src], right_s, orr[j], "fork"))
			else:
				for i in l:
					out.append(_make_conn(net, nid, trunk, ins[i], left_s, ol[i], "fork"))
				for i in range(l, m):
					var dst := mini(i - l, r - 1)
					out.append(_make_conn(net, nid, trunk, ins[i], right_s, orr[dst], "fork"))
		Junction.Kind.MERGE:
			var fi: Dictionary = sh.fork_info
			var trunk: int = fi.trunk.seg
			var left_s: int = fi.left.seg
			var right_s: int = fi.right.seg
			var il := end_lanes(net, left_s, nid, true)
			var ir := end_lanes(net, right_s, nid, true)
			var outs := end_lanes(net, trunk, nid, false)
			var l := il.size()
			var r := ir.size()
			var o := outs.size()
			if l + r == o:
				for i in l:
					out.append(_make_conn(net, nid, left_s, il[i], trunk, outs[i], "merge"))
				for j in r:
					out.append(_make_conn(net, nid, right_s, ir[j], trunk, outs[l + j], "merge"))
			elif l + r > o:
				for i in l:
					out.append(_make_conn(net, nid, left_s, il[i], trunk, outs[mini(i, o - 1)], "merge"))
				for j in r:
					var dst := clampi(o - r + j, 0, o - 1)
					out.append(_make_conn(net, nid, right_s, ir[j], trunk, outs[dst], "merge"))
			else:
				for i in l:
					out.append(_make_conn(net, nid, left_s, il[i], trunk, outs[i], "merge"))
				for j in r:
					var dst := clampi(o - r + j, 0, o - 1)
					out.append(_make_conn(net, nid, right_s, ir[j], trunk, outs[dst], "merge"))
				for mid_o in range(l, o - r):
					out.append(_make_conn(net, nid, left_s, il[l - 1], trunk, outs[mid_o], "merge"))
		_:
			_connect_junction(net, nid, sh, out)
	return out


static func _connect_junction(net, nid: int, sh, out: Array) -> void:
	for e_in in sh.ends:
		var ins := end_lanes(net, e_in.seg, nid, true)
		if ins.is_empty():
			continue
		var fwd: Vector3 = -e_in.dir
		var lefts := []
		var straights := []
		var rights := []
		for e_out in sh.ends:
			if e_out.seg == e_in.seg:
				continue
			var outs := end_lanes(net, e_out.seg, nid, false)
			if outs.is_empty():
				continue
			var ang := rad_to_deg(Bezier.signed_angle(fwd, e_out.dir))
			if ang < -35.0:
				lefts.append([ang, e_out.seg, outs])
			elif ang > 35.0:
				rights.append([ang, e_out.seg, outs])
			else:
				straights.append([absf(ang), e_out.seg, outs])
		var m := ins.size()
		# 按 CS1 常规规则分配：左转走最左道，右转走最右道，直行按车道数覆盖
		for item in lefts:
			var outs: PackedInt32Array = item[2]
			out.append(_make_conn(net, nid, e_in.seg, ins[0], item[1], outs[0], "left"))
			if m >= 3 and outs.size() >= 2 and straights.is_empty():
				out.append(_make_conn(net, nid, e_in.seg, ins[1], item[1], outs[1], "left"))
		for item in rights:
			var outs: PackedInt32Array = item[2]
			out.append(_make_conn(net, nid, e_in.seg, ins[m - 1], item[1], outs[outs.size() - 1], "right"))
			if m >= 3 and outs.size() >= 2 and straights.is_empty():
				out.append(_make_conn(net, nid, e_in.seg, ins[m - 2], item[1], outs[outs.size() - 2], "right"))
		for item in straights:
			var outs: PackedInt32Array = item[2]
			var lo := 1 if (m >= 3 and not lefts.is_empty()) else 0
			var hi := m - 2 if (m >= 4 and not rights.is_empty()) else m - 1
			var active := PackedInt32Array()
			for i in range(lo, hi + 1):
				active.append(ins[i])
			for pair in map_counts(active.size(), outs.size(), "center"):
				out.append(_make_conn(net, nid, e_in.seg, active[pair[0]], item[1], outs[pair[1]], "straight"))


## 车道级可达性：从路段 from_seg（可选指定方向 dir = 1 正向 / -1 反向 / 0 任意）能否沿合法车道走到 to_seg。
## allow_lane_change 为 true 时，允许在足够长的路段（≥ 20 m）上换到相邻同向车道。
## 返回经过的路段 id 序列（不可达返回空数组）。
static func find_route(net, from_seg: int, to_seg: int, from_dir := 1, allow_lane_change := true) -> PackedInt32Array:
	if not net.segments.has(from_seg) or not net.segments.has(to_seg):
		return PackedInt32Array()
	if from_seg == to_seg:
		return PackedInt32Array([from_seg])
	var queue := []
	var prev := {}   # Vector2i(seg, lane) -> Vector2i(prev_seg, prev_lane)
	var prof = net.profile_of(from_seg)
	for i in prof.lanes.size():
		if from_dir == 0 or int(prof.lanes[i].dir) == from_dir:
			var k := Vector2i(from_seg, i)
			prev[k] = Vector2i(-1, -1)
			queue.append(k)
	var node_conns := {}
	var head := 0
	var goal := Vector2i(-1, -1)
	while head < queue.size():
		var cur: Vector2i = queue[head]
		head += 1
		if cur.x == to_seg:
			goal = cur
			break
		var s = net.segments[cur.x]
		var sp = net.profile_of(cur.x)
		var ldir: int = int(sp.lanes[cur.y].dir)
		# 同向相邻换道
		if allow_lane_change and net.lut(cur.x).length >= 20.0:
			for di: int in [-1, 1]:
				var nl: int = cur.y + di
				if nl >= 0 and nl < sp.lanes.size() and int(sp.lanes[nl].dir) == ldir:
					var nk := Vector2i(cur.x, nl)
					if not prev.has(nk):
						prev[nk] = cur
						queue.append(nk)
		# 经由前方节点驶入下一路段
		var ahead: int = s.b if ldir == 1 else s.a
		var conns: Array
		if node_conns.has(ahead):
			conns = node_conns[ahead]
		else:
			conns = connect_node(net, ahead)
			node_conns[ahead] = conns
		for c in conns:
			if c.in_seg == cur.x and c.in_lane == cur.y:
				var nk := Vector2i(c.out_seg, c.out_lane)
				if not prev.has(nk):
					prev[nk] = cur
					queue.append(nk)
	if goal.x < 0:
		return PackedInt32Array()
	var segs := PackedInt32Array()
	var k := goal
	while k.x >= 0:
		if segs.is_empty() or segs[-1] != k.x:
			segs.append(k.x)
		k = prev[k]
	segs.reverse()
	return segs
