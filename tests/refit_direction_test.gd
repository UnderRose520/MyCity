extends "res://tests/ramp_supports_test.gd"
const Align = preload("res://core/ramp_alignment.gd")
const Signed = preload("res://core/signed_turn.gd")
const Center = preload("res://core/lane_center.gd")
const Profile = preload("res://core/fly_profile.gd")
const Loop = preload("res://core/loop_refit.gd")
const FlyRefit = preload("res://core/fly_refit.gd")
const RepeatPreview = preload("res://core/repeat_preview.gd")

class FixtureBook extends RefCounted:
	var anchors := {}
	func anchor(pick: Dictionary) -> Dictionary:
		return anchors[pick.id]

class FixtureSolver extends RefCounted:
	var _from := {"id":"a"}
	var _to := {"id":"b"}
	var _cfg := {}
	var _queue := []

var report := {"cases":[],"transforms":[]}
var live_views := []

func vec3(direction: Vector2) -> Vector3:
	return Vector3(direction.x,0,direction.y)

func turns_for(style: String, degrees: float, radius: float, bend: float, family := Align.REVERSE_OPPOSES) -> Array:
	return Align._turns(style,deg_to_rad(degrees),radius,bend,family)

func proposed(start: Dictionary, finish: Dictionary, style: String, radius: float, bend := 0.0, family := "auto") -> Array:
	var cfg: Dictionary = Solver.DEFAULT.duplicate(true)
	cfg.style=style
	cfg.radius=radius
	cfg.max_radius=maxf(float(cfg.max_radius),radius)
	cfg.bend=bend
	cfg.reverse_family=family
	return Align.proposals(start,finish,cfg)

func authored_end(theta: float, yaw: float, family: String, radius: float, bend: float, lead: float, tail: float) -> Dictionary:
	var a := Vector2.RIGHT.rotated(deg_to_rad(yaw))
	var b := a.rotated(deg_to_rad(theta))
	var turns := turns_for("flyover",theta,radius,bend,family)
	var offset := Vector2.ZERO
	var direction := a
	for arc in turns:
		offset += Align._arc_delta(direction,arc.turn,radius)
		direction = direction.rotated(arc.turn)
	var start := Vector3(42,0,-19)
	var finish := start+vec3(offset+a*lead+b*tail)
	return {"start":{"p":start,"d":vec3(a)},"finish":{"p":finish,"d":vec3(b)}}

func transformed(anchor: Dictionary, yaw: float, shift: Vector2, mirror: bool) -> Dictionary:
	var p := Align.flat(anchor.p)
	var d := Align.flat(anchor.d)
	if mirror:
		p.y = -p.y
		d.y = -d.y
	return {"p":vec3(p.rotated(deg_to_rad(yaw))+shift)+Vector3.UP*anchor.p.y,
		"d":vec3(d.rotated(deg_to_rad(yaw)))}

func find_plan(plans: Array, family: String) -> Dictionary:
	for plan in plans:
		if plan.get("reverse_family","")==family:
			return plan
	return {}


func vector_list(values: PackedVector3Array) -> Array:
	var result := []
	for value in values:
		result.append([value.x,value.y,value.z])
	return result


func route_sample(points: PackedVector3Array, tangents: PackedVector3Array, ratio: float) -> Array:
	var lengths := PackedFloat32Array()
	var total := 0.0
	for i in range(1,points.size()):
		var length := Vector2(points[i].x-points[i-1].x,points[i].z-points[i-1].z).length()
		lengths.append(length)
		total+=length
	var station := clampf(ratio,0,1)*total
	var walked := 0.0
	for i in lengths.size():
		if station<=walked+lengths[i] or i==lengths.size()-1:
			var u := (station-walked)/maxf(lengths[i],0.000001)
			return [points[i].lerp(points[i+1],u),tangents[i].lerp(tangents[i+1],u).normalized()]
		walked+=lengths[i]
	return [points[-1],tangents[-1]]

