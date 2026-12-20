extends RefCounted
## Unified Cities: Skylines-style mobile road builder.
## Shapes: Line / Curve (3-pt tangent corner) / Arc (true via="arc") / Ring (4x90°).
## Gesture: Drag to aim -> Release to hold preview & fine-tune handles -> Tap Confirm.
## Dual-carriageway preserves tangent continuity across chained segments.
## Writes 100% native Format-1 JSON via RoadDraft + RoadGuard.
const Draft = preload("res://core/road_draft.gd")
const Guard = preload("res://core/road_guard.gd")
const Tail = preload("res://core/tail_seam.gd")

var ui
var app
var active := false
var shape := "line"        # "line" | "corner" | "arc" | "ring"
var lanes := 2
var height := 0.0
var paired := true
var arc_turn := 90.0
var points: Array = []     # Array[Vector3]
var bindings: Array = []   # Array[Dictionary] ({} if free)
var aim: Dictionary = {}
var aim_drag := false
var pending := false       # True when preview is held waiting for user fine-tune / Confirm
var drag_handle := -1      # Index in points being fine-tuned (-1 if none)
var active_guides: Array = []
var chain_id := ""         # Last free road id for seamless tail_v continuation
var chain_dir := Vector2.ZERO # Exact 2D end tangent of previous committed road (also used in paired mode)
var chain_end := Vector3.ZERO
var chain_arc_r := 0.0
var equal_leg := false
var last_err := ""

func setup(owner):
	ui = owner
	app = owner.app

func open():
	active = true
	_reset_chain()
	last_err = ""
	lanes = maxi(1, int(app.pen.lanes))
	height = float(app.pen.y)
	ui.page = ""
	ui.popover = ""
	ui.fold = false
	ui.return_page = ""
	ui.picks = []
	ui.note.hide()
	app.set_mode("draw")
	app.road_view.preview({})
	ui.toast(ui.t("拖画预览 · 松手微调再确认", "Drag to preview · Fine-tune then confirm"))

func close():
	active = false
	_reset_chain()
	ui.popover = ""
	app.set_mode("select")
	app.show_selection()

func _reset_chain():
	points = []
	bindings = []
	aim = {}
	aim_drag = false
	pending = false
	drag_handle = -1
	active_guides = []
	chain_id = ""
	chain_dir = Vector2.ZERO
	chain_end = Vector3.ZERO
	chain_arc_r = 0.0
	equal_leg = false
	app.road_view.preview({})
	ui.set_curve_preview(PackedVector3Array())

func _clear_pending():
	pending = false
	drag_handle = -1
	aim = {}
	active_guides = []
	equal_leg = false
	app.road_view.preview({})
	ui.set_curve_preview(PackedVector3Array())

func back() -> bool:
	if not active: return false
	if ui.page in ["menu", "settings", "help", "view", "number"]: return false
	if ui.popover != "":
		ui.popover = ""
		return true
	if pending:
		if points.size() > 1:
			points.pop_back()
			bindings.pop_back()
		_clear_pending()
		return true
	if not points.is_empty():
		_reset_chain()
		return true
	close()
	return true

func press(id: String) -> bool:
	if not active:
		if id != "builder": return false
		open()
		return true
	match id:
		"b_line", "b_corner", "b_arc", "b_ring":
			var next_shape := id.trim_prefix("b_")
			if next_shape != shape:
				shape = next_shape
				pending = false
				drag_handle = -1
				if shape == "ring":
					points = []
					bindings = []
					chain_id = ""
					chain_dir = Vector2.ZERO
				elif points.size() > 1:
					points = [points[0]]
					bindings = [bindings[0]]
				aim = {}
				active_guides = []
				equal_leg = false
				app.road_view.preview({})
				ui.set_curve_preview(PackedVector3Array())
		"b_confirm":
			if pending and points.size() >= 2:
				_commit_segment(points, bindings)
		"b_lanes_pop":
			ui.popover = "" if ui.popover == "b_lanes" else "b_lanes"
		"elev_pop":
			ui.popover = "" if ui.popover == "elev" else "elev"
		"b_break":
			_reset_chain()
		"b_arc_90":
			arc_turn = 90.0 * (1.0 if arc_turn >= 0.0 else -1.0)
			if pending: _refresh_pending()
		"b_arc_180":
			arc_turn = 180.0 * (1.0 if arc_turn >= 0.0 else -1.0)
			if pending: _refresh_pending()
		"b_arc_270":
			arc_turn = 270.0 * (1.0 if arc_turn >= 0.0 else -1.0)
			if pending: _refresh_pending()
		"b_arc_flip":
			arc_turn = -arc_turn
			if pending: _refresh_pending()
		"pair":
			paired = not paired
			ui.toast(ui.t("已开启双线双向", "Dual road On") if paired else ui.t("已切回单线", "Single road"))
			if pending: _refresh_pending()
		"angle_snap":
			ui.angle_snap = not ui.angle_snap
			ui.toast(ui.t("角度对齐 · 开", "Angle snap On") if ui.angle_snap else ui.t("角度对齐 · 关", "Angle snap Off"))
		"snap":
			ui.snap = not ui.snap
			ui.toast(ui.t("吸附 · 开", "Snap On") if ui.snap else ui.t("吸附 · 关", "Snap Off"))
		"undo":
			if pending:
				if points.size() > 1:
					points.pop_back()
					bindings.pop_back()
				_clear_pending()
			elif points.size() > 1:
				points.pop_back()
				bindings.pop_back()
				aim = {}
				app.road_view.preview({})
				ui.set_curve_preview(PackedVector3Array())
			elif not app.book.past.is_empty():
				app.action("undo")
				_reset_chain()
			elif not points.is_empty():
				_reset_chain()
		"ok", "done":
			close()
		_:
			if id.begins_with("bl_"):
				var next_lanes := int(id.trim_prefix("bl_"))
				if next_lanes != lanes and not chain_id.is_empty():
					chain_id = ""
					chain_dir = Vector2.ZERO
					ui.toast(ui.t("已换车道数，新段独立起建", "Lane count changed · starting new segment"))
				lanes = next_lanes
				app.pen.lanes = lanes
				ui.popover = ""
				if pending: _refresh_pending()
			elif id.begins_with("el_"):
				height = float(id.trim_prefix("el_"))
				app.pen.y = height
				ui.popover = ""
				if pending:
					for i in points.size():
						if bindings[i].is_empty():
							points[i].y = height
					_refresh_pending()
				elif points.size() == 1 and bindings[0].is_empty():
					points[0].y = height
			else:
				return false
	return true

