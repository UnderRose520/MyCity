extends RefCounted
## Game-ready Node-Segment Cubic Bezier Road Graph (Cities: Skylines style).
## One unified topology powers: interactive building, auto-splitting junctions,
## bridges/overpasses, Move It dragging, Bulldoze, Undo/Redo, and future traffic AI.
##
## XZ is the horizontal map plane; Y is elevation (meters).
## Segment geometry: cubic Bezier defined by endpoints (A, B) and unit/scaled handles (ctrl_a, ctrl_b):
##   P0 = nodes[a].pos
##   P1 = P0 + ctrl_a   (3D relative offset in meters)
##   P2 = P3 + ctrl_b   (3D relative offset in meters, pointing BACK toward P0)
##   P3 = nodes[b].pos
## Note: ctrl_a / ctrl_b are stored as Vector3 relative offsets so exact circular arcs
## (k = 4/3 * tan(theta/4)) and smooth highway ramps stay mathematically exact!

const LANE_WIDTH := 3.6
const SHOULDER := 1.2
const CROSS_Y_TOL := 4.5 # |dy| < 4.5m => same-level intersection; >= 4.5m => grade-separated overpass!
const MAX_HISTORY := 64

var nodes: Dictionary = {}      # id (String) -> Dictionary {id, pos: Vector3, radius: float}
var segments: Dictionary = {}   # id (String) -> Dictionary {id, a, b, ctrl_a: Vector3, ctrl_b: Vector3, lanes_fwd, lanes_back, lane_w, oneway, kind}
var _next_node := 1
var _next_seg := 1
var _past: Array = []
var _future: Array = []
var dirty_nodes: Dictionary = {}
var dirty_segs: Dictionary = {}

# Cached samples per segment for fast picking, splitting, and meshing
var _cache: Dictionary = {}     # seg_id -> {pts: PackedVector3Array, tans: PackedVector3Array, lens: PackedFloat32Array, length: float}

func clear():
	nodes.clear()
	segments.clear()
	_cache.clear()
	_next_node = 1
	_next_seg = 1
	_past.clear()
	_future.clear()
	dirty_nodes.clear()
	dirty_segs.clear()

func checkpoint():
	_past.push_back({
		"nodes": nodes.duplicate(true),
		"segments": segments.duplicate(true),
		"nn": _next_node,
		"ns": _next_seg,
	})
	if _past.size() > MAX_HISTORY:
		_past.pop_front()
	_future.clear()

func can_undo() -> bool:
	return not _past.is_empty()

func can_redo() -> bool:
	return not _future.is_empty()

func undo() -> bool:
	if _past.is_empty(): return false
	_future.push_back({"nodes": nodes.duplicate(true), "segments": segments.duplicate(true), "nn": _next_node, "ns": _next_seg})
	_restore(_past.pop_back())
	return true

func redo() -> bool:
	if _future.is_empty(): return false
	_past.push_back({"nodes": nodes.duplicate(true), "segments": segments.duplicate(true), "nn": _next_node, "ns": _next_seg})
	_restore(_future.pop_back())
	return true

func _restore(snap: Dictionary):
	nodes = snap.nodes.duplicate(true)
	segments = snap.segments.duplicate(true)
	_next_node = int(snap.nn)
	_next_seg = int(snap.ns)
	_cache.clear()
	mark_all_dirty()

func mark_all_dirty():
	dirty_nodes.clear()
	dirty_segs.clear()
	for id in nodes: dirty_nodes[id] = true
	for id in segments: dirty_segs[id] = true

func _mark_node_dirty(nid: String):
	dirty_nodes[nid] = true
	for sid in segments:
		var s: Dictionary = segments[sid]
		if s.a == nid or s.b == nid:
			dirty_segs[sid] = true
			_cache.erase(sid)
			dirty_nodes[s.a] = true
			dirty_nodes[s.b] = true

func add_node(pos: Vector3) -> String:
	var id := "N%d" % _next_node
	_next_node += 1
	nodes[id] = {"id": id, "pos": pos, "mode": "elevated" if pos.y > 1.5 else "ground"}
	dirty_nodes[id] = true
	return id

