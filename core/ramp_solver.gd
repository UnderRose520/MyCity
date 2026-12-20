extends RefCounted
## One new, one-lane link per request. The caller owns the committed document
## and the spatial index. Reuse them across pointer previews.
const Alignment = preload("res://core/ramp_alignment.gd")
const Lift = preload("res://core/ramp_lift.gd")
const Lane = preload("res://core/custom_lane.gd")
const Clearance = preload("res://core/ramp_clearance.gd")
const Supports = preload("res://core/ramp_supports.gd")
const Path = preload("res://core/road_path.gd")
const DEFAULT := {"style":"auto","min_radius":20.0,"max_radius":120.0,"radius":0.0,
		"bend":0.0,"lift":-1.0,"reverse_family":"auto","max_grade":10.0,"clearance":5.0,"max_length":1500.0,
		"vehicle":"any","blocked":{},"bounds":null,"budget":10,"limit":3}
const HINT := {
	"pick":"请重新点选有行驶方向的起点和终点车道。",
	"options":"请检查半径、坡度、净空或空间范围。",
	"space":"请沿行驶方向调整接入点，增大可用范围或减小最小半径。",
	"length":"线路超长，请缩短接续距离或改用短弧。",
	"direction":"请调整接入位置，使行驶方向与匝道切线一致。",
	"radius":"转弯过急，请留出更大转弯空间并增大半径。",
	"grade_limit":"坡度过大，请延长弯道、减小高差或降低飞跨高度。",
	"lane":"请改接已形成、可通行的车道。",
	"unchecked":"几何数据不完整，请检查退化路段和路板折叠。",
	"stale":"路网或选择已更新，请重新预览。",
	"index":"请用当前已提交道路更新净空索引，再重新选线。",
	"budget":"本次搜索预算已用完，请增加预算或指定线形。",
	"supports":"支撑尚未核验，请提供当前方案的布设快照。"
}

var _book
var _audit: Clearance
var _index_revision := -1
var _support: Callable
var _revision := 0
var _serial := 0
var _document := {}
var _before := {}
var _first_snapshot
var _cache := {}
var _tickets := {}
var _from := {}
var _to := {}
var _hosts := {}
var _cfg := {}
var _queue := []
var _tried := 0
var _deferred := false
var _checks := 0
var _failures := []
var _choices := []


static func _error(code: String, pos: Vector3, detail := {}) -> Dictionary:
	var r := {"ok":false,"code":code,"pos":pos,"hint":HINT.get(code,Path.HINT.get(code,HINT.space))}
	r.merge(detail)
	return r


static func _options(c: Dictionary) -> bool:
	for key in c:
		if not DEFAULT.has(key):
			return false
	for k in ["min_radius","max_radius","max_grade","max_length","clearance"]:
		if not Path.number(c[k],0.01,20000.0):
			return false
	if not c.budget is int or not c.limit is int or c.budget<1 or c.budget>24 or c.limit<1 or c.limit>4:
		return false
	if not c.blocked is Dictionary or c.vehicle not in ["any","bus","car"]:
		return false
	if c.bounds!=null and (not c.bounds is Rect2 or not c.bounds.is_finite() or not c.bounds.has_area()):
		return false
	return c.style in ["auto","direct","loop","flyover","turbine"] and c.min_radius>=3 and c.max_radius<=5000 \
			and c.min_radius<=c.max_radius and c.max_grade<=100 and Path.number(c.bend,0,70) \
			and c.reverse_family in ["auto","outer_opposes_net","outer_follows_net"] \
			and (c.bend==0 or c.bend>=1) and Path.number(c.lift,-1,500) and (c.lift==-1 or c.lift>=0) \
			and (c.radius==0 or Path.number(c.radius,c.min_radius,c.max_radius))