func math_pairs() -> void:
	var legacy_options:Dictionary=Solver.DEFAULT.duplicate(true)
	expect(legacy_options.reverse_family==Align.REVERSE_AUTO and Solver._options(legacy_options),
		"existing option callers default to automatic reverse family selection")
	legacy_options.reverse_family="unsupported"
	expect(not Solver._options(legacy_options),"reject invalid family as options, not as a geometric search result")
	for degrees in [84.0,102.0,116.0]:
		for family in [Align.REVERSE_OPPOSES,Align.REVERSE_FOLLOWS]:
			var bend := 38.0 if family==Align.REVERSE_OPPOSES else absf(degrees)*0.5+6.0
			var source: Dictionary
			var target: Dictionary
			var authored := authored_end(degrees,31.0,family,120.0,bend,83.0,127.0)
			source=authored.start
			target=authored.finish
			var baseline := find_plan(proposed(source,target,"flyover",120.0,bend,family),family)
			expect(not baseline.is_empty(),"forward geometry "+str(degrees)+" "+family)
			if baseline.is_empty():
				continue
			var parsed_turns := Signed.reverse_turn([
				{"via":"arc","turn":rad_to_deg(baseline.arcs[0].turn)},
				{"via":"arc","turn":rad_to_deg(baseline.arcs[1].turn)},
				{"via":"arc","turn":rad_to_deg(baseline.arcs[2].turn)}])
			expect(parsed_turns.get("family","")==family,"reverse sequence classification "+family)
			var knots:Array=[]
			for arc in baseline.arcs: knots.append({"via":"arc","turn":rad_to_deg(arc.turn)})
			var refit_turn:Dictionary=FlyRefit._turn(knots)
			expect(refit_turn.get("family","")==family,"fly refit recognizes both signed families "+family)
			expect(absf(parsed_turns.net-degrees)<0.001,"net heading preserved "+str(degrees))
			var rotated_start := transformed(source,57.0,Vector2(280,-113),false)
			var rotated_finish := transformed(target,57.0,Vector2(280,-113),false)
			var rotated := find_plan(proposed(rotated_start,rotated_finish,"flyover",120.0,bend,family),family)
			expect(not rotated.is_empty(),"arbitrary rotation and translation "+str(degrees)+" "+family)
			if not rotated.is_empty():
				expect(absf(rotated.radius-baseline.radius)<0.001 and absf(rotated.lead-baseline.lead)<0.02 \
					and absf(rotated.tail-baseline.tail)<0.02,"rotated scale and landing parity")
			var mirrored_start := transformed(source,0.0,Vector2.ZERO,true)
			var mirrored_finish := transformed(target,0.0,Vector2.ZERO,true)
			var mirrored := find_plan(proposed(mirrored_start,mirrored_finish,"flyover",120.0,bend,family),family)
			expect(not mirrored.is_empty(),"legal mirrored route "+str(degrees)+" "+family)
			if not mirrored.is_empty():
				for i in 3:
					expect(absf(mirrored.arcs[i].turn+baseline.arcs[i].turn)<0.0001,
						"mirror signed arc "+str(degrees)+" "+family+" "+str(i))
					expect(absf(mirrored.arcs[i].length-baseline.arcs[i].length)<0.01,
						"mirror arc length "+str(degrees)+" "+family+" "+str(i))
			report.cases.append({"kind":"math","degrees":degrees,"family":family,"bend":bend,
				"lead":baseline.lead,"tail":baseline.tail,"rotation_translation":not rotated.is_empty(),
				"mirror":not mirrored.is_empty()})
			var fixture_book:=FixtureBook.new()
			fixture_book.anchors={"a":source,"b":target}
			var profile_solver:=FixtureSolver.new()
			profile_solver._from={"id":"a"}
			profile_solver._to={"id":"b"}
			profile_solver._cfg=Solver.DEFAULT.duplicate(true)
			profile_solver._cfg.merge({"style":"flyover","radius":120.0,"bend":0.0,"lift":-1.0,
				"reverse_family":family},true)
			profile_solver._queue=Align.proposals(source,target,profile_solver._cfg)
			var profile_plans:Array=Profile.plans(fixture_book,profile_solver,parsed_turns)
			expect(not profile_plans.is_empty() and profile_plans.all(
				func(p):return p.get("reverse_family","")==family),"profile refit retains the original reverse family "+family)
	var roomy:=authored_end(102.0,31.0,Align.REVERSE_OPPOSES,120.0,38.0,900.0,900.0)
	var roomy_knots:Array=[]
	for arc in turns_for("flyover",102.0,120.0,38.0,Align.REVERSE_OPPOSES):
		roomy_knots.append({"via":"arc","turn":rad_to_deg(arc.turn)})
	var roomy_original:Dictionary=Signed.reverse_turn(roomy_knots)
	var auto_book:=FixtureBook.new()
	auto_book.anchors={"a":roomy.start,"b":roomy.finish}
	var auto_solver:=FixtureSolver.new()
	auto_solver._from={"id":"a"}
	auto_solver._to={"id":"b"}
	auto_solver._cfg=Solver.DEFAULT.duplicate(true)
	auto_solver._cfg.merge({"style":"flyover","radius":120.0,"bend":0.0,"lift":-1.0,
		"reverse_family":Align.REVERSE_AUTO},true)
	auto_solver._queue=Align.proposals(roomy.start,roomy.finish,auto_solver._cfg)
	var auto_profiles:Array=Profile.plans(auto_book,auto_solver,roomy_original)
	var auto_families:Array=[]
	for plan in auto_profiles:
		if not auto_families.has(plan.get("reverse_family","")):
			auto_families.append(plan.get("reverse_family",""))
		var signed_net:=0.0
		for arc in plan.arcs: signed_net+=rad_to_deg(arc.turn)
		expect(absf(signed_net-102.0)<0.001,"refit keeps selected net while enumerating reverse families")
	expect(auto_profiles.size()>1 and auto_profiles[0].reverse_family==roomy_original.family
		and auto_families.has(Align.REVERSE_OPPOSES) and auto_families.has(Align.REVERSE_FOLLOWS),
		"automatic refit offers both reverse families with the original first")
	var repeat_solver=RepeatPreview.CopySolver.new()
	var reverse_controls:Array=[]
	for arc in turns_for("flyover",-102.0,120.0,60.0,Align.REVERSE_FOLLOWS):
		reverse_controls.append({"via":"arc","turn":rad_to_deg(arc.turn)})
	var wrong_family_path={"ok":true,"points":PackedVector3Array([Vector3.ZERO]),
		"tangents":PackedVector3Array([Vector3.RIGHT,vec3(Vector2.RIGHT.rotated(deg_to_rad(-102.0)))]),
		"arcs":[{"turn":-60.0},{"turn":18.0},{"turn":-60.0}],"controls":reverse_controls}
	var wrong_family:=repeat_solver._geometry(wrong_family_path,
		{"style":"flyover","reverse_family":Align.REVERSE_OPPOSES},"preview")
	expect(not wrong_family.get("ok",false) and wrong_family.get("code","")=="direction",
		"repeat preview refuses a path from a different reverse family")
	for degrees in [84.0,-84.0,116.0,-116.0]:
		var a := Vector2.RIGHT.rotated(deg_to_rad(23.0))
		var b := a.rotated(deg_to_rad(degrees))
		for style in ["direct","loop"]:
			var arcs := turns_for(style,degrees,80.0,0.0)
			var offset := Vector2.ZERO
			var direction := a
			for arc in arcs:
				offset += Align._arc_delta(direction,arc.turn,80.0)
				direction=direction.rotated(arc.turn)
			var origin:=Vector2(91,-63)
			var end:=origin+offset+a*90.0+b*115.0
			var plan_cfg:Dictionary=Solver.DEFAULT.duplicate(true)
			plan_cfg.style=style
			plan_cfg.radius=80.0
			var plans:=Align.proposals({"p":vec3(origin),"d":vec3(a)},{"p":vec3(end),"d":vec3(b)},plan_cfg)
			expect(not plans.is_empty(),style+" two signed angles "+str(degrees))
			if not plans.is_empty():
				var actual:float=plans[0].arcs[0].turn
				if style=="direct": expect(actual*deg_to_rad(degrees)>0,"direct preserves sign "+str(degrees))
				else: expect(actual*deg_to_rad(degrees)<0 and absf(actual)>PI,"loop uses long directed sweep "+str(degrees))
				report.cases.append({"kind":style,"degrees":degrees,"turn":rad_to_deg(actual)})
	var outside=preload("res://core/outer_turn.gd")
	for degrees in [84.0,-84.0,116.0,-116.0]:
		var theta:=deg_to_rad(degrees)
		var start:=Vector2.RIGHT.rotated(deg_to_rad(21.0))
		var mid:=start.rotated(theta*0.5)
		var finish:=start.rotated(theta)
		var r:=60.0
		var delta:=Align._arc_delta(start,theta*0.5,r)+mid*70.0+Align._arc_delta(mid,theta*0.5,r)
		var fixture:=FixtureBook.new()
		fixture.anchors={"a":{"p":Vector3(10,0,-20),"d":vec3(start)},
			"b":{"p":Vector3(10+delta.x,0,-20+delta.y),"d":vec3(finish)}}
		var solver:=FixtureSolver.new()
		solver._cfg=Solver.DEFAULT.duplicate(true)
		solver._cfg.merge({"style":"direct","radius":r},true)
		var outer_plans:Array=outside.plans(fixture,solver)
		expect(not outer_plans.is_empty(),"outer split bend signed angle "+str(degrees))
		if not outer_plans.is_empty():
			var outer:Dictionary=outer_plans[0]
			expect(outer.arcs[0].turn*theta>0 and outer.arcs[1].turn*theta>0,
				"outer split bend preserves direction "+str(degrees))
			report.cases.append({"kind":"outer_turn","degrees":degrees,"radius":outer.radius,
				"turns":outer.arcs.map(func(x):return rad_to_deg(x.turn)),"middle":outer.middle})
	var refitter:=Loop.new()
	refitter._cfg=Solver.DEFAULT.duplicate(true)
	refitter._cfg.style="direct"
	expect(refitter._valid_turn(90.0) and refitter._valid_turn(-90.0),
		"direct refit accepts both turn signs")
	refitter._cfg.style="loop"
	expect(refitter._valid_turn(270.0) and refitter._valid_turn(-270.0),
		"long-arc refit accepts both turn signs")
	groups+=1

