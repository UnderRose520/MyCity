extends RefCounted
## Suggestions for NEW whole-road continuations. One session per tool.
## No document writes. A result never grants permission to build.
const Path = preload("res://core/road_path.gd")
const Tail = preload("res://core/tail_seam.gd")
const Draft = preload("res://core/road_draft.gd")
const PRECISION := 0.0005 # Search resolution in metres, not a grade tolerance.
const PROBES := 16
const MAX_TRIES := 48

var _ticket := 0
var _book
var _identity: Dictionary
var _revision: int
var _input: Dictionary
var _host: Dictionary
var _curve: bool
var _limit: float
var _old: float
var _base: Dictionary
var _best: Dictionary
var _previous: Array
var _pending: Array
var _outside: float
var _inside: float
var _inset: float
var _tries: int
var _failure: Dictionary
var _result: Dictionary

func cancel() -> void:
	_ticket += 1
	_book = null
	_identity = {}
	_host = {}
	_input = {}
	_base = {}
	_best = {}
	_result = {}
	_failure = {}
	_pending = []
	_previous = []
	_tries = 0

func _reply(code: String, pos: Vector3, side := "b", index := -1) -> Dictionary:
	return {"ok":false,"done":true,"code":code,"position":pos,"side":side,"index":index,
		"parent":_input.a.get("id","") if _input.get("a") is Dictionary else "","ticket":_ticket,"tried":_tries,
		"verified":false,"selectable":false,"clearance_checked":false}

func _spec(input) -> Dictionary:
	if input is Draft:
		if input.knots.size()<2 or not input._original.is_empty():return {}
		return input._spec()
	if not input is Dictionary or input.has("path"):return {}
	var spec:Dictionary=input.duplicate(true)
	spec.get_or_add("id","draft")
	return spec

func begin(book, input, revision:int) -> Dictionary:
	cancel()
	_input = _spec(input)
	if book==null or not _input.get("a") is Dictionary or not _input.get("b") is Dictionary:
		return _reply("invalid",Vector3.ZERO)
	var a:Dictionary=_input.a
	var b:Dictionary=_input.b
	for p in [a,b]:
		if not p.get("id") is String or not Path.number(p.get("lane"),0,6) or not Path.number(p.get("t"),0,1):
			return _reply("invalid",Vector3.ZERO)
		for axis in ["x","y","z"]:
			if not Path.number(p.get(axis),-20000,20000):return _reply("invalid",Vector3.ZERO)
	var end:=Vector3(b.x,b.y,b.z)
	if b.id!="" or b.lane!=0 or b.has("tail_v"):return _reply("fixed",end)
	if b.y<0:return _reply("below_ground",end)
	if not a.has("tail_v"):return _reply("tail_end",Vector3(a.x,a.y,a.z),"a",0)
	if not Path.number(_input.get("lanes"),1,6) or not Tail.valid(_input) or not Path.valid_spec(_input) \
			or not Path.number(_input.get("bend"),-300,300) or not Path.number(_input.get("lift"),-100,100) \
			or not _input.id is String or book.by_id.has(_input.id) or _input.get("grade_override",false):
		return _reply("invalid",end)
	var ready:=Tail.available(book,a.id)
	if not ready.ok:
		var denied:=_reply(ready.code,ready.position,"a",0)
		denied.lane=ready.lane
		return denied
	if _input.lanes!=ready.lanes:return _reply("tail_width",ready.p,"a",0)
	_curve=input is Draft
	_book=book
	_identity=book.data
	_revision=revision
	_host=book.by_id[a.id].duplicate(true)
	_old=float(b.y)
	_limit=float(_input.get("path",{}).get("grade_limit",0.0))
	_limit=minf(_limit,Tail.LIMIT) if _limit>0 else Tail.LIMIT
	return _pending_reply()

func _pending_reply()->Dictionary:
	return {"ok":true,"done":false,"ticket":_ticket,"tried":_tries,"verified":false,
		"selectable":false,"clearance_checked":false}

func _current(ticket:int,book,revision:int)->bool:
	if _book==null or _ticket!=ticket:return false
	if _book==book and revision==_revision \
		and is_same(_identity,book.data) and book.by_id.get(_input.a.id)==_host:return true
	# A detected mismatch is terminal, even if undo later restores the data.
	cancel()
	return false

func _stale(ticket:int)->Dictionary:
	return {"ok":false,"done":true,"ticket":ticket,"code":"stale","verified":false,"selectable":false,"clearance_checked":false}