func _screen(p: Vector3) -> Vector2:
	return app.site.cam.unproject_position(p)

func _hits(pos: Vector2) -> Array:
	if not ui.snap: return []
	return app._pick(pos)

func _line_ix(p1: Vector2, d1: Vector2, p2: Vector2, d2: Vector2):
	var denom: float = d1.cross(d2)
	if absf(denom) < 0.05: return null
	return p1 + d1 * ((p2 - p1).cross(d2) / denom)

func _solve_apex(p0: Vector3, d0: Vector2, p2: Vector3, d2: Vector2):
	var a2 := Vector2(p0.x, p0.z)
	var b2 := Vector2(p2.x, p2.z)
	var ix = _line_ix(a2, d0, b2, d2)
	if ix == null: return null
	var t0: float = (ix - a2).dot(d0)
	var t2: float = (b2 - ix).dot(d2)
	if t0 < 0.6 or t2 < 0.6: return null
	return Vector3(ix.x, lerpf(p0.y, p2.y, t0 / maxf(0.001, t0 + t2)), ix.y)

func _has_chain_dir(p0: Vector3, b0: Dictionary) -> bool:
	if not b0.is_empty(): return false
	return chain_dir.length() > 0.5 and chain_end.distance_to(p0) < 0.1

func _guide_point(origin: Vector3, raw: Vector3, pt_count: int) -> Dictionary:
	var out := {"p": raw, "guides": [], "kind": "", "equal_leg": false}
	var raw2 := Vector2(raw.x, raw.z)
	var o2 := Vector2(origin.x, origin.z)
	# Equal-leg snap for symmetric 1/4-circle / corner bends (even when angle_snap is off, gently assist)
	if shape == "corner" and pt_count == 2 and points.size() >= 2:
		var p0 := Vector2(points[0].x, points[0].z)
		var leg1 := p0.distance_to(o2)
		var d2 := raw2 - o2
		var leg2 := d2.length()
		if leg1 >= 4.0 and leg2 >= 4.0 and absf(leg2 - leg1) <= maxf(4.0, leg1 * 0.08):
			var snapped := o2 + d2.normalized() * leg1
			raw = Vector3(snapped.x, raw.y, snapped.y)
			raw2 = snapped
			out.p = raw
			out.equal_leg = true
	if not ui.angle_snap: return out
	var ref: Vector2 = ui._ref_axis(origin)
	var has_host := false
	if not points.is_empty() and not bindings[0].is_empty() and app.book.by_id.has(bindings[0].id):
		var d3: Vector3 = app.book.anchor(bindings[0]).d
		var d2 := Vector2(d3.x, d3.z)
		if d2.length() > 0.01:
			ref = d2.normalized()
			has_host = true
	elif not points.is_empty() and _has_chain_dir(points[0], bindings[0]):
		ref = chain_dir.normalized()
		has_host = true
	elif points.size() >= 2 and pt_count >= 2:
		var prev := Vector2(points[1].x - points[0].x, points[1].z - points[0].z)
		if prev.length() > 0.5:
			ref = prev.normalized()
			has_host = true
	# Host tangent lock when placing corner apex P1 off a bound/chained road
	if shape == "corner" and pt_count == 1 and has_host:
		var along: float = (raw2 - o2).dot(ref)
		if along > 0.5:
			var p2 := o2 + ref * along
			out.p = Vector3(p2.x, raw.y, p2.y)
			out.guides.append({"a": o2, "b": p2, "kind": "tangent"})
			out.kind = "tangent"
			return out
	# Check intersections with existing road end tangents
	var raw_px: Vector2 = _screen(raw)
	var best_px := 15.0
	var best_ix = null
	var best_rays := []
	for rd in app.book.roads:
		var rpts: PackedVector3Array = rd.points
		if rpts.size() < 2: continue
		for at_end in [false, true]:
			var ep: Vector3 = rpts[-1] if at_end else rpts[0]
			var td3: Vector3 = (rpts[-1] - rpts[-2]) if at_end else (rpts[1] - rpts[0])
			var td2 := Vector2(td3.x, td3.z)
			if td2.length() < 0.01: continue
			td2 = td2.normalized()
			var e2 := Vector2(ep.x, ep.z)
			for r1 in [0.0, PI * 0.5]:
				for r2 in [0.0, PI * 0.5]:
					var ix = _line_ix(o2, ref.rotated(r1), e2, td2.rotated(r2))
					if ix == null: continue
					var ix3 := Vector3(ix.x, raw.y, ix.y)
					if ix3.distance_to(origin) < 1.0: continue
					var d_px: float = raw_px.distance_to(_screen(ix3))
					if d_px < best_px:
						best_px = d_px
						best_ix = ix3
						best_rays = [{"a": o2, "b": ix, "kind": "intersect"}, {"a": e2, "b": ix, "kind": "intersect"}]
	if best_ix != null:
		out.p = best_ix
		out.guides = best_rays
		out.kind = "intersect"
		return out
	# Soft 0/45/90/135/180° angle snap
	var delta := raw2 - o2
	var dist := delta.length()
	if dist >= 8.0:
		var sdeg: float = rad_to_deg(ref.angle_to(delta))
		for a in [0.0, 45.0, 90.0, 135.0, 180.0, -45.0, -90.0, -135.0, -180.0]:
			if absf(sdeg - a) <= 6.0:
				var d := ref.rotated(deg_to_rad(a))
				var snp := o2 + d * dist
				out.p = Vector3(snp.x, raw.y, snp.y)
				out.guides.append({"a": o2, "b": snp, "kind": "angle"})
				out.kind = "angle"
				return out
	return out