func make_pair(side: int, theta: float, yaw: float, heights: Vector2, pivot: Vector3, err: Vector2,
		curved: bool, family: String, bend: float, radius: float, lead: float, tail: float) -> Dictionary:
	var book:=Book.new()
	book.data=Book.fresh("empty")
	var host_half:=600.0
	var u:=Vector2.RIGHT.rotated(deg_to_rad(yaw))
	var v:=u.rotated(-side*deg_to_rad(theta))
	var a:=vec3(u)
	var z:=vec3(v)
	var net_sign:=signf(-side*theta)
	var outer_sign:=net_sign if family==Align.REVERSE_FOLLOWS else -net_sign
	var lane:=2 if outer_sign>0 else 1
	var lateral:=Center.offset({"lanes":2},lane)
	var pos:=pivot+Vector3.UP*heights.x
	var origin:=pos-a.cross(Vector3.UP)*lateral
	var source_id: String
	if curved:
		var draft:=Draft.new()
		draft.lanes=2
		draft.add_point(origin-a*host_half+a.cross(Vector3.UP)*side*30)
		draft.add_point(origin-a*(host_half*0.5))
		draft.add_point(origin)
		draft.set_handle(1,u*80)
		source_id=draft.commit(book).id
		book.generate()
	else:
		source_id=add(book,origin-a*host_half,origin,2)
	var source_frame:Dictionary=book.anchor({"id":source_id,"lane":lane,"t":1.0})
	u=Align.flat(source_frame.d).normalized()
	v=u.rotated(-side*deg_to_rad(theta))
	a=vec3(u)
	z=vec3(v)
	var end:=Vector2.ZERO
	var axis:=u
	for arc in turns_for("flyover",-side*theta,radius,bend,family):
		end+=Align._arc_delta(axis,arc.turn,radius)
		axis=axis.rotated(arc.turn)
	var displacement:=end+u*lead+v*tail
	var target_pos:Vector3=source_frame.p+Vector3(displacement.x,heights.y-heights.x,displacement.y)
	var target:Vector3=target_pos-z.cross(Vector3.UP)*lateral
	var target_id:=add(book,target,target+z*host_half,2)
	var f:=setup(book)
	f.ids=[source_id,target_id]
	f.picks=[{"id":source_id,"t":1.0+err.x/host_half,"lane":lane},
		{"id":target_id,"t":err.y/host_half,"lane":lane}]
	f.side=side
	f.lane=lane
	f.family=family
	f.theta=theta
	return f

