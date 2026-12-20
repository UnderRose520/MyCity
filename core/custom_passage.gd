extends RefCounted
## Directed audit for an all-custom network. The caller owns the road snapshots
## and marks in-place edits dirty, just as in Inspect.update_local.
const Ports = preload("res://core/custom_ports.gd")
const Lane = preload("res://core/custom_lane.gd")

var stats := {}
var _lanes := {}
var _bindings := {}
var _entries := {}
var _config := {}
var _resolved := {}
var _out := {}
var _in := {}
var _blocked := {}
var _vehicle := "any"


static func analyze(roads: Array, config = {}) -> Dictionary:
	return new().rebuild(roads,config)


func rebuild(roads: Array, config = {}) -> Dictionary:
	_reset()
	return update_local(roads,{},config)


func _reset() -> void:
	_lanes.clear()
	_bindings.clear()
	_entries.clear()
	_resolved.clear()
	_out.clear()
	_in.clear()


func update_local(roads: Array, dirty: Dictionary, config = {}) -> Dictionary:
	stats = {"rebuilt":[],"rebound":[],"searched":[],"reused":[],"dependencies":{},"paired":false}
	var result := {"mode":"manual" if config is Dictionary and config.has("ports") else "auto",
		"ports":[],"problems":[],"required":0,"reachable":0,"complete":false,
		"routes":[],"route_ids":{},"paths":{},"failures":{}}
	if not Ports.valid(config):
		result.problems.append({"code":"invalid_config"})
		_reset()
		return result
	var by_id := {}
	for road: Dictionary in roads:
		if road.get("role","custom") != "custom" or not Ports.valid_id(road.get("id")) or by_id.has(road.id):
			result.problems.append({"code":"invalid_road","id":road.get("id","")})
			_reset()
			return result
		if road.points.size() < 2:
			result.problems.append({"code":"missing_endpoint","id":road.id})
			continue
		by_id[road.id] = road
	var changed := dirty.duplicate()
	for id in _lanes.keys():
		if not by_id.has(id):
			changed[id] = true
			_lanes.erase(id)
			_bindings.erase(id)
	var ids := by_id.keys()
	ids.sort()
	for id in ids:
		if changed.has(id) or not _lanes.has(id) or not is_same(by_id[id],_lanes[id].road):
			_lanes[id] = Lane.new(by_id[id])
			changed[id] = true
			stats.rebuilt.append(id)
	var settings_changed: bool = config != _config
	if settings_changed or not changed.is_empty() or _resolved.is_empty():
		var prior := _resolved
		_config = config.duplicate(true)
		_vehicle = config.get("vehicle","any")
		_blocked.clear()
		for id in config.get("blocked",[]):
			_blocked[id] = true
		_resolved = Ports.resolve(by_id,config,prior)
		stats.paired = _resolved.paired
		if settings_changed or prior.is_empty() or prior.ports != _resolved.ports \
				or prior.main != _resolved.main or prior.seams != _resolved.seams or prior.invalid != _resolved.invalid:
			_entries.clear()
	result.ports = _resolved.ports.duplicate(true)
	result.problems.append_array(_resolved.problems.duplicate(true))
	result.required = result.ports.size()*(result.ports.size()-1)
	var outgoing_changes := _graph(ids,changed,result.problems)
	var changed_ids := changed.keys()
	for start in result.ports:
		var entry: Dictionary = _entries.get(start.id,{})
		if entry.is_empty() or changed_ids.any(func(id): return entry.dependencies.has(id)) \
				or outgoing_changes.any(func(id): return entry.departures.has(id)):
			entry = _search(start,result.ports)
			_entries[start.id] = entry
			stats.searched.append(start.id)
		else:
			stats.reused.append(start.id)
		stats.dependencies[start.id] = entry.dependencies.keys()
		result.paths.merge(entry.paths.duplicate(true))
		result.failures.merge(entry.failures.duplicate(true))
		result.route_ids.merge(entry.route_ids)
		# A new turn on a third mainline can change the explanation for
		# a missing direction without changing any direct paths.
		if not entry.failures.is_empty():
			_explain_detours(entry,result.failures)
	result.routes = result.paths.keys()
	result.routes.sort()
	result.reachable = result.routes.size()
	result.complete = result.required > 0 and result.reachable == result.required and result.problems.is_empty()
	return result


