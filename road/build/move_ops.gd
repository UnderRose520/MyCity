extends RefCounted
## Move It 与立交模板共用的几何编辑操作：移动、旋转、弯折、等高/顺坡对齐、片段提取与镜像粘贴。
## 见 docs/road/04 §6.1（MI-01 – MI-05）与 §6.3（T-01）。

const Plan = preload("res://road/build/plan.gd")
const Validator = preload("res://road/build/validator.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")
const NetSegment = preload("res://road/core/net_segment.gd")


static func collect_nodes(net, sel_nodes: PackedInt32Array, sel_segs: PackedInt32Array) -> PackedInt32Array:
	var seen := {}
	var out := PackedInt32Array()
	for nid in sel_nodes:
		if net.nodes.has(nid) and not seen.has(nid):
			seen[nid] = true
			out.append(nid)
	for sid in sel_segs:
		if not net.segments.has(sid):
			continue
		var s = net.segments[sid]
		for nid in [s.a, s.b]:
			if net.nodes.has(nid) and not seen.has(nid):
				seen[nid] = true
				out.append(nid)
	return out


static func centroid(net, node_ids: PackedInt32Array) -> Vector3:
	var sum := Vector3.ZERO
	var count := 0
	for nid in node_ids:
		if net.nodes.has(nid):
			sum += net.nodes[nid].pos
			count += 1
	return sum / float(count) if count > 0 else Vector3.ZERO


static func _rot_xz(v: Vector3, angle: float) -> Vector3:
	var c := cos(angle)
	var s := sin(angle)
	return Vector3(v.x * c - v.z * s, v.y, v.x * s + v.z * c)


static func _clamp_pos(p: Vector3) -> Vector3:
	var g := Terrain.height_at(p)
	return Vector3(
		clampf(p.x, -Tuning.MAX_COORD, Tuning.MAX_COORD),
		clampf(p.y, g + Tuning.ELEVATION_MIN, g + Tuning.ELEVATION_MAX),
		clampf(p.z, -Tuning.MAX_COORD, Tuning.MAX_COORD)
	)


## 在已开启的事务中平移节点集合；内部路段整体刚体平移，边界直路保持直线、边界弯路平滑更新竖向手柄。
static func apply_translate(net, node_ids: PackedInt32Array, delta: Vector3) -> bool:
	if node_ids.is_empty() or delta.length_squared() < 1e-10:
		return false
	var sel := {}
	for nid in node_ids:
		if net.nodes.has(nid):
			sel[nid] = true
	if sel.is_empty():
		return false
	var boundary_straight := {}
	var boundary_curved := {}
	for nid in sel:
		for sid in net.nodes[nid].segments:
			var s = net.segments[sid]
			if sel.has(s.a) and sel.has(s.b):
				continue
			if net.is_straight(sid):
				boundary_straight[sid] = true
			else:
				boundary_curved[sid] = true
	var new_pos := {}
	for nid in sel:
		new_pos[nid] = _clamp_pos(net.nodes[nid].pos + delta)
	# 防止拖动把相连路段压成零长或极短退化段
	for nid in sel:
		for sid in net.nodes[nid].segments:
			var s = net.segments[sid]
			var pa: Vector3 = new_pos[s.a] if new_pos.has(s.a) else net.nodes[s.a].pos
			var pb: Vector3 = new_pos[s.b] if new_pos.has(s.b) else net.nodes[s.b].pos
			if Vector2(pb.x - pa.x, pb.z - pa.z).length() < 2.0:
				return false
	for nid in sel:
		net.move_node(nid, new_pos[nid], false)
	for sid in boundary_straight:
		var s = net.segments[sid]
		var span: Vector3 = net.nodes[s.b].pos - net.nodes[s.a].pos
		net.set_handles(sid, span / 3.0, -span / 3.0)
	if absf(delta.y) > 1e-5:
		for sid in boundary_curved:
			var s = net.segments[sid]
			var dy: float = net.nodes[s.b].pos.y - net.nodes[s.a].pos.y
			net.set_handles(sid, Vector3(s.ha.x, dy / 3.0, s.ha.z), Vector3(s.hb.x, -dy / 3.0, s.hb.z))
	return true


static func translate(net, node_ids: PackedInt32Array, delta: Vector3, label := "移动") -> bool:
	net.begin(label)
	if not apply_translate(net, node_ids, delta):
		net.rollback()
		return false
	return net.commit()


