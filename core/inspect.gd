extends RefCounted
const Lang = preload("res://core/i18n.gd")
## Read-only alignment audit. All distances in metres. Height differences
## refer to pavement surfaces; this does not assume a particular girder depth.

const Section = preload("res://core/section.gd")
const Siblings = preload("res://core/sibling_mouth.gd")
const Boundary = preload("res://core/fork_boundary.gd")
const Passage = preload("res://core/custom_passage.gd")
const MAX_GRADE := 10.0
const MIN_GAP := 6.0
const GRID := 20.0
const LANE := 3.6
const LANE_EPS := 0.001


class Track:
	var index: int
	var id: String
	var title: String
	var role: String
	var entry: String
	var exit: String
	var lanes: int
	var width: float # Offset of the fixed left edge from the original path.
	var extent: float # Maximum offset on either side for the broad-phase test.
	var counts: PackedFloat32Array
	var source: Dictionary
	var pts: PackedVector3Array
	var flat: PackedVector2Array
	var tangent: PackedVector2Array
	var left: PackedVector2Array
	var right: PackedVector2Array
	var station: PackedFloat32Array
	var bounds: Array[Rect2] = []
	var links: Array = []
	var joins: Dictionary = {}
	var blocked: Array[Vector2] = []
	var first_open := 7
	var profile := {}
	var cells := {}
	var fork_end := false
	var mouth_hosts := {}

	func _init(road: Dictionary, number: int, joined_end := false) -> void:
		source = road
		fork_end = joined_end
		index = number
		id = road.id
		title = road.get("name", id)
		role = road.get("role", "custom")
		entry = road.get("from", "")
		exit = road.get("to", "")
		lanes = road.get("lanes", 1)
		width = lanes * LANE * 0.5 + 1.0
		extent = width
		for lane in range(1,7):
			if Section.drivable(road, lane):
				first_open = lane
				break
		pts = road.points
		for p in pts:
			flat.append(Vector2(p.x, p.z))
		for i in flat.size():
			var d := flat[mini(i+1, flat.size()-1)] - flat[maxi(i-1,0)]
			var count := Section.count_at(road,i)
			counts.append(count)
			var side := d.normalized().orthogonal()
			var outer := width + (count - lanes) * LANE
			extent = maxf(extent,outer)
			if road.has("fork_side") or fork_end:
				var axis := Vector3(-side.x,0,-side.y)
				var l := Boundary.edge(road,i,-1,pts[i]-axis*width)
				var r := Boundary.edge(road,i,1,pts[i]+axis*outer)
				left.append(Vector2(l.x,l.z))
				right.append(Vector2(r.x,r.z))
				extent = maxf(extent,maxf(l.distance_to(pts[i]),r.distance_to(pts[i])))
			else:
				left.append(flat[i] + side * (width - 0.02))
				right.append(flat[i] - side * (outer - 0.02))
		station.append(0.0)
		for i in pts.size() - 1:
			var d := flat[i+1] - flat[i]
			var unit := d.normalized()
			tangent.append(unit)
			station.append(station[i] + d.length())
			var box := Rect2(left[i], Vector2.ZERO)
			bounds.append(box.expand(right[i]).expand(left[i+1]).expand(right[i+1]))
			if minf(counts[i], counts[i+1]) < first_open - LANE_EPS:
				var a := station[i]
				var b := station[i+1]
				if counts[i] >= first_open - LANE_EPS:
					a = lerpf(a, b, inverse_lerp(counts[i],counts[i+1],float(first_open)))
				elif counts[i+1] >= first_open - LANE_EPS:
					b = lerpf(a, b, inverse_lerp(counts[i],counts[i+1],float(first_open)))
				if not blocked.is_empty() and blocked[-1].y >= a:
					blocked[-1].y = b
				else:
					blocked.append(Vector2(a,b))

	func audit_profile(report: Dictionary) -> void:
		if profile.is_empty():
			profile = {"length":0.0, "grade":0.0, "issues":[]}
			_profile(profile)
		report.length += profile.length
		report.grade = maxf(report.grade, profile.grade)
		for issue in profile.issues:
			report.issues.append(issue.duplicate())

	func _profile(report: Dictionary) -> void:
		var lowest := pts[0]
		var steepest := 0.0
		var at := pts[0]
		var peak := 0
		for i in pts.size() - 1:
			var p := pts[i]
			var q := pts[i+1]
			report.length += p.distance_to(q)
			var slope := 100.0 * absf(p.y - q.y) / maxf(0.001, flat[i].distance_to(flat[i+1]))
			if slope > steepest:
				steepest = slope
				at = (p + q) * 0.5
				peak = i
			if q.y < lowest.y:
				lowest = q
		report.grade = maxf(report.grade, steepest)
		if steepest > MAX_GRADE + 0.01:
			var accepted:bool=source.get("grade_override",false)
			var description:=Lang.tr_text("纵坡 %.1f%% 超过 %.0f%% 建议值","Grade %.1f%% exceeds the %.0f%% recommendation")%[steepest,MAX_GRADE]
			if accepted:description+=Lang.tr_text(" · 已确认保留"," · explicitly kept")
			var issue := problem(description, at)
			issue.merge({"code":"grade","grade_percent":steepest,"limit":MAX_GRADE,"span":peak,
				"station":(station[peak]+station[peak+1])*0.5,"from_y":pts[peak].y,"to_y":pts[peak+1].y,
				"severity":"advisory","grade_override":accepted})
			report.issues.append(issue)
		if lowest.y < -0.1:
			report.issues.append(problem(Lang.tr_text("路面低于地面 %.1f m") % -lowest.y, lowest))
		if station[-1] < 0.01:
			report.issues.append(problem(Lang.tr_text("道路长度不足"), at))
		if not blocked.is_empty():
			var pos := clampi(station.bsearch(blocked[0].x),0,pts.size()-1)
			report.issues.append(problem(Lang.tr_text("部分路段无可通行车道") if blocked[0].y < station[-1] or blocked[0].x > 0 else Lang.tr_text("无可通行车道"), pts[pos]))

	func problem(text: String, pos: Vector3) -> Dictionary:
		return {"id":id, "text":title + " · " + text, "pos":pos}

	# Locate an endpoint by its declared station, or project a generated ramp to
	# the intended mainline. Never weld arbitrary roads by XZ proximity alone.
	func anchor(p: Vector3, heading: Vector2, fraction: float, lane: int) -> Dictionary:
		if lane < 0 or lane > 6 or fraction > 1.0:
			return {}
		var xy := Vector2(p.x, p.z)
		var best := INF
		var hit := {}
		var span := pts.size() - 1
		var first := 0
		var end := span
		if fraction >= 0.0:
			first = mini(floori(fraction * span), span - 1)
			end = first + 1
		for i in range(first, end):
			var dir := tangent[i]
			var t := fraction * span - i
			if fraction < 0.0:
				var run := maxf(0.0001, flat[i+1].distance_to(flat[i]))
				t = clampf((xy - flat[i]).dot(dir) / run, 0.0, 1.0)
			var delta := xy - flat[i].lerp(flat[i+1], t)
			if delta.length_squared() >= best:
				continue
			if absf(lerpf(pts[i].y, pts[i+1].y, t) - p.y) > 0.7:
				continue
			if dir.dot(heading) < 0.15 or absf(dir.dot(delta)) > 1.1:
				continue
			var across := dir.cross(delta)
			var count := lerpf(counts[i],counts[i+1],t)
			if across < -width + 0.4 or across > width + (count - lanes) * LANE - 0.4:
				continue
			if lane > 0 and absf(across - (lane - 0.5 * (lanes + 1)) * LANE) > 1.0:
				continue
			best = delta.length_squared()
			hit = {"at":lerpf(station[i], station[i+1], t), "count":count, "across":across}
		return hit

	# A hand-drawn connector selects a lane explicitly. A template follows
	# the lane under its endpoint; a split at a cut may span several lanes.
	func connection_error(hit: Dictionary, lane: int, group_size: int, branch: Dictionary) -> String:
		var centre := float(hit.across) / LANE + (lanes + 1) * 0.5
		var first := lane if lane > 0 else maxi(1, roundi(centre - (group_size-1)*0.5))
		var complete := floori(float(hit.count) + LANE_EPS)
		if first > complete:
			return Lang.tr_text("第 %d 车道未形成") % first
		for j in range(first,mini(complete,first + group_size - 1)+1):
			if Section.drivable(source,j) and (group_size == 1 or Section.drivable(branch, j-first+1)):
				return ""
		if group_size > 1:
			return Lang.tr_text("接缝两侧没有对应的可用车道")
		return Lang.tr_text("第 %d 车道%s") % [first, Lang.tr_text("为应急车道") if Section.kind(source,first)=="shoulder" else Lang.tr_text("已封闭")]

	# The next blocked section terminates only traffic entering upstream of it.
	func available_until(at: float) -> float:
		for gap in blocked:
			if gap.y > at:
				return gap.x
		return station[-1]