func _build_draft(pts: Array, bnds: Array, use_pair: bool):
	var d = Draft.new()
	d.lanes = lanes
	if pts.size() < 2: return d
	if shape == "ring":
		var c: Vector3 = pts[0]
		var edge: Vector3 = pts[1]
		var r := clampf(Vector2(edge.x - c.x, edge.z - c.z).length(), 4.0, 2000.0)
		var ry := c.y
		var rad_dir := Vector2(edge.x - c.x, edge.z - c.z).normalized()
		if rad_dir.length() < 0.01: rad_dir = Vector2(1, 0)
		var start2 := Vector2(c.x, c.z) + rad_dir * r
		var tan0 := Vector2(-rad_dir.y, rad_dir.x) # right-hand CCW/CW tangent matching +90° turn
		d.add_point(Vector3(start2.x, ry, start2.y))
		var arm := minf(r * 0.4, 20.0)
		d.knots[0].hx = tan0.x * arm
		d.knots[0].hz = tan0.y * arm
		var cur_dir := tan0
		var cur_p := start2
		var sr := Draft.Path.stable_parameter(r)
		for _i in 4:
			var next_dir := cur_dir.rotated(PI * 0.5)
			var u := (Draft.Path._right(cur_dir) - Draft.Path._right(next_dir)) * r
			cur_p = cur_p + u
			if d.add_point(Vector3(cur_p.x, ry, cur_p.y), "line").ok:
				d.knots[-1].via = "arc"
				d.knots[-1].radius = sr
				d.knots[-1].turn = 90.0
			cur_dir = next_dir
		return d

	d.add_point(pts[0])
	var has_start_bind := false
	var start_dir := Vector2.ZERO
	if not bnds[0].is_empty() and not use_pair:
		d.bind_end(app.book, true, bnds[0])
		has_start_bind = not d._start.is_empty()
		if has_start_bind:
			var ad: Vector3 = app.book.anchor(bnds[0]).d
			start_dir = Vector2(ad.x, ad.z).normalized()
	elif bnds[0].is_empty() and not use_pair and not chain_id.is_empty():
		if shape == "arc" and _has_chain_dir(pts[0], bnds[0]):
			# Use exact analytical end tangent so consecutive arcs close with 0.000m error!
			start_dir = chain_dir.normalized()
		else:
			var tail: Dictionary = Tail.available(app.book, chain_id)
			if tail.ok and tail.lanes == lanes and tail.p.distance_to(pts[0]) < 0.1:
				d.bind_end(app.book, true, tail.pick)
				has_start_bind = not d._start.is_empty()
				if has_start_bind:
					var td: Vector3 = app.book.anchor(tail.pick).d
					start_dir = Vector2(td.x, td.z).normalized()
	elif _has_chain_dir(pts[0], bnds[0]):
		start_dir = chain_dir.normalized()

	if shape == "arc" and pts.size() == 2:
		var a: Vector3 = pts[0]
		var b: Vector3 = pts[1]
		var chord := Vector2(b.x - a.x, b.z - a.z)
		var L := chord.length()
		if L >= 0.5 and d.add_point(b, "line").ok:
			var sgn := 1.0 if arc_turn >= 0.0 else -1.0
			var mag := clampf(absf(arc_turn), 5.0, 350.0)
			if has_start_bind or start_dir.length() > 0.5:
				# TRUE via="arc" departing tangent! NEVER downgrade to smooth.
				var end_d := start_dir.rotated(deg_to_rad(mag * sgn))
				var u := (Draft.Path._right(start_dir) - Draft.Path._right(end_d)) * sgn
				var r_proj: float = chord.dot(u) / maxf(0.001, u.length_squared())
				var r_chord: float = L / maxf(0.001, 2.0 * sin(deg_to_rad(mag * 0.5)))
				var r := clampf(r_proj if r_proj >= 1.0 else r_chord, 1.0, 5000.0)
				if chain_arc_r >= 4.0 and absf(r - chain_arc_r) <= maxf(6.0, chain_arc_r * 0.14):
					r = chain_arc_r
				if not has_start_bind:
					var arm := minf(r * 0.4, 20.0)
					d.knots[0].hx = start_dir.x * arm
					d.knots[0].hz = start_dir.y * arm
				var ep2 := Vector2(a.x, a.z) + u * r
				d.knots[1].x = ep2.x
				d.knots[1].z = ep2.y
				d.knots[1].via = "arc"
				d.knots[1].radius = Draft.Path.stable_parameter(r)
				d.knots[1].turn = Draft.Path.stable_parameter(mag * sgn)
			else:
				var r := clampf(L / maxf(0.001, 2.0 * sin(deg_to_rad(mag * 0.5))), 1.0, 5000.0)
				var da := chord.normalized().rotated(-deg_to_rad(mag * sgn * 0.5))
				var arm := minf(r * 0.4, 20.0)
				d.knots[0].hx = da.x * arm
				d.knots[0].hz = da.y * arm
				d.knots[1].via = "arc"
				d.knots[1].radius = Draft.Path.stable_parameter(r)
				d.knots[1].turn = Draft.Path.stable_parameter(mag * sgn)
	elif shape == "corner" and pts.size() == 3:
		var p0: Vector3 = pts[0]
		var p1: Vector3 = pts[1]
		var p2: Vector3 = pts[2]
		if not bnds[0].is_empty() and not bnds[2].is_empty() and not use_pair:
			var f0: Dictionary = app.book.anchor(bnds[0])
			var f2: Dictionary = app.book.anchor(bnds[2])
			var apex = _solve_apex(f0.p, Vector2(f0.d.x, f0.d.z).normalized(), f2.p, Vector2(f2.d.x, f2.d.z).normalized())
			if apex != null:
				p1 = apex
			else:
				d.add_point(p2, "smooth")
				d.bind_end(app.book, false, bnds[2])
				return d
		elif not bnds[2].is_empty() and not use_pair:
			var f2: Dictionary = app.book.anchor(bnds[2])
			var d2 := Vector2(f2.d.x, f2.d.z).normalized()
			var proj := Vector2(f2.p.x, f2.p.z) + d2 * (Vector2(p1.x - f2.p.x, p1.z - f2.p.z)).dot(d2)
			p1 = Vector3(proj.x, p1.y, proj.y)
		if d.add_point(p1, "line").ok and d.add_point(p2, "line").ok:
			if not bnds[2].is_empty() and not use_pair:
				d.bind_end(app.book, false, bnds[2])
			var a2 := Vector2(d.knots[0].x, d.knots[0].z)
			var m2 := Vector2(d.knots[1].x, d.knots[1].z)
			var c2 := Vector2(d.knots[2].x, d.knots[2].z)
			var leg1 := a2.distance_to(m2)
			var leg2 := m2.distance_to(c2)
			if leg1 > 0.5 and leg2 > 0.5:
				var ang := absf(a2.direction_to(m2).angle_to(m2.direction_to(c2)))
				if ang >= 0.02 and ang <= PI - 0.05:
					var rr := minf(5000.0, minf(leg1, leg2) * 0.985 / maxf(0.001, tan(ang * 0.5)))
					if rr >= 1.0: d.set_round(1, rr)
	else:
		var use_via := "smooth" if (pts.size() == 2 and (not bnds[0].is_empty() or not bnds[1].is_empty() or start_dir.length() > 0.5) and not use_pair) else "line"
		if use_pair and start_dir.length() > 0.5 and shape == "line":
			# Keep straight continuation aligned when chaining dual roads
			var a2 := Vector2(pts[0].x, pts[0].z)
			var b2 := Vector2(pts[1].x, pts[1].z)
			var L := a2.distance_to(b2)
			if L >= 0.5 and a2.direction_to(b2).dot(start_dir) < 0.999:
				var arm := minf(L * 0.35, 20.0)
				d.knots[0].hx = start_dir.x * arm
				d.knots[0].hz = start_dir.y * arm
				use_via = "smooth"
		if d.add_point(pts[1], use_via).ok and not bnds[1].is_empty() and not use_pair:
			d.bind_end(app.book, false, bnds[1])
	return d