func _pick(pick: Dictionary, side: String) -> Dictionary:
	if not pick.get("id") is String or not _book.by_id.has(pick.id) or not Path.number(pick.get("t"),0,1) \
			or not Path.number(pick.get("lane"),1,6) or int(pick.lane)!=pick.lane:
		return _error("pick",Vector3.ZERO,{"side":side})
	var road: Dictionary = _book.by_id[pick.id]
	var host := Lane.new(road)
	_hosts[pick.id] = host
	var issue := host.obstruction(int(pick.lane),pick.t,pick.t,_cfg.vehicle,_cfg.blocked)
	if not issue.is_empty():
		return _error("lane",issue.pos,{"side":side,"cause":issue.code,"id":pick.id,"lane":pick.lane,"t":pick.t})
	var a: Dictionary = _book.anchor(pick)
	if Alignment.flat(a.d).length()<0.01:
		return _error("direction",a.p,{"side":side})
	return {"ok":true}


## Compare indexed road identities at request, step and confirmation boundaries.
## In-place edits still require dirty updates by the owner of the index.
func _index_current() -> bool:
	if _audit._roads.size()!=_book.by_id.size():
		return false
	for id in _book.by_id:
		if not is_same(_audit._roads.get(id),_book.by_id[id]):
			return false
	return true


## Starting a request invalidates previous tickets. Supply a shared prepared
## RampClearance and road_view.preview_supports. Missing evidence fails closed.
func begin(book, audit, source: Dictionary, target: Dictionary, options := {}, supports := Callable()) -> Dictionary:
	cancel()
	if not audit is Clearance:
		return _error("index",Vector3.ZERO)
	_book = book
	_document = book.data
	_before = book.data.duplicate(true)
	_cache = book.by_id
	_audit = audit
	_index_revision = audit.revision
	_support = supports
	_serial = int(book.data.serial)
	_cfg = DEFAULT.duplicate(true)
	_cfg.merge(options.duplicate(true),true)
	if not _options(_cfg):
		return _error("options",Vector3.ZERO)
	if not _index_current():
		return _error("index",Vector3.ZERO)
	_from = source.duplicate()
	_to = target.duplicate()
	for side in ["source","target"]:
		var pick: Dictionary = _from if side=="source" else _to
		# A new gesture uses the current mesh even when the UI reused a
		# loaded endpoint. Leave the original saved spec untouched.
		pick.lane_frame = 1
		# Keep sample fractions stable across Blueprint's full-precision JSON.
		if Path.number(pick.get("t"),0,1):
			for i in 4:
				var normalized = JSON.parse_string(JSON.stringify(pick.t,"",true,true))
				if normalized==pick.t:
					break
				pick.t = normalized
		var checked := _pick(pick,side)
		if not checked.ok:
			return checked
	var a: Dictionary = book.anchor(_from)
	var b: Dictionary = book.anchor(_to)
	if book.data.extra.size()>=500 or _serial>=10000000:
		return _error("limit",a.p)
	if a.p.distance_to(b.p)<0.5:
		return _error("short",a.p)
	_queue = Alignment.proposals(a,b,_cfg)
	if _queue.is_empty():
		return _error("space",a.p.lerp(b.p,0.5),{"id":_from.id,"other":_to.id})
	return {"ok":true,"ticket":_revision,"plans":_queue.size()}


func cancel() -> void:
	_revision += 1
	_queue = []
	_hosts = {}
	_tickets = {}
	_first_snapshot = null
	_support = Callable()
	_before = {}
	_document = {}
	_cache = {}
	_book = null
	_audit = null
	_choices = []
	_failures = []
	_checks = 0
	_tried = 0
	_deferred = false


func _current(ticket: int) -> bool:
	return _document_current(ticket) and _audit.revision==_index_revision


func _document_current(ticket: int) -> bool:
	if ticket!=_revision or _book==null or _serial!=_book.data.serial \
			or not is_same(_document,_book.data) or not is_same(_cache,_book.by_id):
		return false
	for id in _hosts:
		if not is_same(_hosts[id].road,_book.by_id.get(id,null)):
			return false
	return true


