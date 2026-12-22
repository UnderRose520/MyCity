extends Node3D

const Batch = preload("res://road/view/batch.gd")
const Mat = preload("res://road/view/materials.gd")
const Lanes = preload("res://road/core/lanes.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Mesher = preload("res://road/view/mesher.gd")

var net
var sim
var show_congestion := false
var show_lights := true
var _cars := MultiMeshInstance3D.new()
var _heat := MeshInstance3D.new()
var _lights := MeshInstance3D.new()
var _signals: Array[int] = []
var _heat_time := -INF
var _heat_batch: Batch
var _heat_ends := {}
var _light_time := -INF


func _init() -> void:
	var multi := MultiMesh.new()
	multi.transform_format = MultiMesh.TRANSFORM_3D
	multi.use_colors = true
	multi.mesh = _vehicle()
	_cars.multimesh = multi
	add_child(_cars)
	add_child(_heat)
	add_child(_lights)
	_heat.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_lights.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func bind(network, traffic_sim) -> void:
	if net != null:
		net.changed.disconnect(_changed)
	net = network
	sim = traffic_sim
	if net != null:
		net.changed.connect(_changed)
	_changed([], [])
	sync()


func _changed(_nodes, _segments) -> void:
	_signals.clear()
	_heat_batch = null
	_heat_ends.clear()
	_heat_time = -INF
	_light_time = -INF
	if net != null:
		for nid: int in net.nodes:
			if Lanes.traffic_control(net, nid).control == "lights":
				_signals.append(nid)


func _mesh(batch: Batch, material: Material) -> ArrayMesh:
	if batch.is_empty():
		return null
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, batch.to_arrays())
	mesh.surface_set_material(0, material)
	return mesh


func _vehicle() -> ArrayMesh:
	var body := Batch.new()
	body.box(Vector3(0, 0.56, 0), Vector3.RIGHT * 0.5, Vector3.UP * 0.36, Vector3.BACK * 0.5, Color.WHITE)
	var glass := Color("526275")
	var roof := Vector3(0, 1.43, 0.04)
	var base := Vector3(0, 0.92, 0.04)
	for side: float in [-1.0, 1.0]:
		var lower := base + Vector3.RIGHT * side * 0.46
		var upper := roof + Vector3.RIGHT * side * 0.38
		body.quad(lower + Vector3.FORWARD * 0.34, lower + Vector3.BACK * 0.34, upper + Vector3.BACK * 0.2, upper + Vector3.FORWARD * 0.2, glass, Vector3.RIGHT * side)
		lower = base + Vector3.BACK * side * 0.34
		upper = roof + Vector3.BACK * side * 0.2
		body.quad(lower - Vector3.RIGHT * 0.46, lower + Vector3.RIGHT * 0.46, upper + Vector3.RIGHT * 0.38, upper - Vector3.RIGHT * 0.38, glass, Vector3.BACK * side)
		for axle: float in [-0.32, 0.32]:
			body.box(Vector3(0.45 * side, 0.28, axle), Vector3.RIGHT * 0.06, Vector3.UP * 0.25, Vector3.BACK * 0.07, Color("242934"))
	body.box(roof, Vector3.RIGHT * 0.39, Vector3.UP * 0.04, Vector3.BACK * 0.21, Color.WHITE)
	return _mesh(body, Mat.lit())


func sync() -> void:
	var multi := _cars.multimesh
	if sim == null or net == null or not sim.enabled:
		multi.instance_count = 0
		_heat.visible = false
		_lights.visible = false
		return
	var count: int = sim.agent_count()
	if multi.instance_count < count:
		multi.instance_count = maxi(count, sim.max_vehicles)
	multi.visible_instance_count = count
	for idx: int in count:
		var pose: Dictionary = sim.pose_of(sim.agents[idx])
		var direction: Vector3 = pose.dir
		if not direction.is_finite() or direction.length_squared() < 0.000001:
			direction = Vector3.FORWARD
		var up := Vector3.RIGHT if absf(direction.normalized().y) > 0.999 else Vector3.UP
		var basis := Basis.looking_at(direction, up)
		basis.x *= pose.width
		basis.z *= pose.length
		multi.set_instance_transform(idx, Transform3D(basis, pose.pos))
		multi.set_instance_color(idx, pose.color.srgb_to_linear())
	if show_congestion and (not _heat.visible or sim.sim_time < _heat_time or sim.sim_time - _heat_time >= 0.4):
		_heat.mesh = _heatmap()
		_heat_time = sim.sim_time
	_heat.visible = show_congestion
	if show_lights and (not _lights.visible or sim.sim_time < _light_time or sim.sim_time - _light_time >= 0.1):
		_lights.mesh = _signal_bars()
		_light_time = sim.sim_time
	_lights.visible = show_lights


func _heatmap() -> ArrayMesh:
	if _heat_batch == null:
		_heat_batch = _heat_geometry()
	var first := 0
	for sid: int in _heat_ends:
		var color := Color.from_hsv((1.0 - sim.congestion_of(sid)) / 3.0, 0.9, 0.98).srgb_to_linear()
		var end: int = _heat_ends[sid]
		for idx in range(first, end):
			_heat_batch.colors[idx] = color
		first = end
	return _mesh(_heat_batch, Mat.mark())


func _heat_geometry() -> Batch:
	var batch := Batch.new()
	for sid: int in net.segments:
		var seg = net.segments[sid]
		var lut = net.lut(sid)
		var start: float = net.trim(sid, seg.a)
		var end: float = lut.length - net.trim(sid, seg.b)
		if end <= start:
			continue
		var frames := Mesher._frames(net, sid, lut, start, end)
		var centers: PackedVector3Array = frames[0]
		var rights: PackedVector3Array = frames[1]
		var profile = net.profile_of(sid)
		var width := minf(0.7, profile.width() * 0.08)
		var surface := 0.0
		for part: Dictionary in profile.parts:
			if part.x0 < width and part.x1 > -width:
				surface = maxf(surface, part.h)
		var lift := Vector3.UP * (surface + 0.16)
		for idx: int in range(1, centers.size()):
			var first := centers[idx - 1] + lift
			var last := centers[idx] + lift
			var side := rights[idx - 1] * width
			var next := rights[idx] * width
			batch.quad(first - side, first + side, last + next, last - next, Color.WHITE)
		_heat_ends[sid] = batch.colors.size()
	return batch


func _signal_bars() -> ArrayMesh:
	var batch := Batch.new()
	for nid: int in _signals:
		for arm in net.shape(nid).ends:
			var lanes := Lanes.end_lanes(net, arm.seg, nid, true)
			if lanes.is_empty():
				continue
			var cut := Lanes.lane_cut(net, arm.seg, lanes[-1], nid, true)
			var side := Bezier.right_of(cut[1])
			var center: Vector3 = cut[0] + side * 1.9 + Vector3.UP * 3.4
			var color := Color("35f592") if Lanes.is_green(net, nid, arm.seg, sim.sim_time) else Color("ff413b")
			batch.box(center, side * 0.95, Vector3.UP * 0.32, cut[1] * 0.35, color)
	return _mesh(batch, Mat.mark())