var stats: Dictionary = {}
var _known := {}
var _grid := {}
var _hits: Array = []
var _language := ""
var _passage := Passage.new()


## Full reference: no persistent cache, single-pass spatial sweep.
static func analyze(roads: Array, config = {}) -> Dictionary:
	return new()._run(roads, {}, false, true, config)


func rebuild(roads: Array, config = {}) -> Dictionary:
	_known.clear()
	_grid.clear()
	_hits.clear()
	_language = Lang.code
	return _run(roads, {}, true, true, config)


## dirty contains changed road IDs, including geometry following a moved host.
## Deletions and replacements are also detected by identity. In-place edits
## must be flagged. Never hold references to the caller's mutable road array.
func update_local(roads: Array, dirty: Dictionary, config = {}) -> Dictionary:
	if _language.is_empty():
		return rebuild(roads,config)
	return _run(roads, dirty, true, false, config)


func _run(roads: Array, dirty: Dictionary, cached: bool, full: bool, config) -> Dictionary:
	stats = {"full":full, "roads":roads.size(), "rebuilt":0, "checked":0, "segments":0,
		"candidates":0, "overlap_tests":0, "reused_hits":0, "grid_cells":0}
	var report := {"length":0.0, "grade":0.0, "clearance":-1.0, "reachable":0,
		"required":0, "issues":[], "routes":[], "route_ids":{}}
	var tracks: Array[Track] = []
	var lookup := {}
	var ports := {}
	var changed := {}
	var old_joins := {}
	var ends := Boundary.ends(roads)
	var relabel := _language != Lang.code
	_language = Lang.code
	var last := -1
	for road: Dictionary in roads:
		if road.points.size() < 2:
			report.issues.append({"id":road.id, "pos":Vector3.ZERO, "text":Lang.tr_text("道路缺少端点")})
			continue
		var track: Track = _known.get(road.id)
		if track == null or dirty.has(road.id) or not is_same(road,track.source) or track.fork_end!=ends.has(road.id):
			track = Track.new(road, tracks.size(),ends.has(road.id))
			changed[track] = true
			stats.rebuilt += 1
		else:
			# Orientation and tie breaking depend on the original road order.
			if track.index < last:
				return rebuild(roads,config)
			last = track.index
			track.index = tracks.size()
			track.links.clear()
			old_joins[track] = track.joins
			track.joins = {}
			# Locale changes leave all strip geometry and contact points valid.
			# Only profiles carrying translated warnings need another pass.
			if relabel or track.title != road.get("name",track.id):
				track.title = road.get("name",track.id)
				if not track.profile.issues.is_empty():
					track.profile.clear()
		tracks.append(track)
		lookup[track.id] = track
		if track.role != "custom":
			for key in [track.entry, track.exit]:
				if not key.is_empty():
					ports[key] = true
		track.audit_profile(report)
	for parent in ends:
		var issue := Boundary.issue(lookup[parent].source if lookup.has(parent) else {},ends[parent])
		if not issue.is_empty():
			issue.text = str(issue.id)+" · "+Lang.tr_text("未顺接，请检查方向与车道")
			report.issues.append(issue)
	for track in tracks:
		if track.role == "main":
			continue
		if not track.source.get("mouths",[]).is_empty() or not track.mouth_hosts.is_empty():
			var current: Dictionary={}
			for cut in track.source.get("mouths",[]):
				var host: Track=lookup.get(cut.host)
				if host==null: continue
				current[host.id]=host.source
				if changed.has(host) or not is_same(track.mouth_hosts.get(host.id),host.source):
					changed[track]=true
			if current.size()!=track.mouth_hosts.size(): changed[track]=true
			track.mouth_hosts=current
		_attach(track, track.source, tracks, lookup, true, report)
		_attach(track, track.source, tracks, lookup, false, report)
	_attach_parallel_tails(tracks, lookup)
	for track in tracks:
		# An unchanged branch may have acquired a different host, so the
		# merge/diverge exemption for an otherwise clean pair can change.
		if old_joins.has(track) and old_joins[track] != track.joins:
			changed[track] = true
	if roads.all(func(r): return r.get("role","custom") == "custom"):
		var passage := _passage.rebuild(roads,config) if full else _passage.update_local(roads,dirty,config)
		report.merge(passage,true)
		stats.passage = _passage.stats
	else:
		_passage = Passage.new()
		report.required = ports.size() * (ports.size() - 1)
		report.routes = _directions(tracks, report.route_ids)
		report.reachable = report.routes.size()
	if cached:
		_update_space(tracks, lookup, changed, report)
	else:
		_check_space(tracks, report, tracks, {}, false)
	return report


