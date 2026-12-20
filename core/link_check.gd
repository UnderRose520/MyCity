extends RefCounted
## One ordinary lane-to-lane addition. The caller owns the live document.
## No port solving, undo, painting or mutation of committed tracks here.
const Lang = preload("res://core/i18n.gd")
const Lane = preload("res://core/custom_lane.gd")
const Audit = preload("res://core/ramp_clearance.gd")
const Inspect = preload("res://core/inspect.gd")
var result := {}
var proposal := {}
var replace_end := ""
var _input := []
var _samples := PackedVector3Array()
var _queue := []
var _attempts := 0
var _solids=Audit.new()
var checks := 0
var cache_hits := 0

func reset():
	result={}
	_input=[]
	_samples=PackedVector3Array()
	proposal={}
	replace_end=""
	_queue.clear()

func stamp(app) -> Array:
	return [app.network.revision,app.road_view.support_revision,app.terrain.height_revision,
		app.book.data.serial,app.first,app.last,app.pen.bend,app.pen.lift,app.pen.lanes,
		app.book.data.get("passage",{}).get("vehicle","any"),app.book.data.get("passage",{}).get("blocked",[])]

func current(app) -> bool:
	return app.mode=="link" and not result.is_empty() and _input==stamp(app)

func keeping_grade(app) -> bool:
	# Consent belongs to the exact checked draft. Reset, repick and changes to
	# the network, vehicle, supports or terrain all invalidate that check.
	return current(app) and result.get("grade_overridden",false)

func preview(app,road:Dictionary):
	if current(app) and road.points==_samples:
		cache_hits+=1
		return
	reset()
	_input=stamp(app).duplicate(true)
	_samples=road.points.duplicate()
	var unchecked=road.duplicate()
	unchecked.erase("grade_override")
	result=evaluate(app,unchecked)

func blocked(road:Dictionary,code:String,problem:Dictionary) -> Dictionary:
	var data={"ok":false,"candidate_id":road.id,"code":code,"id":road.id,"issue":problem,
		"pos":problem.get("pos",road.points[0]),"station":problem.get("station",0.0),
		"other":problem.get("other",problem.get("host",""))}
	data.correction=describe(data)
	return data

static func describe(data:Dictionary) -> String:
	var p:Dictionary=data.issue
	var ids:String=data.id
	if data.other!="" and data.other!=ids:ids+=" / "+data.other
	var at=ids+" · %.1f m · "%data.station
	match data.code:
		"grade":
			return at+Lang.tr_text("纵坡 %.2f%% > %.0f%%","Grade %.2f%% > %.0f%%")%[p.grade_percent,p.limit]
		"surface_gap":
			return at+Lang.tr_text("路面高差 %.2f < %.0f m","Deck gap %.2f < %.0f m")%[p.gap,p.required]
		"support","beam":
			var part=Lang.tr_text("梁底","Beam")
			if data.code=="support":
				part=Lang.tr_text("支撑","Pier")
				if "cap" in [p.upper_kind,p.lower_kind]:part=Lang.tr_text("盖梁","Pier cap")
			if p.code=="intersection":
				return at+part+Lang.tr_text("侵入 %.3f m"," overlap %.3f m")%maxf(0,-p.gap)
			return at+part+Lang.tr_text("净空 %.2f < %.1f m"," clearance %.2f < %.1f m")%[p.gap,p.required]
		"unverified":
			return at+Lang.tr_text("无法核验梁底和支撑","Unverified deck or pier")
		"stale":
			return Lang.tr_text("预览已变化，请核对后再建造","Preview changed. Review before building.")
		"lane_closed","shoulder","road_closed","missing_lane","bus_only":
			return ids+Lang.tr_text(" · 第 %d 道不可通行"," · Lane %d unavailable")%p.lane
		"wrong_direction","undefined_heading","upstream":
			return at+Lang.tr_text("请顺行选道","Follow lane direction")
		_:
			if p.has("gap"):return at+Lang.tr_text("接缝偏差 %.3f m","Seam gap %.3f m")%p.gap
			return at+Lang.tr_text("检查车道与方向","Check lane and direction")