# Recheck only bindings with a dirty owner or host. A new/deleted branch
# changes its upstream host's outgoing edges even if that host is unchanged.
func _graph(ids: Array, changed: Dictionary, problems: Array) -> Array:
	var old := _out
	_out = {}
	_in = {}
	for id in ids:
		_out[id] = []
		_in[id] = []
	for id in ids:
		var r: Dictionary = _lanes[id].road
		var links: Dictionary = _bindings.get(id,{})
		for side: String in ["source","target"]:
			var host: String = r.get(side,"")
			if host.is_empty():
				links.erase(side)
				continue
			if changed.has(id) or changed.has(host) or not links.has(side):
				links[side] = _lanes[id].binding(side,_lanes)
				stats.rebound.append([id,side])
			var joint: Dictionary = links[side]
			if not joint.rejected.is_empty():
				problems.append_array(joint.rejected.duplicate(true))
			elif not joint.error.is_empty():
				problems.append(joint.error.duplicate(true))
			if not _lanes.has(host):
				continue
			var start := side == "source"
			var a: String = host if start else id
			var b: String = id if start else host
			var pairs := []
			for pair in joint.pairs:
				pairs.append(pair if start else [pair[1],pair[0]])
			_out[a].append({"to":b,"leave":joint.at if start else 1.0,
				"join":0.0 if start else joint.at,"pairs":pairs,"error":joint.error,
				"rejected":joint.rejected,"start":start})
			_in[b].append(a)
		_bindings[id] = links
	var affected := []
	for id in ids:
		if old.get(id,[]) != _out[id]:
			affected.append(id)
	return affected


# Keep invalid joints in this topology-only pass. They can explain a failure,
# but are never traversable. Dependencies include branches that are currently
# closed, so repairing a previously impossible path also refreshes its entry.
func _walk(id: String, forward: bool, direct := true, departures := {}) -> Dictionary:
	var seen := {id:true}
	var stack := [id]
	var own := {id:true}
	var chain: Dictionary = _resolved.seams if forward else _resolved.previous
	var segment := id
	while chain.has(segment) and not own.has(chain[segment]):
		segment = chain[segment]
		own[segment] = true
	while not stack.is_empty():
		var current: String = stack.pop_back()
		var terminal: bool = direct and _resolved.main.has(current) and not own.has(current)
		if forward and not terminal:
			departures[current] = true
		for item in (_out if forward else _in).get(current,[]):
			var next: String = item.to if forward else item
			if terminal and chain.get(current) != next:
				continue
			if not seen.has(next):
				stack.append(next)
				seen[next] = true
	return seen


func _explain_detours(entry: Dictionary, failures: Dictionary) -> void:
	for key in entry.failures:
		var failure: Dictionary = failures[key]
		if failure.code != "disconnected" or not failure.has("target"):
			continue
		var upstream := _walk(failure.target,false,false)
		for id in entry.dependencies:
			if not entry.departures.has(id) and upstream.has(id):
				failures[key] = _lanes[id].failure("indirect",0,0.0)
				failures[key].target = failure.target
				break


func _disconnected(start: Dictionary, end: Dictionary, deps: Dictionary) -> Dictionary:
	var failure: Dictionary = _lanes[start.entry].failure("disconnected",start.entry_lane,0.0)
	# A single dangling connector gives a more useful location than the
	# origin. Do not guess between competing unfinished branches.
	var stubs := []
	for id in deps:
		if not _resolved.main.has(id) and _out[id].is_empty():
			stubs.append(id)
	if stubs.size() == 1:
		var stub: String = stubs[0]
		var joint: Dictionary = _bindings[stub].get("target",{})
		failure = _lanes[stub].failure("disconnected",0,1.0) if joint.is_empty() else joint.error.duplicate()
	failure.target = end.exit
	return failure


func _search(start: Dictionary, ports: Array) -> Dictionary:
	var departures := {}
	var deps := _walk(start.entry,true,true,departures)
	var result := {"dependencies":deps,"departures":departures,"paths":{},"failures":{},"route_ids":{}}
	for end in ports:
		if start.id == end.id:
			continue
		var key: String = start.id+">"+end.id
		if _resolved.invalid.has(start.id) or _resolved.invalid.has(end.id):
			result.failures[key] = _resolved.invalid.get(start.id,_resolved.invalid.get(end.id))
			continue
		for id in [start.entry,start.exit,end.entry,end.exit]:
			if not _lanes.has(id):
				result.failures[key] = {"code":"missing_port_road","id":id}
				break
		if result.failures.has(key):
			continue
		if not deps.has(end.exit):
			result.failures[key] = _disconnected(start,end,deps)
			continue
		var attempt := _route(start,end,_walk(end.exit,false))
		if attempt.has("path"):
			result.paths[key] = attempt.path
			result.route_ids[key] = attempt.path[maxi(0,attempt.path.size()-2)].id
		else:
			result.failures[key] = attempt
	return result


static func _step(state: Dictionary, until: float) -> Dictionary:
	return {"id":state.id,"lane":state.lane,"from_t":state.t,"to_t":until}


