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
## 精细角度（Shift）：15° 一档
var fine := false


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


## 拾取鼠标下的节点或路段。返回 Vector2i(类型, id)：类型 0 = 节点，1 = 路段，-1 = 无。
## 同时在 out_t 中写入路段参数。
func pick(origin: Vector3, dir: Vector3, mouse: Vector2, out: Dictionary = {}) -> Vector2i:
	var box := _corridor(origin, dir)
	if not box.has_area():
		return Vector2i(-1, 0)
	var best_node := 0
	var best_node_score := INF
	for nid in net.nodes_in(box):
		var p: Vector3 = net.nodes[nid].pos
		if cam.is_position_behind(p):
			continue
		var hw := 0.0
		for sid in net.nodes[nid].segments:
			hw = maxf(hw, net.profile_of(sid).half_width())
		var limit := maxf(Tuning.SNAP_SCREEN_PX, _px_radius(p, maxf(hw * 0.5, Tuning.SNAP_NODE_MIN)))
		var d := _screen(p).distance_to(mouse)
		if d <= limit and d / limit < best_node_score:
			best_node_score = d / limit
			best_node = nid
	if best_node != 0:
		out.pos = net.nodes[best_node].pos
		return Vector2i(0, best_node)
	var best_seg := 0
	var best_score := INF
	var best_t := 0.0
	for sid in net.segments_in(box):
		var lut = net.lut(sid)
		var hw: float = net.profile_of(sid).half_width()
		var pts: PackedVector3Array = lut.pts
		var prev := _screen(pts[0])
		for i in range(1, pts.size()):
			var cur := _screen(pts[i])
			if cam.is_position_behind(pts[i]):
				prev = cur
				continue
			var q := Geometry2D.get_closest_point_to_segment(mouse, prev, cur)
			var d := q.distance_to(mouse)
			var span := prev.distance_to(cur)
			var w := prev.distance_to(q) / span if span > 1e-6 else 0.0
			var at_p: Vector3 = pts[i - 1].lerp(pts[i], w)
			var limit := maxf(6.0, _px_radius(at_p, hw))
			if d <= limit and d / limit < best_score:
				best_score = d / limit
				best_seg = sid
				best_t = lerpf(lut.ts[i - 1], lut.ts[i], w)
			prev = cur
	if best_seg != 0:
		out.t = best_t
		out.pos = net.lut(best_seg).at_t(best_t)
		return Vector2i(1, best_seg)
	return Vector2i(-1, 0)


## 吸附。elevation 为放置标高（离地）；start 为已放的起点（可为 null）；straight 时启用长度吸附。
func snap(origin: Vector3, dir: Vector3, mouse: Vector2, elevation: float, start: Anchor, start_dir: Vector3, straight: bool) -> Anchor:
	var info := {}
	var hit := pick(origin, dir, mouse, info)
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
		_free_snaps(a, start, start_dir, straight)
	return a


func _free_snaps(a: Anchor, start: Anchor, start_dir: Vector3, straight: bool) -> void:
	var p := a.pos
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
		if bases.is_empty() and fine:
			bases.append(Vector3.RIGHT)
		var v := Vector3(p.x - start.pos.x, 0.0, p.z - start.pos.z)
		var length := v.length()
		if length > 1.0:
			var step := deg_to_rad(15.0 if fine else 90.0)
			var best := deg_to_rad(Tuning.SNAP_ANGLE_TOL_DEG)
			for base in bases:
				var rel := Bezier.signed_angle(base, v)
				var snapped := roundf(rel / step) * step
				if absf(rel - snapped) < best:
					best = absf(rel - snapped)
					var d2 := Vector2(base.x, base.z).rotated(snapped)
					ray_d = Vector3(d2.x, 0.0, d2.y).normalized()
					angled = true
			if angled:
				ray_o = Vector3(start.pos.x, p.y, start.pos.z)
				var along := v.dot(ray_d)
				if straight and along >= Tuning.SNAP_LENGTH_UNIT:
					along = roundf(along / Tuning.SNAP_LENGTH_UNIT) * Tuning.SNAP_LENGTH_UNIT
					a.hint = "length"
				else:
					a.hint = "angle"
				p = ray_o + ray_d * along
				a.guides.append([ray_o, ray_o + ray_d * maxf(along, 1.0) * 1.5])
	# 导向线：附近端头节点的延长线与垂线（CS-022）
	var lines := []
	for nid in net.nodes_near(p, Tuning.GUIDE_RANGE):
		if lines.size() >= 16:
			break
		var segs: PackedInt32Array = net.nodes[nid].segments
		if segs.size() != 1 or (start != null and start.kind == Anchor.Kind.NODE and start.node == nid):
			continue
		var o: Vector3 = net.nodes[nid].pos
		var d: Vector3 = -net.end_dir(segs[0], nid)
		lines.append([o, d, true])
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
		if Vector2(foot.x - p.x, foot.z - p.z).length() <= Tuning.SNAP_GUIDE:
			near.append([o, d, foot])
	if angled and not near.is_empty():
		var x = _line_cross(ray_o, ray_d, near[0][0], near[0][1])
		if x != null:
			p = Vector3(x.x, p.y, x.z)
			a.hint = "guide2"
			a.guides.append([near[0][0], p])
	elif near.size() >= 2:
		var x = _line_cross(near[0][0], near[0][1], near[1][0], near[1][1])
		if x != null and Vector2(x.x - p.x, x.z - p.z).length() <= Tuning.SNAP_GUIDE * 2.0:
			p = Vector3(x.x, p.y, x.z)
			a.hint = "guide2"
			a.guides.append([near[0][0], p])
			a.guides.append([near[1][0], p])
	elif near.size() == 1 and not angled:
		p = near[0][2]
		a.hint = "guide"
		a.guides.append([near[0][0], p])
	a.pos = p


static func _line_cross(o1: Vector3, d1: Vector3, o2: Vector3, d2: Vector3) -> Variant:
	var x = Geometry2D.line_intersects_line(Vector2(o1.x, o1.z), Vector2(d1.x, d1.z), Vector2(o2.x, o2.z), Vector2(d2.x, d2.z))
	if x == null:
		return null
	return Vector3(x.x, 0.0, x.y)