static func _attach(track: Track, road: Dictionary, tracks: Array[Track], lookup: Dictionary,
		start: bool, report: Dictionary, probe := false) -> void:
	var key := "source" if start else "target"
	var declared := str(road.get(key, ""))
	var manual := track.role == "custom"
	if manual and declared.is_empty():
		return
	var fraction := float(road.get(key + "_t", -1.0))
	var lane := int(road.get(key + "_lane", 0))
	var end := 0 if start else -1
	var p := track.pts[end]
	var choices: Array = [lookup.get(declared)] if manual else tracks
	for host: Track in choices:
		if host == null or host == track:
			continue
		if not manual:
			if host.role != "main" or (host.entry != track.entry if start else host.exit != track.exit):
				continue
		var hit := host.anchor(p, track.tangent[end], fraction if manual else -1.0, lane)
		if hit.is_empty():
			continue
		var at: float = hit.at
		var group_size := floori(track.counts[end]) if manual and lane == 0 else 1
		var error := host.connection_error(hit,lane,group_size,road)
		if not error.is_empty():
			report.issues.append(track.problem((Lang.tr_text("起点") if start else Lang.tr_text("终点")) + error,p))
		elif track.counts[end] < track.first_open - LANE_EPS:
			pass # The closure on this branch is reported once in audit_profile.
		elif probe:
			pass # Compute only the candidate merge interval. Hosts are shared, read-only.
		elif start:
			host.links.append([at, track.index, 0.0])
		else:
			track.links.append([track.station[-1], host.index, at])
		# Exempt only the continuous merge/diverge region, not a later return
		# across the same carriageway. Both paths must pass the endpoint check.
		if start and road.has("fork_side"):
			return # split_tail has only an end face, never a merge interval.
		var limit := _merge_limit(track, host, start, at)
		if not track.joins.has(host.id):
			track.joins[host.id] = Vector2(-1.0, INF)
		var interval: Vector2 = track.joins[host.id]
		if start:
			interval.x = limit
		else:
			interval.y = limit
		track.joins[host.id] = interval
		return
	report.issues.append(track.problem((Lang.tr_text("起点") if start else Lang.tr_text("终点")) + Lang.tr_text("未顺接，请检查方向与车道"), p))