func solve_pair(label: String, side: int, theta: float, yaw: float, heights: Vector2, pivot: Vector3,
		err: Vector2, curved: bool, family: String, bend: float, expect_candidate := true) -> Dictionary:
	var f:=make_pair(side,theta,yaw,heights,pivot,err,curved,family,bend,250.0,83.0,127.0)
	live_views.append(f.view)
	var cfg:={"style":"flyover","reverse_family":family,"radius":250.0,"max_radius":250.0,
		"bend":bend,"lift":7.7,"budget":10,"limit":3}
	var unchanged:=state(f)
	var r:Dictionary=f.solver.solve(f.book,f.audit,f.picks[0],f.picks[1],cfg,f.view.preview_supports)
	expect(r.get("done",false),"bounded independent solve "+label)
	expect(state(f)==unchanged,"preview leaves data history and render unchanged "+label)
	var candidate:Dictionary={}
	for item in r.get("candidates",[]):
		if item.plan.get("reverse_family","")==family:
			candidate=item
			break
	var summary:={"label":label,"side":side,"theta":theta,"yaw":yaw,"height":[heights.x,heights.y],
			"error":[err.x,err.y],"curved_host":curved,"family":family,"plans":r.get("tried",0),
			"ok":not candidate.is_empty(),"code":r.get("code",""),"failures":[]}
	if candidate.is_empty():
		if expect_candidate:
			expect(false,"geometry family should produce a verified option "+label+" cause="+str(r.get("code","")))
		else:
			expect(r.get("code","") in ["mouth_host","mouth_end","mouth_level","grade_limit","clearance","intersection"],
				"perturbed endpoint must return a located geometry rejection "+label)
		for bad in r.get("failures",[]):
			summary.failures.append({"code":bad.get("code",""),"phase":bad.get("phase",""),
				"gap":bad.get("gap",null),"pos":bad.get("pos",null),"other":bad.get("other",""),
				"side":bad.get("side",""),"index":bad.get("index",-1),"span":bad.get("span",-1),
				"actual":bad.get("actual",null),"required":bad.get("required",null),"joint":bad.get("joint",{})})
		print("direction pair ",JSON.stringify(summary))
		f.view.free()
		report.cases.append(summary)
		return {"ok":false,"summary":summary}
	var actual:=Signed.reverse_turn(candidate.preview.controls)
	var from: Dictionary=f.book.anchor(f.picks[0])
	var to: Dictionary=f.book.anchor(f.picks[1])
	var start_tangent:=Align.flat(candidate.preview.tangents[0]).normalized()
	var end_tangent:=Align.flat(candidate.preview.tangents[-1]).normalized()
	var expected_from:=Align.flat(from.d).normalized()
	var expected_to:=Align.flat(to.d).normalized()
	var seam_start:float=candidate.road.points[0].distance_to(from.p)
	var seam_end:float=candidate.road.points[-1].distance_to(to.p)
	var report_match:bool=candidate.clearance==f.audit.check_affected(candidate.road,candidate.snapshot,5.0,false)
	expect(candidate.verified and candidate.snapshot.complete,"real candidate verified "+label)
	expect(candidate.clearance.clear and candidate.clearance.supports_verified and candidate.clearance.required==5.0,
		"five metre support audit "+label)
	expect(actual.get("family","")==family and candidate.plan.reverse_family==family,"same reverse family through validation "+label)
	expect(absf(actual.net-rad_to_deg(Align.flat(from.d).angle_to(Align.flat(to.d))))<0.02,
		"directed net turn "+label)
	expect(seam_start<=0.005 and seam_end<=0.005,"endpoint seams "+label)
	expect(absf(candidate.road.points[0].y-from.p.y)<=0.005 and absf(candidate.road.points[-1].y-to.p.y)<=0.005,
		"endpoint height parity "+label)
	expect(start_tangent.distance_to(expected_from)<0.002 and end_tangent.distance_to(expected_to)<0.002,
		"endpoint tangents "+label)
	expect(candidate.preview.max_grade<=10.0001 and candidate.preview.min_radius>=19.999,"grade and curve limits "+label)
	expect(report_match,"indexed clearance report matches the reference "+label)
	summary.merge({"ok":true,"net_turn":actual.net,"turns":actual.turns,"radius":candidate.plan.radius,
		"lead":candidate.plan.lead,"tail":candidate.plan.tail,"max_grade":candidate.preview.max_grade,
		"min_radius":candidate.preview.min_radius,"seam":[seam_start,seam_end],
		"landings":[[from.p.x,from.p.y,from.p.z],[to.p.x,to.p.y,to.p.z]],
		"lane":[f.picks[0].lane,f.picks[1].lane],
		"clearance_required":candidate.clearance.required,"clearance_minimum":candidate.clearance.minimum,
		"support_count":candidate.snapshot.items.size(),"beam_count":candidate.snapshot.beams.size(),
		"path":vector_list(candidate.preview.points),
		"tangents":vector_list(candidate.preview.tangents)},true)
	print("direction pair ",JSON.stringify(summary))
	report.cases.append(summary)
	return {"ok":true,"f":f,"result":r,"candidate":candidate,"summary":summary}