func _parallel_specs(rd: Dictionary) -> Array:
	var step: float = float(rd.lanes) * 3.6 + 2.0 + float(app.tools.gap)
	return [app.book.parallel_spec(rd, -step, true)]

func _parallel_previews(pr: Dictionary) -> Array:
	var p: PackedVector3Array = pr.points
	var tangs: PackedVector3Array = pr.get("tangents", PackedVector3Array())
	if p.size() < 2: return []
	var off: float = -(float(lanes) * 3.6 + 2.0 + float(app.tools.gap))
	var pts := PackedVector3Array()
	for j in p.size():
		var d: Vector3 = tangs[j] if j < tangs.size() else (p[mini(j + 1, p.size() - 1)] - p[maxi(j - 1, 0)])
		pts.append(p[j] + d.cross(Vector3.UP).normalized() * off)
	pts.reverse()
	return [{"points": pts, "lanes": lanes}]

func _should_pair(bnds: Array) -> bool:
	if shape == "ring": return false
	return paired and bnds.all(func(b): return b.is_empty())

func _refresh_pending():
	if points.size() < 2: return
	var use_pair := _should_pair(bindings)
	var d = _build_draft(points, bindings, use_pair)
	var pr: Dictionary = d.preview(app.book)
	aim = {"p": points[-1], "hit": bindings[-1], "preview": {}, "companions": [], "pts": points.duplicate(), "use_pair": use_pair}
	if pr.ok:
		aim.preview = pr
		if use_pair:
			aim.companions = _parallel_previews(pr)
			app.road_view.preview_network([pr] + aim.companions)
		else:
			app.road_view.preview(pr)
		ui.set_curve_preview(pr.points, points[-1], Vector3.ZERO)
	else:
		app.road_view.preview({"points": points, "lanes": lanes}, true)
		ui.set_curve_preview(PackedVector3Array(), points[-1], Vector3.ZERO)
		ui.toast(Guard.message(pr), true)