# One occupancy index per uninterrupted call. Never reuse across frames.
func advance(ticket:int,book,revision:int,budget_us:=3000)->Dictionary:
	if not _current(ticket,book,revision):return _stale(ticket)
	if not _result.is_empty():return _result.duplicate(true)
	var until:=Time.get_ticks_usec()+maxi(0,budget_us)
	var index:=Tail.Occupancy.new()
	while true:
		if _tries==0:
			_start(index)
		else:
			_step(index)
		if not _result.is_empty():return _result.duplicate(true)
		if Time.get_ticks_usec()>=until:return _pending_reply()
	return _pending_reply()

func _at(y:float,index:Tail.Occupancy)->Dictionary:
	_tries+=1
	var spec:=_input.duplicate(true)
	spec.b.y=y
	var pts:PackedVector3Array
	var p:Dictionary
	var peak:=0.0
	var code:=""
	if _curve:
		spec.path.knots[-1].y=y
		p=Path._solve(spec,_book,index)
		code=p.code
		if code!="" and code!="grade_limit":
			return {"ok":false,"code":code,"position":p.get("position",_host.points[-1]),"index":p.index}
		pts=p.points
		peak=p.max_grade
		# An explicit limit may have stopped the path before the seam fit.
		if code=="grade_limit" and p.index==-1:
			if p.chain.size()<3 or p.chain[1]>=p.stations[1]:
				return {"ok":false,"code":"short","position":_host.points[-1]}
			var issue:=Tail.fit(_host,pts,false)
			if issue!="":return {"ok":false,"code":issue,"position":_host.points[-1]}
	else:
		p=_book._make_custom(spec,index)
		pts=p.points
		code=p.get("tail_error",{}).get("code","")
		if code!="" and code!="grade_limit":
			return {"ok":false,"code":code,"position":p.tail_error.position}
	var chord:=0.0
	var length:=0.0
	var pos:Vector3=pts[0]
	for i in range(1,pts.size()):
		var delta:=pts[i]-pts[i-1]
		var run:=Tail.flat(delta).length()
		if run<0.001:return {"ok":false,"code":"short","position":pts[i],"index":i}
		length+=run
		var g:=absf(delta.y)*100.0/run
		if g>chord:
			chord=g
			pos=pts[i]
	peak=maxf(peak,chord)
	if _tries>1 and peak>_limit:code="grade_limit"
	return {"ok":code=="","code":code,"peak":peak,"chord_peak":chord,"y":y,
		"position":pos,"points":pts,"length":length,"stations":p.get("stations",[]),
		"controls":p.get("controls",[]),"spec":spec}

func _start(index:Tail.Occupancy)->void:
	_base=_at(_old,index)
	if _base.code!="grade_limit":
		_result=_reply("already_ok" if _base.ok else _base.code,_base.position,"a",_base.get("index",0))
		return
	var anchor:float=_base.points[0].y
	var span:float=_base.length
	var host_d:Vector3=Tail.frame(_host).d
	var initial:=absf(host_d.y)*100.0/Tail.flat(host_d).length()
	if initial>_limit:
		_result=_reply("fixed_grade",_base.points[0],"a",0)
		_result.merge({"actual":initial,"required":_limit})
		return
	if _curve:
		var controls:Array=_base.controls
		for i in range(1,controls.size()):
			# Earlier knot heights fix the mean grade regardless of the last height.
			if i<controls.size()-1:
				var mean:float=100.0*absf(controls[i].y-controls[i-1].y)/(_base.stations[i]-_base.stations[i-1])
				if mean>_limit:
					var pt:Dictionary=controls[i]
					_result=_reply("fixed_span",Vector3(pt.x,pt.y,pt.z),"b",i)
					_result.merge({"actual":mean,"required":_limit})
					return
			var grade:=absf(controls[i].get("grade",0.0))
			if grade>_limit:
				var k:Dictionary=controls[i]
				_result=_reply("fixed_grade",Vector3(k.x,k.y,k.z),"b",i)
				_result.merge({"actual":grade,"required":_limit})
				return
		anchor=controls[-2].y
		span=_base.stations[-1]-_base.stations[-2]
	# The mean slope on the last fixed span bounds any feasible free height.
	var lo:=maxf(0.0,anchor-span*_limit*0.01)
	var hi:=minf(20000.0,anchor+span*_limit*0.01)
	_outside=_old
	_inside=NAN
	_inset=0.0
	for i in PROBES+1:
		_pending.append(lerpf(lo,hi,float(i)/PROBES))
	_pending.sort_custom(func(x,y):return absf(x-_old)<absf(y-_old))

# Store the very same height in the control, the visible Vector3 and JSON.
# Use the nearest stable float towards the feasible side, never a rounded UI label.
func _height(y:float)->float:
	var raw:=PackedByteArray()
	raw.resize(4)
	raw.encode_float(0,y)
	var direction:=-1 if y<_old else 1
	for i in 8:
		var h:=raw.decode_float(0)
		if Path.stable_parameter(h)==h:return h
		if h<=0 or h>=20000:break
		raw.encode_u32(0,raw.decode_u32(0)+direction)
	return raw.decode_float(0)

