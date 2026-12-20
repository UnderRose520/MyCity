extends RefCounted
## 立交模板库：内置经典立交预设（由通用施工器生成）与自定义模板 JSON 存取。
## 见 docs/road/02“模板格式”、04 §6.3（T-01）。

const Network = preload("res://road/core/network.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")
const Roundabout = preload("res://road/build/roundabout.gd")
const MoveOps = preload("res://road/build/move_ops.gd")
const Catalog = preload("res://road/core/catalog.gd")
const NetSegment = preload("res://road/core/net_segment.gd")

const DIR := "user://road_templates"
const BUILTINS := [
	{"id": "builtin_trumpet", "name": "喇叭立交", "builtin": true},
	{"id": "builtin_cloverleaf", "name": "苜蓿叶立交", "builtin": true},
	{"id": "builtin_roundabout_ic", "name": "环岛立交", "builtin": true},
]

static var _cache: Dictionary = {}


static func list_all() -> Array:
	var out := []
	for b in BUILTINS:
		out.append(b.duplicate())
	if DirAccess.dir_exists_absolute(DIR):
		var d := DirAccess.open(DIR)
		if d != null:
			var files := PackedStringArray()
			d.list_dir_begin()
			var fname := d.get_next()
			while fname != "":
				if not d.current_is_dir() and fname.ends_with(".json"):
					files.append(fname)
				fname = d.get_next()
			d.list_dir_end()
			files.sort()
			for f in files:
				var id := "user_" + f.get_basename()
				var label := f.get_basename()
				var data := _read_json(DIR.path_join(f))
				if not data.is_empty():
					label = str(data.get("name", label))
					out.append({"id": id, "name": label, "builtin": false})
	return out


static func _safe_user_base(id: String) -> String:
	if not id.begins_with("user_"):
		return ""
	var base := id.substr(5)
	if base == "" or base != _slug(base):
		return ""
	return base


static func get_snippet(id: String) -> Dictionary:
	if id.begins_with("builtin_"):
		if not _cache.has(id):
			var snippet := _build_builtin(id)
			if snippet.is_empty():
				return {}
			_cache[id] = snippet
		return (_cache[id] as Dictionary).duplicate(true)
	var base := _safe_user_base(id)
	if base != "":
		return _read_json(DIR.path_join(base + ".json"))
	return {}


static func save_snippet(display_name: String, snippet: Dictionary) -> String:
	if snippet.is_empty() or not validate_snippet(snippet):
		return ""
	DirAccess.make_dir_recursive_absolute(DIR)
	var clean := _slug(display_name)
	if clean == "":
		clean = "custom_%d" % Time.get_ticks_msec()
	var data := snippet.duplicate(true)
	data.format = "interchange-road-template"
	data.version = 1
	data.name = display_name if display_name != "" else clean
	var f := FileAccess.open(DIR.path_join(clean + ".json"), FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(data, "", true))
	f.close()
	return "user_" + clean


static func delete_template(id: String) -> bool:
	var base := _safe_user_base(id)
	if base == "":
		return false
	var path := DIR.path_join(base + ".json")
	if not FileAccess.file_exists(path):
		return false
	return DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) == OK


static func validate_snippet(data: Dictionary) -> bool:
	if str(data.get("format", "")) != "interchange-road-template":
		return false
	if int(data.get("version", 0)) != 1:
		return false
	if not (data.get("nodes") is Array) or not (data.get("segments") is Array):
		return false
	if data.nodes.is_empty() or data.segments.is_empty():
		return false
	var nids := {}
	for nd in data.nodes:
		if not (nd is Dictionary) or not nd.has("id") or not (nd.get("p") is Array) or nd.p.size() != 3:
			return false
		nids[int(nd.id)] = true
	for sd in data.segments:
		if not (sd is Dictionary):
			return false
		if not nids.has(int(sd.get("a", 0))) or not nids.has(int(sd.get("b", 0))):
			return false
		if not Catalog.has(StringName(str(sd.get("profile", "")))):
			return false
		if not NetSegment.MODES.has(StringName(str(sd.get("mode", "auto")))):
			return false
	return true


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var text := FileAccess.get_file_as_string(path)
	var j := JSON.new()
	if j.parse(text) != OK or not (j.data is Dictionary):
		return {}
	var d: Dictionary = j.data
	return d if validate_snippet(d) else {}