func compare_path(a: Dictionary, b: Dictionary, mode: String, shift:=Vector2.ZERO, height_sum:=0.0) -> void:
	var pa:PackedVector3Array=a.candidate.preview.points
	var pb:PackedVector3Array=b.candidate.preview.points
	var ta:PackedVector3Array=a.candidate.preview.tangents
	var tb:PackedVector3Array=b.candidate.preview.tangents
	var ok:=pa.size()>=2 and pb.size()>=2 and ta.size()==pa.size() and tb.size()==pb.size()
	var worst:=0.0
	var tangent_worst:=0.0
	if ok:
		for i in 65:
			var pair_a:Array=route_sample(pa,ta,float(i)/64.0)
			var pair_b:Array=route_sample(pb,tb,float(i)/64.0)
			var expected:Vector3=pair_a[0]
			var expected_tangent:Vector3=pair_a[1]
			var actual:Vector3=pair_b[0]
			var actual_tangent:Vector3=pair_b[1]
			if mode=="rotate":
				var xz:=Vector2(expected.x,expected.z).rotated(deg_to_rad(57.0))+shift
				expected=Vector3(xz.x,expected.y,xz.y)
				xz=Vector2(expected_tangent.x,expected_tangent.z).rotated(deg_to_rad(57.0))
				expected_tangent=Vector3(xz.x,expected_tangent.y,xz.y)
			elif mode=="mirror":
				expected.z=-expected.z
				expected_tangent.z=-expected_tangent.z
			elif mode=="height_swap":
				# Compare the horizontal route under exchanged host heights.
				# Vertical samples are checked by endpoint, grade and extent below.
				expected.y=actual.y
				expected_tangent.y=actual_tangent.y
			worst=maxf(worst,expected.distance_to(actual))
			tangent_worst=maxf(tangent_worst,expected_tangent.distance_to(actual_tangent))
	var minimum_a: Dictionary = a.candidate.clearance.minimum if a.candidate.clearance.minimum is Dictionary else {}
	var minimum_b: Dictionary = b.candidate.clearance.minimum if b.candidate.clearance.minimum is Dictionary else {}
	var minimum_match := minimum_a.is_empty()==minimum_b.is_empty()
	var gap_error := 0.0
	if not minimum_a.is_empty() and not minimum_b.is_empty():
		gap_error=absf(float(minimum_a.get("gap",0.0))-float(minimum_b.get("gap",0.0)))
		minimum_match=minimum_match and minimum_a.get("code","")==minimum_b.get("code","")
	var grade_error:float=absf(a.candidate.preview.max_grade-b.candidate.preview.max_grade)
	var min_height_a:=INF
	var min_height_b:=INF
	var max_height_a:=-INF
	var max_height_b:=-INF
	for p in pa:
		min_height_a=minf(min_height_a,p.y)
		max_height_a=maxf(max_height_a,p.y)
	for p in pb:
		min_height_b=minf(min_height_b,p.y)
		max_height_b=maxf(max_height_b,p.y)
	var height_extent_error:=maxf(absf(min_height_a-min_height_b),absf(max_height_a-max_height_b))
	expect(ok and worst<0.08 and tangent_worst<0.004,
		"transformed trajectory parity "+mode+" pos="+str(worst)+" tangent="+str(tangent_worst))
	expect(grade_error<0.002 and gap_error<0.02 and minimum_match and height_extent_error<0.02
			and a.candidate.snapshot.complete and b.candidate.snapshot.complete
			and a.candidate.clearance.clear and b.candidate.clearance.clear,
		"transformed grade, clearance, height extent, and support parity "+mode+" grade="+str(grade_error)
			+" gap="+str(gap_error)+" heights="+str(height_extent_error))
	report.transforms.append({"mode":mode,"samples_a":pa.size(),"samples_b":pb.size(),
		"max_position_error":worst,"max_tangent_error":tangent_worst,"max_grade_error":grade_error,
		"minimum_clearance_error":gap_error,"height_extent_error":height_extent_error,
		"support_items":[a.candidate.snapshot.items.size(),b.candidate.snapshot.items.size()],
		"support_beams":[a.candidate.snapshot.beams.size(),b.candidate.snapshot.beams.size()],
		"passed":ok and worst<0.08 and tangent_worst<0.004 and grade_error<0.002 and gap_error<0.02 and minimum_match
			and height_extent_error<0.02 and a.candidate.snapshot.complete and b.candidate.snapshot.complete
			and a.candidate.clearance.clear and b.candidate.clearance.clear})