static func _attach_parallel_tails(tracks: Array[Track], lookup: Dictionary) -> void:
	# When a dual-carriageway road A is extended end-to-end by C (tail_v / source_t=1.0, source_lane=0),
	# their companion parallel roads B and D meet butt-jointed with no explicit source/target.
	# Exempt only the immediate continuous end seam so real later overlaps are still reported.
	var by_parent := {}
	for t: Track in tracks:
		var par := str(t.source.get("parallel_of", t.source.get("opposite", "")))
		if par.is_empty(): continue
		if not by_parent.has(par): by_parent[par] = []
		by_parent[par].append(t)
	var pair_of := {}
	for t: Track in tracks:
		var opp := str(t.source.get("opposite", ""))
		if opp.is_empty() or not lookup.has(opp): continue
		if not pair_of.has(opp): pair_of[opp] = []
		pair_of[opp].append(t)
	for child: Track in tracks:
		if child.role != "custom": continue
		var parent_id := str(child.source.get("source", ""))
		if parent_id.is_empty() or not lookup.has(parent_id): continue
		if int(child.source.get("source_lane", -1)) != 0 or absf(float(child.source.get("source_t", -1.0)) - 1.0) > 0.001:
			continue
		var up_copies: Array = by_parent.get(parent_id, [])
		var dn_copies: Array = by_parent.get(child.id, [])
		for c_up: Track in up_copies:
			for c_dn: Track in dn_copies:
				if c_up == c_dn: continue
				if not str(c_up.source.get("opposite", "")).is_empty() and not str(c_dn.source.get("opposite", "")).is_empty():
					_link_butt_pair(c_dn, c_up)
				else:
					_link_butt_pair(c_up, c_dn)
		# Also handle continuing directly from a reversed companion road C2 (opposite=C1) with pair ON (C4 opposite=C3).
		for c_up: Track in by_parent.get(str(lookup[parent_id].source.get("opposite", "")), []):
			for c_dn: Track in dn_copies:
				if c_up == c_dn: continue
				_link_butt_pair(c_dn, c_up)
		for c_up: Track in pair_of.get(parent_id, []):
			for c_dn: Track in dn_copies:
				if c_up == c_dn: continue
				_link_butt_pair(c_dn, c_up)
	# Also exempt tight, tangent-continuous butt joints between any custom roads
	# (e.g. analytical-tangent chained arcs & rings and their dual companions).
	for out_t: Track in tracks:
		if out_t.role != "custom" or out_t.pts.size() < 2: continue
		for in_t: Track in tracks:
			if in_t == out_t or in_t.role != "custom" or in_t.pts.size() < 2: continue
			if out_t.lanes != in_t.lanes: continue
			if absf(out_t.pts[-1].y - in_t.pts[0].y) > 0.3: continue
			if out_t.flat[-1].distance_to(in_t.flat[0]) > 0.25: continue
			if out_t.tangent[-1].dot(in_t.tangent[0]) < 0.985: continue
			_link_butt_pair(out_t, in_t)


