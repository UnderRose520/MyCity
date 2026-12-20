extends RefCounted
## Mobile-first Cities: Skylines Node-Segment Studio ("自由工坊").
## Powered by NetGraph (exact Cubic Bezier, de Casteljau auto-splitting,
## true 360° rings, same-level intersections, elevated bridges with piers,
## Move It node dragging, Bulldoze, Anarchy, Undo/Redo).
## Gesture: Drag to preview -> Release to fine-tune handles -> Tap Confirm.

const Graph = preload("res://net/graph.gd")
const MeshView = preload("res://net/mesh.gd")

var ui
var app
var graph = Graph.new()
var view: Node3D = null
var active := false

# Modes: "line" | "curve" | "arc" | "ring" | "move" | "del"
var tool := "line"
var lanes := 2
var oneway := true
var paired := false        # Dual parallel opposing one-way highway mode
var height := 0.0
var arc_turn := 90.0       # 90 / 180 / 270 (negative = CCW/left)
var anarchy := false       # When true, bypass auto-split crossing checks

# Interactive state
var points: Array = []     # Array[Vector3]
var snaps: Array = []      # Array[Dictionary] ({kind: ""|"node"|"seg", id, t, tangent})
var aim: Dictionary = {}   # Live preview state
var pending := false       # True when preview is held for handle fine-tuning before Confirm
var dragging := false
var drag_handle := -1      # -1 none, 0..n handle index, -2 moving graph node
var selected_node := ""    # For Move It height editing
var chain_dir := Vector2.ZERO
var chain_node := ""
var chain_arc_r := 0.0
var equal_leg := false
var last_err := ""
var active_guides: Array = []

func setup(owner):
	ui = owner
	app = owner.app

func _ensure_view():
	if view == null or not is_instance_valid(view):
		view = MeshView.new()
		view.name = "NetStudioMesh"
		app.add_child(view)

func open():
	active = true
	_ensure_view()
	_reset_tool_state()
	# Hide legacy road meshes so the new Node-Segment canvas is completely clean
	if is_instance_valid(app.road_view): app.road_view.visible = false
	var tv = app.get("traffic")
	if tv != null and is_instance_valid(tv): tv.visible = false
	app.road_view.preview({})
	ui.page = ""
	ui.popover = ""
	ui.fold = false
	ui.return_page = ""
	ui.picks = []
	ui.note.hide()
	app.set_mode("draw")
	view.visible = true
	view.rebuild(graph)
	ui.toast(ui.t("自由工坊 · 拖画预览，松手微调再确认", "NetStudio · Drag, fine-tune, confirm"))

func close():
	active = false
	_reset_tool_state()
	if view != null and is_instance_valid(view):
		view.clear_ghost()
		view.visible = false
	if is_instance_valid(app.road_view): app.road_view.visible = true
	var tv = app.get("traffic")
	if tv != null and is_instance_valid(tv): tv.visible = true
	ui.popover = ""
	app.set_mode("select")
	app.show_selection()

func _reset_tool_state():
	points = []
	snaps = []
	aim = {}
	pending = false
	dragging = false
	drag_handle = -1
	selected_node = ""
	chain_dir = Vector2.ZERO
	chain_node = ""
	chain_arc_r = 0.0
	equal_leg = false
	active_guides = []
	last_err = ""
	if view != null and is_instance_valid(view):
		view.clear_ghost()

func _clear_pending():
	pending = false
	dragging = false
	drag_handle = -1
	aim = {}
	equal_leg = false
	active_guides = []
	if view != null and is_instance_valid(view):
		view.clear_ghost()

func back() -> bool:
	if not active: return false
	if ui.page in ["menu", "settings", "help", "view", "number"]: return false
	if ui.popover != "":
		ui.popover = ""
		return true
	if pending:
		if points.size() > 1:
			points.pop_back()
			snaps.pop_back()
		_clear_pending()
		return true
	if not points.is_empty():
		_reset_tool_state()
		return true
	if selected_node != "":
		selected_node = ""
		return true
	close()
	return true