## 绕 pivot 在水平面旋转节点集合与内部路段控制柄（MI-02）。
static func rotate(net, node_ids: PackedInt32Array, angle_rad: float, pivot := Vector3(INF, 0, 0), label := "旋转") -> bool:
	if node_ids.is_empty() or absf(angle_rad) < 1e-6:
		return false
	var sel := {}
	for nid in node_ids:
		if net.nodes.has(nid):
			sel[nid] = true
	if sel.is_empty():
		return false
	var c := centroid(net, node_ids) if pivot.x == INF else pivot
	var internal := {}
	var boundary_straight := {}
	for nid in sel:
		for sid in net.nodes[nid].segments:
			var s = net.segments[sid]
			if sel.has(s.a) and sel.has(s.b):
				internal[sid] = true
			elif net.is_straight(sid):
				boundary_straight[sid] = true
	var new_pos := {}
	for nid in sel:
		var p: Vector3 = net.nodes[nid].pos
		var rel := Vector3(p.x - c.x, 0.0, p.z - c.z)
		var r := _rot_xz(rel, angle_rad)
		new_pos[nid] = _clamp_pos(Vector3(c.x + r.x, p.y, c.z + r.z))
	for nid in sel:
		for sid in net.nodes[nid].segments:
			var s = net.segments[sid]
			var pa: Vector3 = new_pos[s.a] if new_pos.has(s.a) else net.nodes[s.a].pos
			var pb: Vector3 = new_pos[s.b] if new_pos.has(s.b) else net.nodes[s.b].pos
			if Vector2(pb.x - pa.x, pb.z - pa.z).length() < 2.0:
				return false
	net.begin(label)
	for nid in sel:
		net.move_node(nid, new_pos[nid], false)
	for sid in internal:
		var s = net.segments[sid]
		net.set_handles(sid, _rot_xz(s.ha, angle_rad), _rot_xz(s.hb, angle_rad))
	for sid in boundary_straight:
		var s = net.segments[sid]
		var span: Vector3 = net.nodes[s.b].pos - net.nodes[s.a].pos
		net.set_handles(sid, span / 3.0, -span / 3.0)
	return net.commit()


## 拖动路段中点弯曲手柄实时改三次贝塞尔控制柄：曲线中点精确落在 target_mid（MI-03）。
static func apply_bend_segment(net, sid: int, target_mid: Vector3) -> bool:
	if not net.segments.has(sid) or not target_mid.is_finite():
		return false
	var s = net.segments[sid]
	var p0: Vector3 = net.nodes[s.a].pos
	var p3: Vector3 = net.nodes[s.b].pos
	var chord_mid := (p0 + p3) * 0.5
	var chord := Vector2(p3.x - p0.x, p3.z - p0.z).length()
	var max_dev := maxf(chord * 2.0, 200.0)
	var dev := Vector2(target_mid.x - chord_mid.x, target_mid.z - chord_mid.z)
	if dev.length() > max_dev:
		dev = dev.normalized() * max_dev
	var clamped_mid := Vector3(chord_mid.x + dev.x, target_mid.y, chord_mid.z + dev.y)
	var q := clamped_mid * 2.0 - chord_mid
	q.x = clampf(q.x, -Tuning.MAX_COORD, Tuning.MAX_COORD)
	q.z = clampf(q.z, -Tuning.MAX_COORD, Tuning.MAX_COORD)
	var dy := p3.y - p0.y
	var ha := (q - p0) * (2.0 / 3.0)
	var hb := (q - p3) * (2.0 / 3.0)
	ha.y = dy / 3.0
	hb.y = -dy / 3.0
	net.set_handles(sid, ha, hb)
	return true


static func bend_segment(net, sid: int, target_mid: Vector3, label := "弯折") -> bool:
	net.begin(label)
	if not apply_bend_segment(net, sid, target_mid):
		net.rollback()
		return false
	return net.commit()


## 等高对齐：把选中节点统一到 target_y，并平滑相连路段竖向手柄（MI-05）。
static func align_height(net, node_ids: PackedInt32Array, target_y: float, label := "等高对齐") -> bool:
	if node_ids.is_empty():
		return false
	var touched_segs := {}
	net.begin(label)
	var moved := false
	for nid in node_ids:
		if not net.nodes.has(nid):
			continue
		var p: Vector3 = net.nodes[nid].pos
		var np := _clamp_pos(Vector3(p.x, target_y, p.z))
		if absf(np.y - p.y) > 1e-4:
			net.move_node(nid, np, false)
			moved = true
			for sid in net.nodes[nid].segments:
				touched_segs[sid] = true
	for sid in touched_segs:
		var s = net.segments[sid]
		var dy: float = net.nodes[s.b].pos.y - net.nodes[s.a].pos.y
		net.set_handles(sid, Vector3(s.ha.x, dy / 3.0, s.ha.z), Vector3(s.hb.x, -dy / 3.0, s.hb.z))
	if not moved:
		net.rollback()
		return false
	return net.commit()