static func _link_butt_pair(out_track: Track, in_track: Track) -> void:
	# out_track's end [-1] meets in_track's start [0] face-to-face in the same travel direction.
	if out_track.pts.size() < 2 or in_track.pts.size() < 2: return
	var p_out: Vector3 = out_track.pts[-1]
	var p_in: Vector3 = in_track.pts[0]
	if absf(p_out.y - p_in.y) > 0.7: return
	if out_track.flat[-1].distance_to(in_track.flat[0]) > 1.1: return
	if out_track.tangent[-1].dot(in_track.tangent[0]) < 0.15: return
	if out_track.lanes != in_track.lanes: return
	var cap: float = maxf(2.0, minf(25.0, (out_track.width + in_track.width) * 1.25))
	var out_limit: float = maxf(0.0, out_track.station[-1] - cap)
	if not out_track.joins.has(in_track.id):
		out_track.joins[in_track.id] = Vector2(-1.0, INF)
	var iv_out: Vector2 = out_track.joins[in_track.id]
	iv_out.y = minf(iv_out.y, out_limit)
	out_track.joins[in_track.id] = iv_out
	var in_limit: float = minf(in_track.station[-1], cap)
	if not in_track.joins.has(out_track.id):
		in_track.joins[out_track.id] = Vector2(-1.0, INF)
	var iv_in: Vector2 = in_track.joins[out_track.id]
	iv_in.x = maxf(iv_in.x, in_limit)
	in_track.joins[out_track.id] = iv_in