func add_segment(a_id: String, b_id: String, ctrl_a: Vector3, ctrl_b: Vector3,
		lanes_fwd := 2, lanes_back := 0, lane_w := LANE_WIDTH, kind := "road") -> String:
	if not nodes.has(a_id) or not nodes.has(b_id) or a_id == b_id:
		return ""
	var id := "S%d" % _next_seg
	_next_seg += 1
	segments[id] = {
		"id": id,
		"a": a_id,
		"b": b_id,
		"ctrl_a": ctrl_a,
		"ctrl_b": ctrl_b,
		"lanes_fwd": maxi(0, lanes_fwd),
		"lanes_back": maxi(0, lanes_back),
		"lane_w": lane_w,
		"kind": kind,
	}
	_cache.erase(id)
	dirty_segs[id] = true
	dirty_nodes[a_id] = true
	dirty_nodes[b_id] = true
	return id

static func seg_width(s: Dictionary) -> float:
	var total_lanes: int = maxi(1, int(s.lanes_fwd) + int(s.lanes_back))
	var median := 0.8 if (int(s.lanes_fwd) > 0 and int(s.lanes_back) > 0) else 0.0
	return float(total_lanes) * float(s.lane_w) + median + SHOULDER * 2.0

func seg_count_at(nid: String) -> int:
	var c := 0
	for sid in segments:
		var s: Dictionary = segments[sid]
		if s.a == nid or s.b == nid: c += 1
	return c

func connected_segs(nid: String) -> Array:
	var out: Array = []
	for sid in segments:
		var s: Dictionary = segments[sid]
		if s.a == nid or s.b == nid: out.append(sid)
	return out

func remove_segment(sid: String, cleanup_orphans := true):
	if not segments.has(sid): return
	var s: Dictionary = segments[sid]
	var na: String = s.a
	var nb: String = s.b
	segments.erase(sid)
	_cache.erase(sid)
	dirty_segs[sid] = true
	dirty_nodes[na] = true
	dirty_nodes[nb] = true
	if cleanup_orphans:
		if nodes.has(na) and seg_count_at(na) == 0:
			nodes.erase(na)
			dirty_nodes[na] = true
		if nodes.has(nb) and seg_count_at(nb) == 0:
			nodes.erase(nb)
			dirty_nodes[nb] = true

func remove_node(nid: String):
	if not nodes.has(nid): return
	for sid in connected_segs(nid):
		remove_segment(sid, false)
	nodes.erase(nid)
	dirty_nodes[nid] = true
	# Remove any orphaned neighbors
	var to_drop: Array = []
	for id in nodes:
		if seg_count_at(id) == 0:
			to_drop.append(id)
	for id in to_drop:
		nodes.erase(id)
		dirty_nodes[id] = true

func move_node(nid: String, pos: Vector3):
	if not nodes.has(nid): return
	var n: Dictionary = nodes[nid]
	var delta: Vector3 = pos - n.pos
	n.pos = pos
	n.mode = "elevated" if pos.y > 1.5 else "ground"
	# Preserve horizontal straightness when a straight segment's endpoint moves
	for sid in connected_segs(nid):
		var s: Dictionary = segments[sid]
		var pa: Vector3 = nodes[s.a].pos
		var pb: Vector3 = nodes[s.b].pos
		if _is_nearly_straight(s, pa, pb):
			var span: Vector3 = pb - pa
			s.ctrl_a = span * (1.0 / 3.0)
			s.ctrl_b = -span * (1.0 / 3.0)
		elif absf(delta.y) > 0.001:
			# Scale vertical handles smoothly when raising/lowering an existing ramp
			s.ctrl_a.y = (pb.y - pa.y) * (1.0 / 3.0)
			s.ctrl_b.y = -(pb.y - pa.y) * (1.0 / 3.0)
	_mark_node_dirty(nid)

static func _is_nearly_straight(s: Dictionary, pa: Vector3, pb: Vector3) -> bool:
	var ab2 := Vector2(pb.x - pa.x, pb.z - pa.z)
	if ab2.length() < 0.5: return true
	var d := ab2.normalized()
	var ca2 := Vector2(s.ctrl_a.x, s.ctrl_a.z)
	var cb2 := Vector2(s.ctrl_b.x, s.ctrl_b.z)
	if ca2.length() < 0.1 or cb2.length() < 0.1: return true
	return ca2.normalized().dot(d) > 0.999 and cb2.normalized().dot(-d) > 0.999

func flip_segment(sid: String):
	if not segments.has(sid): return
	var s: Dictionary = segments[sid]
	var tmp_id: String = s.a
	s.a = s.b
	s.b = tmp_id
	var tmp_c: Vector3 = s.ctrl_a
	s.ctrl_a = s.ctrl_b
	s.ctrl_b = tmp_c
	var tmp_l: int = s.lanes_fwd
	s.lanes_fwd = s.lanes_back
	s.lanes_back = tmp_l
	_cache.erase(sid)
	dirty_segs[sid] = true
	dirty_nodes[s.a] = true
	dirty_nodes[s.b] = true