static func details(data:Dictionary) -> String:
	var lines=[describe(data)]
	var worst={}
	for item in data.get("solids",[]):
		var key="support" if item.support!="" else "beam"
		if key==data.code:continue
		if not worst.has(key) or item.gap<worst[key].gap:worst[key]=item
	for key in worst:
		var hit=worst[key]
		lines.append(describe({"issue":hit,"id":hit.id,"other":hit.other,"station":hit.station,"code":key}))
	lines.append(Lang.tr_text("改选起点或终点，或点寻路试算","Change start or end, or tap Find."))
	return "\n".join(lines)

func evaluate(app,road:Dictionary,trial:=false,replace_existing:=false) -> Dictionary:
	checks+=1
	var line=Lane.new(road)
	var config=app.book.data.get("passage",{})
	var excluded={}
	for key in config.get("blocked",[]):excluded[key]=true
	for side in ["source","target"]:
		var id=road.get(side,"")
		if replace_existing and id=="":continue
		var lane=road.get(side+"_lane",0)
		var start=side=="source"
		var pos=road.points[0 if start else -1]
		var station=0.0 if start else Inspect.Siblings.station(road,pos)
		if not app.book.by_id.has(id) or lane<1:
			return blocked(road,"missing_host",{"pos":pos,"station":station,"host":id})
		var host=Lane.new(app.book.by_id[id])
		var joint=line.binding(side,{id:host})
		if not joint.error.is_empty():
			joint.error.station=station
			return blocked(road,joint.error.code,joint.error)
		var barrier=host.obstruction(lane,joint.at,joint.at,config.get("vehicle","any"),excluded)
		if not barrier.is_empty():
			barrier.merge({"host":id,"side":side,"station":station})
			return blocked(road,barrier.code,barrier)
	var strip=app.audit.probe_link(road,replace_existing)
	var grade_issues=strip.issues.filter(func(issue):return issue.get("code","")=="grade")
	var hard_issues=strip.issues.filter(func(issue):return issue.get("code","")!="grade")
	if not hard_issues.is_empty():
		var p=hard_issues.front()
		var failure=blocked(road,p.get("code","joint"),p)
		if trial or failure.code!="surface_gap":return failure
		# Retain independent solid measurements for surface collisions.
		var solid=_clearance(app,road)
		failure.solids=solid.issues
		failure.unchecked=solid.unchecked
		failure.correction=details(failure)
		return failure
	var ask_grade=not grade_issues.is_empty() and not road.get("grade_override",false)
	# Only speculative trials can skip the solid checks on a steep candidate.
	if trial and ask_grade:return blocked(road,"grade",grade_issues.front())
	var gap=_clearance(app,road)
	if not gap.clear:
		if gap.issues.is_empty():return blocked(road,"unverified",{"unchecked":gap.unchecked})
		var hit=gap.issues.front()
		for item in gap.issues:
			if item.gap<hit.gap:hit=item
		var failure=blocked(road,"beam" if hit.support=="" else "support",hit)
		if hit.id!=road.id:
			failure.id=hit.id
			failure.correction=describe(failure)
		failure.solids=gap.issues
		if not grade_issues.is_empty():failure.grade_warning=grade_issues.front()
		failure.correction=details(failure)
		return failure
	if ask_grade:return blocked(road,"grade",grade_issues.front())
	return {"ok":true,"id":road.id,"grade":strip.grade,"length":strip.length,
		"minimum":gap.minimum,"verified":gap.verified,"neighbors":strip.neighbors,
		"warnings":grade_issues,"grade_overridden":not grade_issues.is_empty() and road.get("grade_override",false)}

func _clearance(app,road):
	var view=app.road_view
	var owners={}
	var snapshot=view.link_supports(road,owners)
	var roads=[]
	for owner in owners:
		if app.book.by_id.has(owner):roads.append(app.book.by_id[owner])
	if _solids.revision==0 or _solids._terrain!=app.terrain:
		_solids.rebuild(roads,app.terrain)
	else:
		_solids.update_local(roads,{})
	return _solids.check_link(road,snapshot)