static func _merge_limit(branch: Track, host: Track, start: bool, at: float) -> float:
	var i := 0 if start else branch.pts.size() - 1
	var step := 1 if start else -1
	var origin := branch.station[i]
	var cursor := clampi(host.station.bsearch(at) - 1, 0, host.pts.size()-2)
	while i >= 0 and i < branch.pts.size():
		var p := branch.flat[i]
		if absf(branch.station[i] - origin) > 180.0:
			break
		while cursor + 2 < host.pts.size() and (p - host.flat[cursor+1]).dot(host.tangent[cursor]) > 0.0:
			cursor += 1
		while cursor > 0 and (p - host.flat[cursor]).dot(host.tangent[cursor]) < 0.0:
			cursor -= 1
		var closest := Geometry2D.get_closest_point_to_segment(p, host.flat[cursor], host.flat[cursor+1])
		var t := host.flat[cursor].distance_to(closest) / maxf(0.0001, host.flat[cursor].distance_to(host.flat[cursor+1]))
		var threshold := branch.width + host.width + 0.25
		if host.tangent[cursor].cross(p - closest) > 0:
			threshold += (lerpf(host.counts[cursor],host.counts[cursor+1],t) - host.lanes) * LANE
		else:
			threshold += (branch.counts[i] - branch.lanes) * LANE
		if closest.distance_squared_to(p) > threshold * threshold:
			break
		var deck := lerpf(host.pts[cursor].y, host.pts[cursor+1].y, t)
		if absf(deck - branch.pts[i].y) > 1.1:
			i -= step
			break
		i += step
	return branch.station[clampi(i, 0, branch.pts.size()-1)]


static func _directions(tracks: Array[Track], route_ids: Dictionary) -> Array:
	var result: Array = []
	for entry in tracks:
		if entry.role != "main" or entry.entry.is_empty() or entry.station[-1] < 0.01:
			continue
		# A vehicle may continue downstream from a merge, never back up to a
		# previous exit. Count direct movements, not detours via other mainlines.
		var visited := {}
		var queue := [[entry.index,0.0,entry.index]]
		while not queue.is_empty():
			var state: Array = queue.pop_back()
			var current := tracks[state[0]]
			var at: float = state[1]
			var key := Vector2(current.index,at)
			if visited.has(key):
				continue
			visited[key] = true
			var limit := current.available_until(at)
			if limit < at:
				continue
			if current.role == "main":
				if limit >= current.station[-1] and not current.exit.is_empty() and entry.entry != current.exit:
					var code := entry.entry + ">" + current.exit
					if not result.has(code):
						result.append(code)
						route_ids[code] = tracks[state[2]].id
				if current != entry:
					continue
			for link: Array in current.links:
				if link[0] < at or link[0] > limit:
					continue
				queue.append([link[1],link[2],current.index])
	result.sort()
	return result


func _index(track: Track) -> void:
	for box in track.bounds:
		var lo := Vector2i((box.position / GRID).floor())
		var hi := Vector2i((box.end / GRID).floor())
		for x in range(lo.x,hi.x+1):
			for y in range(lo.y,hi.y+1):
				track.cells[Vector2i(x,y)] = true
	for cell in track.cells:
		if not _grid.has(cell):
			_grid[cell] = {}
		_grid[cell][track] = true


func _update_space(tracks: Array[Track], lookup: Dictionary, changed: Dictionary, report: Dictionary) -> void:
	for old: Track in _known.values():
		if lookup.get(old.id) == old:
			continue
		for cell in old.cells:
			_grid[cell].erase(old)
			if _grid[cell].is_empty():
				_grid.erase(cell)
		changed[old] = true
	var retained := []
	for hit in _hits:
		if not changed.has(hit.a) and not changed.has(hit.b):
			retained.append(hit)
	_hits = retained
	stats.reused_hits = retained.size()
	_known = lookup
	var nearby := {}
	for track in tracks:
		if not changed.has(track):
			continue
		if track.cells.is_empty():
			_index(track)
		nearby[track] = true
		if not stats.full:
			for cell in track.cells:
				nearby.merge(_grid[cell])
	stats.grid_cells = _grid.size()
	var scan: Array[Track] = []
	for track in tracks:
		if nearby.has(track):
			scan.append(track)
			stats.segments += track.bounds.size()
	stats.checked = scan.size()
	_check_space(tracks, report, scan, changed, true)