static func _slug(s: String) -> String:
	var out := ""
	for i in s.length():
		var c := s.unicode_at(i)
		if (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 95 or c == 45:
			out += s[i]
		elif c == 32:
			out += "_"
	return out.to_lower()


# ---------------------------------------------------------------- 内置立交预设（纯通用施工器构造）

static func _anchor(net, p: Vector3) -> Anchor:
	for nid in net.nodes_near(p, 1.5):
		if absf(net.nodes[nid].pos.y - p.y) < 0.6:
			var a := Anchor.new()
			a.kind = Anchor.Kind.NODE
			a.node = nid
			a.pos = net.nodes[nid].pos
			return a
	for sid in net.segments_near(p, 1.5):
		var c: Vector3 = net.lut(sid).closest(p)
		if c.y < 1.0 and absf(net.lut(sid).at_t(c.x).y - p.y) < 0.6:
			var a := Anchor.new()
			a.kind = Anchor.Kind.SEGMENT
			a.seg = sid
			a.t = c.x
			a.pos = net.lut(sid).at_t(c.x)
			return a
	return Anchor.free_at(p)


static func _road(net, a: Vector3, b: Vector3, profile: StringName, elbow := Vector3(INF, 0, 0), parallel := false, gap := 4.0) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.parallel = parallel
	p.parallel_gap = gap
	p.start = _anchor(net, a)
	p.end = _anchor(net, b)
	if elbow.x < INF:
		p.mode = Plan.Mode.CURVE
		p.elbow = elbow
		p.has_elbow = true
	if not Planner.build(net, p):
		push_error("template builtin _road failed: %s -> %s %s" % [a, b, str(p.errors)])
	return p


static func _free(net, a: Vector3, b: Vector3, profile: StringName, sdir: Vector3) -> Plan:
	var p := Plan.new()
	p.profile = profile
	p.mode = Plan.Mode.FREEFORM
	p.start = _anchor(net, a)
	p.end = _anchor(net, b)
	p.start_dir = sdir
	if not Planner.build(net, p):
		push_error("template builtin _free failed: %s -> %s %s" % [a, b, str(p.errors)])
	return p


static func _rot90(v: Vector3, k: int) -> Vector3:
	var p := v
	for _i in k:
		p = Vector3(-p.z, p.y, p.x)
	return p


static func _build_builtin(id: String) -> Dictionary:
	var net := Network.new()
	match id:
		"builtin_trumpet":
			if not _road(net, Vector3(-340, 0, 10), Vector3(340, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0).ok:
				return {}
			if not _road(net, Vector3(10, 0, 340), Vector3(10, 0, 160), &"highway_2", Vector3(INF, 0, 0), true, 8.0).ok:
				return {}
			if not _road(net, Vector3(-220, 0, 10), Vector3(-10, 0, 220), &"ramp", Vector3(-90, 0, 90)).ok:
				return {}
			if not _road(net, Vector3(10, 0, 220), Vector3(220, 0, 10), &"ramp", Vector3(90, 0, 90)).ok:
				return {}
			if not _road(net, Vector3(10, 0, 160), Vector3(10, 12, 50), &"ramp").ok:
				return {}
			if not _road(net, Vector3(10, 12, 50), Vector3(10, 12, -55), &"ramp").ok:
				return {}
			var lp1 := _road(net, Vector3(10, 12, -55), Vector3(80, 9, -125), &"ramp", Vector3(10, 10.5, -125))
			if not lp1.ok:
				return {}
			if not _free(net, Vector3(80, 9, -125), Vector3(145, 5, -60), &"ramp", lp1.end_dir).ok:
				return {}
			if not _road(net, Vector3(145, 5, -60), Vector3(60, 0, -10), &"ramp", Vector3(135, 2, -32)).ok:
				return {}
			if not _road(net, Vector3(270, 0, -10), Vector3(165, 10, -175), &"ramp", Vector3(220, 5, -105)).ok:
				return {}
			if not _road(net, Vector3(165, 10, -175), Vector3(-10, 12, -65), &"ramp", Vector3(25, 12, -205)).ok:
				return {}
			if not _road(net, Vector3(-10, 12, -65), Vector3(-10, 12, 50), &"ramp").ok:
				return {}
			if not _road(net, Vector3(-10, 12, 50), Vector3(-10, 0, 160), &"ramp").ok:
				return {}
		"builtin_cloverleaf":
			if not _road(net, Vector3(-340, 0, 10), Vector3(340, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0).ok:
				return {}
			if not _road(net, Vector3(-10, 12, -340), Vector3(-10, 12, 340), &"highway", Vector3(INF, 0, 0), true, 4.0).ok:
				return {}
			for k in 4:
				var y0 := 0.0 if k % 2 == 0 else 12.0
				var y1 := 12.0 - y0
				if not _road(net, _rot90(Vector3(-280, y0, 10), k), _rot90(Vector3(-10, y1, 280), k), &"ramp",
					_rot90(Vector3(-165, 6.0, 165), k)).ok:
					return {}
				var p_a := _rot90(Vector3(65, y0, 10), k)
				var p_b := _rot90(Vector3(145, lerpf(y0, y1, 0.33), 85), k)
				var p_c := _rot90(Vector3(85, lerpf(y0, y1, 0.67), 145), k)
				var p_d := _rot90(Vector3(10, y1, 65), k)
				var s1 := _road(net, p_a, p_b, &"ramp", _rot90(Vector3(145, lerpf(y0, y1, 0.16), 42), k))
				if not s1.ok:
					return {}
				if not _free(net, p_b, p_c, &"ramp", s1.end_dir).ok:
					return {}
				if not _road(net, p_c, p_d, &"ramp", _rot90(Vector3(42, lerpf(y0, y1, 0.84), 145), k)).ok:
					return {}
		"builtin_roundabout_ic":
			if not _road(net, Vector3(-260, 0, 10), Vector3(260, 0, 10), &"highway", Vector3(INF, 0, 0), true, 4.0).ok:
				return {}
			var rs := Roundabout.Spec.new()
			rs.center = Vector3(0, 12, 0)
			rs.radius = 48.0
			rs.profile = &"oneway_small"
			var rb_p := Roundabout.build(net, rs)
			if not rb_p.ok:
				push_error("template builtin roundabout failed: " + str(rb_p.errors))
				return {}
			if not _road(net, Vector3(0, 12, -48), Vector3(0, 0, -220), &"road_medium").ok:
				return {}
			if not _road(net, Vector3(0, 12, 48), Vector3(0, 0, 220), &"road_medium").ok:
				return {}
			if not _road(net, Vector3(-210, 0, 10), Vector3(-34, 12, 34), &"ramp", Vector3(-115, 6, 34)).ok:
				return {}
			if not _road(net, Vector3(34, 12, 34), Vector3(210, 0, 10), &"ramp", Vector3(115, 6, 34)).ok:
				return {}
			if not _road(net, Vector3(210, 0, -10), Vector3(34, 12, -34), &"ramp", Vector3(115, 6, -34)).ok:
				return {}
			if not _road(net, Vector3(-34, 12, -34), Vector3(-210, 0, -10), &"ramp", Vector3(-115, 6, -34)).ok:
				return {}
	return MoveOps.extract_snippet(net, PackedInt32Array(net.nodes.keys()), PackedInt32Array(net.segments.keys()), id)