func _eval_aim(pos: Vector2):
	var hits := [] if shape == "ring" else _hits(pos)
	var target_y := height
	var p: Vector3 = app.site.ground_at(pos, target_y) if hits.is_empty() else app.book.anchor(hits[0]).p
	if hits.is_empty(): p.y = target_y
	var g := {"p": p, "guides": [], "kind": "", "equal_leg": false}
	if hits.is_empty() and not points.is_empty() and shape != "ring":
		g = _guide_point(points[-1], p, points.size())
		p = g.p
	active_guides = g.guides
	equal_leg = bool(g.equal_leg)
	var next_pts := points.duplicate()
	var next_bnds := bindings.duplicate()
	next_pts.append(p)
	next_bnds.append(hits[0] if not hits.is_empty() else {})
	var use_pair := _should_pair(next_bnds)
	aim = {"p": p, "hit": hits[0] if not hits.is_empty() else {}, "preview": {}, "companions": [], "pts": next_pts, "use_pair": use_pair}
	if next_pts.size() >= 2 and (shape != "corner" or next_pts.size() >= 3):
		var d = _build_draft(next_pts, next_bnds, use_pair)
		var pr: Dictionary = d.preview(app.book)
		if pr.ok:
			aim.preview = pr
			if use_pair:
				aim.companions = _parallel_previews(pr)
				app.road_view.preview_network([pr] + aim.companions)
			else:
				app.road_view.preview(pr)
			ui.set_curve_preview(pr.points, p, Vector3.ZERO)
		else:
			app.road_view.preview({"points": next_pts, "lanes": lanes}, true)
			ui.set_curve_preview(PackedVector3Array(), p, Vector3.ZERO)
	else:
		app.road_view.preview({})
		ui.set_curve_preview(PackedVector3Array(), p, Vector3.ZERO)

func _commit_segment(pts: Array, bnds: Array):
	var use_pair := _should_pair(bnds)
	var d = _build_draft(pts, bnds, use_pair)
	var pr: Dictionary = d.preview(app.book)
	if not pr.ok:
		last_err = Guard.message(pr)
		ui.toast(last_err, true)
		return
	var tx = Guard.new(app.book)
	var saved: Dictionary = tx.commit_curve_paired(d, _parallel_specs if use_pair else Callable(), app.junction.validate.bind(app))
	if not saved.ok:
		last_err = Guard.message(saved)
		ui.toast(last_err, true)
		return
	last_err = ""
	app.rebuild()
	pending = false
	drag_handle = -1
	aim = {}
	active_guides = []
	equal_leg = false
	app.road_view.preview({})
	ui.set_curve_preview(PackedVector3Array())

	if shape == "ring":
		chain_id = ""
		chain_dir = Vector2.ZERO
		chain_end = Vector3.ZERO
		chain_arc_r = 0.0
		points = []
		bindings = []
		ui.toast(ui.t("已建圆环 %s", "Built ring %s") % saved.id)
		return

	# Read EXACT solved end position & tangent from committed preview!
	var end_p: Vector3 = pr.points[-1] if not pr.points.is_empty() else pts[-1]
	var end_t3: Vector3 = pr.tangents[-1] if not pr.get("tangents", PackedVector3Array()).is_empty() else Vector3.ZERO
	var end_t2 := Vector2(end_t3.x, end_t3.z)
	var end_b: Dictionary = bnds[-1]
	if use_pair or end_b.is_empty():
		chain_id = saved.id
		chain_dir = end_t2.normalized() if end_t2.length() > 0.01 else Vector2.ZERO
		chain_end = end_p
		chain_arc_r = float(pr.arcs[0].radius) if (shape == "arc" and not pr.get("arcs", []).is_empty()) else 0.0
		points = [end_p]
		bindings = [{}]
	else:
		chain_id = ""
		chain_dir = Vector2.ZERO
		chain_end = Vector3.ZERO
		chain_arc_r = 0.0
		points = []
		bindings = []
	height = end_p.y
	app.pen.y = height
	var msg: String = ui.t("已建 %s", "Built %s") % saved.id
	if pr.max_grade > 10.0:
		msg += " · %.1f%%" % pr.max_grade
	ui.toast(msg, pr.max_grade > 10.0)

func _hit_handle(pos: Vector2) -> int:
	var best := -1
	var best_d := 26.0
	for i in points.size():
		var dd := pos.distance_to(_screen(points[i]))
		if dd < best_d:
			best_d = dd
			best = i
	return best

func _enter_pending(next_pt: Vector3, next_bnd: Dictionary):
	points.append(next_pt)
	bindings.append(next_bnd)
	pending = true
	drag_handle = -1
	_refresh_pending()