func _inspect(road: Dictionary, snapshot, phase: String) -> Dictionary:
	return Supports.inspect(road,snapshot,_audit,float(_cfg.clearance),phase)


func _feedback(plan: Dictionary, p: Dictionary, issue: Dictionary, phase: String) -> Dictionary:
	issue.peak_grade = p.max_grade
	if phase=="preview" and plan.style=="flyover":
		if issue.code=="grade_limit" and _cfg.lift<0.0 and _choices.any(func(c):return c.plan.style=="flyover"):
			issue.adjustment = {"reason":"grade_limit"}
			return issue
		var adjustment := Lift.suggest(plan,p,issue,_cfg)
		if not adjustment.is_empty():
			issue.adjustment = adjustment
	return issue


func _validate(draft, plan: Dictionary, ticket: int, phase := "preview") -> Dictionary:
	var p := Supports.editable_preview(draft,_book)
	var geometry := _geometry(p,plan,phase)
	if not geometry.ok:
		return geometry
	var road: Dictionary = geometry.road
	var snapshot = _support.call(road.duplicate(true)) if _support.is_valid() else null
	if not _current(ticket):
		return _error("stale",road.points[0])
	return _evaluate(draft,plan,ticket,p,road,snapshot,_inspect(road,snapshot,phase),phase)


func _candidate_id() -> String:
	return "C%d"%_serial


func _geometry(p: Dictionary, plan: Dictionary, phase: String) -> Dictionary:
	if not p.ok:
		if p.has("joint"):
			var start: bool = p.side=="a"
			var issue := _error(p.code,p.joint.get("pos",_book.anchor(_from if start else _to).p),
					{"id":p.host,"side":"source" if start else "target","index":p.index,
					"lane":p.host_lane,"t":p.host_t,"joint":p.joint,"phase":phase})
			issue.hint = p.hint
			return issue
		return _error(p.code,_book.anchor(_from).p,{"index":p.index})
	var mid: Vector3 = p.points[p.points.size()>>1]
	if p.plan_length>_cfg.max_length:
		return _error("length",mid,{"actual":p.plan_length})
	if p.min_radius>0 and p.min_radius+0.001<_cfg.min_radius:
		return _error("radius",mid,{"actual":p.min_radius})
	if p.max_grade>_cfg.max_grade+0.0001:
		var worst := 0
		for j in p.points.size():
			if absf(p.grades[j])>absf(p.grades[worst]):
				worst = j
		var issue := _error("grade_limit",p.points[worst],{"actual":p.max_grade,"required":_cfg.max_grade})
		return _feedback(plan,p,issue,phase)
	if _cfg.bounds!=null:
		var area: Rect2 = _cfg.bounds.grow(-2.8)
		if not area.has_area():
			return _error("space",mid)
		for point in p.points:
			if not area.has_point(Alignment.flat(point)):
				return _error("space",point)
	var spec: Dictionary = p.spec
	spec.id = _candidate_id()
	var road: Dictionary = _book.make_custom(spec)
	if not _book.apply_edit(road) or road.points!=p.points:
		return _error("stale",mid)
	var branch := Lane.new(road)
	for side in ["source","target"]:
		var link := branch.binding(side,_hosts)
		var start: bool = side=="source"
		var f: Dictionary = _book.anchor(_from if start else _to)
		var i := 0 if start else -1
		var chord: Vector3 = p.points[1]-p.points[0] if start else p.points[-1]-p.points[-2]
		if not link.error.is_empty() or p.points[i].distance_to(f.p)>0.001 or p.tangents[i].dot(f.d)<0.99999 \
				or chord.normalized().dot(f.d)<0.995:
			return _error("direction",f.p,{"side":side,"cause":link.error.get("code","tangent")})
	return {"ok":true,"road":road}


