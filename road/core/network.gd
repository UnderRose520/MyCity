extends RefCounted
## 路网容器：节点、路段、事务撤销、失效传播、空间索引、存档。
## 见 docs/road/02、docs/road/01“数据流”“失效传播”。

const NetNode = preload("res://road/core/net_node.gd")
const NetSegment = preload("res://road/core/net_segment.gd")
const Lut = preload("res://road/core/lut.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Catalog = preload("res://road/core/catalog.gd")
const Profile = preload("res://road/core/profile.gd")
const SpatialGrid = preload("res://road/core/spatial_grid.gd")
const Junction = preload("res://road/core/junction.gd")
const Tuning = preload("res://road/core/tuning.gd")

const FORMAT := "interchange-road-net"
const VERSION := 1

## 提交、撤销、重做、加载后发出，已包含失效传播。
signal changed(dirty_nodes: PackedInt32Array, dirty_segments: PackedInt32Array)
signal history_changed

var nodes: Dictionary = {}      # int -> NetNode
var segments: Dictionary = {}   # int -> NetSegment
var next_id := 1

var _seg_grid := SpatialGrid.new(32.0)
var _node_grid := SpatialGrid.new(32.0)
var _grid_dirty_s: Dictionary = {}
var _grid_dirty_n: Dictionary = {}
var _luts: Dictionary = {}
var _shapes: Dictionary = {}

var _open := false
var _trial := false
var _label := ""
var _before_n: Dictionary = {}
var _before_s: Dictionary = {}
var _before_next := 1
var _past: Array = []
var _future: Array = []


# ---------------------------------------------------------------- 事务

func begin(label: String, trial := false) -> void:
	assert(not _open, "transaction already open: " + _label)
	_open = true
	_trial = trial
	_label = label
	_before_n = {}
	_before_s = {}
	_before_next = next_id


func is_open() -> bool:
	return _open


## 提交。没有实际改动时返回 false，不入历史。
func commit() -> bool:
	assert(_open and not _trial, "commit without open non-trial transaction")
	_cleanup_orphans()
	var change := _make_change()
	_open = false
	_before_n = {}
	_before_s = {}
	if change.is_empty():
		return false
	_past.push_back(change)
	while _past.size() > Tuning.HISTORY_LIMIT and _group_start != 0:
		_past.pop_front()
		if _group_start > 0:
			_group_start -= 1
	_future.clear()
	_emit(change)
	history_changed.emit()
	return true


func rollback() -> void:
	assert(_open, "rollback without transaction")
	var change := {"n": {}, "s": {}}
	for id in _before_n:
		change.n[id] = [_before_n[id], null]
	for id in _before_s:
		change.s[id] = [_before_s[id], null]
	_restore(change, 0)
	next_id = _before_next
	_open = false
	_before_n = {}
	_before_s = {}


## 试算事务中已改动的实体（供幽灵预览使用）。返回 [节点 id 数组, 路段 id 数组]，已做失效传播。
func trial_dirty() -> Array:
	var change := {"n": {}, "s": {}}
	for id in _before_n:
		change.n[id] = [_before_n[id], nodes[id] if nodes.has(id) else null]
	for id in _before_s:
		change.s[id] = [_before_s[id], segments[id] if segments.has(id) else null]
	return _propagate(change)


func can_undo() -> bool:
	return not _past.is_empty() and not _open


## 历史分组：拖动类操作（拖动拆除、拖动升级）逐步提交以便实时显示，
## 结束时合并为一个撤销步骤。见 04 §4、§5。
var _group_start := -1


func begin_group() -> void:
	_group_start = _past.size()


func end_group(label: String) -> void:
	if _group_start < 0:
		return
	var start := _group_start
	_group_start = -1
	if start >= _past.size():
		return
	if _past.size() - start < 2:
		while _past.size() > Tuning.HISTORY_LIMIT:
			_past.pop_front()
		return
	var merged := {"label": label, "n": {}, "s": {}, "next": [_past[start].next[0], _past[-1].next[1]]}
	for i in range(start, _past.size()):
		var c: Dictionary = _past[i]
		for key in ["n", "s"]:
			for id in c[key]:
				if merged[key].has(id):
					merged[key][id][1] = c[key][id][1]
				else:
					merged[key][id] = [c[key][id][0], c[key][id][1]]
	for key in ["n", "s"]:
		var d: Dictionary = merged[key]
		for id in d.keys():
			var pair: Array = d[id]
			if pair[0] == null and pair[1] == null:
				d.erase(id)
			elif pair[0] != null and pair[1] != null and pair[0].to_data() == pair[1].to_data():
				if key == "s" or pair[0].segments == pair[1].segments:
					d.erase(id)
	_past.resize(start)
	if not merged.n.is_empty() or not merged.s.is_empty():
		_past.push_back(merged)
	else:
		next_id = merged.next[0]
	while _past.size() > Tuning.HISTORY_LIMIT:
		_past.pop_front()
	history_changed.emit()


func can_redo() -> bool:
	return not _future.is_empty() and not _open


func undo_label() -> String:
	return _past[-1].label if not _past.is_empty() else ""


func undo() -> bool:
	if not can_undo():
		return false
	_group_start = -1
	var change: Dictionary = _past.pop_back()
	_restore(change, 0)
	next_id = change.next[0]
	_future.push_back(change)
	_emit(change)
	history_changed.emit()
	return true


func redo() -> bool:
	if not can_redo():
		return false
	_group_start = -1
	var change: Dictionary = _future.pop_back()
	_restore(change, 1)
	next_id = change.next[1]
	_past.push_back(change)
	_emit(change)
	history_changed.emit()
	return true


func _touch_n(id: int) -> void:
	assert(_open, "mutation outside transaction")
	if not _before_n.has(id):
		_before_n[id] = nodes[id].clone() if nodes.has(id) else null


func _touch_s(id: int) -> void:
	assert(_open, "mutation outside transaction")
	if not _before_s.has(id):
		_before_s[id] = segments[id].clone() if segments.has(id) else null


func _cleanup_orphans() -> void:
	for id in _before_n.keys():
		if nodes.has(id) and nodes[id].segments.is_empty():
			_shapes.erase(id)
			nodes.erase(id)
			_grid_dirty_n[id] = true


func _make_change() -> Dictionary:
	var n := {}
	var s := {}
	var any := false
	for id in _before_n:
		var before = _before_n[id]
		var after = nodes[id].clone() if nodes.has(id) else null
		if before == null and after == null:
			continue
		if before != null and after != null and before.to_data() == after.to_data() and before.segments == after.segments:
			continue
		n[id] = [before, after]
		any = true
	for id in _before_s:
		var before = _before_s[id]
		var after = segments[id].clone() if segments.has(id) else null
		if before == null and after == null:
			continue
		if before != null and after != null and before.to_data() == after.to_data():
			continue
		s[id] = [before, after]
		any = true
	if not any:
		return {}
	return {"label": _label, "n": n, "s": s, "next": [_before_next, next_id]}


## 把 change 中每个实体写回第 index 个快照（0 = 之前，1 = 之后）。
func _restore(change: Dictionary, index: int) -> void:
	var affected := {}
	for id in change.s:
		var pair: Array = change.s[id]
		for snap in pair:
			if snap != null:
				affected[snap.a] = true
				affected[snap.b] = true
		var target = pair[index]
		if target == null:
			segments.erase(id)
		else:
			segments[id] = target.clone()
		_luts.erase(id)
		_grid_dirty_s[id] = true
	for id in change.n:
		var target = change.n[id][index]
		if target == null:
			nodes.erase(id)
		else:
			nodes[id] = target.clone()
		affected[id] = true
		_grid_dirty_n[id] = true
	for id in affected:
		_shapes.erase(id)
		if nodes.has(id):
			for sid in nodes[id].segments:
				_luts.erase(sid)
				_grid_dirty_s[sid] = true
				var other: int = segments[sid].other(id) if segments.has(sid) else 0
				_shapes.erase(other)


func _propagate(change: Dictionary) -> Array:
	var dn := {}
	var ds := {}
	for id in change.n:
		dn[id] = true
	for id in change.s:
		ds[id] = true
		for snap in change.s[id]:
			if snap != null:
				dn[snap.a] = true
				dn[snap.b] = true
	for id in dn.keys():
		if nodes.has(id):
			for sid in nodes[id].segments:
				ds[sid] = true
	return [PackedInt32Array(dn.keys()), PackedInt32Array(ds.keys())]


func _emit(change: Dictionary) -> void:
	var dirty := _propagate(change)
	changed.emit(dirty[0], dirty[1])


# ---------------------------------------------------------------- 修改

func add_node(pos: Vector3) -> int:
	var id := next_id
	next_id += 1
	_touch_n(id)
	var n := NetNode.new()
	n.id = id
	n.pos = pos
	nodes[id] = n
	_grid_dirty_n[id] = true
	return id


## 移动节点。keep_straight 时，原本是直线的相连路段保持直线。
func move_node(id: int, pos: Vector3, keep_straight := true) -> void:
	var n: NetNode = nodes[id]
	_touch_n(id)
	var straight := {}
	for sid in n.segments:
		_touch_s(sid)
		straight[sid] = keep_straight and is_straight(sid)
	_invalidate_node(id)
	n.pos = pos
	for sid in n.segments:
		if straight[sid]:
			var s: NetSegment = segments[sid]
			var span: Vector3 = nodes[s.b].pos - nodes[s.a].pos
			s.ha = span / 3.0
			s.hb = -span / 3.0
		_grid_dirty_s[sid] = true
	_invalidate_node(id)
	_grid_dirty_n[id] = true


func remove_node(id: int) -> void:
	if not nodes.has(id):
		return
	for sid in nodes[id].segments.duplicate():
		remove_segment(sid)
	if nodes.has(id):
		_touch_n(id)
		_shapes.erase(id)
		nodes.erase(id)
		_grid_dirty_n[id] = true


## 新建路段。参数非法返回 0。
func add_segment(a: int, b: int, ha: Vector3, hb: Vector3, profile: StringName, mode: StringName = &"auto") -> int:
	if a == b or not nodes.has(a) or not nodes.has(b) or not Catalog.has(profile):
		return 0
	if not (ha.is_finite() and hb.is_finite()) or not NetSegment.MODES.has(mode):
		return 0
	var id := next_id
	next_id += 1
	_touch_s(id)
	_touch_n(a)
	_touch_n(b)
	var s := NetSegment.new()
	s.id = id
	s.a = a
	s.b = b
	s.ha = ha
	s.hb = hb
	s.profile = profile
	s.mode = mode
	segments[id] = s
	nodes[a].segments.append(id)
	nodes[b].segments.append(id)
	_invalidate_segment(id)
	_grid_dirty_s[id] = true
	return id


func add_straight(a: int, b: int, profile: StringName, mode: StringName = &"auto") -> int:
	var span: Vector3 = nodes[b].pos - nodes[a].pos
	return add_segment(a, b, span / 3.0, -span / 3.0, profile, mode)


func remove_segment(sid: int) -> void:
	if not segments.has(sid):
		return
	var s: NetSegment = segments[sid]
	_touch_s(sid)
	_touch_n(s.a)
	_touch_n(s.b)
	_invalidate_segment(sid)
	for nid in [s.a, s.b]:
		var list: PackedInt32Array = nodes[nid].segments
		var i := list.find(sid)
		if i >= 0:
			list.remove_at(i)
		nodes[nid].segments = list
	segments.erase(sid)
	_grid_dirty_s[sid] = true


func set_profile(sid: int, profile: StringName) -> bool:
	if not segments.has(sid) or not Catalog.has(profile) or segments[sid].profile == profile:
		return false
	_touch_s(sid)
	_invalidate_segment(sid)
	segments[sid].profile = profile
	_grid_dirty_s[sid] = true
	return true


func set_mode(sid: int, mode: StringName) -> bool:
	if not segments.has(sid) or not NetSegment.MODES.has(mode) or segments[sid].mode == mode:
		return false
	_touch_s(sid)
	_invalidate_segment(sid)
	segments[sid].mode = mode
	return true


func set_node_flags(nid: int, flags: int) -> bool:
	if not nodes.has(nid) or nodes[nid].flags == flags:
		return false
	_touch_n(nid)
	nodes[nid].flags = flags
	_invalidate_node(nid)
	return true


func set_node_override(nid: int, key: String, value: Variant) -> bool:
	if not nodes.has(nid):
		return false
	var cur: Dictionary = nodes[nid].overrides
	if value == null:
		if not cur.has(key):
			return false
		_touch_n(nid)
		nodes[nid].overrides.erase(key)
	else:
		if cur.has(key) and cur[key] == value:
			return false
		_touch_n(nid)
		nodes[nid].overrides[key] = value
	_invalidate_node(nid)
	return true


func set_handles(sid: int, ha: Vector3, hb: Vector3) -> void:
	_touch_s(sid)
	_invalidate_segment(sid)
	segments[sid].ha = ha
	segments[sid].hb = hb
	_invalidate_segment(sid)
	_grid_dirty_s[sid] = true


## 反转通行方向：交换 a、b 与控制柄，几何不变。
func reverse_segment(sid: int) -> void:
	var s: NetSegment = segments[sid]
	_touch_s(sid)
	_invalidate_segment(sid)
	var t := s.a
	s.a = s.b
	s.b = t
	var h := s.ha
	s.ha = s.hb
	s.hb = h
	_invalidate_segment(sid)


## 在参数 t 处拆分路段，形状不变。返回新节点 id；t 太靠近端点时返回最近端点。
func split_segment(sid: int, t: float) -> int:
	var s: NetSegment = segments[sid]
	var lut: Lut = lut(sid)
	var at := lut.s_at_t(t)
	if at < 0.05:
		return s.a
	if at > lut.length - 0.05:
		return s.b
	var parts := Bezier.split(lut.p0, lut.p1, lut.p2, lut.p3, t)
	var left: Array = parts[0]
	var right: Array = parts[1]
	var a := s.a
	var b := s.b
	var profile := s.profile
	var mode := s.mode
	remove_segment(sid)
	var m := add_node(left[3])
	add_segment(a, m, left[1] - left[0], left[2] - left[3], profile, mode)
	add_segment(m, b, right[1] - right[0], right[2] - right[3], profile, mode)
	return m


## 把 drop 节点的路段改接到 keep 节点，删除 drop。两端都落在 keep 的路段被删除。
func merge_nodes(keep: int, drop: int) -> void:
	if keep == drop or not nodes.has(keep) or not nodes.has(drop):
		return
	var kp: Vector3 = nodes[keep].pos
	var dp: Vector3 = nodes[drop].pos
	for sid in nodes[drop].segments.duplicate():
		var s: NetSegment = segments[sid]
		var a := keep if s.a == drop else s.a
		var b := keep if s.b == drop else s.b
		var ha := s.ha
		var hb := s.hb
		var profile := s.profile
		var mode := s.mode
		remove_segment(sid)
		if a != b:
			# 端点平移时保持控制点的世界位置不变，曲线只在端点附近微调。
			if s.a == drop:
				ha += dp - kp
			if s.b == drop:
				hb += dp - kp
			add_segment(a, b, ha, hb, profile, mode)
	if nodes.has(drop):
		_touch_n(drop)
		_shapes.erase(drop)
		nodes.erase(drop)
		_grid_dirty_n[drop] = true


func _invalidate_segment(sid: int) -> void:
	_luts.erase(sid)
	if segments.has(sid):
		var s: NetSegment = segments[sid]
		_shapes.erase(s.a)
		_shapes.erase(s.b)


func _invalidate_node(nid: int) -> void:
	_shapes.erase(nid)
	for sid in nodes[nid].segments:
		_luts.erase(sid)
		_shapes.erase(segments[sid].other(nid))


# ---------------------------------------------------------------- 查询

func profile_of(sid: int) -> Profile:
	return Catalog.get_profile(segments[sid].profile)


func lut(sid: int) -> Lut:
	var l = _luts.get(sid)
	if l == null:
		var s: NetSegment = segments[sid]
		var p0: Vector3 = nodes[s.a].pos
		var p3: Vector3 = nodes[s.b].pos
		l = Lut.new(p0, p0 + s.ha, p3 + s.hb, p3, Tuning.SAMPLE_STEP)
		_luts[sid] = l
	return l


func shape(nid: int) -> Junction.Shape:
	var sh = _shapes.get(nid)
	if sh == null:
		sh = Junction.compute(self, nid)
		_shapes[nid] = sh
	return sh


## 路段在节点 nid 一端的裁切距离（米）。
func trim(sid: int, nid: int) -> float:
	return shape(nid).trim_of(sid)


## 在节点处、指向路段内部的水平单位切向。
func end_dir(sid: int, nid: int) -> Vector3:
	var l := lut(sid)
	return l.tangent_t(0.0) if segments[sid].a == nid else -l.tangent_t(1.0)


func is_straight(sid: int) -> bool:
	var s: NetSegment = segments[sid]
	var span: Vector3 = nodes[s.b].pos - nodes[s.a].pos
	var tol := maxf(0.01, span.length() * 0.002)
	return s.ha.distance_to(span / 3.0) < tol and s.hb.distance_to(-span / 3.0) < tol


func _flush_grid() -> void:
	for sid in _grid_dirty_s:
		if segments.has(sid):
			var hw := profile_of(sid).half_width() + 1.0
			_seg_grid.insert(sid, lut(sid).aabb().grow(hw))
		else:
			_seg_grid.remove(sid)
	_grid_dirty_s.clear()
	for nid in _grid_dirty_n:
		if nodes.has(nid):
			var p: Vector3 = nodes[nid].pos
			_node_grid.insert(nid, Rect2(Vector2(p.x, p.z), Vector2.ZERO))
		else:
			_node_grid.remove(nid)
	_grid_dirty_n.clear()


## 水平距离 ≤ radius 的节点，按距离升序。
func nodes_near(p: Vector3, radius: float) -> PackedInt32Array:
	_flush_grid()
	var q := Vector2(p.x, p.z)
	var found := []
	for nid in _node_grid.query_point(q, radius):
		var np: Vector3 = nodes[nid].pos
		var d := q.distance_to(Vector2(np.x, np.z))
		if d <= radius:
			found.append([d, nid])
	found.sort_custom(func(x, y): return x[0] < y[0])
	var out := PackedInt32Array()
	for f in found:
		out.append(f[1])
	return out


## 包围盒（已按半宽扩大）与以 p 为中心、radius 为半径的方框相交的路段。
func segments_near(p: Vector3, radius: float) -> PackedInt32Array:
	_flush_grid()
	return _seg_grid.query_point(Vector2(p.x, p.z), radius)


func segments_in(box: Rect2) -> PackedInt32Array:
	_flush_grid()
	return _seg_grid.query(box)


func nodes_in(box: Rect2) -> PackedInt32Array:
	_flush_grid()
	return _node_grid.query(box)


# ---------------------------------------------------------------- 校验

## 不变量检查。见 02“不变量”。返回问题描述，空数组表示通过。
func check() -> Array:
	var out := []
	for sid in segments:
		var s: NetSegment = segments[sid]
		if s.id != sid:
			out.append("segment %d id mismatch" % sid)
		if s.a == s.b:
			out.append("segment %d is a loop" % sid)
		if not nodes.has(s.a) or not nodes.has(s.b):
			out.append("segment %d dangling" % sid)
			continue
		if nodes[s.a].segments.count(sid) != 1 or nodes[s.b].segments.count(sid) != 1:
			out.append("segment %d adjacency" % sid)
		if not (s.ha.is_finite() and s.hb.is_finite()):
			out.append("segment %d handles not finite" % sid)
		if not Catalog.has(s.profile):
			out.append("segment %d unknown profile" % sid)
		if sid >= next_id:
			out.append("segment %d id >= next_id" % sid)
	for nid in nodes:
		var n: NetNode = nodes[nid]
		if n.id != nid:
			out.append("node %d id mismatch" % nid)
		if n.segments.is_empty() and not _open:
			out.append("node %d orphan" % nid)
		if not n.pos.is_finite() or absf(n.pos.x) > Tuning.MAX_COORD or absf(n.pos.z) > Tuning.MAX_COORD:
			out.append("node %d position" % nid)
		var seen := {}
		for sid in n.segments:
			if seen.has(sid):
				out.append("node %d duplicate adjacency" % nid)
			seen[sid] = true
			if not segments.has(sid) or (segments[sid].a != nid and segments[sid].b != nid):
				out.append("node %d stale adjacency %d" % [nid, sid])
		if nid >= next_id:
			out.append("node %d id >= next_id" % nid)
	return out


# ---------------------------------------------------------------- 存档

func to_json() -> String:
	var ns := []
	var ids := nodes.keys()
	ids.sort()
	for id in ids:
		ns.append(nodes[id].to_data())
	var ss := []
	ids = segments.keys()
	ids.sort()
	for id in ids:
		ss.append(segments[id].to_data())
	var data := {"format": FORMAT, "version": VERSION, "next_id": next_id, "nodes": ns, "segments": ss}
	return JSON.stringify(data, "\t", true, true)


static func _vec(v) -> Vector3:
	if not v is Array or v.size() != 3:
		return Vector3(NAN, NAN, NAN)
	for x in v:
		if not (x is float or x is int):
			return Vector3(NAN, NAN, NAN)
	return Vector3(v[0], v[1], v[2])


## 加载存档。成功返回空字符串；失败返回错误码，当前路网不变。
func load_json(text: String) -> String:
	assert(not _open, "load during transaction")
	var json := JSON.new()
	if json.parse(text) != OK:
		return "parse"
	var parsed = json.data
	if not parsed is Dictionary:
		return "parse"
	if parsed.get("format") != FORMAT:
		return "format"
	if int(parsed.get("version", 0)) != VERSION:
		return "version"
	if not parsed.get("nodes") is Array or not parsed.get("segments") is Array:
		return "structure"
	var new_nodes := {}
	var new_segments := {}
	var max_id := 0
	for d in parsed.nodes:
		if not d is Dictionary or not d.has("id"):
			return "node"
		var n := NetNode.new()
		n.id = int(d.id)
		n.pos = _vec(d.get("p"))
		n.flags = int(d.get("flags", 0))
		var ov = d.get("overrides", {})
		n.overrides = ov if ov is Dictionary else {}
		if n.id <= 0 or new_nodes.has(n.id) or not n.pos.is_finite():
			return "node"
		new_nodes[n.id] = n
		max_id = maxi(max_id, n.id)
	for d in parsed.segments:
		if not d is Dictionary or not d.has("id"):
			return "segment"
		var s := NetSegment.new()
		s.id = int(d.id)
		s.a = int(d.get("a", 0))
		s.b = int(d.get("b", 0))
		s.ha = _vec(d.get("ha"))
		s.hb = _vec(d.get("hb"))
		s.profile = StringName(str(d.get("profile", "")))
		s.mode = StringName(str(d.get("mode", "auto")))
		if s.id <= 0 or new_segments.has(s.id) or new_nodes.has(s.id) or s.a == s.b:
			return "segment"
		if not new_nodes.has(s.a) or not new_nodes.has(s.b) or not s.ha.is_finite() or not s.hb.is_finite():
			return "segment"
		if not Catalog.has(s.profile):
			return "profile"
		if not NetSegment.MODES.has(s.mode):
			return "mode"
		new_segments[s.id] = s
		new_nodes[s.a].segments.append(s.id)
		new_nodes[s.b].segments.append(s.id)
		max_id = maxi(max_id, s.id)
	var nid := int(parsed.get("next_id", max_id + 1))
	if nid <= max_id:
		return "next_id"
	var old_n := PackedInt32Array(nodes.keys())
	var old_s := PackedInt32Array(segments.keys())
	var keep := [nodes, segments, next_id]
	nodes = new_nodes
	segments = new_segments
	next_id = nid
	if not check().is_empty():
		nodes = keep[0]
		segments = keep[1]
		next_id = keep[2]
		return "invariant"
	_reset_caches()
	var dn := old_n
	dn.append_array(PackedInt32Array(nodes.keys()))
	var ds := old_s
	ds.append_array(PackedInt32Array(segments.keys()))
	changed.emit(dn, ds)
	history_changed.emit()
	return ""


func clear() -> void:
	assert(not _open)
	var dn := PackedInt32Array(nodes.keys())
	var ds := PackedInt32Array(segments.keys())
	nodes = {}
	segments = {}
	next_id = 1
	_reset_caches()
	changed.emit(dn, ds)
	history_changed.emit()


func _reset_caches() -> void:
	_luts.clear()
	_shapes.clear()
	_seg_grid.clear()
	_node_grid.clear()
	_grid_dirty_s.clear()
	_grid_dirty_n.clear()
	for id in segments:
		_grid_dirty_s[id] = true
	for id in nodes:
		_grid_dirty_n[id] = true
	_past.clear()
	_future.clear()
	_group_start = -1
