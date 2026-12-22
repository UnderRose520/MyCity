extends RefCounted
## 屏幕空间拾取与吸附。按屏幕距离判断，高架上的道路也能直接点中。
## 见 docs/road/04 §3.2（CS-020 – CS-027）。

const Anchor = preload("res://road/build/anchor.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Terrain = preload("res://road/core/terrain.gd")
const Tuning = preload("res://road/core/tuning.gd")

var net
var cam: Camera3D
var snapping := true
var options := {"geometry": true, "angle": true, "length": true, "guides": true, "grid": false}
## 精细角度（Shift）：15° 一档
var fine := false
## 当前是否处于地下视图（与地表透明度同步）
var underground := false


func _init(network, camera: Camera3D) -> void:
	net = network
	cam = camera


func _screen(p: Vector3) -> Vector2:
	return cam.unproject_position(p)


func _px_radius(p: Vector3, world: float) -> float:
	var side := cam.global_transform.basis.x
	return _screen(p).distance_to(_screen(p + side * world))


static func _plane_hit(origin: Vector3, dir: Vector3, y: float) -> Variant:
	if absf(dir.y) < 1e-6:
		return null
	var t := (y - origin.y) / dir.y
	if t <= 0.0:
		return null
	return origin + dir * t


## 射线在高度范围内扫过的水平区域，用于筛选候选对象。
func _corridor(origin: Vector3, dir: Vector3) -> Rect2:
	var box := Rect2()
	var first := true
	for y in [Tuning.ELEVATION_MIN, 0.0, Tuning.ELEVATION_MAX]:
		var h = _plane_hit(origin, dir, y)
		if h == null:
			continue
		var p := Vector2(h.x, h.z)
		if first:
			box = Rect2(p, Vector2.ZERO)
			first = false
		else:
			box = box.expand(p)
	return box.grow(40.0) if not first else Rect2()


static func _is_under(p: Vector3) -> bool:
	return p.y < Terrain.height_at(p) - 0.5


static func _better_hit(ct: int, cm: bool, cd: float, cn: float, bt: int, bm: bool, bd: float, bn: float) -> bool:
	if ct != bt:
		return ct < bt
	if cm != bm:
		return cm
	if absf(cd - bd) > 2.0:
		return cd < bd
	return cn < bn


## 拾取鼠标下的节点或路段。返回 Vector2i(类型, id)：类型 0 = 节点，1 = 路段，-1 = 无。
## 同时在 out 中写入位置与路段参数；prefer_y 非 NaN 时按放置标高优先（高架/地下跨线不被底层路段拉偏）。
func pick(origin: Vector3, dir: Vector3, mouse: Vector2, out: Dictionary = {}, prefer_y := NAN) -> Vector2i:
	var box := _corridor(origin, dir)
	if not box.has_area():
		return Vector2i(-1, 0)
	var has_pref := not is_nan(prefer_y)
	var skip_diff_seg := has_pref and absf(prefer_y) >= Tuning.ELEVATION_MIN
	var best_node := 0
	var bn_tier := 99
	var bn_match := false
	var bn_cam := INF
	var bn_norm := INF
	for nid in net.nodes_in(box):
		var p: Vector3 = net.nodes[nid].pos
		if cam.is_position_behind(p):
			continue
		var under := _is_under(p)
		if not underground and under:
			continue
		var hw := 0.0
		for sid in net.nodes[nid].segments:
			hw = maxf(hw, net.profile_of(sid).half_width())
		var limit := maxf(Tuning.SNAP_SCREEN_PX, _px_radius(p, maxf(hw * 0.5, Tuning.SNAP_NODE_MIN)))
		var d := _screen(p).distance_to(mouse)
		if d > limit:
			continue
		var rel_y := p.y - Terrain.height_at(p)
		var tier := 0
		if underground:
			tier = 0 if under else 1
		elif has_pref:
			tier = 0 if absf(rel_y - prefer_y) < Tuning.CLEARANCE else 1
		var ematch := has_pref and absf(rel_y - prefer_y) < Tuning.SAME_LEVEL_DY
		var cam_d := origin.distance_to(p)
		var norm := d / limit
		if best_node == 0 or _better_hit(tier, ematch, cam_d, norm, bn_tier, bn_match, bn_cam, bn_norm):
			best_node = nid
			bn_tier = tier
			bn_match = ematch
			bn_cam = cam_d
			bn_norm = norm
	if best_node != 0 and has_pref and bn_match:
		var surface := _other_carriageway(best_node, box, origin, dir, mouse, out)
		if surface.x != -1:
			return surface
	if best_node != 0 and (not has_pref or bn_tier == 0):
		out.pos = net.nodes[best_node].pos
		return Vector2i(0, best_node)
	var best_seg := 0
	var bs_tier := 99
	var bs_match := false
	var bs_cam := INF
	var bs_norm := INF
	var best_t := 0.0
	for sid in net.segments_in(box):
		var lut = net.lut(sid)
		var hw: float = net.profile_of(sid).half_width()
		var pts: PackedVector3Array = lut.pts
		var prev_behind := cam.is_position_behind(pts[0])
		var prev := Vector2.ZERO if prev_behind else _screen(pts[0])
		for i in range(1, pts.size()):
			var cur_behind := cam.is_position_behind(pts[i])
			if cur_behind:
				prev_behind = true
				continue
			var cur := _screen(pts[i])
			if prev_behind:
				prev = cur
				prev_behind = false
				continue
			var q := Geometry2D.get_closest_point_to_segment(mouse, prev, cur)
			var d := q.distance_to(mouse)
			var span := prev.distance_to(cur)
			var w := prev.distance_to(q) / span if span > 1e-6 else 0.0
			if cam.projection == Camera3D.PROJECTION_PERSPECTIVE:
				var depth_start := -cam.to_local(pts[i - 1]).z
				var depth_end := -cam.to_local(pts[i]).z
				w = w * depth_start / lerpf(depth_end, depth_start, w)
			var at_p: Vector3 = pts[i - 1].lerp(pts[i], w)
			prev = cur
			var under := _is_under(at_p)
			if not underground and under:
				continue
			var rel_y := at_p.y - Terrain.height_at(at_p)
			if skip_diff_seg and absf(rel_y - prefer_y) >= Tuning.CLEARANCE:
				continue
			var limit := maxf(6.0, _px_radius(at_p, hw))
			if d > limit:
				continue
			var tier := 0
			if underground:
				tier = 0 if under else 1
			elif has_pref:
				tier = 0 if absf(rel_y - prefer_y) < Tuning.CLEARANCE else 1
			var ematch := has_pref and absf(rel_y - prefer_y) < Tuning.SAME_LEVEL_DY
			var cam_d := origin.distance_to(at_p)
			var norm := d / limit
			if best_seg == 0 or _better_hit(tier, ematch, cam_d, norm, bs_tier, bs_match, bs_cam, bs_norm):
				best_seg = sid
				bs_tier = tier
				bs_match = ematch
				bs_cam = cam_d
				bs_norm = norm
				best_t = lerpf(lut.ts[i - 1], lut.ts[i], w)
	if best_node != 0 and bs_tier >= bn_tier:
		out.pos = net.nodes[best_node].pos
		return Vector2i(0, best_node)
	if best_seg != 0:
		out.t = best_t
		out.pos = net.lut(best_seg).at_t(best_t)
		return Vector2i(1, best_seg)
	return Vector2i(-1, 0)


func _other_carriageway(node_id: int, box: Rect2, origin: Vector3, dir: Vector3, mouse: Vector2, out: Dictionary) -> Vector2i:
	var node = net.nodes[node_id]
	var cursor = _plane_hit(origin, dir, node.pos.y)
	if cursor == null:
		return Vector2i(-1, 0)
	for sid in node.segments:
		if net.lut(sid).closest(cursor).y <= net.profile_of(sid).half_width():
			return Vector2i(-1, 0)
	var nearest := INF
	var result := Vector2i(-1, 0)
	for sid in net.segments_in(box):
		var lut = net.lut(sid)
		var hit: Vector3 = lut.closest(cursor)
		if hit.y >= nearest or hit.y > net.profile_of(sid).half_width():
			continue
		var point: Vector3 = lut.at_t(hit.x)
		if absf(point.y - node.pos.y) >= Tuning.SAME_LEVEL_DY or (not underground and _is_under(point)):
			continue
		nearest = hit.y
		result = Vector2i(1, sid)
		out.t = hit.x
		out.pos = point
	if result.x == 1:
		var segment = net.segments[result.y]
		var radius := Tuning.SNAP_SCREEN_PX
		for endpoint in [segment.a, segment.b]:
			var pos: Vector3 = net.nodes[endpoint].pos
			var distance := _screen(pos).distance_to(mouse)
			if distance <= radius and absf(pos.y - node.pos.y) < Tuning.SAME_LEVEL_DY:
				radius = distance
				result = Vector2i(0, endpoint)
				out.pos = pos
	return result


## 吸附。elevation 为放置标高（离地）；start 为已放的起点或曲线折点（可为 null）；
## straight 时启用 8 m 长度吸附；equal_len > 0 时启用等长圆弧边吸附（曲线第二步）。
func snap(origin: Vector3, dir: Vector3, mouse: Vector2, elevation: float, start: Anchor, start_dir: Vector3, straight: bool, equal_len := 0.0, return_start: Anchor = null) -> Anchor:
	var info := {}
	var hit := pick(origin, dir, mouse, info, elevation) if options.geometry else Vector2i(-1, 0)
	if hit.x == 0:
		var a := Anchor.new()
		a.kind = Anchor.Kind.NODE
		a.node = hit.y
		a.pos = info.pos
		var segs: PackedInt32Array = net.nodes[hit.y].segments
		if segs.size() == 1:
			a.dir = -net.end_dir(segs[0], hit.y)
		a.hint = "node"
		return a
	if hit.x == 1:
		var a := Anchor.new()
		a.kind = Anchor.Kind.SEGMENT
		a.seg = hit.y
		a.t = info.t
		a.pos = info.pos
		a.dir = net.lut(hit.y).tangent_t(info.t)
		a.hint = "segment"
		return a
	var ground_y := elevation
	var h = _plane_hit(origin, dir, ground_y)
	if h == null:
		return null
	var p: Vector3 = h
	p.y = Terrain.height_at(p) + elevation
	var a := Anchor.free_at(p)
	if snapping:
		if a.same_place(return_start):
			return a
		_free_snaps(a, start, start_dir, straight, equal_len, return_start)
	return a


func _free_snaps(a: Anchor, start: Anchor, start_dir: Vector3, straight: bool, equal_len := 0.0, return_start: Anchor = null) -> void:
	var p := a.pos
	if options.grid:
		p.x = snappedf(p.x, Tuning.SNAP_LENGTH_UNIT)
		p.z = snappedf(p.z, Tuning.SNAP_LENGTH_UNIT)
		a.hint = "grid"
		a.pos = p
		if a.same_place(return_start):
			return
	var angled := false
	var ray_o := Vector3.ZERO
	var ray_d := Vector3.ZERO
	if start != null:
		var bases := []
		if start.kind == Anchor.Kind.NODE and net.nodes.has(start.node):
			for sid in net.nodes[start.node].segments:
				bases.append(-net.end_dir(sid, start.node))
		if start_dir.length_squared() > 1e-8:
			bases.append(start_dir)
		if bases.is_empty():
			bases.append(Vector3.RIGHT)
		var v := Vector3(p.x - start.pos.x, 0.0, p.z - start.pos.z)
		var length := v.length()
		if length > 1.0:
			var step := deg_to_rad(15.0 if fine else 90.0)
			var best := deg_to_rad(Tuning.SNAP_ANGLE_TOL_DEG)
			for base in bases if options.angle else []:
				var rel := Bezier.signed_angle(base, v)
				var snapped := roundf(rel / step) * step
				if absf(rel - snapped) < best:
					best = absf(rel - snapped)
					var d2 := Vector2(base.x, base.z).rotated(snapped)
					ray_d = Vector3(d2.x, 0.0, d2.y).normalized()
					angled = true
			if angled or (options.length and straight):
				if not angled:
					ray_d = v.normalized()
				ray_o = Vector3(start.pos.x, p.y, start.pos.z)
				var along := v.dot(ray_d)
				if options.length and equal_len >= Tuning.SNAP_LENGTH_UNIT and absf(along - equal_len) <= Tuning.SNAP_GUIDE:
					along = equal_len
					a.hint = "equal"
				elif options.length and straight and along >= Tuning.SNAP_LENGTH_UNIT:
					along = roundf(along / Tuning.SNAP_LENGTH_UNIT) * Tuning.SNAP_LENGTH_UNIT
					a.hint = "length"
				elif angled:
					a.hint = "angle"
				p = ray_o + ray_d * along
				if angled:
					a.guides.append([ray_o, ray_o + ray_d * maxf(along, 1.0) * 1.5])
	if not options.guides:
		a.pos = p
		return
	# 导向线：附近端头与路口节点的延长线与垂线（CS-022），忽略隐形中间节点
	var lines := []
	for nid in net.nodes_near(p, Tuning.GUIDE_RANGE):
		if lines.size() >= 24:
			break
		if start != null and start.kind == Anchor.Kind.NODE and start.node == nid:
			continue
		var o: Vector3 = net.nodes[nid].pos
		if not underground and _is_under(o):
			continue
		var segs: PackedInt32Array = net.nodes[nid].segments
		if segs.is_empty():
			continue
		if segs.size() == 2 and net.end_dir(segs[0], nid).dot(net.end_dir(segs[1], nid)) < -0.95:
			continue
		var dirs := []
		for sid in segs:
			var d: Vector3 = -net.end_dir(sid, nid)
			var dup := false
			for prev_d in dirs:
				if absf(d.dot(prev_d)) > 0.99:
					dup = true
					break
			if dup:
				continue
			dirs.append(d)
			lines.append([o, d, segs.size() == 1])
			lines.append([o, Bezier.right_of(d), false])
	var near := []
	for line in lines:
		var o: Vector3 = line[0]
		var d: Vector3 = line[1]
		var rel := Vector3(p.x - o.x, 0.0, p.z - o.z)
		var t := rel.dot(d)
		if line[2] and t < 0.0:
			continue
		var foot := Vector3(o.x, p.y, o.z) + d * t
		var dist := Vector2(foot.x - p.x, foot.z - p.z).length()
		if dist <= Tuning.SNAP_GUIDE:
			near.append([dist, o, d, foot])
	near.sort_custom(func(x, y): return x[0] < y[0])
	if angled and not near.is_empty():
		var x = _line_cross(ray_o, ray_d, near[0][1], near[0][2])
		if x != null and Vector2(x.x - p.x, x.z - p.z).length() <= Tuning.SNAP_GUIDE * 2.5:
			p = Vector3(x.x, p.y, x.z)
			a.hint = "guide2"
			a.guides.append([near[0][1], p])
	elif near.size() >= 2:
		var x = _line_cross(near[0][1], near[0][2], near[1][1], near[1][2])
		if x != null and Vector2(x.x - p.x, x.z - p.z).length() <= Tuning.SNAP_GUIDE * 2.0:
			p = Vector3(x.x, p.y, x.z)
			a.hint = "guide2"
			a.guides.append([near[0][1], p])
			a.guides.append([near[1][1], p])
	elif near.size() == 1 and not angled:
		p = near[0][3]
		a.hint = "guide"
		a.guides.append([near[0][1], p])
	a.pos = p


static func _line_cross(o1: Vector3, d1: Vector3, o2: Vector3, d2: Vector3) -> Variant:
	var x = Geometry2D.line_intersects_line(Vector2(o1.x, o1.z), Vector2(d1.x, d1.z), Vector2(o2.x, o2.z), Vector2(d2.x, d2.z))
	if x == null:
		return null
	return Vector3(x.x, 0.0, x.y)