func tap(pos: Vector2):
	ui.note.hide()
	ui.popover = ""
	if pending:
		# Allow tapping near a handle without losing pending preview
		if _hit_handle(pos) >= 0: return
		# Move the active endpoint (or radius edge in ring) to the tapped spot for quick fine-tune
		var idx := points.size() - 1
		var hits := [] if shape == "ring" else _hits(pos)
		var p: Vector3 = app.site.ground_at(pos, height) if hits.is_empty() else app.book.anchor(hits[0]).p
		if hits.is_empty(): p.y = points[idx].y
		if hits.is_empty() and shape != "ring" and idx > 0:
			var g := _guide_point(points[idx - 1], p, idx)
			p = g.p
			active_guides = g.guides
			equal_leg = bool(g.equal_leg)
		points[idx] = p
		bindings[idx] = hits[0] if not hits.is_empty() else {}
		_refresh_pending()
		ui.sync()
		return
	if points.is_empty():
		var hits := [] if shape == "ring" else _hits(pos)
		var p: Vector3 = app.site.ground_at(pos, height) if hits.is_empty() else app.book.anchor(hits[0]).p
		if hits.is_empty(): p.y = height
		else:
			height = p.y
			app.pen.y = height
		points = [p]
		bindings = [hits[0] if not hits.is_empty() else {}]
		chain_id = ""
		chain_dir = Vector2.ZERO
		ui.sync()
		return
	_eval_aim(pos)
	if shape == "corner" and points.size() == 1:
		points.append(aim.p)
		bindings.append(aim.hit)
		aim = {}
		ui.sync()
		return
	_enter_pending(aim.p, aim.hit)
	ui.sync()

func start_drag(pos: Vector2) -> bool:
	if points.is_empty(): return false
	ui.note.hide()
	ui.popover = ""
	if pending:
		var h := _hit_handle(pos)
		if h >= 0:
			drag_handle = h
			aim_drag = true
			return true
		return false
	aim_drag = true
	_eval_aim(pos)
	ui.redraw()
	return true

func drag(pos: Vector2):
	if not aim_drag: return
	if pending and drag_handle >= 0:
		var i := drag_handle
		var hits := [] if (shape == "ring" or (i == 0 and chain_dir.length() > 0.5)) else _hits(pos)
		var p: Vector3 = app.site.ground_at(pos, height) if hits.is_empty() else app.book.anchor(hits[0]).p
		if hits.is_empty(): p.y = points[i].y
		if hits.is_empty() and i > 0 and shape != "ring":
			var g := _guide_point(points[i - 1], p, i)
			p = g.p
			active_guides = g.guides
			equal_leg = bool(g.equal_leg)
		else:
			active_guides = []
			equal_leg = false
		points[i] = p
		bindings[i] = hits[0] if not hits.is_empty() else {}
		_refresh_pending()
		ui.redraw()
		return
	_eval_aim(pos)
	ui.redraw()

func end_drag(cancelled: bool):
	if not aim_drag: return
	aim_drag = false
	if pending:
		drag_handle = -1
		if not cancelled:
			_refresh_pending()
		ui.sync()
		return
	if cancelled:
		aim = {}
		active_guides = []
		equal_leg = false
		app.road_view.preview({})
		ui.set_curve_preview(PackedVector3Array())
		ui.sync()
		return
	if aim.is_empty(): return
	if shape == "corner" and points.size() == 1:
		points.append(aim.p)
		bindings.append(aim.hit)
		aim = {}
		ui.sync()
		return
	_enter_pending(aim.p, aim.hit)
	ui.sync()