func upgrade_segment(sid: String, lanes_fwd: int, lanes_back: int):
	if not segments.has(sid): return
	var s: Dictionary = segments[sid]
	s.lanes_fwd = maxi(0, lanes_fwd)
	s.lanes_back = maxi(0, lanes_back)
	if s.lanes_fwd + s.lanes_back == 0:
		s.lanes_fwd = 1
	_cache.erase(sid)
	dirty_segs[sid] = true
	dirty_nodes[s.a] = true
	dirty_nodes[s.b] = true

# =========================================================================
# Exact Cubic Bezier & Arc Math
# =========================================================================
static func bezier_point(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	return u*u*u*p0 + 3.0*u*u*t*p1 + 3.0*u*t*t*p2 + t*t*t*p3

static func bezier_tangent(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, t: float) -> Vector3:
	var u := 1.0 - t
	var v := 3.0*u*u*(p1 - p0) + 6.0*u*t*(p2 - p1) + 3.0*t*t*(p3 - p2)
	return v.normalized() if v.length_squared() > 1e-8 else (p3 - p0).normalized()

static func straight_handles(p0: Vector3, p3: Vector3) -> Dictionary:
	var d: Vector3 = p3 - p0
	return {"ctrl_a": d * (1.0 / 3.0), "ctrl_b": -d * (1.0 / 3.0)}

## Exact cubic Bezier approximation for a circular arc of radius R and turn angle (radians).
## For 90 deg, k = 4/3 * tan(pi/8) = 0.55228475 => radial error < 0.027%!
static func arc_handles(dir_start: Vector2, radius: float, turn_rad: float) -> Dictionary:
	var ds := dir_start.normalized()
	var de := ds.rotated(turn_rad)
	var k := (4.0 / 3.0) * tan(absf(turn_rad) * 0.25) * radius
	var right_s := Vector2(-ds.y, ds.x)
	var right_e := Vector2(-de.y, de.x)
	var sgn := 1.0 if turn_rad >= 0.0 else -1.0
	var delta2 := (right_s - right_e) * (sgn * radius)
	return {
		"delta": Vector3(delta2.x, 0.0, delta2.y),
		"ctrl_a": Vector3(ds.x * k, 0.0, ds.y * k),
		"ctrl_b": Vector3(-de.x * k, 0.0, -de.y * k),
		"end_dir": de,
		"length": absf(turn_rad) * radius,
	}

## Build a symmetric 3-point tangent corner (like Cities: Skylines Curve tool).
## Returns {p0, p3, ctrl_a, ctrl_b, radius, turn_deg} using exact circular fillet if possible!
static func corner_curve(p0: Vector3, p1: Vector3, p2: Vector3) -> Dictionary:
	var d1 := Vector2(p1.x - p0.x, p1.z - p0.z)
	var d2 := Vector2(p2.x - p1.x, p2.z - p1.z)
	var l1 := d1.length()
	var l2 := d2.length()
	if l1 < 0.5 or l2 < 0.5:
		var sh := straight_handles(p0, p2)
		return {"p0": p0, "p3": p2, "ctrl_a": sh.ctrl_a, "ctrl_b": sh.ctrl_b, "radius": 0.0, "turn_deg": 0.0}
	var u1 := d1 / l1
	var u2 := d2 / l2
	var turn := u1.angle_to(u2)
	var abs_t := absf(turn)
	if abs_t < 0.03:
		var sh := straight_handles(p0, p2)
		return {"p0": p0, "p3": p2, "ctrl_a": sh.ctrl_a, "ctrl_b": sh.ctrl_b, "radius": 0.0, "turn_deg": 0.0}
	# Use true circular Bezier handle ratio (4/3 * tan(theta/4)) when legs are equal,
	# or smooth Hermite blend proportional to each leg for asymmetric CS curves!
	var leg_min := minf(l1, l2)
	var r := leg_min / maxf(0.01, tan(clampf(abs_t, 0.03, PI - 0.1) * 0.5))
	var k_ratio := clampf((4.0 / 3.0) * tan(clampf(abs_t, 0.03, PI - 0.1) * 0.25) / maxf(0.01, tan(clampf(abs_t, 0.03, PI - 0.1) * 0.5)), 0.35, 0.85)
	var dy := p2.y - p0.y
	return {
		"p0": p0,
		"p3": p2,
		"ctrl_a": Vector3(u1.x * l1 * k_ratio, dy * (1.0 / 3.0), u1.y * l1 * k_ratio),
		"ctrl_b": Vector3(-u2.x * l2 * k_ratio, -dy * (1.0 / 3.0), -u2.y * l2 * k_ratio),
		"radius": r,
		"turn_deg": rad_to_deg(turn),
	}

static func sample_curve(p0: Vector3, ctrl_a: Vector3, ctrl_b: Vector3, p3: Vector3, step := 2.5) -> Dictionary:
	var p1 := p0 + ctrl_a
	var p2 := p3 + ctrl_b
	var approx_len := p0.distance_to(p1) + p1.distance_to(p2) + p2.distance_to(p3)
	var n := clampi(ceili(approx_len / step), 4, 96)
	var pts := PackedVector3Array()
	var tans := PackedVector3Array()
	var lens := PackedFloat32Array([0.0])
	var total := 0.0
	var max_grade := 0.0
	for i in range(n + 1):
		var t := float(i) / float(n)
		var pt := bezier_point(p0, p1, p2, p3, t)
		var tn := bezier_tangent(p0, p1, p2, p3, t)
		pts.append(pt)
		tans.append(tn)
		if i > 0:
			var seg := pts[i - 1].distance_to(pt)
			total += seg
			lens.append(total)
			var h := Vector2(pt.x - pts[i - 1].x, pt.z - pts[i - 1].z).length()
			if h > 0.1:
				max_grade = maxf(max_grade, absf(pt.y - pts[i - 1].y) / h * 100.0)
	return {"pts": pts, "tans": tans, "lens": lens, "length": total, "max_grade": max_grade}

func get_sample(sid: String) -> Dictionary:
	if _cache.has(sid): return _cache[sid]
	if not segments.has(sid): return {}
	var s: Dictionary = segments[sid]
	var p0: Vector3 = nodes[s.a].pos
	var p3: Vector3 = nodes[s.b].pos
	var smp := sample_curve(p0, s.ctrl_a, s.ctrl_b, p3, 2.5)
	_cache[sid] = smp
	return smp

# =========================================================================
# Exact de Casteljau Subdivision (Automatic T-junction & Crossing Split!)
# =========================================================================
func split_segment(sid: String, t: float) -> String:
	if not segments.has(sid): return ""
	t = clampf(t, 0.04, 0.96)
	var s: Dictionary = segments[sid]
	var a_id: String = s.a
	var b_id: String = s.b
	var p0: Vector3 = nodes[a_id].pos
	var p1: Vector3 = p0 + s.ctrl_a
	var p3: Vector3 = nodes[b_id].pos
	var p2: Vector3 = p3 + s.ctrl_b
	# Exact de Casteljau split preserves curve position AND tangent identically!
	var q0 := p0.lerp(p1, t)
	var q1 := p1.lerp(p2, t)
	var q2 := p2.lerp(p3, t)
	var r0 := q0.lerp(q1, t)
	var r1 := q1.lerp(q2, t)
	var mid := r0.lerp(r1, t)
	var lf: int = s.lanes_fwd
	var lb: int = s.lanes_back
	var lw: float = s.lane_w
	var kind: String = s.kind
	remove_segment(sid, false)
	var m_id := add_node(mid)
	add_segment(a_id, m_id, q0 - p0, r0 - mid, lf, lb, lw, kind)
	add_segment(m_id, b_id, r1 - mid, q2 - p3, lf, lb, lw, kind)
	return m_id

# =========================================================================
# High-Level Queries: Picking, Node Snap, Segment Snap, Tangent Lookup
# =========================================================================
func find_nearest_node(pos: Vector3, max_dist := 6.0, ignore := {}) -> String:
	var best := ""
	var best_d := max_dist
	for id in nodes:
		if ignore.has(id): continue
		var np: Vector3 = nodes[id].pos
		var d2 := Vector2(np.x - pos.x, np.z - pos.z).length()
		if d2 <= best_d:
			best_d = d2
			best = id
	return best

func find_nearest_segment(pos: Vector3, max_dist := 6.0, y_tol := 6.0, ignore := {}) -> Dictionary:
	var best := {}
	var best_d := max_dist
	for sid in segments:
		if ignore.has(sid): continue
		var smp := get_sample(sid)
		var pts: PackedVector3Array = smp.pts
		var n := pts.size()
		if n < 2: continue
		for i in range(n - 1):
			var a := pts[i]
			var b := pts[i + 1]
			var a2 := Vector2(a.x, a.z)
			var b2 := Vector2(b.x, b.z)
			var p2 := Vector2(pos.x, pos.z)
			var q2 := Geometry2D.get_closest_point_to_segment(p2, a2, b2)
			var d := p2.distance_to(q2)
			if d < best_d:
				var seg_len := maxf(0.001, a2.distance_to(b2))
				var u := clampf(a2.distance_to(q2) / seg_len, 0.0, 1.0)
				var q3 := a.lerp(b, u)
				if absf(q3.y - pos.y) <= y_tol:
					best_d = d
					var t := (float(i) + u) / float(n - 1)
					var s: Dictionary = segments[sid]
					var p0: Vector3 = nodes[s.a].pos
					var p3: Vector3 = nodes[s.b].pos
					var tn := bezier_tangent(p0, p0 + s.ctrl_a, p3 + s.ctrl_b, p3, t)
					best = {"id": sid, "t": t, "pos": q3, "tangent": tn, "dist": d}
	return best

func node_tangent(nid: String) -> Vector2:
	var segs := connected_segs(nid)
	if segs.is_empty(): return Vector2.ZERO
	var s: Dictionary = segments[segs[0]]
	var raw: Vector3 = s.ctrl_a if s.a == nid else s.ctrl_b
	var d := Vector2(raw.x, raw.z)
	if d.length() < 0.01:
		var other: Vector3 = nodes[s.b if s.a == nid else s.a].pos
		d = Vector2(other.x - nodes[nid].pos.x, other.z - nodes[nid].pos.z)
	return d.normalized() if d.length() > 0.01 else Vector2.ZERO

# =========================================================================
# High-Level Commit Operations (with Auto-Split & Overpass Awareness!)
# =========================================================================
func _ensure_endpoint(p: Vector3, snap_info: Dictionary) -> String:
	var kind: String = snap_info.get("kind", "")
	if kind == "node" and nodes.has(snap_info.get("id", "")):
		return snap_info.id
	if kind == "seg" and segments.has(snap_info.get("id", "")):
		var t: float = clampf(float(snap_info.t), 0.0, 1.0)
		var s: Dictionary = segments[snap_info.id]
		if t < 0.04: return s.a
		if t > 0.96: return s.b
		return split_segment(snap_info.id, t)
	return add_node(p)

func _auto_split_crossings(new_sid: String):
	# Find same-level XZ intersections with existing segments; leave vertical overpasses untouched!
	if not segments.has(new_sid): return
	var hits: Array = []
	var s_new := get_sample(new_sid)
	var np: PackedVector3Array = s_new.pts
	var n_len := np.size()
	for oid in segments.keys():
		if oid == new_sid: continue
		var ns: Dictionary = segments[new_sid]
		var os: Dictionary = segments[oid]
		if os.a == ns.a or os.a == ns.b or os.b == ns.a or os.b == ns.b:
			continue
		var s_old := get_sample(oid)
		var op: PackedVector3Array = s_old.pts
		var o_len := op.size()
		var found := false
		for i in range(n_len - 1):
			var a1 := Vector2(np[i].x, np[i].z)
			var a2 := Vector2(np[i + 1].x, np[i + 1].z)
			for j in range(o_len - 1):
				var b1 := Vector2(op[j].x, op[j].z)
				var b2 := Vector2(op[j + 1].x, op[j + 1].z)
				var ix = Geometry2D.segment_intersects_segment(a1, a2, b1, b2)
				if ix != null:
					var ua := clampf(a1.distance_to(ix) / maxf(0.001, a1.distance_to(a2)), 0.0, 1.0)
					var ub := clampf(b1.distance_to(ix) / maxf(0.001, b1.distance_to(b2)), 0.0, 1.0)
					var ya := lerpf(np[i].y, np[i + 1].y, ua)
					var yb := lerpf(op[j].y, op[j + 1].y, ub)
					if absf(ya - yb) < CROSS_Y_TOL:
						var ta := (float(i) + ua) / float(n_len - 1)
						var tb := (float(j) + ub) / float(o_len - 1)
						if ta > 0.04 and ta < 0.96 and tb > 0.04 and tb < 0.96:
							hits.append({"oid": oid, "ta": ta, "tb": tb})
							found = true
							break
			if found: break
	# Sort by descending t on new segment so splits remain valid
	hits.sort_custom(func(x, y): return x.ta > y.ta)
	var cur_sid := new_sid
	for h in hits:
		if not segments.has(cur_sid) or not segments.has(h.oid): continue
		var m_new := split_segment(cur_sid, h.ta)
		if m_new == "": continue
		var m_old := split_segment(h.oid, h.tb)
		if m_old == "": continue
		# Merge m_old into m_new so both roads share a single 4-way intersection Node!
		for esid in connected_segs(m_old):
			var es: Dictionary = segments[esid]
			if es.a == m_old: es.a = m_new
			if es.b == m_old: es.b = m_new
			_cache.erase(esid)
			dirty_segs[esid] = true
		nodes.erase(m_old)
		dirty_nodes[m_old] = true
		dirty_nodes[m_new] = true
		# Continue splitting the first half (a..m_new)
		for cs in connected_segs(m_new):
			var cseg: Dictionary = segments[cs]
			if cseg.a != m_new and cseg.b == m_new and cs != h.oid:
				cur_sid = cs
				break

func build_segment(p0: Vector3, p3: Vector3, ctrl_a: Vector3, ctrl_b: Vector3,
		snap_a: Dictionary, snap_b: Dictionary,
		lanes_fwd: int, lanes_back: int, anarchy := false) -> Dictionary:
	checkpoint()
	var a_id := _ensure_endpoint(p0, snap_a)
	var b_id := _ensure_endpoint(p3, snap_b)
	if a_id == b_id:
		undo()
		return {"ok": false, "msg": "起终点重合"}
	var sid := add_segment(a_id, b_id, ctrl_a, ctrl_b, lanes_fwd, lanes_back)
	if not anarchy:
		_auto_split_crossings(sid)
	return {"ok": true, "id": sid, "a": a_id, "b": b_id}

## Build a perfect 4-node, 4-segment closed 360° roundabout using exact k=0.55228475!
func build_ring(center: Vector3, radius: float, lanes: int, oneway := true) -> Dictionary:
	radius = clampf(radius, 8.0, 1000.0)
	checkpoint()
	var k := (4.0 / 3.0) * tan(PI * 0.125) * radius
	var pts := [
		center + Vector3(radius, 0, 0),
		center + Vector3(0, 0, radius),
		center + Vector3(-radius, 0, 0),
		center + Vector3(0, 0, -radius),
	]
	var dirs := [
		Vector3(0, 0, 1),
		Vector3(-1, 0, 0),
		Vector3(0, 0, -1),
		Vector3(1, 0, 0),
	]
	var nids: Array = []
	for p in pts:
		nids.append(add_node(p))
	var sids: Array = []
	var lf := maxi(1, lanes)
	var lb := 0 if oneway else maxi(1, lanes)
	for i in 4:
		var j := (i + 1) % 4
		sids.append(add_segment(nids[i], nids[j], dirs[i] * k, -dirs[j] * k, lf, lb, LANE_WIDTH, "ring"))
	return {"ok": true, "nodes": nids, "segments": sids}

## Smooth elevation linearly by arc length along a connected chain between two nodes.
func smooth_slope(start_nid: String, end_nid: String) -> bool:
	if not nodes.has(start_nid) or not nodes.has(end_nid) or start_nid == end_nid:
		return false
	# BFS shortest path by segment count
	var queue := [start_nid]
	var prev := {start_nid: ""}
	while not queue.is_empty():
		var cur: String = queue.pop_front()
		if cur == end_nid: break
		for sid in connected_segs(cur):
			var s: Dictionary = segments[sid]
			var nxt: String = s.b if s.a == cur else s.a
			if not prev.has(nxt):
				prev[nxt] = cur
				queue.append(nxt)
	if not prev.has(end_nid): return false
	var chain: Array = []
	var c := end_nid
	while c != "":
		chain.push_front(c)
		c = prev[c]
	if chain.size() < 3: return false
	checkpoint()
	var dists := [0.0]
	for i in range(1, chain.size()):
		var p_prev: Vector3 = nodes[chain[i - 1]].pos
		var p_cur: Vector3 = nodes[chain[i]].pos
		dists.append(dists[-1] + Vector2(p_cur.x - p_prev.x, p_cur.z - p_prev.z).length())
	var total: float = maxf(0.001, dists[-1])
	var y0: float = nodes[chain[0]].pos.y
	var y1: float = nodes[chain[-1]].pos.y
	for i in range(1, chain.size() - 1):
		var nid: String = chain[i]
		var ny := lerpf(y0, y1, dists[i] / total)
		var p: Vector3 = nodes[nid].pos
		move_node(nid, Vector3(p.x, ny, p.z))
	return true