## 坡度对齐：沿选中节点链按水平弧长线性插值中间节点标高并平滑竖向控制柄（MI-05）。
## 若指定 start_id / end_id，则按两者之间的最短路径；否则自动在 node_ids 诱导子图中寻找主链两端。
static func align_slope(net, node_ids: PackedInt32Array, start_id := 0, end_id := 0, label := "坡度对齐") -> bool:
	var chain := _find_chain(net, node_ids, start_id, end_id)
	if chain.size() < 3:
		return false
	var cum := PackedFloat32Array([0.0])
	var segs := PackedInt32Array()
	for i in chain.size() - 1:
		var sid := _segment_between(net, chain[i], chain[i + 1])
		if sid == 0:
			return false
		segs.append(sid)
		var l = net.lut(sid)
		cum.append(cum[-1] + l.length)
	var total := cum[-1]
	if total < 1e-3:
		return false
	var y0: float = net.nodes[chain[0]].pos.y
	var y1: float = net.nodes[chain[-1]].pos.y
	var touched := {}
	net.begin(label)
	for i in range(1, chain.size() - 1):
		var nid := chain[i]
		var p: Vector3 = net.nodes[nid].pos
		var ny := lerpf(y0, y1, cum[i] / total)
		net.move_node(nid, _clamp_pos(Vector3(p.x, ny, p.z)), false)
		for sid in net.nodes[nid].segments:
			touched[sid] = true
	for sid in segs:
		touched[sid] = true
	for sid in touched:
		var s = net.segments[sid]
		var dy: float = net.nodes[s.b].pos.y - net.nodes[s.a].pos.y
		net.set_handles(sid, Vector3(s.ha.x, dy / 3.0, s.ha.z), Vector3(s.hb.x, -dy / 3.0, s.hb.z))
	return net.commit()


static func _segment_between(net, a: int, b: int) -> int:
	if not net.nodes.has(a):
		return 0
	for sid in net.nodes[a].segments:
		if net.segments[sid].other(a) == b:
			return sid
	return 0


static func _bfs_path(net, a: int, b: int, allowed: Dictionary) -> PackedInt32Array:
	var queue := [a]
	var prev := {a: 0}
	var head := 0
	while head < queue.size():
		var cur: int = queue[head]
		head += 1
		if cur == b:
			break
		for sid in net.nodes[cur].segments:
			var nxt: int = net.segments[sid].other(cur)
			if not allowed.is_empty() and not allowed.has(nxt):
				continue
			if not prev.has(nxt):
				prev[nxt] = cur
				queue.append(nxt)
	if not prev.has(b):
		return PackedInt32Array()
	var path := PackedInt32Array()
	var cur := b
	while cur != 0:
		path.append(cur)
		cur = prev[cur]
	path.reverse()
	return path


static func _find_chain(net, node_ids: PackedInt32Array, start_id: int, end_id: int) -> PackedInt32Array:
	var allowed := {}
	for nid in node_ids:
		if net.nodes.has(nid):
			allowed[nid] = true
	if start_id != 0 and end_id != 0 and net.nodes.has(start_id) and net.nodes.has(end_id):
		var restricted := _bfs_path(net, start_id, end_id, allowed) if allowed.has(start_id) and allowed.has(end_id) else PackedInt32Array()
		if restricted.size() >= 3:
			return restricted
		return _bfs_path(net, start_id, end_id, {})
	if allowed.size() < 3:
		return PackedInt32Array()
	# 优先取诱导子图中度为 1 的两个端点
	var tips := PackedInt32Array()
	for nid in allowed:
		var deg := 0
		for sid in net.nodes[nid].segments:
			if allowed.has(net.segments[sid].other(nid)):
				deg += 1
		if deg == 1:
			tips.append(nid)
	if tips.size() >= 2:
		var best := PackedInt32Array()
		for i in tips.size():
			for j in range(i + 1, tips.size()):
				var p := _bfs_path(net, tips[i], tips[j], allowed)
				if p.size() > best.size():
					best = p
		return best
	return PackedInt32Array()


# ---------------------------------------------------------------- 片段提取与粘贴（MI-04、T-01）