func press(id: String) -> bool:
	if not active:
		if id != "net_studio": return false
		open()
		return true
	match id:
		"ns_line", "ns_curve", "ns_arc", "ns_ring", "ns_move", "ns_del":
			var next_tool := id.trim_prefix("ns_")
			if next_tool != tool:
				tool = next_tool
				_reset_tool_state()
		"ns_confirm":
			if pending and points.size() >= 2:
				_commit()
		"ns_break":
			_reset_tool_state()
		"ns_lanes_pop":
			ui.popover = "" if ui.popover == "ns_lanes" else "ns_lanes"
		"elev_pop":
			ui.popover = "" if ui.popover == "ns_elev" else "ns_elev"
		"ns_oneway":
			oneway = not oneway
			if not oneway: paired = false
			ui.toast(ui.t("单向道路", "One-way") if oneway else ui.t("双向道路", "Two-way"))
			if pending: _refresh_pending()
		"pair":
			paired = not paired
			if paired: oneway = true
			ui.toast(ui.t("双线并行 · 开", "Dual highway On") if paired else ui.t("双线并行 · 关", "Dual highway Off"))
			if pending: _refresh_pending()
		"angle_snap":
			ui.angle_snap = not ui.angle_snap
			ui.toast(ui.t("对齐吸附 · 开", "Snap guides On") if ui.angle_snap else ui.t("对齐吸附 · 关", "Snap guides Off"))
		"ns_anarchy":
			anarchy = not anarchy
			ui.toast(ui.t("无碰撞 · 开（自由叠层）", "Anarchy On") if anarchy else ui.t("无碰撞 · 关（自动劈分路口）", "Anarchy Off · Auto-split"))
		"ns_arc_90":
			arc_turn = 90.0 * (1.0 if arc_turn >= 0.0 else -1.0)
			if pending: _refresh_pending()
		"ns_arc_180":
			arc_turn = 180.0 * (1.0 if arc_turn >= 0.0 else -1.0)
			if pending: _refresh_pending()
		"ns_arc_270":
			arc_turn = 270.0 * (1.0 if arc_turn >= 0.0 else -1.0)
			if pending: _refresh_pending()
		"ns_arc_flip":
			arc_turn = -arc_turn
			if pending: _refresh_pending()
		"undo":
			if pending:
				if points.size() > 1:
					points.pop_back()
					snaps.pop_back()
				_clear_pending()
			elif not points.is_empty():
				_reset_tool_state()
			elif graph.undo():
				selected_node = ""
				view.rebuild(graph)
				ui.toast(ui.t("已撤回", "Undone"))
		"ns_redo":
			if graph.redo():
				selected_node = ""
				view.rebuild(graph)
				ui.toast(ui.t("已重做", "Redone"))
		"ns_elev_up":
			_nudge_height(3.0)
		"ns_elev_dn":
			_nudge_height(-3.0)
		"ok", "done":
			close()
		_:
			if id.begins_with("nsl_"):
				lanes = clampi(int(id.trim_prefix("nsl_")), 1, 4)
				ui.popover = ""
				if pending: _refresh_pending()
			elif id.begins_with("nse_"):
				_set_height(float(id.trim_prefix("nse_")))
				ui.popover = ""
			else:
				return false
	return true

func _set_height(h: float):
	height = clampf(h, 0.0, 60.0)
	if tool == "move" and selected_node != "" and graph.nodes.has(selected_node):
		graph.checkpoint()
		var p: Vector3 = graph.nodes[selected_node].pos
		graph.move_node(selected_node, Vector3(p.x, height, p.z))
		view.rebuild(graph)
		return
	if pending:
		for i in points.size():
			if snaps[i].is_empty() or snaps[i].get("kind", "") == "":
				points[i].y = height
		_refresh_pending()
	elif points.size() == 1 and snaps[0].get("kind", "") == "":
		points[0].y = height

func _nudge_height(delta: float):
	_set_height(height + delta)

func _screen(p: Vector3) -> Vector2:
	return app.site.cam.unproject_position(p)

func _world_at(pos: Vector2, y: float) -> Vector3:
	var p: Vector3 = app.site.ground_at(pos, y)
	p.y = y
	return p

func _find_snap(pos: Vector2, ignore_node := "", any_height := false) -> Dictionary:
	var w := _world_at(pos, height)
	# Priority 1: Snap to existing Node (elevation-aware during draw so 9m overpasses
	# never snap down to 0m ground nodes; any height in Move/Delete mode!)
	var best_nid := ""
	var best_px := 22.0
	for nid in graph.nodes:
		if nid == ignore_node: continue
		var np: Vector3 = graph.nodes[nid].pos
		if not any_height and absf(np.y - height) >= Graph.CROSS_Y_TOL: continue
		var d_px := pos.distance_to(_screen(np))
		if d_px < best_px:
			best_px = d_px
			best_nid = nid
	if best_nid != "":
		var np: Vector3 = graph.nodes[best_nid].pos
		return {"kind": "node", "id": best_nid, "pos": np, "tangent": graph.node_tangent(best_nid)}
	# Priority 2: Snap to mid-segment for automatic T-junction splitting!
	var y_tol: float = 200.0 if any_height else Graph.CROSS_Y_TOL
	var seg_hit: Dictionary = graph.find_nearest_segment(w, 8.0, y_tol)
	if not seg_hit.is_empty():
		var t2 := Vector2(seg_hit.tangent.x, seg_hit.tangent.z).normalized()
		return {"kind": "seg", "id": seg_hit.id, "t": seg_hit.t, "pos": seg_hit.pos, "tangent": t2}
	return {"kind": "", "pos": w}

