extends RefCounted
## A single transient height gesture. Only the normal build path touches Blueprint.
var offset:=0.0
var origin:={}
var current:={}
var previous:={}
var undone:=false
var gesture:={}

func clear():
	offset=0.0
	origin={}
	current={}
	previous={}
	gesture={}
	undone=false

func reason(ui)->String:
	var app=ui.app
	var c=ui.curve
	if app.mode!="draw" or ui.mainlines.active or ui.ramp.active or ui.review.active():return "other"
	if app.pairing:return "pair"
	if c.active():
		if c.editing!="":return "edit"
		if not c.bindings.is_empty() or not c.draft._start.is_empty() or not c.draft._finish.is_empty():return "bound"
		if c.draft.knots.size()<2 or c.mode=="arc" or (c.mode=="three" and c.draft.knots.size()<3):return "partial"
		if not c.result.get("ok",false) or c.result.has("trim_failure"):return "invalid"
	else:
		for end in [app.first,app.last]:
			if end.get("id","")!="" or end.has("tail_v") or end.get("lane",0)!=0:return "bound"
		if app.first.is_empty() or app.last.is_empty():return "partial"
		if ui.preview_points.size()<2:return "invalid"
	if ui.flow.seed!="":return "bound"
	return ""

func row(ui):
	match reason(ui):
		"other":return
		"pair":ui._label(ui.inner,ui.t("双线调落点，关双线可整段升降。","Turn Pair off to lift one road."))
		"bound":ui._label(ui.inner,ui.t("已接道路，只能调自由点标高。","Attached. Adjust free points only."))
		"partial" when ui.curve.active():ui._label(ui.inner,ui.t("画好自由曲线后可整段升降。","Finish a free curve to lift it."))
		"partial":ui._label(ui.inner,ui.t("落点标高只调自由端。画好自由段后可整段升降。","End height moves the free end. Finish a free draft to lift it."))
		"edit":ui._label(ui.inner,ui.t("改线只调自由点。选中独立道路可整段升降。","Reshape edits points. Select a free road to lift it."))
		"invalid":ui._label(ui.inner,ui.t("先修正线形，再整段升降。","Correct the path before lifting it."))
		_:
			ui._step("draft_shift",ui.t("整段升降","Lift / lower all"),"%+.1f m"%offset)

func _points(ui):
	return ui.curve.result.points if ui.curve.active() else ui.preview_points

func _state(ui):
	if ui.curve.active():
		return {"knots":ui.curve.draft.knots.duplicate(true),"lanes":ui.curve.draft.lanes}
	return {"a":ui.app.first.duplicate(),"b":ui.app.last.duplicate(),"pen":ui.app.pen.duplicate(),"prior":ui.correction.duplicate(true)}

func _restore(ui,state):
	if state.has("knots"):
		ui.curve.draft.knots=state.knots.duplicate(true)
	else:
		ui.app.first=state.a.duplicate()
		ui.app.last=state.b.duplicate()
		ui.app.pen.y=state.pen.y
		ui.correction=state.prior.duplicate(true)
	ui._preview()

func sync(ui):
	if current.is_empty():return
	if reason(ui)!="" or current!=_state(ui):clear()

func history(ui,items):
	if previous.is_empty() or items.is_empty():return
	if undone:
		items.append(["redo",ui.t("重做整段升降","Redo road shift")])
	else:
		items[-1]=["undo",ui.t("撤回整段升降","Undo road shift"),ui.t("撤升降","Undo lift")]

func travel(ui,key)->bool:
	if previous.is_empty() or key!=("redo" if undone else "undo"):return false
	if reason(ui)!="" or current!=_state(ui):
		clear()
		return false
	var other=previous
	previous={"state":current,"offset":offset}
	current=other.state
	offset=other.offset
	undone=not undone
	_restore(ui,current)
	return true

func begin(ui):
	sync(ui)
	if reason(ui)!="":return
	gesture={"state":_state(ui),"offset":offset}
	# Always regenerate from the same baseline. Repeated tenths must not
	# accumulate rounding errors or make zero drift below ground.
	if origin.is_empty():origin={"state":gesture.state,"points":_points(ui)}

func finish(ui,cancelled:bool):
	if gesture.is_empty():return
	if cancelled or is_equal_approx(offset,gesture.offset):
		offset=gesture.offset
		if _state(ui)!=gesture.state:_restore(ui,gesture.state)
	else:
		previous={"state":gesture.state,"offset":gesture.offset}
		current=_state(ui)
		undone=false
	if current.is_empty():origin={}
	gesture={}

func range_text(ui):
	if gesture.is_empty():return ""
	var low=-100.0
	var high=100.0
	for p in origin.points:low=maxf(low,-p.y)
	var base=origin.state
	for p in (base.knots if ui.curve.active() else [base.a,base.b]):
		var upper=20000.0 if ui.curve.active() else ui.LIMITS.y[1]
		low=maxf(low,-p.y)
		high=minf(high,upper-p.y)
	return ui.t("整段偏移 %.1f 至 %+.1f m，0 还原","Road offset %.1f to %+.1f m · 0 resets")%[ceili(low*10)/10.0,floori(high*10)/10.0]

func change(ui,n:float)->bool:
	if gesture.is_empty() or reason(ui)!="":return false
	var base=origin.state
	var dy=n
	if is_equal_approx(n,offset):return true
	var c=ui.curve
	var points=origin.points
	var upper=20000.0 if c.active() else ui.LIMITS.y[1]
	var inputs=base.knots if c.active() else [base.a,base.b]
	for p in inputs:
		if p.y+dy<0.0 or p.y+dy>upper:
			ui.toast(ui.t("各点标高须在 0–%d m 内","Keep point heights within 0–%d m")%upper,true)
			return false
	var prior=_state(ui)
	if c.active():
		# Match the Vector3 heights used when the road is materialized.
		for i in base.knots.size():
			c.draft.knots[i].y=base.knots[i].y if dy==0 else Vector3(0,base.knots[i].y+dy,0).y
	else:
		ui.app.first.y=base.a.y+dy
		ui.app.last.y=base.b.y+dy
		ui.app.pen.y=base.pen.y if dy==0 else ui.app.last.y
		ui.correction=base.prior.duplicate(true) if dy==0 else {}
	ui._preview()
	# Straight crests can be clipped at ground by the generator. Never flatten
	# a valley or change samples silently. Curves also check between samples.
	if (c.active() and not c.result.ok) or not _translated(points,_points(ui),dy):
		_restore(ui,prior)
		ui.toast(ui.t("无法保持坡形，请减小升降量或调整拱高","Reduce the shift or adjust the crest to keep the profile."),true)
		return false
	offset=n
	ui.note.hide()
	for key in ["draft_shift","c_height","y"]:
		var id="param_"+key
		if not ui.buttons.has(id):continue
		var field=ui.buttons[id]
		field.text=ui.params[id].title+"\n"+(("%+.1f m" if key=="draft_shift" else "%.1f m")%ui._value(key))
	ui.redraw()
	return true

func _translated(a,b,dy)->bool:
	if a.size()!=b.size():return false
	for i in a.size():
		if b[i].y<0 or b[i].y>20000 or absf(b[i].y-a[i].y-dy)>0.0001 or Vector2(a[i].x,a[i].z).distance_to(Vector2(b[i].x,b[i].z))>0.0001:return false
	return true
