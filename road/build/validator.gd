extends RefCounted
## 施工校验：太短、过陡、角度过小、重叠、净空不足。见 docs/road/04 §3.5、03 §5。

const Catalog = preload("res://road/core/catalog.gd")
const Bezier = preload("res://road/core/bezier.gd")
const Tuning = preload("res://road/core/tuning.gd")
const Text = preload("res://road/core/text.gd")

## 错误码 → 中文提示（界面经 Lang.tr_text 翻译）。
const MESSAGES := {
	"arc_target": "目标不在本段圆弧上，改用四点过渡",
	"arc_tangent": "断头不相切，请用四点过渡",
	"zero_arm": "控制臂不能为零",
	"too_short": "太短",
	"slope": "坡度过大",
	"angle": "角度过小",
	"overlap": "与其他道路重叠",
	"clearance": "净空不足",
	"same_point": "起终点重合",
	"below_ground": "不能低于地面",
	"out_of_bounds": "超出允许范围",
	"missing": "目标已不存在",
}


static func message(code: String) -> String:
	return Text.t(MESSAGES.get(code, code))


## first_id：本次施工开始时的 next_id，id ≥ first_id 的路段都是本次新建（含拆分产物）。
static func validate(net, plan, first_id: int) -> void:
	var touched := {}
	for sid in range(first_id, net.next_id):
		if not net.segments.has(sid):
			continue
		var s = net.segments[sid]
		touched[s.a] = true
		touched[s.b] = true
		var lut = net.lut(sid)
		var sp = net.profile_of(sid)
		if lut.length < sp.min_length - 1e-3:
			plan.add_error("too_short")
	for sid in plan.new_segments:
		if not net.segments.has(sid):
			continue
		var lut = net.lut(sid)
		var sp = net.profile_of(sid)
		plan.max_grade = maxf(plan.max_grade, lut.max_grade())
		if lut.max_grade() > sp.max_slope + 1e-4:
			plan.add_error("slope")
	for nid in touched:
		if not net.nodes.has(nid):
			continue
		var segs: PackedInt32Array = net.nodes[nid].segments
		for i in segs.size():
			for j in range(i + 1, segs.size()):
				var si := segs[i]
				var sj := segs[j]
				if si < first_id and sj < first_id:
					continue
				var di: Vector3 = net.end_dir(si, nid)
				var dj: Vector3 = net.end_dir(sj, nid)
				var angle := rad_to_deg(acos(clampf(di.dot(dj), -1.0, 1.0)))
				var need := minf(net.profile_of(si).min_angle, net.profile_of(sj).min_angle)
				if angle < need - 0.01:
					plan.add_error("angle")
		var sh = net.shape(nid)
		if not sh.ok or sh.cramped:
			plan.add_error("too_short")
	_overlap(net, plan, first_id)


static func _arc_from(net, sid: int, nid: int, s: float) -> float:
	return s if net.segments[sid].a == nid else net.lut(sid).length - s


## 升级单段时的碰撞与路口空间校验（无政府模式下返回空数组）。见 04 CS-074。
static func check_upgrade(net, sid: int, profile: StringName, anarchy := false) -> Array:
	if anarchy or not net.segments.has(sid) or not Catalog.has(profile):
		return []
	var errors := []
	net.begin("upgrade_check", true)
	net.set_profile(sid, profile)
	var s = net.segments[sid]
	for nid in [s.a, s.b]:
		var sh = net.shape(nid)
		if not sh.ok or sh.cramped:
			if not errors.has("too_short"):
				errors.append("too_short")
	var ov := _overlap_for(net, PackedInt32Array([sid]), {})
	if ov != "" and not errors.has(ov):
		errors.append(ov)
	net.rollback()
	return errors


## 路面重叠：先按路段包围盒一次筛选候选，再用 3 点横断面与候选包围盒过滤。
## 共享节点的路口裁切范围内不计；平行路模式下主路与伴随路之间也互相校验。见 03 §5。
static func _overlap(net, plan, _first_id: int) -> void:
	if plan.companion_segments.is_empty():
		var skip := {}
		for sid in plan.new_segments:
			skip[sid] = true
		var err := _overlap_for(net, plan.new_segments, skip)
		if err != "":
			plan.add_error(err)
		return
	var comp_set := {}
	for sid in plan.companion_segments:
		comp_set[sid] = true
	var all_new := {}
	var primary := PackedInt32Array()
	for sid in plan.new_segments:
		all_new[sid] = true
		if not comp_set.has(sid):
			primary.append(sid)
	var err := _overlap_for(net, primary, all_new)
	if err == "":
		err = _overlap_for(net, plan.companion_segments, comp_set)
	if err != "":
		plan.add_error(err)


static func _overlap_for(net, segs: PackedInt32Array, skip: Dictionary) -> String:
	const TOL := Tuning.OVERLAP_TOLERANCE
	for sid in segs:
		if not net.segments.has(sid):
			continue
		var seg = net.segments[sid]
		var lut = net.lut(sid)
		var hw: float = net.profile_of(sid).half_width()
		var cands := []
		var my_box: Rect2 = lut.aabb().grow(hw + 1.0)
		for oid in net.segments_in(my_box):
			if oid == sid or skip.has(oid):
				continue
			var olut = net.lut(oid)
			var ohw: float = net.profile_of(oid).half_width()
			var obox: Rect2 = olut.aabb().grow(ohw - TOL)
			if obox.intersects(my_box):
				cands.append([oid, net.segments[oid], olut, ohw, obox])
		if cands.is_empty():
			continue
		var offsets := [-hw + TOL, 0.0, hw - TOL]
		var step := clampf(hw * 0.5, 2.0, 4.0)
		var n := maxi(1, ceili(lut.length / step))
		var ta: float = net.trim(sid, seg.a)
		var tb: float = net.trim(sid, seg.b)
		for k in n + 1:
			var s: float = lut.length * k / n
			var t: float = lut.t_at(s)
			var c0: Vector3 = lut.at_t(t)
			var r: Vector3 = Bezier.right_of(lut.tangent_t(t))
			for cand in cands:
				var oid: int = cand[0]
				var other = cand[1]
				var olut = cand[2]
				var ohw: float = cand[3]
				var obox: Rect2 = cand[4]
				for off in offsets:
					var p: Vector3 = c0 + r * off
					if not obox.has_point(Vector2(p.x, p.z)):
						continue
					var c: Vector3 = olut.closest(p)
					if c.y >= ohw - TOL:
						continue
					var q: Vector3 = olut.at_t(c.x)
					var dy := absf(p.y - q.y)
					if dy >= Tuning.CLEARANCE:
						continue
					var inside := false
					if seg.a == other.a or seg.a == other.b:
						if s <= ta + 0.5 or _arc_from(net, oid, seg.a, c.z) <= net.trim(oid, seg.a) + 0.5:
							inside = true
					if not inside and (seg.b == other.a or seg.b == other.b):
						if lut.length - s <= tb + 0.5 or _arc_from(net, oid, seg.b, c.z) <= net.trim(oid, seg.b) + 0.5:
							inside = true
					if inside:
						continue
					return "clearance" if dy >= Tuning.SAME_LEVEL_DY else "overlap"
	return ""