func _guide_point(origin: Vector3, raw: Vector3, pt_count: int) -> Dictionary:
	var out := {"p": raw, "guides": [], "equal_leg": false}
	var raw2 := Vector2(raw.x, raw.z)
	var o2 := Vector2(origin.x, origin.z)
	# Equal-leg snap for symmetric 1/4-circle / corner bends
	if tool == "curve" and pt_count == 2 and points.size() >= 2:
		var p0 := Vector2(points[0].x, points[0].z)
		var leg1 := p0.distance_to(o2)
		var d2 := raw2 - o2
		var leg2 := d2.length()
		if leg1 >= 4.0 and leg2 >= 4.0 and absf(leg2 - leg1) <= maxf(4.0, leg1 * 0.10):
			var snapped := o2 + d2.normalized() * leg1
			raw = Vector3(snapped.x, raw.y, snapped.y)
			raw2 = snapped
			out.p = raw
			out.equal_leg = true
	if not ui.angle_snap: return out
	# Determine reference axis (host/chained tangent, else world X axis)
	var ref := Vector2(1, 0)
	var has_host := false
	if not points.is_empty():
		if snaps[0].get("kind", "") == "node" and snaps[0].get("tangent", Vector2.ZERO).length() > 0.1:
			ref = snaps[0].tangent.normalized()
			has_host = true
		elif chain_dir.length() > 0.5 and chain_node != "" and graph.nodes.has(chain_node) and graph.nodes[chain_node].pos.distance_to(points[0]) < 0.2:
			ref = chain_dir.normalized()
			has_host = true
		elif pt_count >= 2 and points.size() >= 2:
			var prev := Vector2(points[1].x - points[0].x, points[1].z - points[0].z)
			if prev.length() > 0.5:
				ref = prev.normalized()
				has_host = true
	# Tangent lock when pulling P1 out from a host/chained road in Curve mode
	if tool == "curve" and pt_count == 1 and has_host:
		var along := (raw2 - o2).dot(ref)
		if along > 0.5:
			var p2 := o2 + ref * along
			out.p = Vector3(p2.x, raw.y, p2.y)
			out.guides.append({"a": o2, "b": p2})
			return out
	# Precision Engineering angle snap (0/45/90/135/180°) + subtle 8m length step when close
	var delta := raw2 - o2
	var dist := delta.length()
	if dist >= 6.0:
		var sdeg := rad_to_deg(ref.angle_to(delta))
		for a in [0.0, 45.0, 90.0, 135.0, 180.0, -45.0, -90.0, -135.0, -180.0]:
			if absf(sdeg - a) <= 6.5:
				var d := ref.rotated(deg_to_rad(a))
				var snp_d := dist
				var nearest8 := roundf(dist / 8.0) * 8.0
				if absf(dist - nearest8) <= 1.2 and nearest8 >= 8.0:
					snp_d = nearest8
				var snp := o2 + d * snp_d
				out.p = Vector3(snp.x, raw.y, snp.y)
				out.guides.append({"a": o2, "b": snp})
				return out
	return out

func _start_dir(p0: Vector3, snap0: Dictionary) -> Vector2:
	if snap0.get("kind", "") == "node" and snap0.get("id", "") == chain_node and chain_dir.length() > 0.5:
		return chain_dir.normalized()
	if snap0.get("kind", "") == "node" and snap0.get("tangent", Vector2.ZERO).length() > 0.1:
		return snap0.tangent.normalized()
	if chain_dir.length() > 0.5 and chain_node != "" and graph.nodes.has(chain_node) and graph.nodes[chain_node].pos.distance_to(p0) < 0.2:
		return chain_dir.normalized()
	return Vector2.ZERO