# Order by the first intersecting pair of strips, not the eventual minimum
# clearance. A stable ordering keeps the selected warning on the same item.
static func _earlier(lhs: Dictionary, rhs: Dictionary) -> bool:
	if lhs.a != rhs.a:
		return lhs.a.index < rhs.a.index
	if lhs.first != rhs.first:
		return lhs.first < rhs.first
	return lhs.b.index < rhs.b.index


func _check_space(tracks: Array[Track], report: Dictionary,
		scan: Array[Track], changed: Dictionary, cached: bool, probe := false) -> void:
	var partial: bool = probe or (cached and not stats.full)
	var grid := {}
	var edited := {}
	var closest := {}
	var first := {}
	var candidates := 0
	for local_index in scan.size():
		var a := scan[local_index]
		var active := not partial or changed.has(a)
		for i in a.bounds.size():
			var box := a.bounds[i]
			var lo := Vector2i((box.position / GRID).floor())
			var hi := Vector2i((box.end / GRID).floor())
			var item := Vector2i(local_index if probe else a.index, i)
			for x in range(lo.x, hi.x+1):
				for y in range(lo.y, hi.y+1):
					var cell := Vector2i(x, y)
					if not grid.has(cell):
						grid[cell] = []
					# For untouched roads only visit preceding edited strips.
					var bucket: Array = grid[cell] if active else edited.get(cell, [])
					candidates += bucket.size()
					for other: Vector2i in bucket:
						var b := tracks[other.x]
						var j := other.y
						if a == b and (a.station[i] - a.station[j+1] < a.width * 2.0 or _closed_seam(a, i, j)):
							continue
						var old_box := b.bounds[j]
						if not box.intersects(old_box, true):
							continue
						# Test a pair in one grid cell even if both strips span several.
						if x != maxi(lo.x, floori(old_box.position.x / GRID)) or y != maxi(lo.y, floori(old_box.position.y / GRID)):
							continue
						if _joining(a, i, b) or _joining(b, j, a):
							continue
						if a!=b and Boundary.touches(a.source,i,b.source,j):
							continue
						var before := closest.size()
						_overlap(a, i, b, j, closest, Vector2i(local_index,other.x) if probe else Vector2i(a.index,b.index))
						if cached and closest.size() > before:
							first[Vector2i(a.index,b.index)] = Vector3i(i,x,y)
					grid[cell].append(item)
					if active and partial:
						if not edited.has(cell):
							edited[cell] = []
						edited[cell].append(item)
	stats.candidates = candidates
	for pair: Vector2i in closest:
		if cached:
			_hits.append({"a":tracks[pair.x], "b":tracks[pair.y], "first":first[pair], "hit":closest[pair]})
		else:
			_report_hit(tracks[pair.x],tracks[pair.y],closest[pair],report)
	if probe:return
	if partial:
		_hits.sort_custom(_earlier)
	for entry in _hits:
		_report_hit(entry.a,entry.b,entry.hit,report)


static func _report_hit(a: Track, b: Track, hit: Vector4, report: Dictionary) -> void:
	if report.clearance < 0.0 or hit.w < report.clearance:
		report.clearance = hit.w
	if hit.w < MIN_GAP - 0.01:
		var label := Lang.tr_text("自身") if a == b else b.title
		var message := Lang.tr_text("与%s重叠") % label if hit.w < 0.2 else Lang.tr_text("与%s高差仅 %.1f m") % [label, hit.w]
		var issue := a.problem(message, Vector3(hit.x, hit.y, hit.z))
		issue.other = b.id
		issue.code = "surface_gap"
		issue.gap = hit.w
		issue.required = MIN_GAP
		issue.station = Siblings.station(a.source,issue.pos)
		if a!=b and a.role=="custom" and b.role=="custom" and (a.source.has("mouths") or b.source.has("mouths") \
				or (a.source.get("source","")!="" and a.source.source==b.source.get("source")) \
				or (a.source.get("target","")!="" and a.source.target==b.source.get("target"))):
			issue.detail=Siblings.describe(a.source,b.source,issue.pos,
				Siblings.station(a.source,issue.pos),Siblings.station(b.source,issue.pos))
		report.issues.append(issue)