# A Guard sees the final regenerated road, not the last UI result.
func commit(app,road:Dictionary) -> Dictionary:
	if not current(app) or _samples!=road.points or result.get("candidate_id",result.id)!=road.id:
		return blocked(road,"stale",{})
	if road.get("grade_override",false)!=keeping_grade(app):return blocked(road,"stale",{})
	var final=evaluate(app,road)
	if not result.ok and final.ok:return blocked(road,"stale",{})
	result=final
	if not final.ok:final.correction=details(final)
	return final

func choose_end(key:String):
	replace_end="" if replace_end==key else key
	proposal={}
	_queue.clear()

func searching() -> bool:
	return not _queue.is_empty()

func find(app):
	if not current(app) or searching():return
	if result.ok:
		app.hud.toast(Lang.tr_text("当前连接已通过检查","Current link passes checks"))
		return
	if not proposal.is_empty():
		if proposal.get("grade_override",false):
			var spec=app.link_spec(app.last)
			spec.grade_override=true
			var candidate=app.book.make_custom(spec)
			proposal={}
			if candidate.points!=_samples:
				reset()
			else:
				result=evaluate(app,candidate)
			app.refresh_preview()
			return
		app.pen.bend=proposal.bend
		app.pen.lift=proposal.lift
		reset()
		app.refresh_preview()
		return
	replace_end=""
	_attempts=0
	# Probe both signs at increasing offsets proportional to this chord.
	# Keep lane choices and station fixed. Never move the anchors to find a fit.
	var dist=app.book.anchor(app.first).p.distance_to(app.book.anchor(app.last).p)
	var step=clampf(roundf(dist*0.04),1.0,15.0)
	var rises=[app.pen.lift]
	if app.pen.lift!=0:rises.append(0.0)
	if result.code!="grade":rises.append(minf(36.0,Audit.DEFAULT_CLEAR+Audit.Geo.BEAM))
	for lift in rises:
		for b in [app.pen.bend,0.0,step,-step,step*2,-step*2,step*4,-step*4,step*7,-step*7,step*10,-step*10]:
			if b==app.pen.bend and lift==app.pen.lift:continue
			var choice={"bend":b,"lift":lift}
			if not choice in _queue:_queue.append(choice)
	step_search(app)

# Limit work to one trial per frame. A changed draft invalidates the job.
func step_search(app):
	if not searching():return
	if not current(app):
		reset()
		return
	var choice=_queue.pop_front()
	_attempts+=1
	var spec=app.link_spec(app.last)
	spec.erase("grade_override")
	spec.merge(choice,true)
	var test=evaluate(app,app.book.make_custom(spec),true)
	if test.ok:
		proposal=choice
		proposal.grade=test.grade
		proposal.attempts=_attempts
		_queue.clear()
	elif not searching():
		if result.code=="grade":
			proposal={"grade_override":true,"grade":result.issue.grade_percent,"attempts":_attempts}
		else:
			app.hud.toast(Lang.tr_text("%d 个方案未通过，请改选起点或终点","No fit in %d trials. Pick another start or end.")%_attempts,true)
	if not searching():
		if app.mobile_enabled:
			app.mobile.sync()
		else:
			app.refresh_preview()
			app.hud.sync()

func message() -> String:
	if searching():return Lang.tr_text("正在检查备选线形…","Checking alternatives…")
	if not proposal.is_empty():
		if proposal.get("grade_override",false):
			return Lang.tr_text("未找到 ≤%.0f%% 方案 · 可保留 %.2f%%","No fit at ≤%.0f%% · Keep %.2f%%?")%[result.issue.limit,proposal.grade]
		return Lang.tr_text("建议弯曲 %+.1f m · 拱高 %.1f m · 纵坡 %.2f%%","Bend %+.1f m · Crest %.1f m · Grade %.2f%%")%[proposal.bend,proposal.lift,proposal.grade]
	if replace_end=="first":return Lang.tr_text("点选新起点，保留终点","Pick a new start. End stays fixed.")
	if replace_end=="last":return Lang.tr_text("点选新终点，保留起点","Pick a new end. Start stays fixed.")
	if result.get("code","")=="grade":
		return Lang.tr_text("纵坡 %.2f%% · 建议 ≤%.0f%% · 点寻路调整","Grade %.2f%% · Aim for ≤%.0f%% · Tap Find")%[result.issue.grade_percent,result.issue.limit]
	return describe(result) if not result.get("ok",true) else ""