func _solve_preview(pts: Array, snps: Array) -> Dictionary:
	if pts.size() < 2: return {}
	var lf := lanes
	var lb := 0 if (oneway or paired) else lanes
	var w := Graph.seg_width({"lanes_fwd": lf, "lanes_back": lb, "lane_w": Graph.LANE_WIDTH})
	if tool == "ring":
		var c: Vector3 = pts[0]
		var edge: Vector3 = pts[1]
		var r := clampf(Vector2(edge.x - c.x, edge.z - c.z).length(), 8.0, 1000.0)
		var k := (4.0 / 3.0) * tan(PI * 0.125) * r
		var rpts := [c + Vector3(r, 0, 0), c + Vector3(0, 0, r), c + Vector3(-r, 0, 0), c + Vector3(0, 0, -r)]
		var rdirs := [Vector3(0, 0, 1), Vector3(-1, 0, 0), Vector3(0, 0, -1), Vector3(1, 0, 0)]
		var strips: Array = []
		for i in 4:
			var j := (i + 1) % 4
			var smp := Graph.sample_curve(rpts[i], rdirs[i] * k, -rdirs[j] * k, rpts[j], 3.0)
			strips.append({"pts": smp.pts, "tans": smp.tans, "width": w})
		return {"kind": "ring", "radius": r, "length": TAU * r, "max_grade": 0.0, "strips": strips, "lf": lf, "lb": lb}

	if tool == "arc" and pts.size() == 2:
		var a: Vector3 = pts[0]
		var b: Vector3 = pts[1]
		var chord := Vector2(b.x - a.x, b.z - a.z)
		var L := chord.length()
		if L < 1.0: return {}
		var sgn := 1.0 if arc_turn >= 0.0 else -1.0
		var mag := clampf(absf(arc_turn), 5.0, 350.0)
		var turn_rad := deg_to_rad(mag * sgn)
		var sdir := _start_dir(a, snps[0])
		var r := 0.0
		var da := Vector2.ZERO
		if sdir.length() > 0.5:
			da = sdir
			var de := da.rotated(turn_rad)
			var u := (Vector2(-da.y, da.x) - Vector2(-de.y, de.x)) * sgn
			var r_proj := chord.dot(u) / maxf(0.001, u.length_squared())
			var r_chord := L / maxf(0.001, 2.0 * sin(absf(turn_rad) * 0.5))
			r = clampf(r_proj if r_proj >= 4.0 else r_chord, 4.0, 2000.0)
			if chain_arc_r >= 4.0 and absf(r - chain_arc_r) <= maxf(6.0, chain_arc_r * 0.14):
				r = chain_arc_r
		else:
			r = clampf(L / maxf(0.001, 2.0 * sin(absf(turn_rad) * 0.5)), 4.0, 2000.0)
			da = chord.normalized().rotated(-turn_rad * 0.5)
		var ah := Graph.arc_handles(da, r, turn_rad)
		var end_p := Vector3(a.x + ah.delta.x, b.y, a.z + ah.delta.z)
		var dy := end_p.y - a.y
		var ca := Vector3(ah.ctrl_a.x, dy * (1.0 / 3.0), ah.ctrl_a.z)
		var cb := Vector3(ah.ctrl_b.x, -dy * (1.0 / 3.0), ah.ctrl_b.z)
		var smp := Graph.sample_curve(a, ca, cb, end_p, 2.5)
		var strips := [{"pts": smp.pts, "tans": smp.tans, "width": w}]
		if paired:
			strips.append(_offset_strip(smp, -(w + 2.4), w))
		return {"kind": "arc", "p0": a, "p3": end_p, "ctrl_a": ca, "ctrl_b": cb,
			"radius": r, "turn_deg": mag * sgn, "end_dir": ah.end_dir,
			"length": smp.length, "max_grade": smp.max_grade, "strips": strips, "lf": lf, "lb": lb, "w": w}

	if tool == "curve" and pts.size() == 3:
		var cv := Graph.corner_curve(pts[0], pts[1], pts[2])
		var smp := Graph.sample_curve(cv.p0, cv.ctrl_a, cv.ctrl_b, cv.p3, 2.5)
		var strips := [{"pts": smp.pts, "tans": smp.tans, "width": w}]
		if paired:
			strips.append(_offset_strip(smp, -(w + 2.4), w))
		return {"kind": "curve", "p0": cv.p0, "p3": cv.p3, "ctrl_a": cv.ctrl_a, "ctrl_b": cv.ctrl_b,
			"radius": cv.radius, "turn_deg": cv.turn_deg, "end_dir": Vector2(smp.tans[-1].x, smp.tans[-1].z).normalized(),
			"length": smp.length, "max_grade": smp.max_grade, "strips": strips, "lf": lf, "lb": lb, "w": w}

	if tool == "line" and pts.size() == 2:
		var sh := Graph.straight_handles(pts[0], pts[1])
		var smp := Graph.sample_curve(pts[0], sh.ctrl_a, sh.ctrl_b, pts[1], 2.5)
		var strips := [{"pts": smp.pts, "tans": smp.tans, "width": w}]
		if paired:
			strips.append(_offset_strip(smp, -(w + 2.4), w))
		return {"kind": "line", "p0": pts[0], "p3": pts[1], "ctrl_a": sh.ctrl_a, "ctrl_b": sh.ctrl_b,
			"radius": 0.0, "end_dir": Vector2(smp.tans[-1].x, smp.tans[-1].z).normalized(),
			"length": smp.length, "max_grade": smp.max_grade, "strips": strips, "lf": lf, "lb": lb, "w": w}
	return {}