func _evaluate(draft, plan: Dictionary, ticket: int, p: Dictionary, road: Dictionary, snapshot,
		evidence: Dictionary, phase: String) -> Dictionary:
	_checks += 1
	if not evidence.ok:
		# A failed but verified measurement may schedule another height.
		# Pin that renderer revision before yielding to the next frame.
		if snapshot is Supports.Snapshot and evidence.get("clearance",{}).get("verified",false):
			if _first_snapshot == null:
				_first_snapshot = snapshot
			elif snapshot._renderer.get_ref() != _first_snapshot._renderer.get_ref():
				return Supports.failure(road,"stale_supports",phase)
		return _feedback(plan,p,evidence,phase)
	if _first_snapshot == null:
		_first_snapshot = evidence.snapshot
	elif not _first_snapshot.complete or evidence.snapshot._renderer.get_ref() != _first_snapshot._renderer.get_ref():
		return Supports.failure(road,"stale_supports",phase)
	var report: Dictionary = evidence.report
	var score: float = p.length+1.5*p.max_grade+350.0/maxf(1.0,plan.radius)
	return {"ok":true,"verified":report.clear,"status":"clear" if report.clear else "pending",
			"hint":"" if report.clear else HINT.supports,"score":score,"plan":plan,"draft":draft,
			"preview":p,"road":road,"clearance":report,"ticket":ticket,
			"affected":evidence.affected,"snapshot":evidence.snapshot}


func _preview_current(ticket: int) -> bool:
	if not _current(ticket) or _before != _book.data or not _index_current():
		return false
	if _first_snapshot == null:
		return true
	return _first_snapshot.complete and _first_snapshot._terrain == _audit._terrain \
			and _first_snapshot._height_revision == _audit._terrain_version


func step(ticket: int, count := 1) -> Dictionary:
	if not _preview_current(ticket) or _queue.is_empty():
		return _error("stale",Vector3.ZERO)
	for j in range(maxi(0,mini(count,_cfg.budget-_tried))):
		if _tried>=_queue.size():
			break
		var plan: Dictionary = _queue[_tried]
		_tried += 1
		var estimate: float = plan.lead+plan.tail
		for arc in plan.arcs:
			estimate += arc.length
		if estimate>_cfg.max_length:
			_failures.append(_error("length",_book.anchor(_from).p,{"actual":estimate,"plan":plan.duplicate(true)}))
			continue
		var built := Alignment.draft(_book,_from,_to,plan)
		if built.ok and plan.has("lift_retry"):
			Lift.stabilize(built.draft)
		var r := _validate(built.draft,plan,ticket) if built.ok else _error(built.code,_book.anchor(_from).p)
		if not _current(ticket):
			return _error("stale",Vector3.ZERO)
		_record_plan(plan,r)
	return _results(ticket)


func _record_plan(plan: Dictionary, r: Dictionary) -> void:
	if r.ok:
		_tickets[r.draft] = {"spec":r.preview.spec.duplicate(true),"plan":plan.duplicate(true),
				"snapshot":r.snapshot,"report":r.clearance.duplicate(true)}
		_choices.append(r)
	else:
		r.plan = plan.duplicate(true)
		_failures.append(r)
		var next = r.get("adjustment",{}).get("next_lift")
		if next!=null:
			r.adjustment.queued = _tried<_cfg.budget
			if not r.adjustment.queued:
				_deferred = true
				return
			var retry := plan.duplicate(true)
			retry.lift = next
			retry.lift_retry = plan.get("lift_retry",0)+1
			_queue.insert(_tried,retry)