func floating(left, top, right, bottom):
	ui._cluster([["menu", ui.t("工坊", "Menu")], ["view", ui.t("视图", "View")]], Vector2(left, top))
	var shapes := [
		["b_line", ui.t("直线", "Line"), ui.t("直线", "Line"), "active" if shape == "line" else ""],
		["b_corner", ui.t("曲线", "Curve"), ui.t("曲线", "Curve"), "active" if shape == "corner" else ""],
		["b_arc", ui.t("圆弧", "Arc"), ui.t("圆弧", "Arc"), "active" if shape == "arc" else ""],
		["b_ring", ui.t("圆环", "Ring"), ui.t("圆环", "Ring"), "active" if shape == "ring" else ""]
	]
	ui._cluster(shapes, Vector2(roundf((left + right) * 0.5), top))
	var scard = ui.root.get_child(ui.root.get_child_count() - 1)
	if is_instance_valid(scard):
		scard.position.x = roundf((left + right - scard.size.x) * 0.5)
		ui.blocks[-1] = scard.get_rect()
	var toggles := [
		["pair", ui.t("双线双向", "Dual"), "", "active" if paired and shape != "ring" else ""],
		["angle_snap", ui.t("角度对齐", "Angle"), "", "active" if ui.angle_snap else ""],
		["snap", ui.t("吸附", "Snap"), "", "active" if ui.snap else ""]
	]
	ui._cluster(toggles, Vector2(right, top), true)
	var hist := [["back", ui.t("返回", "Back")]]
	if pending or points.size() > 1 or not app.book.past.is_empty():
		hist.append(["undo", ui.t("撤回", "Undo")])
	if not points.is_empty():
		hist.append(["b_break", ui.t("断开另起", "New")])
	ui._cluster(hist, Vector2(left, bottom))
	var acts := [
		["b_lanes_pop", ui.t("车道数", "Lanes"), "%dL" % lanes, "active" if ui.popover == "b_lanes" else ""],
		["elev_pop", ui.t("层高", "Height"), "%dm" % roundi(height), "active" if ui.popover == "elev" else ""],
	]
	if pending:
		acts.append(["b_confirm", ui.t("确认", "Confirm"), ui.t("确认", "Confirm"), "primary"])
	else:
		acts.append(["ok", ui.t("完成", "Done"), ui.t("完成", "Done"), "primary"])
	ui._cluster(acts, Vector2(right, bottom), true)
	if ui.popover == "elev":
		var chips: Array = []
		for h in [0, 9, 18, 27, 36]:
			chips.append(["el_" + str(h), str(h) + "m", str(h) + "m", "active" if is_equal_approx(height, float(h)) else "", false])
		ui._mini_bar(chips, right, bottom - ui.H - 3, 10)
	elif ui.popover == "b_lanes":
		var lchips: Array = []
		for n in [1, 2, 3, 4, 6]:
			lchips.append(["bl_" + str(n), str(n) + "L", str(n) + "L", "active" if lanes == n else "", false])
		ui._mini_bar(lchips, right, bottom - ui.H - 3, 10)
	elif shape == "arc":
		var achips: Array = [
			["b_arc_90", "90°", "90°", "active" if is_equal_approx(absf(arc_turn), 90.0) else "", false],
			["b_arc_180", "180°", "180°", "active" if is_equal_approx(absf(arc_turn), 180.0) else "", false],
			["b_arc_270", "270°", "270°", "active" if is_equal_approx(absf(arc_turn), 270.0) else "", false],
			["b_arc_flip", "↺↻", "↻" if arc_turn > 0 else "↺", "", false]
		]
		ui._mini_bar(achips, right, bottom - ui.H - 3, 10)

func _draw_badge(g, pos: Vector2, text: String, color: Color):
	var font = g.ui.root.theme.default_font
	var sz: Vector2 = font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12)
	var rect := Rect2(pos - Vector2(sz.x * 0.5 + 5, 10), Vector2(sz.x + 10, 20))
	if not g._open(rect): return
	g.draw_rect(rect, Color("0a212ad8"), true)
	g.draw_string(font, rect.position + Vector2(5, 14), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, color)

func _draw_corner_guides(g, p0: Vector3, p1: Vector3, p2: Vector3, color: Color):
	var s0: Vector2 = _screen(p0)
	var s1: Vector2 = _screen(p1)
	var s2: Vector2 = _screen(p2)
	g._line(s0, s1, Color(1, 1, 1, 0.55))
	g._line(s1, s2, Color(1, 1, 1, 0.55))
	var w0 := Vector2(p1.x - p0.x, p1.z - p0.z)
	var w1 := Vector2(p2.x - p1.x, p2.z - p1.z)
	if w0.length() < 0.5 or w1.length() < 0.5: return
	var d1 := s1.direction_to(s0)
	var d2 := s1.direction_to(s2)
	var turn_deg := absf(rad_to_deg(w0.angle_to(w1)))
	if absf(turn_deg - 90.0) <= 1.5:
		var q1 := s1 + d1 * 16.0
		var q2 := s1 + d2 * 16.0
		var qc := q1 + d2 * 16.0
		g.draw_polyline(PackedVector2Array([q1, qc, q2]), g.DARK, 4.0, true)
		g.draw_polyline(PackedVector2Array([q1, qc, q2]), color, 2.0, true)
		_draw_badge(g, s1 + (d1 + d2).normalized() * 34.0, "90°", color)
	else:
		var a0 := d1.angle()
		var sweep := d1.angle_to(d2)
		g.draw_arc(s1, 20.0, a0, a0 + sweep, 18, g.DARK, 4.0, true)
		g.draw_arc(s1, 20.0, a0, a0 + sweep, 18, color, 2.0, true)
		_draw_badge(g, s1 + d1.rotated(sweep * 0.5) * 36.0, "%d°" % roundi(turn_deg), color)
	var bisector := (d1 + d2).normalized()
	var n1 := d1.orthogonal()
	if n1.dot(bisector) > 0.0: n1 = -n1
	var n2 := d2.orthogonal()
	if n2.dot(bisector) > 0.0: n2 = -n2
	_draw_badge(g, s0.lerp(s1, 0.5) + n1 * 18.0, "%dm" % roundi(w0.length()), Color("d6f5ff"))
	var leg2_lbl := "%dm =" % roundi(w1.length()) if equal_leg else "%dm" % roundi(w1.length())
	_draw_badge(g, s1.lerp(s2, 0.5) + n2 * 18.0, leg2_lbl, color if equal_leg else Color("d6f5ff"))