func _offset_strip(smp: Dictionary, offset: float, width: float) -> Dictionary:
	var pts: PackedVector3Array = smp.pts
	var tans: PackedVector3Array = smp.tans
	var opts := PackedVector3Array()
	var otans := PackedVector3Array()
	for i in range(pts.size() - 1, -1, -1):
		var r := Vector3(-tans[i].z, 0.0, tans[i].x).normalized()
		opts.append(pts[i] + r * offset)
		otans.append(-tans[i])
	return {"pts": opts, "tans": otans, "width": width}

func _refresh_pending():
	if points.size() < 2: return
	aim = _solve_preview(points, snaps)
	if not aim.is_empty():
		view.show_ghost_samples(aim.strips, aim.max_grade > 10.0)
	else:
		view.clear_ghost()

func _eval_aim(pos: Vector2):
	var sn := {"kind": "", "pos": _world_at(pos, height)} if tool == "ring" else _find_snap(pos)
	var p: Vector3 = sn.pos
	if sn.get("kind", "") == "": p.y = height
	active_guides = []
	equal_leg = false
	if sn.get("kind", "") == "" and not points.is_empty() and tool != "ring":
		var g := _guide_point(points[-1], p, points.size())
		p = g.p
		active_guides = g.guides
		equal_leg = bool(g.equal_leg)
		sn.pos = p
	var npts := points.duplicate()
	var nsnps := snaps.duplicate()
	npts.append(p)
	nsnps.append(sn)
	aim = _solve_preview(npts, nsnps)
	aim["cursor"] = p
	aim["snap"] = sn
	aim["pts"] = npts
	if aim.has("strips"):
		view.show_ghost_samples(aim.strips, aim.get("max_grade", 0.0) > 10.0)
	else:
		view.clear_ghost()

func _commit():
	var pv := _solve_preview(points, snaps)
	if pv.is_empty(): return
	if tool == "ring":
		var res: Dictionary = graph.build_ring(points[0], pv.radius, lanes, oneway)
		if res.ok:
			view.rebuild(graph)
			_reset_tool_state()
			ui.toast(ui.t("已建圆环 R%dm", "Built ring R%dm") % roundi(pv.radius))
		return

	var res: Dictionary = graph.build_segment(pv.p0, pv.p3, pv.ctrl_a, pv.ctrl_b, snaps[0], snaps[-1], pv.lf, pv.lb, anarchy)
	if not res.ok:
		last_err = res.get("msg", "")
		ui.toast(last_err, true)
		return
	# Optional parallel opposing carriageway for divided highways
	if paired and pv.has("w"):
		var off := -(float(pv.w) + 2.4)
		var ra := Vector3(-pv.ctrl_a.z, 0.0, pv.ctrl_a.x).normalized()
		if ra.length() < 0.01:
			var d := Vector2(pv.p3.x - pv.p0.x, pv.p3.z - pv.p0.z).normalized()
			ra = Vector3(-d.y, 0.0, d.x)
		var rb := Vector3(pv.ctrl_b.z, 0.0, -pv.ctrl_b.x).normalized()
		if rb.length() < 0.01: rb = ra
		var pa_off: Vector3 = pv.p0 + ra * off
		var pb_off: Vector3 = pv.p3 + rb * off
		var na_off: String = graph.add_node(pb_off)
		var nb_off: String = graph.add_node(pa_off)
		graph.add_segment(na_off, nb_off, pv.ctrl_b, pv.ctrl_a, pv.lf, 0)
	view.rebuild(graph)
	# Seamless continuation from the exact newly-built end Node!
	var end_nid: String = res.b
	var end_pos: Vector3 = graph.nodes[end_nid].pos if graph.nodes.has(end_nid) else pv.p3
	chain_node = end_nid if snaps[-1].get("kind", "") == "" else ""
	chain_dir = pv.get("end_dir", Vector2.ZERO) if chain_node != "" else Vector2.ZERO
	chain_arc_r = float(pv.radius) if (tool == "arc" and chain_node != "") else 0.0
	height = end_pos.y
	if chain_node != "":
		points = [end_pos]
		snaps = [{"kind": "node", "id": end_nid, "pos": end_pos, "tangent": chain_dir}]
	else:
		points = []
		snaps = []
	pending = false
	dragging = false
	drag_handle = -1
	aim = {}
	active_guides = []
	equal_leg = false
	view.clear_ghost()
	ui.toast(ui.t("已建 %s · %dm", "Built %s · %dm") % [res.id, roundi(pv.length)])

func _hit_handle(pos: Vector2) -> int:
	var best := -1
	var best_d := 28.0
	for i in points.size():
		var d := pos.distance_to(_screen(points[i]))
		if d < best_d:
			best_d = d
			best = i
	return best

func _enter_pending(p: Vector3, sn: Dictionary):
	points.append(p)
	snaps.append(sn)
	pending = true
	drag_handle = -1
	_refresh_pending()