func _results(ticket: int) -> Dictionary:
	if not _preview_current(ticket):
		return _error("stale",Vector3.ZERO)
	_choices.sort_custom(func(a,b):return a.score<b.score if a.verified==b.verified else a.verified)
	var selected := []
	for c in _choices:
		if selected.size()>=_cfg.limit:
			break
		if not selected.any(func(s):return s.plan.style==c.plan.style):
			selected.append(c)
	for c in _choices:
		if selected.size()>=_cfg.limit:
			break
		if not c in selected:
			selected.append(c)
	var cap := mini(_queue.size(),_cfg.budget)
	var result := {"ok":not selected.is_empty(),"done":_tried>=cap,"ticket":ticket,"tried":_tried,
			"checks":_checks,"truncated":_deferred or cap<_queue.size(),"candidates":selected,"failures":_failures.duplicate()}
	result.stop = "searching" if not result.done else ("budget" if result.truncated else "complete")
	if selected.is_empty():
		var reason: Dictionary = _error("budget",_book.anchor(_from).p) if _failures.is_empty() else _failures[0]
		# Report the last diagnosis for the first alignment, not an obsolete
		# "raise" recommendation whose retry has already failed.
		for i in range(1,_failures.size()):
			if not _failures[i].get("plan",{}).has("lift_retry"):
				break
			reason = _failures[i]
		result.merge(reason)
		if result.done and result.truncated:
			result.budget_hint = HINT.budget
	return result


func solve(book, audit, source: Dictionary, target: Dictionary, options := {}, supports := Callable()) -> Dictionary:
	var request := begin(book,audit,source,target,options,supports)
	return step(request.ticket,_cfg.budget) if request.ok else request


func _rehearse(previous: Dictionary, result: Dictionary) -> Dictionary:
	if not Supports.same_preview(previous.snapshot,result.snapshot) or previous.report != result.clearance:
		var reason: String = previous.snapshot.reason()
		return Supports.failure(result.road,reason if reason != "" else "preview_mismatch","confirm")
	return Supports.rehearse(_book,result)


## Recompute, compare against the original ticket and render off-tree before publication.
func commit(choice: Dictionary) -> Dictionary:
	if _book!=null and _book.has_meta(&"ramp_commit"):
		return {"ok":false,"code":"busy"}
	if not _document_current(choice.get("ticket",-1)) or not _tickets.has(choice.get("draft")) or _before!=_book.data:
		return _error("stale",Vector3.ZERO)
	# Distinguish a missing index from an intact but newer revision.
	if not _index_current():
		return _error("index",Vector3.ZERO,{"en":"Refresh the clearance index and preview again."})
	if _audit.revision!=_index_revision:
		return _error("stale",Vector3.ZERO)
	for side in ["source","target"]:
		var checked := _pick(_from if side=="source" else _to,side)
		if not checked.ok:
			return checked
	var previous: Dictionary = _tickets[choice.draft]
	if not choice.draft._original.is_empty() \
			or previous.snapshot != choice.get("snapshot") or previous.report != choice.get("clearance"):
		return _error("stale",Vector3.ZERO)
	if previous.snapshot != null and not previous.snapshot.complete:
		return Supports.failure(choice.road,previous.snapshot.reason(),"confirm")
	if previous.spec != choice.get("preview",{}).get("spec"):
		return _error("stale",Vector3.ZERO)
	var result := _validate(choice.draft,previous.plan,choice.ticket,"confirm")
	if not result.ok:
		return result
	if not result.verified:
		return _error("supports",result.road.points[0])
	if result.preview.spec!=previous.spec or result.road!=choice.get("road") or previous.plan!=choice.get("plan"):
		return _error("stale",result.road.points[0])
	var rendered := _rehearse(previous,result)
	if not rendered.ok:
		return rendered
	if not _current(choice.ticket) or not _index_current() or _before != _book.data \
			or (result.snapshot != null and not result.snapshot.complete):
		return _error("stale",result.road.points[0])
	# A callback may have changed the gesture after preview. Never commit a
	# different set of controls from the one that produced the verified mesh.
	var final: Dictionary = choice.draft.preview(_book)
	if not final.ok or not choice.draft._original.is_empty():
		return _error("stale",result.road.points[0])
	final.spec.id = result.road.id
	if final.spec != previous.spec:
		return _error("stale",result.road.points[0])
	var saved: Dictionary = choice.draft.commit(_book)
	if saved.ok:
		saved.snapshot = result.snapshot
		saved.clearance = result.clearance
		saved.rendered = rendered
		cancel()
	return saved