func draw(g):
	var CYAN := Color("45f0ff")
	if not points.is_empty() and not bindings[0].is_empty() and app.book.by_id.has(bindings[0].id):
		var bp: Dictionary = bindings[0]
		g._lane(app.book.by_id[bp.id], bp.t, bp.lane, g.GOLD)
		var hd3: Vector3 = app.book.anchor(bp).d
		var hd2 := Vector2(hd3.x, hd3.z)
		if hd2.length() > 0.01:
			g._line(_screen(points[0]), _screen(points[0] + Vector3(hd2.normalized().x, 0, hd2.normalized().y) * 100.0), CYAN)
	elif not points.is_empty() and _has_chain_dir(points[0], bindings[0]):
		g._line(_screen(points[0]), _screen(points[0] + Vector3(chain_dir.x, 0, chain_dir.y) * 80.0), CYAN)
	# Always show P0->P1 guide leg when corner already placed P1 and waiting for P2
	if shape == "corner" and points.size() == 2 and not pending:
		g._line(_screen(points[0]), _screen(points[1]), CYAN)
		var l1 := Vector2(points[1].x - points[0].x, points[1].z - points[0].z).length()
		_draw_badge(g, _screen(points[0]).lerp(_screen(points[1]), 0.5) + Vector2(0, -14), "%dm" % roundi(l1), CYAN)
	for ray in active_guides:
		var y := height if points.is_empty() else float(points[-1].y)
		var sa: Vector2 = _screen(Vector3(ray.a.x, y, ray.a.y))
		var sb: Vector2 = _screen(Vector3(ray.b.x, y, ray.b.y))
		g._line(sa, sb + sa.direction_to(sb) * 40.0, CYAN)
		if ray.kind == "intersect":
			g.draw_polyline(PackedVector2Array([sb + Vector2(0, -8), sb + Vector2(8, 0), sb + Vector2(0, 8), sb + Vector2(-8, 0), sb + Vector2(0, -8)]), CYAN, 2.0, true)
	for pt in points:
		g._dot(pt, g.GOLD, 9 if pending else 7)
	var text := ""
	if not aim.is_empty():
		var ah: Dictionary = aim.get("hit", {})
		if not ah.is_empty() and app.book.by_id.has(ah.id):
			g._lane(app.book.by_id[ah.id], ah.t, ah.lane, CYAN)
		var pr: Dictionary = aim.get("preview", {})
		if not pr.is_empty():
			g._trace(pr.points)
			for c in aim.get("companions", []):
				var spts := PackedVector2Array()
				for p in c.points: spts.append(_screen(p))
				if spts.size() >= 2: g.draw_polyline(spts, CYAN, 2.0, true)
			if shape == "corner" and aim.pts.size() == 3:
				_draw_corner_guides(g, aim.pts[0], aim.pts[1], aim.pts[2], CYAN)
			elif shape == "arc" and aim.pts.size() == 2:
				var chord_m := Vector2(aim.pts[1].x - aim.pts[0].x, aim.pts[1].z - aim.pts[0].z).length()
				g._line(_screen(aim.pts[0]), _screen(aim.pts[1]), CYAN)
				_draw_badge(g, _screen(aim.pts[0]).lerp(_screen(aim.pts[1]), 0.5) + Vector2(0, 16), "%dm" % roundi(chord_m), Color("d6f5ff"))
			elif shape == "ring" and aim.pts.size() == 2:
				var r_m := Vector2(aim.pts[1].x - aim.pts[0].x, aim.pts[1].z - aim.pts[0].z).length()
				g._line(_screen(aim.pts[0]), _screen(aim.pts[1]), CYAN)
				_draw_badge(g, _screen(aim.pts[0]).lerp(_screen(aim.pts[1]), 0.5) + Vector2(0, -14), "R%dm" % roundi(r_m), CYAN)
			var r_info := ""
			if shape in ["arc", "ring"] and not pr.get("arcs", []).is_empty():
				r_info = "R%.0fm · " % float(pr.arcs[0].radius)
				if shape == "arc":
					r_info += "%+.0f° · " % float(pr.arcs[0].turn)
			elif shape == "corner" and pr.get("min_radius", 0.0) > 0.0:
				r_info = "R%.0fm · " % float(pr.min_radius)
			var dual_note := ""
			if paired and shape != "ring" and not aim.use_pair:
				dual_note = ui.t(" · 单线", " · 1-way")
			text = "%dL%s · %s%.0fm · %.1f%%%s" % [lanes, "×2" if aim.use_pair else "", r_info, pr.length, pr.max_grade, dual_note]
			if pending:
				text = ui.t("拖点微调 · ", "Drag handle · ") + text
			var grade_col: Color = g.WARN if pr.max_grade > 10.0 else CYAN
			_draw_badge(g, _screen(aim.p) + Vector2(0, -24), "%dm · %.1f%%" % [roundi(aim.p.y), pr.max_grade], grade_col)
		elif not pending and points.size() == 1:
			# Live P0->P1 guide line for line, arc, ring AND corner!
			g._line(_screen(points[0]), _screen(aim.p), CYAN)
			var dist := Vector2(aim.p.x - points[0].x, aim.p.z - points[0].z).length()
			var lbl := "R%dm" % roundi(dist) if shape == "ring" else "%dm" % roundi(dist)
			_draw_badge(g, _screen(points[0]).lerp(_screen(aim.p), 0.5) + Vector2(0, -14), lbl, CYAN)
			text = lbl
		if not pending:
			g._dot(aim.p, CYAN, 7)
	elif points.is_empty():
		text = ui.t("点圆心拖半径", "Tap center · drag radius") if shape == "ring" else ui.t("点起点 · 拖出预览", "Tap start · drag to preview")
	elif shape == "corner" and points.size() == 1:
		text = ui.t("拖向转角顶点", "Drag to corner apex")
	elif shape == "ring":
		text = ui.t("拖出圆环半径", "Drag ring radius")
	else:
		text = ui.t("拖向终点预览", "Drag to end to preview")
	g.caption = text
	g._label()