func _same_plan(pts:PackedVector3Array)->bool:
	var ref:PackedVector3Array=_base.points
	if ref.size()!=pts.size():return false
	for i in pts.size():
		if pts[i].x!=ref[i].x or pts[i].z!=ref[i].z:return false
	return true

func _step(index:Tail.Occupancy)->void:
	if _tries>=MAX_TRIES or (_pending.is_empty() and is_nan(_inside)):
		_finish()
		return
	var refine:=not is_nan(_inside)
	var y:float
	if not refine:
		y=_height(_pending.pop_front())
	elif _inset>0:
		# Some nearby heights produce identical XZ again. Step away from
		# the grade boundary until one does, without changing the plan.
		y=_height(_inside+signf(_inside-_old)*_inset)
		_inset*=2.0
		if y<0 or y>20000 or (not _best.is_empty() and absf(y-_old)>=absf(_best.y-_old)):
			_finish()
			return
	else:
		y=_height((_outside+_inside)*0.5)
		if y<=minf(_outside,_inside) or y>=maxf(_outside,_inside):
			_boundary()
			return
	var test:=_at(y,index)
	if test.ok:
		# Ordinary links normalize a 3D direction before projecting it.
		# A float rounding change in XZ is NOT a monotone grade failure.
		if test.points[-1].y==y and Path.stable_parameter(y)==y and _same_plan(test.points):
			if _best.is_empty() or absf(y-_old)<absf(_best.y-_old):_best=test
			if _inset>0:
				_finish()
				return
		else:
			_failure={"code":"plan_changed","position":test.points[-1]}
		if _inset>0:return
		_inside=y
		if not refine:
			for z in _previous:
				if (z-_old)*(y-_old)>0 and absf(z-_old)<absf(y-_old):_outside=z
			_pending.clear()
	else:
		if test.code!="grade_limit" and _failure.is_empty():
			_failure={"code":test.code,"position":test.position}
		if _inset>0:return
		if refine:_outside=y
		else:_previous.append(y)
	if not is_nan(_inside) and absf(_outside-_inside)<=PRECISION:
		_boundary()

func _boundary()->void:
	if not _best.is_empty() and _inside==_best.y:_finish()
	else:_inset=PRECISION

func _finish()->void:
	if _best.is_empty():
		_result=_reply("search_limit",_base.position)
		_result.merge({"actual":_base.peak,"required":_limit,"blocker":_failure})
		return
	_result={"ok":true,"ticket":_ticket,"done":true,"geometry_ok":true,"verified":false,
		"selectable":false,"clearance_checked":false,"tried":_tries,"parent":_input.a.id,
		"from_y":_old,"to_y":_best.y,"delta_y":_best.y-_old,"original_peak":_base.peak,
		"peak":_best.peak,"chord_peak":_best.chord_peak,"limit":_limit,"position":_base.position,
		"end":_best.points[-1],"points":_best.points,"bracket_m":absf(_best.y-_outside)}

# Consume only on explicit acceptance. Return a NEW draft or link input.
# No automatic commit, no clearance certificate. Recheck on the live book.
func accept(ticket:int,book,input,revision:int)->Dictionary:
	if not _current(ticket,book,revision):return _stale(ticket)
	if _spec(input)!=_input:
		cancel()
		return _stale(ticket)
	if not _result.get("geometry_ok",false):
		if not _result.is_empty():return _result.duplicate(true)
		var pending:=_pending_reply()
		pending.ok=false
		pending.code="pending"
		return pending
	if not Tail.available(book,_input.a.id).ok:
		cancel()
		return _stale(ticket)
	var now:=_at(_best.y,Tail.Occupancy.new())
	if not now.ok or now.points!=_best.points:
		cancel()
		return _stale(ticket)
	var out:=_result.duplicate(true)
	if _curve:
		var copy:=Draft.new()
		copy.lanes=input.lanes
		copy.knots=input.knots.duplicate(true)
		copy.grade_limit=input.grade_limit
		copy._start=input._start.duplicate(true)
		copy._finish=input._finish.duplicate(true)
		var last:=copy.knots.size()-1
		copy.set_height(last,_best.y,copy.knots[last].get("grade"))
		copy.selected=input.selected
		var preview:=copy.preview(book)
		if not preview.ok or preview.has("trim_failure") or preview.points!=_best.points:
			cancel()
			return _stale(ticket)
		out.draft=copy
		out.spec=preview.spec
	else:
		out.spec=now.spec
	cancel()
	return out
