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
	if trim > 0.01 and net.nodes[nid].overrides.get("flat", false):
		pos.y = net.nodes[nid].pos.y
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
	var links = net.nodes[nid].overrides.get("lane_links", [])
	if not links is Array or links.is_empty():
		return out
	var manual := {}
	var seen := {}
	for link in links:
		if not link is Array or link.size() != 4:
			continue
		if not link.all(func(value): return (value is int or value is float) and value == int(value)):
			continue
		var src := Vector2i(link[0], link[1])
		var dst := Vector2i(link[2], link[3])
		var key := Vector4i(src.x, src.y, dst.x, dst.y)
		if seen.has(key) or src.x not in net.nodes[nid].segments or dst.x not in net.nodes[nid].segments:
			continue
		if src.y not in end_lanes(net, src.x, nid, true) or dst.y not in end_lanes(net, dst.x, nid, false):
			continue
		manual[src] = true
		var angle := rad_to_deg(Bezier.signed_angle(-net.end_dir(src.x, nid), net.end_dir(dst.x, nid)))
		var kind := "left" if angle < -35.0 else ("right" if angle > 35.0 else "straight")
		match sh.kind:
			Junction.Kind.FORK: kind = "fork"
			Junction.Kind.MERGE: kind = "merge"
			Junction.Kind.TRANSITION: kind = "transition"
		seen[key] = _make_conn(net, nid, src.x, src.y, dst.x, dst.y, kind)
	if not manual.is_empty():
		out = out.filter(func(edge: Conn): return not manual.has(Vector2i(edge.in_seg, edge.in_lane)))
		out.append_array(seen.values())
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


static func lane_turns(net, sid: int, nid: int) -> Dictionary:
	var turns := {}
	for edge: Conn in connect_node(net, nid):
		if edge.in_seg != sid or edge.kind not in ["left", "straight", "right"]:
			continue
		if not turns.has(edge.in_lane):
			var kinds: Array[String] = []
			turns[edge.in_lane] = kinds
		if edge.kind not in turns[edge.in_lane]:
			turns[edge.in_lane].append(edge.kind)
	return turns


static func traffic_control(net, nid: int) -> Dictionary:
	var settings := {"control": "auto", "cycle": 24.0, "yield_segs": []}
	var custom = net.nodes[nid].overrides.get("traffic", {})
	if custom is Dictionary:
		settings.merge(custom, true)
	if float(settings.cycle) <= 0.0:
		settings.cycle = 24.0
	if not (settings.yield_segs is Array):
		settings.yield_segs = []
	return settings


static func signal_phases(net, nid: int) -> Array:
	var arms: Array[int] = []
	for arm in net.shape(nid).ends:
		if not end_lanes(net, arm.seg, nid, true).is_empty():
			arms.append(arm.seg)
	var phases := []
	var singletons := []
	while not arms.is_empty():
		var first: int = arms.pop_front()
		var phase := [first]
		var best := -0.94
		var partner := 0
		for other: int in arms:
			var dot: float = net.end_dir(first, nid).dot(net.end_dir(other, nid))
			if dot < best:
				best = dot
				partner = other
		if partner != 0:
			phase.append(partner)
			arms.erase(partner)
			phases.append(phase)
		else:
			singletons.append(phase)
	phases.append_array(singletons)
	return phases


static func is_green(net, nid: int, in_seg: int, sim_time: float) -> bool:
	var rules := traffic_control(net, nid)
	if rules.control != "lights":
		return true
	var phases := signal_phases(net, nid)
	if phases.is_empty():
		return false
	var duration: float = float(rules.cycle) / phases.size()
	var time := fposmod(sim_time, rules.cycle)
	var index := mini(floori(time / duration), phases.size() - 1)
	return in_seg in phases[index] and (duration <= 2.0 or time - index * duration < duration - 2.0)


static func is_yield_arm(net, nid: int, in_seg: int) -> bool:
	var rules := traffic_control(net, nid)
	if rules.control != "yield" or in_seg not in net.nodes[nid].segments:
		return false
	return _yields(net, nid, in_seg, rules.yield_segs)


