extends Node3D
## Procedural 3D renderer for NetGraph (Cities: Skylines style).
## Generates crisp road decks, curbs/shoulders, lane markings, directional arrows,
## elevated bridge slabs + guardrails + concrete piers, junction caps, and ghost previews.

const Graph = preload("res://net/graph.gd")

const ASPHALT := Color("2e353d")
const ASPHALT_ELEV := Color("343c46")
const CURB := Color("9aa3ad")
const CONCRETE := Color("bfc6cd")
const PILLAR := Color("a6aeb7")
const LINE_WHITE := Color("eef2f5")
const LINE_YELLOW := Color("f4c44e")
const GHOST_OK := Color(0.25, 0.92, 1.0, 0.62)
const GHOST_WARN := Color(1.0, 0.72, 0.2, 0.72)

var _mat_asphalt: StandardMaterial3D
var _mat_curb: StandardMaterial3D
var _mat_concrete: StandardMaterial3D
var _mat_white: StandardMaterial3D
var _mat_yellow: StandardMaterial3D
var _mat_ghost_ok: StandardMaterial3D
var _mat_ghost_warn: StandardMaterial3D

var _road_mesh := MeshInstance3D.new()
var _curb_mesh := MeshInstance3D.new()
var _struct_mesh := MeshInstance3D.new()
var _line_white_mesh := MeshInstance3D.new()
var _line_yellow_mesh := MeshInstance3D.new()
var _ghost_mesh := MeshInstance3D.new()

func _ready():
	_mat_asphalt = _make_mat(ASPHALT, 0.92)
	_mat_curb = _make_mat(CURB, 0.85)
	_mat_concrete = _make_mat(PILLAR, 0.88)
	_mat_white = _make_mat(LINE_WHITE, 0.65, true)
	_mat_yellow = _make_mat(LINE_YELLOW, 0.65, true)
	_mat_ghost_ok = _make_ghost(GHOST_OK)
	_mat_ghost_warn = _make_ghost(GHOST_WARN)

	for pair in [
		[_road_mesh, _mat_asphalt],
		[_curb_mesh, _mat_curb],
		[_struct_mesh, _mat_concrete],
		[_line_white_mesh, _mat_white],
		[_line_yellow_mesh, _mat_yellow],
		[_ghost_mesh, _mat_ghost_ok],
	]:
		pair[0].material_override = pair[1]
		add_child(pair[0])