static func _closed_seam(a: Track, i: int, j: int) -> bool:
	if a.pts.size() < 4 or a.station[-1] < a.width * 4.0:
		return false
	if absf(a.pts[-1].y - a.pts[0].y) > 0.3:
		return false
	if a.flat[-1].distance_to(a.flat[0]) > 0.25:
		return false
	if a.tangent[-1].dot(a.tangent[0]) < 0.985:
		return false
	var cap: float = maxf(2.0, minf(25.0, a.width * 2.5))
	return a.station[j] < cap and a.station[-1] - a.station[i + 1] < cap


static func _joining(a: Track, i: int, b: Track) -> bool:
	if not a.joins.has(b.id):
		return false
	var interval: Vector2 = a.joins[b.id]
	return a.station[i+1] <= interval.x or a.station[i] >= interval.y


func _overlap(a: Track, i: int, b: Track, j: int, closest: Dictionary, pair: Vector2i) -> void:
	if closest.has(pair) and closest[pair].w <= 0.001:
		return
	var da := a.tangent[i]
	var db := b.tangent[j]
	var a0 := a.flat[i]
	var a1 := a.flat[i+1]
	var b0 := b.flat[j]
	var b1 := b.flat[j+1]
	var b_first := da.cross(b0 - a0)
	var b_last := da.cross(b1 - a0)
	var reach := a.extent + b.extent
	if minf(b_first, b_last) >= reach or maxf(b_first, b_last) <= -reach:
		return
	if a!=b and not a.mouth_hosts.is_empty():
		var host_id:=Siblings.host_at(a.source,i)
		if a.mouth_hosts.has(host_id) and Siblings.separated(a.source,i,b.source,j,a.mouth_hosts[host_id]): return
	# Test actual swept strips. At a skew crossing the lowest gap is often
	# located on the pavement edge, metres away from the centreline crossing.
	stats.overlap_tests += 1
	var pieces := Geometry2D.intersect_polygons(
		PackedVector2Array([a.left[i], a.left[i+1], a.right[i+1], a.right[i]]),
		PackedVector2Array([b.left[j], b.left[j+1], b.right[j+1], b.right[j]]))
	for polygon in pieces:
		var low := INF
		var high := -INF
		var la := maxf(0.0001, a0.distance_to(a1))
		var lb := maxf(0.0001, b0.distance_to(b1))
		for p in polygon:
			var ya := lerpf(a.pts[i].y, a.pts[i+1].y, clampf(da.dot(p - a0) / la, 0, 1))
			var yb := lerpf(b.pts[j].y, b.pts[j+1].y, clampf(db.dot(p - b0) / lb, 0, 1))
			low = minf(low, ya - yb)
			high = maxf(high, ya - yb)
			var gap := 0.0 if low <= 0 and high >= 0 else absf(ya - yb)
			if not closest.has(pair) or gap < closest[pair].w:
				closest[pair] = Vector4(p.x, maxf(ya, yb), p.y, gap)


# Preview a new road or an isolated replacement using committed strip geometry, without re-running
# port resolution, checking old pairs, or touching cached links and stats.
func probe_link(road: Dictionary,replace_existing:=false) -> Dictionary:
	var candidate := Track.new(road,_known.size())
	var report := {"grade":0.0,"length":0.0,"clearance":-1.0,"issues":[]}
	candidate.audit_profile(report)
	if report.issues.any(func(issue):return issue.get("code","")!="grade"):return report
	var scan: Array[Track] = []
	for start in [true,false]:
		_attach(candidate,road,scan,_known,start,report,true)
	if report.issues.any(func(issue):return issue.get("code","")!="grade"):return report
	var work = get_script().new()
	work.stats={"full":false,"overlap_tests":0}
	work._index(candidate)
	var nearby := {}
	for cell in candidate.cells:
		nearby.merge(_grid.get(cell,{}))
	if replace_existing:nearby.erase(_known.get(road.id))
	scan.assign(nearby.keys())
	scan.sort_custom(func(a,b):return a.index<b.index)
	scan.append(candidate)
	work._check_space(scan,report,scan,{candidate:true},false,true)
	report.neighbors=nearby.size()
	return report


func passage_snapshot() -> Dictionary:
	return _passage._resolved


## Full reference: no persistent cache, single-pass spatial sweep.