static func _yields(net, nid: int, in_seg: int, explicit_arms: Array) -> bool:
	var valid_explicit := false
	for sid in explicit_arms:
		if (sid is int or sid is float) and int(sid) in net.nodes[nid].segments:
			valid_explicit = true
			if int(sid) == in_seg:
				return true
	if valid_explicit:
		return false
	var width: float = net.profile_of(in_seg).width()
	var widest := width
	var narrowest := width
	for sid: int in net.nodes[nid].segments:
		var arm_width: float = net.profile_of(sid).width()
		widest = maxf(widest, arm_width)
		narrowest = minf(narrowest, arm_width)
	if widest > narrowest + 0.01:
		return widest > width + 0.01
	var phases := signal_phases(net, nid)
	return phases.size() >= 2 and in_seg not in phases[0] and not end_lanes(net, in_seg, nid, true).is_empty()


static func cycle_yield_priority(net, nid: int) -> Array:
	var phases := signal_phases(net, nid)
	var yielding: Array[float] = []
	if phases.size() < 2:
		return yielding
	var explicit_arms: Array = traffic_control(net, nid).yield_segs
	var next := 0
	for idx: int in phases.size():
		var has_priority := true
		for sid: int in phases[idx]:
			if _yields(net, nid, sid, explicit_arms):
				has_priority = false
				break
		if has_priority:
			next = (idx + 1) % phases.size()
			break
	for idx: int in phases.size():
		if idx != next:
			for sid: int in phases[idx]:
				yielding.append(float(sid))
	return yielding


static func speed_limit(net, sid: int) -> float:
	return maxf(5.0, net.profile_of(sid).speed / 3.6)


static func find_route_weighted(net, from_seg: int, to_seg: int, from_dir := 1, allow_lane_change := true, from_lane := -1) -> Array:
	var route: Array[Vector2i] = []
	if not net.segments.has(from_seg) or not net.segments.has(to_seg):
		return route
	var costs := {}
	var previous := {}
	var frontier := {}
	var connections := {}
	var lanes: Array = net.profile_of(from_seg).lanes
	for idx: int in lanes.size():
		if (from_lane < 0 or idx == from_lane) and (from_dir == 0 or lanes[idx].dir == from_dir):
			var start := Vector2i(from_seg, idx)
			costs[start] = net.lut(from_seg).length / speed_limit(net, from_seg)
			frontier[start] = costs[start]
	while not frontier.is_empty():
		var current := Vector2i.ZERO
		var cost := INF
		for key: Vector2i in frontier:
			if frontier[key] < cost:
				current = key
				cost = frontier[key]
		frontier.erase(current)
		if current.x == to_seg:
			route.append(current)
			while previous.has(current):
				current = previous[current]
				route.append(current)
			route.reverse()
			break
		lanes = net.profile_of(current.x).lanes
		var direction: int = lanes[current.y].dir
		var seg = net.segments[current.x]
		var ahead: int = seg.b if direction == 1 else seg.a
		if not connections.has(ahead):
			connections[ahead] = connect_node(net, ahead)
		var neighbors := {}
		for edge: Conn in connections[ahead]:
			if edge.in_seg == current.x and edge.in_lane == current.y:
				neighbors[Vector2i(edge.out_seg, edge.out_lane)] = net.lut(edge.out_seg).length / speed_limit(net, edge.out_seg)
		if allow_lane_change and net.lut(current.x).length >= 20.0:
			for idx: int in [current.y - 1, current.y + 1]:
				if idx >= 0 and idx < lanes.size() and lanes[idx].dir == direction:
					neighbors[Vector2i(current.x, idx)] = 1.5
		for dest: Vector2i in neighbors:
			var total: float = cost + neighbors[dest]
			if total < costs.get(dest, INF):
				costs[dest] = total
				frontier[dest] = total
				previous[dest] = current
	return route