static func _make_mat(col: Color, rough: float, unshaded := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.roughness = rough
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m

static func _make_ghost(col: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = col
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	return m

func clear_all():
	for mi in [_road_mesh, _curb_mesh, _struct_mesh, _line_white_mesh, _line_yellow_mesh, _ghost_mesh]:
		mi.mesh = null

func clear_ghost():
	_ghost_mesh.mesh = null

func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n := Vector3.UP):
	st.set_normal(n)
	st.add_vertex(a)
	st.add_vertex(b)
	st.add_vertex(c)
	st.add_vertex(a)
	st.add_vertex(c)
	st.add_vertex(d)

func _box(st: SurfaceTool, center: Vector3, size: Vector3):
	var h := size * 0.5
	var p000 := center + Vector3(-h.x, -h.y, -h.z)
	var p001 := center + Vector3(-h.x, -h.y, h.z)
	var p010 := center + Vector3(-h.x, h.y, -h.z)
	var p011 := center + Vector3(-h.x, h.y, h.z)
	var p100 := center + Vector3(h.x, -h.y, -h.z)
	var p101 := center + Vector3(h.x, -h.y, h.z)
	var p110 := center + Vector3(h.x, h.y, -h.z)
	var p111 := center + Vector3(h.x, h.y, h.z)
	_quad(st, p010, p110, p111, p011, Vector3.UP)
	_quad(st, p000, p001, p101, p100, Vector3.DOWN)
	_quad(st, p000, p100, p110, p010, Vector3.FORWARD)
	_quad(st, p001, p011, p111, p101, Vector3.BACK)
	_quad(st, p000, p010, p011, p001, Vector3.LEFT)
	_quad(st, p100, p101, p111, p110, Vector3.RIGHT)

func _right_xz(tan_v: Vector3) -> Vector3:
	var r := Vector3(-tan_v.z, 0.0, tan_v.x)
	return r.normalized() if r.length_squared() > 1e-6 else Vector3.RIGHT

func _commit_st(st: SurfaceTool) -> ArrayMesh:
	var m := st.commit()
	return m if m != null and m.get_surface_count() > 0 else null

func rebuild(graph):
	var st_road := SurfaceTool.new(); st_road.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_curb := SurfaceTool.new(); st_curb.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_struct := SurfaceTool.new(); st_struct.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_white := SurfaceTool.new(); st_white.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_yellow := SurfaceTool.new(); st_yellow.begin(Mesh.PRIMITIVE_TRIANGLES)

	var has_road := false
	var has_curb := false
	var has_struct := false
	var has_white := false
	var has_yellow := false

	for sid in graph.segments:
		var s: Dictionary = graph.segments[sid]
		var smp: Dictionary = graph.get_sample(sid)
		var pts: PackedVector3Array = smp.pts
		var tans: PackedVector3Array = smp.tans
		var lens: PackedFloat32Array = smp.lens
		if pts.size() < 2: continue
		var lf: int = s.lanes_fwd
		var lb: int = s.lanes_back
		var lw: float = s.lane_w
		var w := Graph.seg_width(s)
		var hw := w * 0.5
		var median := 0.8 if (lf > 0 and lb > 0) else 0.0
		var surface_lift := 0.14
		var curb_w := 0.55
		var curb_h := 0.24
		var slab_d := 1.15
		has_road = true
		has_curb = true

		# Extrude deck, curbs/guardrails, bridge slab, and lane markings
		var next_pillar := 14.0
		for i in range(pts.size() - 1):
			var p0 := pts[i]
			var p1 := pts[i + 1]
			var r0 := _right_xz(tans[i])
			var r1 := _right_xz(tans[i + 1])
			var y0 := p0.y + surface_lift
			var y1 := p1.y + surface_lift
			var l0 := Vector3(p0.x, y0, p0.z) - r0 * hw
			var rt0 := Vector3(p0.x, y0, p0.z) + r0 * hw
			var l1 := Vector3(p1.x, y1, p1.z) - r1 * hw
			var rt1 := Vector3(p1.x, y1, p1.z) + r1 * hw
			_quad(st_road, l0, rt0, rt1, l1, Vector3.UP)

			var elev := maxf(p0.y, p1.y) > 1.2
			var gh := 0.88 if elev else curb_h
			# Left curb / guardrail
			_quad(st_curb, l0 + Vector3.UP * gh, l0 - r0 * curb_w + Vector3.UP * gh, l1 - r1 * curb_w + Vector3.UP * gh, l1 + Vector3.UP * gh, Vector3.UP)
			_quad(st_curb, l0, l0 + Vector3.UP * gh, l1 + Vector3.UP * gh, l1, r0)
			# Right curb / guardrail
			_quad(st_curb, rt0 + r0 * curb_w + Vector3.UP * gh, rt0 + Vector3.UP * gh, rt1 + Vector3.UP * gh, rt1 + r1 * curb_w + Vector3.UP * gh, Vector3.UP)
			_quad(st_curb, rt0 + Vector3.UP * gh, rt0, rt1, rt1 + Vector3.UP * gh, -r0)

			if elev:
				has_struct = true
				var b0l := l0 - r0 * curb_w - Vector3.UP * slab_d
				var b0r := rt0 + r0 * curb_w - Vector3.UP * slab_d
				var b1l := l1 - r1 * curb_w - Vector3.UP * slab_d
				var b1r := rt1 + r1 * curb_w - Vector3.UP * slab_d
				_quad(st_struct, b0r, b0l, b1l, b1r, Vector3.DOWN)
				_quad(st_struct, b0l, l0 - r0 * curb_w, l1 - r1 * curb_w, b1l, -r0)
				_quad(st_struct, rt0 + r0 * curb_w, b0r, b1r, rt1 + r1 * curb_w, r0)
				if lens[i + 1] >= next_pillar and lens[i + 1] < smp.length - 8.0:
					next_pillar = lens[i + 1] + 28.0
					var pm := p0.lerp(p1, 0.5)
					if pm.y > 2.2:
						_add_pillar(st_struct, pm, w * 0.6, graph, sid)

			# Outer white edge lines
			var ew := 0.16
			var off_in := hw - Graph.SHOULDER
			has_white = true
			for sgn: float in [-1.0, 1.0]:
				var e0: Vector3 = Vector3(p0.x, y0 + 0.04, p0.z) + r0 * (sgn * off_in)
				var e1: Vector3 = Vector3(p1.x, y1 + 0.04, p1.z) + r1 * (sgn * off_in)
				_quad(st_white, e0 - r0 * ew * 0.5, e0 + r0 * ew * 0.5, e1 + r1 * ew * 0.5, e1 - r1 * ew * 0.5, Vector3.UP)

			# Center yellow divider (for two-way roads)
			if lf > 0 and lb > 0:
				has_yellow = true
				var c_off := (float(lb - lf) * 0.5) * lw
				for doff: float in [-0.22, 0.22]:
					var m0: Vector3 = Vector3(p0.x, y0 + 0.045, p0.z) + r0 * (c_off + doff)
					var m1: Vector3 = Vector3(p1.x, y1 + 0.045, p1.z) + r1 * (c_off + doff)
					_quad(st_yellow, m0 - r0 * 0.09, m0 + r0 * 0.09, m1 + r1 * 0.09, m1 - r1 * 0.09, Vector3.UP)

			# Dashed lane dividers
			var dash_on := int(floor(lens[i] / 5.0)) % 2 == 0
			if dash_on:
				var total_l := lf + lb
				var inner_left := -off_in
				for k in range(1, total_l):
					if lf > 0 and lb > 0 and k == lb:
						continue
					var lx := inner_left + float(k) * lw
					if lf > 0 and lb > 0 and k > lb:
						lx += median
					var d0 := Vector3(p0.x, y0 + 0.042, p0.z) + r0 * lx
					var d1 := Vector3(p1.x, y1 + 0.042, p1.z) + r1 * lx
					_quad(st_white, d0 - r0 * 0.08, d0 + r0 * 0.08, d1 + r1 * 0.08, d1 - r1 * 0.08, Vector3.UP)

		# Directional chevron arrows for one-way roads (makes ramp & ring direction obvious!)
		if lf > 0 and lb == 0:
			var arrow_step := 28.0
			var next_a := minf(12.0, smp.length * 0.5)
			for i in range(1, pts.size() - 1):
				if lens[i] >= next_a:
					next_a = lens[i] + arrow_step
					_add_arrow(st_white, pts[i] + Vector3.UP * (surface_lift + 0.05), tans[i], _right_xz(tans[i]))
					has_white = true

	# Junction cap polygons at every node with degree >= 2 (smoothly closes T/cross/ring joints!)
	for nid in graph.nodes:
		var segs: Array = graph.connected_segs(nid)
		if segs.size() < 2: continue
		var np: Vector3 = graph.nodes[nid].pos
		var max_r := 0.0
		for sid in segs:
			max_r = maxf(max_r, Graph.seg_width(graph.segments[sid]) * 0.5 + 0.2)
		_add_disc(st_road, np + Vector3.UP * 0.145, max_r, 14)
		has_road = true
		if np.y > 1.2:
			_add_disc(st_struct, np + Vector3.UP * (0.145 - 1.15), max_r + 0.35, 14)
			has_struct = true

	_road_mesh.mesh = _commit_st(st_road) if has_road else null
	_curb_mesh.mesh = _commit_st(st_curb) if has_curb else null
	_struct_mesh.mesh = _commit_st(st_struct) if has_struct else null
	_line_white_mesh.mesh = _commit_st(st_white) if has_white else null
	_line_yellow_mesh.mesh = _commit_st(st_yellow) if has_yellow else null
	graph.dirty_nodes.clear()
	graph.dirty_segs.clear()

func _add_disc(st: SurfaceTool, center: Vector3, r: float, segs: int):
	for i in segs:
		var a0 := TAU * float(i) / float(segs)
		var a1 := TAU * float(i + 1) / float(segs)
		st.set_normal(Vector3.UP)
		st.add_vertex(center)
		st.add_vertex(center + Vector3(cos(a0) * r, 0, sin(a0) * r))
		st.add_vertex(center + Vector3(cos(a1) * r, 0, sin(a1) * r))

func _add_arrow(st: SurfaceTool, p: Vector3, fwd: Vector3, right: Vector3):
	var f := Vector3(fwd.x, 0.0, fwd.z).normalized()
	var tip := p + f * 2.1
	var bl := p - f * 1.1 - right * 0.95
	var br := p - f * 1.1 + right * 0.95
	var mid := p - f * 0.45
	st.set_normal(Vector3.UP)
	st.add_vertex(tip); st.add_vertex(bl); st.add_vertex(mid)
	st.add_vertex(tip); st.add_vertex(mid); st.add_vertex(br)

func _add_pillar(st: SurfaceTool, top: Vector3, w: float, graph, skip_sid: String):
	# Avoid planting a concrete pillar directly on top of a lower road surface
	var hit: Dictionary = graph.find_nearest_segment(Vector3(top.x, 0.0, top.z), 5.5, 4.0, {skip_sid: true})
	if not hit.is_empty():
		return
	var h := top.y - 1.0
	if h < 1.2: return
	var col_w := clampf(w * 0.36, 1.3, 2.4)
	_box(st, Vector3(top.x, h * 0.5, top.z), Vector3(col_w, h, col_w))
	_box(st, Vector3(top.x, h - 0.35, top.z), Vector3(clampf(w * 1.1, 3.0, 12.0), 0.7, col_w * 1.1))

func show_ghost_samples(strips: Array, warn := false):
	if strips.is_empty():
		_ghost_mesh.mesh = null
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var any := false
	for strip in strips:
		var pts: PackedVector3Array = strip.pts
		var tans: PackedVector3Array = strip.tans
		var hw: float = float(strip.width) * 0.5
		if pts.size() < 2: continue
		any = true
		for i in range(pts.size() - 1):
			var r0 := _right_xz(tans[i])
			var r1 := _right_xz(tans[i + 1])
			var p0 := pts[i] + Vector3.UP * 0.35
			var p1 := pts[i + 1] + Vector3.UP * 0.35
			_quad(st, p0 - r0 * hw, p0 + r0 * hw, p1 + r1 * hw, p1 - r1 * hw, Vector3.UP)
	_ghost_mesh.material_override = _mat_ghost_warn if warn else _mat_ghost_ok
	_ghost_mesh.mesh = _commit_st(st) if any else null