func tap(pos: Vector2):
	ui.note.hide()
	ui.popover = ""
	if tool == "del":
		var sn := _find_snap(pos, "", true)
		if sn.kind == "seg":
			graph.checkpoint()
			graph.remove_segment(sn.id, true)
			view.rebuild(graph)
			ui.toast(ui.t("已拆除 %s", "Deleted %s") % sn.id)
		elif sn.kind == "node":
			graph.checkpoint()
			graph.remove_node(sn.id)
			view.rebuild(graph)
			ui.toast(ui.t("已拆除节点 %s", "Deleted node %s") % sn.id)
		ui.sync()
		return
	if tool == "move":
		var sn := _find_snap(pos, "", true)
		if sn.kind == "node":
			selected_node = sn.id
			height = graph.nodes[sn.id].pos.y
			ui.toast(ui.t("选中节点 %s · 可拖动或调高", "Selected %s · drag or adjust height") % sn.id)
		else:
			selected_node = ""
		ui.sync()
		return
	if pending:
		if _hit_handle(pos) >= 0: return
		# Tap elsewhere to quickly nudge the active endpoint
		var idx := points.size() - 1
		var sn := {"kind": "", "pos": _world_at(pos, points[idx].y)} if tool == "ring" else _find_snap(pos)
		var p: Vector3 = sn.pos
		if sn.kind == "": p.y = points[idx].y
		if sn.kind == "" and tool != "ring" and idx > 0:
			var g := _guide_point(points[idx - 1], p, idx)
			p = g.p
			active_guides = g.guides
			equal_leg = bool(g.equal_leg)
			sn.pos = p
		points[idx] = p
		snaps[idx] = sn
		_refresh_pending()
		ui.sync()
		return
	if points.is_empty():
		var sn := {"kind": "", "pos": _world_at(pos, height)} if tool == "ring" else _find_snap(pos)
		if sn.kind != "": height = sn.pos.y
		points = [sn.pos]
		snaps = [sn]
		chain_dir = Vector2.ZERO
		chain_node = ""
		ui.sync()
		return
	_eval_aim(pos)
	if tool == "curve" and points.size() == 1:
		points.append(aim.cursor)
		snaps.append(aim.snap)
		aim = {}
		ui.sync()
		return
	_enter_pending(aim.cursor, aim.snap)
	ui.sync()

func start_drag(pos: Vector2) -> bool:
	ui.note.hide()
	ui.popover = ""
	if tool == "move":
		var best_nid := ""
		var best_px := 28.0
		for nid in graph.nodes:
			var d_px := pos.distance_to(_screen(graph.nodes[nid].pos))
			if d_px < best_px:
				best_px = d_px
				best_nid = nid
		if best_nid != "":
			selected_node = best_nid
			height = graph.nodes[best_nid].pos.y
			graph.checkpoint()
			dragging = true
			drag_handle = -2
			return true
		return false
	if tool == "del": return false
	if points.is_empty(): return false
	if pending:
		var h := _hit_handle(pos)
		if h >= 0:
			dragging = true
			drag_handle = h
			return true
		return false
	dragging = true
	_eval_aim(pos)
	ui.redraw()
	return true

func drag(pos: Vector2):
	if not dragging: return
	if tool == "move" and drag_handle == -2 and graph.nodes.has(selected_node):
		var cur_y: float = graph.nodes[selected_node].pos.y
		var np := _world_at(pos, cur_y)
		graph.move_node(selected_node, np)
		view.rebuild(graph)
		ui.redraw()
		return
	if pending and drag_handle >= 0:
		var i := drag_handle
		var sn := {"kind": "", "pos": _world_at(pos, points[i].y)} if tool == "ring" else _find_snap(pos)
		var p: Vector3 = sn.pos
		if sn.kind == "": p.y = points[i].y
		if sn.kind == "" and i > 0 and tool != "ring":
			var g := _guide_point(points[i - 1], p, i)
			p = g.p
			active_guides = g.guides
			equal_leg = bool(g.equal_leg)
			sn.pos = p
		points[i] = p
		snaps[i] = sn
		_refresh_pending()
		ui.redraw()
		return
	_eval_aim(pos)
	ui.redraw()

func end_drag(cancelled: bool):
	if not dragging: return
	dragging = false
	if tool == "move":
		drag_handle = -1
		if not cancelled:
			view.rebuild(graph)
		ui.sync()
		return
	if pending:
		drag_handle = -1
		if not cancelled: _refresh_pending()
		ui.sync()
		return
	if cancelled:
		aim = {}
		active_guides = []
		equal_leg = false
		view.clear_ghost()
		ui.sync()
		return
	if aim.is_empty() or not aim.has("cursor"): return
	if tool == "curve" and points.size() == 1:
		points.append(aim.cursor)
		snaps.append(aim.snap)
		aim = {}
		ui.sync()
		return
	_enter_pending(aim.cursor, aim.snap)
	ui.sync()