## 提取选中节点与内部路段为相对坐标字典（可直接保存为模板 JSON 或用作 Move It 剪贴板）。
static func extract_snippet(net, sel_nodes: PackedInt32Array, sel_segs: PackedInt32Array, name := "snippet") -> Dictionary:
	var nodes := collect_nodes(net, sel_nodes, sel_segs)
	if nodes.is_empty():
		return {}
	var node_set := {}
	for nid in nodes:
		node_set[nid] = true
	var segs := PackedInt32Array()
	var seg_seen := {}
	for sid in sel_segs:
		if net.segments.has(sid) and not seg_seen.has(sid):
			seg_seen[sid] = true
			segs.append(sid)
	for sid in net.segments:
		if seg_seen.has(sid):
			continue
		var s = net.segments[sid]
		if node_set.has(s.a) and node_set.has(s.b):
			seg_seen[sid] = true
			segs.append(sid)
	if segs.is_empty():
		return {}
	var c := centroid(net, nodes)
	var id_map := {}
	var out_nodes := []
	var sorted_n := Array(nodes)
	sorted_n.sort()
	for i in sorted_n.size():
		var old_id: int = sorted_n[i]
		var new_id := i + 1
		id_map[old_id] = new_id
		var n = net.nodes[old_id]
		var p := Vector3(n.pos.x - c.x, n.pos.y, n.pos.z - c.z)
		var nd := {"id": new_id, "p": [p.x, p.y, p.z]}
		if n.flags != 0:
			nd.flags = n.flags
		if not n.overrides.is_empty():
			nd.overrides = n.overrides.duplicate(true)
		out_nodes.append(nd)
	var out_segs := []
	var sorted_s := Array(segs)
	sorted_s.sort()
	for i in sorted_s.size():
		var s = net.segments[sorted_s[i]]
		var sd := {
			"id": i + 1,
			"a": id_map[s.a],
			"b": id_map[s.b],
			"ha": [s.ha.x, s.ha.y, s.ha.z],
			"hb": [s.hb.x, s.hb.y, s.hb.z],
			"profile": String(s.profile),
		}
		if s.mode != &"auto":
			sd.mode = String(s.mode)
		out_segs.append(sd)
	return {
		"format": "interchange-road-template",
		"version": 1,
		"name": name,
		"nodes": out_nodes,
		"segments": out_segs,
	}


static func _xform_vec(v: Vector3, yaw_rad: float, mirror_x: bool) -> Vector3:
	var p := Vector3(-v.x if mirror_x else v.x, v.y, v.z)
	return _rot_xz(p, yaw_rad)


static func _vec3(a) -> Vector3:
	if a is Array and a.size() == 3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


