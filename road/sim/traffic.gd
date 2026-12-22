extends RefCounted

const Lanes = preload("res://road/core/lanes.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Lut = preload("res://road/core/lut.gd")
const PALETTE := [Color("e65738"), Color("548ccc"), Color("efefea"), Color("edbb47"), Color("51b7a5"), Color("8591a8")]
const ACCEL := 2.6
const BRAKE := 3.0
const HEADWAY := 1.2
const STOP_GAP := 2.5

class Agent extends RefCounted:
	var id := 0
	var route: Array[Vector2i] = []
	var step_idx := 0
	var seg := 0
	var lane := 0
	var s := 0.0
	var speed := 0.0
	var max_speed := 0.0
	var length := 4.4
	var width := 1.85
	var color_idx := 0
	var in_node := 0
	var conn: Lanes.Conn
	var conn_t := 0.0
	var conn_len := 0.0
	var curve: Lut
	var lat_from := 0
	var lat_t := 1.0
	var wait_time := 0.0
	var stuck_time := 0.0
	var target := 0
	var cut := 0.0
	var direction := 1

var net
var enabled := false
var max_vehicles := 120
var sim_time := 0.0
var agents: Array[Agent] = []
var _sources: Array[Vector2i] = []
var _sinks: Array[int] = []
var _spawn_idx := 0
var _spawn_delay := 0.0
var _next_id := 1
var _connections := {}
var _queues := {}
var _occupied := {}
var _conflicts := {}
var _priority := {}
var _congestion := {}


func bind(network) -> void:
	if net != null:
		net.changed.disconnect(_changed)
	clear()
	net = network
	if net != null:
		net.changed.connect(_changed)
		_changed([], [])


func clear() -> void:
	agents.clear()
	_queues.clear()
	_occupied.clear()
	_priority.clear()
	_congestion.clear()
	_connections.clear()
	_conflicts.clear()
	_spawn_delay = 0.0
	_spawn_idx = 0
	_next_id = 1
	sim_time = 0.0


func _changed(_nodes, _segments) -> void:
	_sources.clear()
	_sinks.clear()
	_connections.clear()
	_conflicts.clear()
	_occupied.clear()
	_congestion.clear()
	var starts: Array[Vector2i] = []
	var ends: Array[int] = []
	for sid: int in net.segments:
		var seg = net.segments[sid]
		for nid: int in [seg.a, seg.b]:
			var terminal: bool = net.nodes[nid].segments.size() == 1
			if not Lanes.end_lanes(net, sid, nid, false).is_empty():
				var source := Vector2i(sid, 1 if seg.a == nid else -1)
				starts.append(source)
				if terminal:
					_sources.append(source)
			if not Lanes.end_lanes(net, sid, nid, true).is_empty():
				if ends.is_empty() or ends[-1] != sid:
					ends.append(sid)
				if terminal and (_sinks.is_empty() or _sinks[-1] != sid):
					_sinks.append(sid)
	if _sources.is_empty() or _sinks.is_empty() or (_sources.size() == 1 and _sinks.size() == 1 and _sinks[0] == _sources[0].x):
		_sources = starts
		_sinks = ends
	for car: Agent in agents.duplicate():
		if not _valid_route(car) and not _reroute(car):
			agents.erase(car)
			continue
		_set_lane(car)
		car.s = clampf(car.s, _entry(car.seg, car.lane), car.cut)
		if car.in_node != 0:
			var edge := _edge(car.target, car.route[car.step_idx], car.route[car.step_idx + 1])
			if edge == null:
				agents.erase(car)
				continue
			_set_curve(car, edge)
	_queues.clear()


func _reroute(car: Agent) -> bool:
	if car.in_node != 0 or not net.segments.has(car.seg) or car.lat_from >= net.profile_of(car.seg).lanes.size():
		return false
	var route := Lanes.find_route_weighted(net, car.seg, car.route[-1].x, car.direction, true, car.lane)
	if route.is_empty():
		return false
	car.route = route
	car.step_idx = 0
	return true


func _valid_route(car: Agent) -> bool:
	for idx: int in range(car.step_idx, car.route.size()):
		var key := car.route[idx]
		if not net.segments.has(key.x) or key.y >= net.profile_of(key.x).lanes.size():
			return false
		var direction: int = net.profile_of(key.x).lanes[key.y].dir
		if idx == car.step_idx and (direction != car.direction or car.lat_from >= net.profile_of(key.x).lanes.size()):
			return false
		if idx + 1 == car.route.size():
			continue
		var dest := car.route[idx + 1]
		if dest.x == key.x:
			if net.lut(key.x).length < 20.0 or dest.y >= net.profile_of(key.x).lanes.size() or net.profile_of(key.x).lanes[dest.y].dir != direction:
				return false
		elif _edge(_target(key.x, key.y), key, dest) == null:
			return false
	return true


func _target(sid: int, lane: int) -> int:
	var seg = net.segments[sid]
	return seg.b if net.profile_of(sid).lanes[lane].dir == 1 else seg.a


func _entry(sid: int, lane: int) -> float:
	var seg = net.segments[sid]
	return net.trim(sid, seg.a if net.profile_of(sid).lanes[lane].dir == 1 else seg.b)


func _set_lane(car: Agent) -> void:
	var key := car.route[car.step_idx]
	car.seg = key.x
	car.lane = key.y
	car.direction = net.profile_of(key.x).lanes[key.y].dir
	car.target = _target(key.x, key.y)
	car.cut = net.lut(key.x).length - net.trim(key.x, car.target)
	car.max_speed = Lanes.speed_limit(net, key.x)


func _edge(nid: int, src: Vector2i, dest: Vector2i) -> Lanes.Conn:
	if not _connections.has(nid):
		_connections[nid] = Lanes.connect_node(net, nid)
	for edge: Lanes.Conn in _connections[nid]:
		if edge.in_seg == src.x and edge.in_lane == src.y and edge.out_seg == dest.x and edge.out_lane == dest.y:
			return edge
	return null


func spawn_direct(from_seg: int, to_seg: int, from_dir := 1) -> bool:
	if net == null or agents.size() >= max_vehicles:
		return false
	var route: Array[Vector2i] = Lanes.find_route_weighted(net, from_seg, to_seg, from_dir)
	if route.is_empty():
		return false
	var car := Agent.new()
	car.route = route
	_set_lane(car)
	car.lat_from = car.lane
	car.s = _entry(car.seg, car.lane)
	if car.cut <= car.s:
		return false
	for other: Agent in agents:
		if other.in_node != 0:
			if other.conn.out_seg == car.seg and other.conn.out_lane == car.lane:
				return false
		elif other.seg == car.seg and (other.lane == car.lane or (other.lat_t < 1.0 and other.lat_from == car.lane)) and other.s - car.s < car.length + 8.0:
			return false
	car.id = _next_id
	_next_id += 1
	car.color_idx = (car.id - 1) % PALETTE.size()
	agents.append(car)
	return true


func _spawn() -> void:
	if _sources.is_empty() or _sinks.is_empty():
		return
	for attempt: int in mini(4, _sources.size() * _sinks.size()):
		var source := _sources[_spawn_idx % _sources.size()]
		var dst := _sinks[(_spawn_idx + _spawn_idx / _sources.size() + 1) % _sinks.size()]
		_spawn_idx += 1
		if (source.x != dst or net.segments.size() == 1) and spawn_direct(source.x, dst, source.y):
			break


func _enqueue(car: Agent, lane: int) -> void:
	var key := Vector2i(car.seg, lane)
	if not _queues.has(key):
		_queues[key] = []
	var queue: Array = _queues[key]
	var index := queue.bsearch_custom(car, func(first: Agent, second: Agent): return first.s < second.s)
	queue.insert(index, car)


func _leader(car: Agent, lane: int) -> Agent:
	for other: Agent in _queues.get(Vector2i(car.seg, lane), []):
		if other.s > car.s:
			return other
	return null


func _safe(car: Agent, lane: int) -> bool:
	for other: Agent in _queues.get(Vector2i(car.seg, lane), []):
		var gap := other.s - car.s
		if absf(gap) - (car.length + other.length) * 0.5 < (8.0 if gap >= 0.0 else 6.0):
			return false
	var seg = net.segments[car.seg]
	var entry: int = seg.a if car.direction == 1 else seg.b
	for crossing: Agent in _occupied.get(entry, []):
		if crossing.conn.out_seg == car.seg and crossing.conn.out_lane == lane and car.s - _entry(car.seg, lane) < car.length + 6.0:
			return false
	return true


func _change_lane(car: Agent, dest: Vector2i, leader: Agent) -> void:
	if car.lat_t < 1.0 or net.lut(car.seg).length < 20.0:
		return
	var required := dest.x == car.seg
	if not required and (leader == null or leader.s - car.s > 18.0 or leader.speed > car.max_speed * 0.65 or car.cut - car.s < 18.0):
		return
	var lanes: Array = net.profile_of(car.seg).lanes
	for lane: int in [car.lane - 1, car.lane + 1]:
		if lane < 0 or lane >= lanes.size() or lanes[lane].dir != car.direction or not _safe(car, lane):
			continue
		var key := Vector2i(car.seg, lane)
		if required:
			if lane != dest.y:
				continue
			car.step_idx += 1
		else:
			var ahead := _leader(car, lane)
			if (ahead != null and ahead.s <= leader.s + 5.0) or _edge(car.target, key, dest) == null:
				continue
			car.route.insert(car.step_idx + 1, key)
			car.step_idx += 1
		car.lat_from = car.lane
		car.lat_t = 0.0
		car.lane = lane
		_enqueue(car, lane)
		return


func _paths_conflict(first: Lanes.Conn, second: Lanes.Conn) -> bool:
	if not _conflicts.has(first):
		_conflicts[first] = {}
	if _conflicts[first].has(second):
		return _conflicts[first][second]
	var path := Lut.new(first.p0, first.p1, first.p2, first.p3, 1.2)
	var other := Lut.new(second.p0, second.p1, second.p2, second.p3, 1.2)
	var conflict := false
	for point: Vector3 in path.pts:
		for sample: Vector3 in other.pts:
			var diff := point - sample
			if diff.x * diff.x + diff.z * diff.z < 2.6 * 2.6:
				conflict = true
				break
		if conflict:
			break
	_conflicts[first][second] = conflict
	return conflict


func _blocked(car: Agent, dest: Vector2i) -> bool:
	if dest.x == car.seg or car.lat_t < 1.0:
		return true
	if not Lanes.is_green(net, car.target, car.seg, sim_time):
		return true
	var yielding := Lanes.is_yield_arm(net, car.target, car.seg)
	var mine := _edge(car.target, car.route[car.step_idx], dest)
	if yielding:
		for priority: Lanes.Conn in _priority.get(car.target, []):
			if mine == null or _paths_conflict(mine, priority):
				return true
	for crossing: Agent in _occupied.get(car.target, []):
		var edge := crossing.conn
		if (edge.in_seg == car.seg and edge.in_lane == car.lane) or (edge.out_seg == dest.x and edge.out_lane == dest.y):
			if crossing.conn_t < 0.45 or (yielding and not Lanes.is_yield_arm(net, car.target, edge.in_seg)):
				return true
		elif mine == null or _paths_conflict(mine, edge):
			return true
	for other: Agent in _queues.get(dest, []):
		if other.s - _entry(dest.x, dest.y) < (car.length + other.length) * 0.5 + STOP_GAP:
			return true
	return false


func _occupy(car: Agent) -> void:
	if not _occupied.has(car.in_node):
		_occupied[car.in_node] = []
	_occupied[car.in_node].append(car)


func _set_curve(car: Agent, edge: Lanes.Conn) -> void:
	car.conn = edge
	car.in_node = edge.node
	car.curve = Lut.new(edge.p0, edge.p1, edge.p2, edge.p3, 0.6)
	car.conn_len = car.curve.length if edge.p0.distance_to(edge.p3) > 0.05 else 0.0
	_occupy(car)


func _cross(car: Agent, distance: float) -> void:
	var along := car.curve.s_at_t(car.conn_t) + distance
	if along < car.conn_len:
		car.conn_t = car.curve.t_at(along)
		return
	_queues.get(Vector2i(car.seg, car.lane), []).erase(car)
	_occupied[car.in_node].erase(car)
	car.step_idx += 1
	_set_lane(car)
	car.lat_from = car.lane
	car.s = minf(car.cut, _entry(car.seg, car.lane) + along - car.conn_len)
	car.in_node = 0
	car.conn = null
	car.curve = null
	car.conn_t = 0.0
	car.conn_len = 0.0
	_enqueue(car, car.lane)


func _advance(car: Agent, dt: float) -> bool:
	if car.in_node != 0:
		car.speed = minf(car.max_speed, car.speed + ACCEL * dt)
		_cross(car, car.speed * dt)
		return true
	car.lat_t = minf(1.0, car.lat_t + dt / 1.25)
	var leader := _leader(car, car.lane)
	var last := car.step_idx + 1 == car.route.size()
	if not last:
		_change_lane(car, car.route[car.step_idx + 1], leader)
		leader = _leader(car, car.lane)
		last = car.step_idx + 1 == car.route.size()
	if car.lat_t < 1.0:
		var old := _leader(car, car.lat_from)
		if old != null and (leader == null or old.s < leader.s):
			leader = old
	var gap := INF
	var front_speed := 0.0
	if leader != null:
		gap = leader.s - car.s - (leader.length + car.length) * 0.5
		front_speed = leader.speed
	var remaining := car.cut - car.s
	var blocked := not last and _blocked(car, car.route[car.step_idx + 1])
	var stop_gap := remaining - car.length * 0.5 - 0.6
	if blocked and stop_gap < gap:
		gap = stop_gap
		front_speed = 0.0
	var desired := STOP_GAP + maxf(0.0, car.speed * HEADWAY + car.speed * (car.speed - front_speed) / (2.0 * sqrt(ACCEL * BRAKE)))
	var accel := ACCEL * (1.0 - pow(car.speed / car.max_speed, 4) - pow(desired / maxf(0.1, gap), 2))
	car.speed = clampf(car.speed + accel * dt, 0.0, car.max_speed)
	car.s += minf(car.speed * dt, maxf(0.0, gap))
	car.wait_time = car.wait_time + dt if blocked and car.speed < 0.3 else 0.0
	var queued := leader != null or (blocked and car.route[car.step_idx + 1].x != car.seg)
	car.stuck_time = car.stuck_time + dt if car.speed < 0.1 and not queued else 0.0
	if car.stuck_time > 25.0:
		return false
	if car.s < car.cut or blocked:
		return true
	if last:
		return false
	var edge := _edge(car.target, car.route[car.step_idx], car.route[car.step_idx + 1])
	if edge == null:
		return false
	_set_curve(car, edge)
	var excess := car.s - car.cut
	car.s = car.cut
	_cross(car, excess)
	return true


func tick(dt: float) -> void:
	if not enabled or net == null or dt <= 0.0:
		return
	dt = minf(dt, 0.1)
	sim_time += dt
	_spawn_delay -= dt
	if _spawn_delay <= 0.0 and agents.size() < max_vehicles:
		_spawn()
		_spawn_delay = 0.8
	_queues.clear()
	_occupied.clear()
	_priority.clear()
	for car: Agent in agents:
		if car.in_node != 0:
			_occupy(car)
			continue
		_enqueue(car, car.lane)
		if car.lat_t < 1.0:
			_enqueue(car, car.lat_from)
		if car.cut - car.s <= 18.0 and car.step_idx + 1 < car.route.size() and Lanes.traffic_control(net, car.target).control == "yield" and not Lanes.is_yield_arm(net, car.target, car.seg):
			var edge := _edge(car.target, car.route[car.step_idx], car.route[car.step_idx + 1])
			if edge != null:
				_priority.get_or_add(car.target, []).append(edge)
	var totals := {}
	var survivors: Array[Agent] = []
	for car: Agent in agents:
		if not _advance(car, dt):
			continue
		survivors.append(car)
		var stat: Vector2 = totals.get(car.seg, Vector2.ZERO)
		totals[car.seg] = stat + Vector2(1.0, minf(1.0, car.speed / car.max_speed))
	agents = survivors
	_congestion.clear()
	for sid: int in totals:
		var stat: Vector2 = totals[sid]
		var space: float = net.lut(sid).length * net.profile_of(sid).lanes.size()
		var density := minf(1.0, stat.x * 8.0 / maxf(space, 1.0))
		_congestion[sid] = clampf(density * 0.55 + (1.0 - stat.y / stat.x) * 0.45, 0.0, 1.0)


func congestion_of(sid: int) -> float:
	return _congestion.get(sid, 0.0)


func agent_count() -> int:
	return agents.size()


func _surface(car: Agent, lut: Lut, station: float) -> Vector3:
	var point := lut.at(station)
	var start := _entry(car.seg, car.lane)
	var blend := minf(12.0, (car.cut - start) * 0.5)
	var along := station if car.direction == 1 else lut.length - station
	var after := along - start
	var before := car.cut - along
	if blend > 0.01 and minf(after, before) < blend:
		var seg = net.segments[car.seg]
		var entry: int = seg.a if car.direction == 1 else seg.b
		var nid := entry if after < before else car.target
		if net.trim(car.seg, nid) > 0.01 and net.nodes[nid].overrides.get("flat", false):
			point.y = lerpf(net.nodes[nid].pos.y, point.y, smoothstep(0.0, blend, minf(after, before)))
	return point


func pose_of(car: Agent) -> Dictionary:
	var pos: Vector3
	var direction: Vector3
	if car.in_node != 0:
		pos = car.curve.at_t(car.conn_t)
		direction = Bezier.derivative(car.conn.p0, car.conn.p1, car.conn.p2, car.conn.p3, car.conn_t).normalized()
		if direction.is_zero_approx():
			direction = car.curve.tangent_t(car.conn_t)
	else:
		var lut: Lut = net.lut(car.seg)
		var station := car.s if car.direction == 1 else lut.length - car.s
		var tangent := lut.tangent(station)
		var lanes: Array = net.profile_of(car.seg).lanes
		var offset := lerpf(lanes[car.lat_from].x, lanes[car.lane].x, smoothstep(0.0, 1.0, car.lat_t))
		pos = _surface(car, lut, station) + Bezier.right_of(tangent) * offset
		var before := _surface(car, lut, maxf(0.0, station - 0.35))
		var after := _surface(car, lut, minf(lut.length, station + 0.35))
		direction = (after - before).normalized() * car.direction
	return {"pos": pos, "dir": direction, "color": PALETTE[car.color_idx], "length": car.length, "width": car.width}