func floating(left, top, right, bottom):
	ui._cluster([["menu", ui.t("工坊", "Menu")], ["view", ui.t("视图", "View")]], Vector2(left, top))
	var modes := [
		["ns_line", ui.t("直线", "Line"), ui.t("直线", "Line"), "active" if tool == "line" else ""],
		["ns_curve", ui.t("曲线", "Curve"), ui.t("曲线", "Curve"), "active" if tool == "curve" else ""],
		["ns_arc", ui.t("圆弧", "Arc"), ui.t("圆弧", "Arc"), "active" if tool == "arc" else ""],
		["ns_ring", ui.t("圆环", "Ring"), ui.t("圆环", "Ring"), "active" if tool == "ring" else ""],
		["ns_move", ui.t("移动", "Move"), "", "active" if tool == "move" else ""],
		["ns_del", ui.t("拆除", "Del"), "", "active" if tool == "del" else ""],
	]
	ui._cluster(modes, Vector2(roundf((left + right) * 0.5), top))
	var scard = ui.root.get_child(ui.root.get_child_count() - 1)
	if is_instance_valid(scard):
		scard.position.x = roundf((left + right - scard.size.x) * 0.5)
		ui.blocks[-1] = scard.get_rect()
	var toggles := [
		["pair", ui.t("双线并行", "Dual"), "", "active" if paired else ""],
		["angle_snap", ui.t("对齐吸附", "Snap"), "", "active" if ui.angle_snap else ""],
		["ns_anarchy", ui.t("无碰撞", "Anarchy"), "", "active" if anarchy else ""],
	]
	ui._cluster(toggles, Vector2(right, top), true)
	var hist := [["back", ui.t("返回", "Back")]]
	if pending or not points.is_empty() or graph.can_undo():
		hist.append(["undo", ui.t("撤回", "Undo")])
	if graph.can_redo():
		hist.append(["ns_redo", ui.t("重做", "Redo")])
	if not points.is_empty():
		hist.append(["ns_break", ui.t("断开", "New")])
	ui._cluster(hist, Vector2(left, bottom))
	var l_lbl := "%dL%s" % [lanes, "×2" if paired else ("单" if oneway else "双")]
	var acts := [
		["ns_lanes_pop", ui.t("车道", "Lanes"), l_lbl, "active" if ui.popover == "ns_lanes" else ""],
		["elev_pop", ui.t("层高", "Height"), "%dm" % roundi(height), "active" if ui.popover == "ns_elev" else ""],
	]
	if pending:
		acts.append(["ns_confirm", ui.t("确认", "Confirm"), ui.t("确认", "Confirm"), "primary"])
	else:
		acts.append(["ok", ui.t("完成", "Done"), ui.t("完成", "Done"), "primary"])
	ui._cluster(acts, Vector2(right, bottom), true)

	if ui.popover == "ns_elev":
		var chips: Array = [["ns_elev_dn", "-3m", "-3m", "", false]]
		for h in [0, 9, 18, 27, 36]:
			chips.append(["nse_" + str(h), str(h) + "m", str(h) + "m", "active" if is_equal_approx(height, float(h)) else "", false])
		chips.append(["ns_elev_up", "+3m", "+3m", "", false])
		ui._mini_bar(chips, right, bottom - ui.H - 3, 10)
	elif ui.popover == "ns_lanes":
		var lchips: Array = []
		for n in [1, 2, 3, 4]:
			lchips.append(["nsl_" + str(n), str(n) + "L", str(n) + "L", "active" if lanes == n else "", false])
		lchips.append(["ns_oneway", ui.t("单向", "1W") if oneway else ui.t("双向", "2W"), ui.t("单向", "1W") if oneway else ui.t("双向", "2W"), "active" if oneway else "", false])
		ui._mini_bar(lchips, right, bottom - ui.H - 3, 10)
	elif tool == "arc":
		var achips: Array = [
			["ns_arc_90", "90°", "90°", "active" if is_equal_approx(absf(arc_turn), 90.0) else "", false],
			["ns_arc_180", "180°", "180°", "active" if is_equal_approx(absf(arc_turn), 180.0) else "", false],
			["ns_arc_270", "270°", "270°", "active" if is_equal_approx(absf(arc_turn), 270.0) else "", false],
			["ns_arc_flip", "↺↻", "↻" if arc_turn > 0 else "↺", "", false],
		]
		ui._mini_bar(achips, right, bottom - ui.H - 3, 10)
	elif tool == "move" and selected_node != "":
		var mchips: Array = [
			["ns_elev_dn", "-3m", "-3m", "", false],
			["nse_0", "0m", "0m", "active" if is_equal_approx(height, 0.0) else "", false],
			["nse_9", "9m", "9m", "active" if is_equal_approx(height, 9.0) else "", false],
			["nse_18", "18m", "18m", "active" if is_equal_approx(height, 18.0) else "", false],
			["ns_elev_up", "+3m", "+3m", "", false],
		]
		ui._mini_bar(mchips, right, bottom - ui.H - 3, 10)