static func _trace(state: Dictionary, until: float) -> Array:
	var path := [_step(state,until)]
	while state.has("prev"):
		var leave: float = state.leave
		state = state.prev
		path.append(_step(state,leave))
	path.reverse()
	return path


# A destination mainline may be followed across its cuts, but never left
# for another turn. Only an exact declared end-to-start seam continues it.
func _route(start: Dictionary, end: Dictionary, toward: Dictionary) -> Dictionary:
	var goal := {end.exit:true}
	var cursor: String = end.exit
	var prior: Dictionary = _resolved.previous
	while prior.has(cursor) and not goal.has(prior[cursor]):
		cursor = prior[cursor]
		goal[cursor] = true
	var initial: Lane = _lanes[start.entry]
	var queue := []
	for lane in range(1,initial.count(0.0)+1) if start.entry_lane == 0 else [start.entry_lane]:
		queue.append({"id":start.entry,"lane":lane,"t":0.0})
	var visited := {}
	var index := 0
	var failure := initial.failure("disconnected",start.entry_lane,0.0)
	while index < queue.size():
		var state: Dictionary = queue[index]
		index += 1
		var key := [state.id,state.lane,state.t]
		if visited.has(key):
			continue
		visited[key] = true
		var current: Lane = _lanes[state.id]
		if state.id == end.exit:
			if state.t == 1.0:
				failure = _prefer(failure,current.failure("zero_run",state.lane,state.t))
				continue
			var reason := current.obstruction(state.lane,state.t,1.0,_vehicle,_blocked)
			if not reason.is_empty():
				failure = _prefer(failure,reason)
			elif end.exit_lane != 0 and state.lane != end.exit_lane:
				failure = _prefer(failure,current.failure("lane_mismatch",end.exit_lane,1.0))
			else:
				return {"path":_trace(state,1.0)}
			continue
		for edge in _out[state.id]:
			if not toward.has(edge.to):
				continue
			var seam: bool = _resolved.seams.get(state.id) == edge.to and edge.leave == 1.0 and edge.join == 0.0
			if not seam and (goal.has(state.id) or (_resolved.main.has(edge.to) and not goal.has(edge.to))):
				failure = _prefer(failure,_lanes[edge.to].failure("indirect",0,edge.join))
				continue
			var bad_pair := false
			for issue in edge.rejected:
				if state.lane == (issue.host_lane if edge.start else issue.lane):
					bad_pair = true
					failure = _prefer(failure,issue)
					break
			if bad_pair:
				continue
			if not edge.error.is_empty():
				if not edge.rejected.is_empty():
					failure = _prefer(failure,current.failure("lane_mismatch",state.lane,edge.leave))
					continue
				failure = _prefer(failure,edge.error)
				continue
			var matched := false
			for pair in edge.pairs:
				if state.lane != pair[0]:
					continue
				matched = true
				if state.t == edge.leave:
					failure = _prefer(failure,current.failure("zero_run",state.lane,state.t))
					continue
				# Both end declarations must agree on a tip-to-tip pair.
				# A valid reverse declaration cannot override a bad forward one.
				if edge.leave == 1.0 and edge.join == 0.0:
					var other_id: String = state.id if edge.start else edge.to
					var other: Dictionary = _bindings[other_id].get("target" if edge.start else "source",{})
					if other.get("host") == (edge.to if edge.start else state.id):
						if not other.error.is_empty():
							failure = _prefer(failure,other.error)
							continue
						var expected: Array = [pair[1],pair[0]] if edge.start else pair
						if other.at != (0.0 if edge.start else 1.0) or not other.pairs.has(expected):
							failure = _prefer(failure,current.failure("lane_mismatch",state.lane,edge.leave))
							continue
				var reason := current.obstruction(state.lane,state.t,edge.leave,_vehicle,_blocked)
				if not reason.is_empty():
					failure = _prefer(failure,reason)
					continue
				queue.append({"id":edge.to,"t":edge.join,"lane":pair[1],
					"prev":state,"leave":edge.leave})
			if not matched:
				var needed: int = edge.pairs[0][0]
				var reason := current.obstruction(needed,edge.leave,edge.leave,_vehicle,_blocked)
				if reason.is_empty():
					reason = current.failure("lane_mismatch",needed,edge.leave)
				failure = _prefer(failure,reason)
	return failure


static func _prefer(old: Dictionary, reason: Dictionary) -> Dictionary:
	# Prefer a specific broken anchor or closure to a different lane that
	# could not take the same turn, or a theoretical indirect alternative.
	const RANK := {"disconnected":0,"indirect":1,"lane_mismatch":2,
		"lateral_gap":4,"level_gap":4,"joint_gap":4}
	return reason if RANK.get(reason.code,3) > RANK.get(old.code,3) else old
