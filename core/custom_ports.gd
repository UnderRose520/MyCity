extends RefCounted
## Endpoints are paired for naming only. No travel edges are created here.
## A manual list replaces the inferred list so that an unpaired stub can be
## intentionally excluded. Persist settings, never inferred point positions.

const MAX_SEPARATION := 0.35
const AMBIGUITY := 1.12


static func settings(report: Dictionary, previous := {}) -> Dictionary:
	var copy := previous.duplicate(true)
	copy.version = 1
	copy.ports = report.ports.duplicate(true)
	return copy


static func valid_id(value) -> bool:
	return value is String and not value.strip_edges().is_empty() and not ">" in value


static func _lane(value) -> bool:
	return (value is int or value is float) and value >= 0 and value <= 6 and value == int(value)


static func valid(config) -> bool:
	if not config is Dictionary or config.get("version",1) != 1:
		return false
	if config.get("vehicle","any") not in ["any","car","bus"]:
		return false
	for key in ["blocked","mainlines"]:
		if not config.get(key,[]) is Array:
			return false
		for id in config.get(key,[]):
			if not valid_id(id):
				return false
	if not config.has("ports"):
		return true
	if not config.ports is Array:
		return false
	var used := {"id":{}, "entry":{}, "exit":{}}
	for port in config.ports:
		if not port is Dictionary:
			return false
		for key in used:
			var id = port.get(key)
			if not valid_id(id) or used[key].has(id):
				return false
			used[key][id] = true
		if not _lane(port.get("entry_lane",0)) or not _lane(port.get("exit_lane",0)):
			return false
	return true


# Recognise end extensions and cuts in either declaration direction. A ramp
# attached partway along another road does not turn that road into a seam.
static func _chains(roads: Dictionary) -> Dictionary:
	var incoming := {}
	var outgoing := {}
	for id in roads:
		var r: Dictionary = roads[id]
		for side: String in ["source","target"]:
			var host: String = r.get(side,"")
			if not roads.has(host) or host == id:
				continue
			var start := side == "source"
			if r.get(side+"_t",-1.0) != (1.0 if start else 0.0):
				continue
			# An anchored turn at the very tip need not consume a free port.
			var other := "target" if start else "source"
			if r.get(side+"_lane",0) != 0 and r.get(other,"") != "":
				continue
			var a: String = host if start else id
			var b: String = id if start else host
			outgoing[a] = "" if outgoing.has(a) and outgoing[a] != b else b
			incoming[b] = "" if incoming.has(b) and incoming[b] != a else a
	var chains := {}
	var roots := {}
	var seams := {}
	for id in roads:
		if incoming.has(id) or roads[id].get("source","") != "":
			continue
		var last: String = id
		var members := [last]
		while outgoing.has(last) and incoming.get(outgoing[last]) == last:
			var next: String = outgoing[last]
			seams[last] = next
			members.append(next)
			last = next
		if outgoing.has(last) or roads[last].get("target","") != "":
			continue
		var a: Vector3 = roads[id].points[0]
		var b: Vector3 = roads[last].points[-1]
		chains[id] = {"entry":id, "exit":last, "a":a, "b":b, "span":a.distance_to(b)}
		for member in members:
			roots[member] = id
	return {"chains":chains, "roots":roots, "seams":seams}


static func _offer(nearest: Dictionary, id: String, other: String, score: float) -> void:
	var best: Dictionary = nearest.get(id,{"score":INF,"second":INF})
	if score < best.score:
		best.second = best.score
		best.score = score
		best.id = other
	else:
		best.second = minf(best.second,score)
	nearest[id] = best


static func _infer(chains: Dictionary, problems: Array) -> Array:
	var ids := chains.keys()
	ids.sort()
	var nearest := {}
	# A candidate's exit must be within 35% of *both* chord lengths.
	# Cull only by the larger, projected search box, then use exact 3D scores.
	const CELL := 128.0
	var exits := {}
	for j in ids.size():
		var end: Vector3 = chains[ids[j]].b
		var cell := Vector2i(floori(end.x/CELL),floori(end.z/CELL))
		if not exits.has(cell):exits[cell]=[]
		exits[cell].append(j)
	for i in ids.size():
		var a: Dictionary = chains[ids[i]]
		var radius: float = a.span*MAX_SEPARATION+0.001
		var low := Vector2i(floori((a.a.x-radius)/CELL),floori((a.a.z-radius)/CELL))
		var high := Vector2i(floori((a.a.x+radius)/CELL),floori((a.a.z+radius)/CELL))
		var candidates := []
		if (high.x-low.x+1)*(high.y-low.y+1) >= ids.size():
			candidates=range(i+1,ids.size())
		else:
			for x in range(low.x,high.x+1):
				for z in range(low.y,high.y+1):
					for j in exits.get(Vector2i(x,z),[]):
						if j>i:candidates.append(j)
			candidates.sort()
		for j in candidates:
			var b: Dictionary = chains[ids[j]]
			# Both cross-end distances must fit the shorter chord. This is
			# invariant to rigid motion, uniform scaling and driving side.
			var span := minf(a.span,b.span)
			if span < 0.01:
				continue
			var score := maxf(a.a.distance_squared_to(b.b),a.b.distance_squared_to(b.a))
			if score <= span*span*MAX_SEPARATION*MAX_SEPARATION:
				_offer(nearest,a.entry,b.entry,score)
				_offer(nearest,b.entry,a.entry,score)
	var matches := {}
	for id in nearest:
		var best: Dictionary = nearest[id]
		if best.second > best.score*AMBIGUITY*AMBIGUITY:
			matches[id] = best.id
	var ports := []
	for id in ids:
		var other = matches.get(id)
		if other == null or matches.get(other) != id:
			problems.append({"code":"ambiguous_port" if nearest.has(id) else "unpaired_port",
				"id":id,"t":0.0,"pos":chains[id].a,"exit":chains[id].exit})
			continue
		ports.append({"id":"p-"+id,"entry":id,"exit":chains[other].exit,
			"entry_lane":0,"exit_lane":0})
	return ports