func _draw_badge(g, pos: Vector2, text: String, color: Color):
	var font = g.ui.root.theme.default_font
	var sz: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
	var rect := Rect2(pos - Vector2(sz.x * 0.5 + 5, 10), Vector2(sz.x + 10, 20))
	if not g._open(rect): return
	g.draw_rect(rect, Color("0a212ad8"), true)
	g.draw_string(font, rect.position + Vector2(5, 14), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)

func draw(g):
	var CYAN := Color("45f0ff")
	# Draw graph nodes (big draggable orbs in Move/Del, subtle dots in draw modes)
	for nid in graph.nodes:
		var np: Vector3 = graph.nodes[nid].pos
		if tool == "move":
			g._dot(np, g.GOLD if nid == selected_node else CYAN, 10 if nid == selected_node else 7)
		elif tool == "del":
			g._dot(np, g.WARN, 6)
		else:
			g._dot(np, Color(0.85, 0.95, 1.0, 0.65), 4)
	# Guide rays
	for ray in active_guides:
		var y := height if points.is_empty() else float(points[-1].y)
		g._line(_screen(Vector3(ray.a.x, y, ray.a.y)), _screen(Vector3(ray.b.x, y, ray.b.y)), CYAN)
	# Curve P0->P1 guide leg
	if tool == "curve" and points.size() == 2 and not pending:
		g._line(_screen(points[0]), _screen(points[1]), CYAN)
		var l1 := Vector2(points[1].x - points[0].x, points[1].z - points[0].z).length()
		_draw_badge(g, _screen(points[0]).lerp(_screen(points[1]), 0.5) + Vector2(0, -14), "%dm" % roundi(l1), CYAN)
	# Active handles
	for pt in points:
		g._dot(pt, g.GOLD, 9 if pending else 7)
	# Status caption & cursor badge
	var text := ""
	if tool == "move":
		text = ui.t("拖节点球改位 · 点选调高", "Drag node to move · Tap for height")
		if selected_node != "" and graph.nodes.has(selected_node):
			text = "%s · %dm" % [selected_node, roundi(graph.nodes[selected_node].pos.y)]
	elif tool == "del":
		text = ui.t("点选路段或节点拆除", "Tap road or node to delete")
	elif not aim.is_empty() and aim.has("length"):
		var r_info := ""
		if float(aim.get("radius", 0.0)) > 0.0:
			r_info = "R%dm · " % roundi(aim.radius)
		text = "%s%.0fm · %.1f%%" % [r_info, aim.length, aim.max_grade]
		if pending:
			text = ui.t("拖点微调 · ", "Fine-tune · ") + text
		if tool == "curve" and equal_leg:
			text += " · ="
		var tip_pos: Vector3 = aim.get("cursor", points[-1] if not points.is_empty() else Vector3.ZERO)
		var col: Color = g.WARN if aim.max_grade > 10.0 else CYAN
		_draw_badge(g, _screen(tip_pos) + Vector2(0, -24), "%dm · %.1f%%" % [roundi(tip_pos.y), aim.max_grade], col)
		if tool == "ring" and points.size() >= 1:
			var edge_p: Vector3 = points[1] if points.size() >= 2 else aim.get("cursor", points[0])
			g._line(_screen(points[0]), _screen(edge_p), CYAN)
			_draw_badge(g, _screen(points[0]).lerp(_screen(edge_p), 0.5) + Vector2(0, -14), "R%dm" % roundi(aim.radius), CYAN)
	elif not aim.is_empty() and aim.has("cursor") and points.size() == 1:
		g._line(_screen(points[0]), _screen(aim.cursor), CYAN)
		var dist := Vector2(aim.cursor.x - points[0].x, aim.cursor.z - points[0].z).length()
		var lbl := "R%dm" % roundi(dist) if tool == "ring" else "%dm" % roundi(dist)
		_draw_badge(g, _screen(points[0]).lerp(_screen(aim.cursor), 0.5) + Vector2(0, -14), lbl, CYAN)
		text = lbl
	elif points.is_empty():
		text = ui.t("点圆心拖半径", "Tap center · drag radius") if tool == "ring" else ui.t("点起点 · 拖出预览", "Tap start · drag to preview")
	elif tool == "curve" and points.size() == 1:
		text = ui.t("拖向转角顶点", "Drag to corner apex")
	else:
		text = ui.t("拖向终点预览", "Drag to end to preview")
	g.caption = text
	g._label()