static func apply_paste(net, snippet: Dictionary, center: Vector3, yaw_rad: float, mirror_x: bool, dy: float, anarchy: bool, plan: Plan) -> void:
	plan.errors = []
	plan.warnings = []
	plan.new_nodes = PackedInt32Array()
	plan.new_segments = PackedInt32Array()
	plan.companion_segments = PackedInt32Array()
	plan.anarchy = anarchy
	plan.ok = false
	if snippet.is_empty() or not snippet.has("nodes") or not snippet.has("segments"):
		plan.add_error("missing")
		return
	var first_id: int = net.next_id
	var id_map := {}
	var created_here := {}
	var snapped_used := {}
	var node_has_oneway := {}
	for sd in snippet.segments:
		var prof := StringName(str(sd.get("profile", "")))
		if Catalog.has(prof) and Catalog.get_profile(prof).oneway:
			node_has_oneway[int(sd.get("a", 0))] = true
			node_has_oneway[int(sd.get("b", 0))] = true
	for nd in snippet.nodes:
		var local := _vec3(nd.get("p"))
		var w := _xform_vec(local, yaw_rad, mirror_x)
		var pos := Vector3(center.x + w.x, local.y + dy, center.z + w.z)
		var rel_y := pos.y - Terrain.height_at(pos)
		if absf(pos.x) > Tuning.MAX_COORD or absf(pos.z) > Tuning.MAX_COORD or rel_y > Tuning.ELEVATION_MAX + 0.01:
			plan.add_error("out_of_bounds")
		if rel_y < Tuning.ELEVATION_MIN - 0.01:
			plan.add_error("below_ground")
		# 贴合既有端点（排除本次刚创建的节点与已被其它粘贴节点占用的节点）
		var snapped := 0
		for existing in net.nodes_near(pos, Tuning.MERGE_RADIUS):
			if created_here.has(existing) or snapped_used.has(existing):
				continue
			if absf(net.nodes[existing].pos.y - pos.y) < Tuning.SAME_LEVEL_DY:
				snapped = existing
				break
		var nid: int
		var old_id := int(nd.id)
		if snapped != 0:
			nid = snapped
			snapped_used[snapped] = true
		else:
			nid = net.add_node(pos)
			created_here[nid] = true
			plan.new_nodes.append(nid)
			var flags := int(nd.get("flags", 0))
			if flags != 0:
				net.set_node_flags(nid, flags)
			var ov = nd.get("overrides", {})
			if ov is Dictionary:
				var flip_align: bool = mirror_x and not node_has_oneway.has(old_id)
				for k in ov:
					var val = ov[k]
					if flip_align and str(k) == "align":
						val = "right" if val == "left" else ("left" if val == "right" else val)
					net.set_node_override(nid, str(k), val)
		id_map[old_id] = nid
	var first_profile: StringName = &"road_small"
	var first_set := false
	for sd in snippet.segments:
		var a: int = id_map.get(int(sd.get("a", 0)), 0)
		var b: int = id_map.get(int(sd.get("b", 0)), 0)
		var prof := StringName(str(sd.get("profile", "")))
		var mode := StringName(str(sd.get("mode", "auto")))
		if not Catalog.has(prof) or not NetSegment.MODES.has(mode):
			plan.add_error("missing")
			continue
		if a == 0 or b == 0 or a == b:
			plan.add_error("overlap")
			continue
		if not first_set:
			first_profile = prof
			first_set = true
		var pa: Vector3 = net.nodes[a].pos
		var pb: Vector3 = net.nodes[b].pos
		if mode in [&"ground", &"elevated", &"bridge"]:
			if pa.y - Terrain.height_at(pa) < -0.01 or pb.y - Terrain.height_at(pb) < -0.01:
				plan.add_error("below_ground")
		var ha := _xform_vec(_vec3(sd.get("ha")), yaw_rad, mirror_x)
		var hb := _xform_vec(_vec3(sd.get("hb")), yaw_rad, mirror_x)
		# 单行路镜像时同步反向，保持右侧通行手性（逆时针环岛/右行双幅高速）
		if mirror_x and Catalog.get_profile(prof).oneway:
			var tmp_n := a
			a = b
			b = tmp_n
			var tmp_h := ha
			ha = hb
			hb = tmp_h
			pa = net.nodes[a].pos
			pb = net.nodes[b].pos
		# 端点并入既有节点时，原直线段重新按实际端点拉直避免折角
		if (snapped_used.has(a) or snapped_used.has(b)) and (ha + hb).length() < 0.05:
			var span := pb - pa
			ha = span / 3.0
			hb = -span / 3.0
		var sid: int = net.add_segment(a, b, ha, hb, prof, mode)
		if sid == 0:
			plan.add_error("overlap")
			continue
		# 防止与既有重合路段共存
		var my_mid: Vector3 = net.lut(sid).at_t(0.5)
		for os in net.nodes[a].segments:
			if os != sid and net.segments[os].other(a) == b:
				if net.lut(os).at_t(0.5).distance_to(my_mid) < 0.5:
					plan.add_error("overlap")
					break
		plan.new_segments.append(sid)
	plan.profile = first_profile
	if plan.new_segments.is_empty():
		plan.add_error("missing")
		return
	Validator.validate(net, plan, first_id)
	plan.ok = plan.errors.is_empty()


static func preview_paste(net, snippet: Dictionary, center: Vector3, yaw_rad := 0.0, mirror_x := false, dy := 0.0, anarchy := false, during := Callable()) -> Plan:
	var plan := Plan.new()
	net.begin("paste_preview", true)
	apply_paste(net, snippet, center, yaw_rad, mirror_x, dy, anarchy, plan)
	var d: Array = net.trial_dirty()
	plan.dirty_nodes = d[0]
	plan.dirty_segments = d[1]
	if during.is_valid():
		during.call(plan)
	net.rollback()
	return plan


static func build_paste(net, snippet: Dictionary, center: Vector3, yaw_rad := 0.0, mirror_x := false, dy := 0.0, anarchy := false, label := "粘贴") -> Plan:
	var plan := Plan.new()
	net.begin(label)
	apply_paste(net, snippet, center, yaw_rad, mirror_x, dy, anarchy, plan)
	if not plan.ok:
		net.rollback()
		return plan
	net.commit()
	return plan