static func wrong_pairs(parts: Dictionary, ports: Array, roads: Dictionary) -> Dictionary:
	# A port pairs the start of one through chain with the end of its
	# return chain. Forks and endpoint extensions can be open in one direction.
	var tails := {}
	for chain in parts.chains.values():
		tails[chain.exit]=chain.entry
	var by_entry := {}
	var partners := {}
	for p in ports:by_entry[p.entry]=p.exit
	for r in roads.values():
		var host: String=r.get("opposite","")
		if host.is_empty():continue
		if not partners.has(host):partners[host]=[]
		partners[host].append(r.id)
		partners[r.id]=[host]
	var wrong := {}
	for p in ports:
		if not roads.has(p.entry) or not roads.has(p.exit):continue
		var other: String=tails.get(p.exit,"")
		var bad: bool = parts.seams.has(p.exit) or (parts.roots.has(p.entry) and parts.roots[p.entry]!=p.entry)
		if parts.chains.has(p.entry) and not other.is_empty():
			var a: Dictionary=parts.chains[p.entry]
			var b: Dictionary=parts.chains[other]
			var linked: bool=other in partners.get(p.entry,[])
			# A hand-corrected, curved carriageway can legitimately have
			# wider separation than automatic inference allows. Its return
			# end must still be on the nearer side of the approach.
			var far: bool=a.a.distance_to(b.b)>a.a.distance_to(b.a) or b.a.distance_to(a.b)>b.a.distance_to(a.a)
			bad = bad or p.entry==other or (by_entry.has(other) and by_entry[other]!=a.exit)
			bad = bad or (not linked and (far or partners.has(p.entry) or partners.has(other)))
			if linked:bad = bad or a.a.direction_to(a.b).dot(b.a.direction_to(b.b))>=0
		if bad:wrong[p.id]={"code":"wrong_pair","id":p.entry,"exit":p.exit,"pos":roads[p.entry].points[0]}
	return wrong


static func resolve(roads: Dictionary, config: Dictionary, prior := {}) -> Dictionary:
	var parts := _chains(roads)
	var problems := []
	var ports := []
	var paired := false
	if config.has("ports"):
		for p in config.ports:
			ports.append({"id":p.id,"entry":p.entry,"exit":p.exit,
				"entry_lane":int(p.get("entry_lane",0)),"exit_lane":int(p.get("exit_lane",0))})
	elif prior.get("auto",false) and prior.chains == parts.chains:
		ports = prior.ports
		problems = prior.pairing_problems.duplicate()
	else:
		paired = true
		ports = _infer(parts.chains,problems)
	var pairing_problems := problems.duplicate()
	var invalid := wrong_pairs(parts,ports,roads)
	problems.append_array(invalid.values())
	var main := {}
	var selected: Array = config.get("mainlines",[]).duplicate()
	# In auto mode a free-standing, unpaired carriageway may be a third
	# mainline. A manual list can explicitly leave a collector internal.
	if not config.has("ports"):
		selected.append_array(parts.chains.keys())
	else:
		# A hand-picked list may exclude a collector. An additional pair
		# created by the divided tool must never become a shortcut.
		var pinned := {}
		for p in ports:pinned[p.entry]=true
		for r in roads.values():
			var host: String=r.get("opposite","")
			if host.is_empty():continue
			for key in [host,r.id]:
				selected.append(key)
				if not pinned.has(key):problems.append({"code":"unpaired_port","id":key})
	for port in ports:
		for side in ["entry","exit"]:
			selected.append(port[side])
	for id in selected:
		if not roads.has(id):
			problems.append({"code":"missing_port_road","id":id})
			continue
		main[parts.roots.get(id,id)] = true
	for id in parts.roots:
		if main.has(parts.roots[id]):
			main[id] = true
	if ports.size() < 2:
		problems.append({"code":"insufficient_ports"})
	var previous := {}
	for head in parts.seams:
		previous[parts.seams[head]] = head
	return {"ports":ports, "main":main, "seams":parts.seams, "previous":previous, "problems":problems,"invalid":invalid,
		"chains":parts.chains, "pairing_problems":pairing_problems, "auto":not config.has("ports"), "paired":paired}