func _initialize() -> void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		push_error("APPDATA is not isolated in QA")
		quit(2)
		return
	math_pairs()
	var zero:=Vector3.ZERO
	var base:=await solve_pair("isolated_102_family_b",1,102.0,0.0,Vector2(0,9),zero,Vector2.ZERO,false,Align.REVERSE_FOLLOWS,60.0)
	var rotated:=await solve_pair("rotated_translated_102_family_b",1,102.0,57.0,Vector2(0,9),Vector3(250,0,-80),Vector2.ZERO,false,Align.REVERSE_FOLLOWS,60.0)
	if base.ok and rotated.ok:
		compare_path(base,rotated,"rotate",Vector2(250,-80))
	var mirrored:=await solve_pair("mirror_102_family_b",-1,102.0,-0.0,Vector2(0,9),zero,Vector2.ZERO,false,Align.REVERSE_FOLLOWS,60.0)
	if base.ok and mirrored.ok:
		expect(base.f.lane!=mirrored.f.lane,"mirror changes to the corresponding physical lane")
		compare_path(base,mirrored,"mirror")
	var swapped:=await solve_pair("height_swap_102_family_b",1,102.0,0.0,Vector2(9,0),zero,Vector2.ZERO,false,Align.REVERSE_FOLLOWS,60.0)
	if base.ok and swapped.ok:
		compare_path(base,swapped,"height_swap")
	await solve_pair("acute_84_family_b",1,84.0,29.0,Vector2(0,8),Vector3(43,0,-17),Vector2.ZERO,false,Align.REVERSE_FOLLOWS,48.0)
	await solve_pair("obtuse_116_family_b",-1,116.0,-24.0,Vector2(0,9),Vector3(-65,0,31),Vector2.ZERO,false,Align.REVERSE_FOLLOWS,64.0)
	await solve_pair("curved_source_84_family_a",1,84.0,19.0,Vector2(0,8),Vector3(17,0,25),Vector2.ZERO,true,Align.REVERSE_OPPOSES,38.0)
	await solve_pair("pointer_jitter_102_family_a",1,102.0,17.0,Vector2(0,9),Vector3(-25,0,47),Vector2(-1.0,0.8),false,Align.REVERSE_OPPOSES,38.0,false)
	var args:=OS.get_cmdline_user_args()
	if args.is_empty():
		expect(false,"skew102 raw input arg")
	else:
		var raw:Dictionary=JSON.parse_string(FileAccess.get_file_as_string(args[0]))
		var exact_case:Dictionary={}
		for entry in raw.get("cases",[]):
			if entry.get("label","")=="skew102": exact_case=entry
		expect(not exact_case.is_empty(),"preserved skew102 fixture")
		if not exact_case.is_empty():
			expect(exact_case.base.extra.size()==5 and exact_case.config.style=="flyover","raw fixture is data only and exact")
	groups+=1
	for view in live_views:
		if is_instance_valid(view):
			view.free()
	var out:={"passed":passed,"failed":failed,"cases":report.cases,"transforms":report.transforms}
	var file:=FileAccess.open("user://refit_direction_results.json",FileAccess.WRITE)
	if file!=null:
		file.store_string(JSON.stringify(out,"  ",true,true))
		file.close()
	print("refit_direction_test ",JSON.stringify({"passed":passed,"failed":failed,"cases":report.cases.map(func(x):return {"label":x.get("label",x.get("kind","")),"ok":x.get("ok",true),"family":x.get("family",""),"reason":x.get("code","")}),"transforms":report.transforms}))
	quit(int(failed>0))

