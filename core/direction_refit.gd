extends RefCounted
## One persistent controller per tool. Both adapters use RepeatRoad's shared
## monotonic tickets. A change of selection invalidates the previous one.
const Link = preload("res://core/loop_refit.gd")
const Fly = preload("res://core/fly_refit.gd")
const Repeat = preload("res://core/repeat_road.gd")
const Retry = preload("res://core/fly_retry.gd")
var _retry: Retry
var _link := Link.new()
var _fly := Fly.new()
var _active: Repeat = _link
var _settings := {}
var _document
var _closed := false


func _select(book, adapter: Repeat, options: Dictionary) -> Dictionary:
	if _closed:
		return {"ok":false,"code":"stale"}
	if _active._tx!=null or Repeat.Tx.busy(book):
		return {"ok":false,"code":"busy"}
	_active.cancel()
	_retry=null
	_active = adapter
	var next := _settings.duplicate(true)
	if book!=_document:
		next.erase("blocked")
		next.erase("bounds")
	if options.has("style") and options.style!=next.get("style"):
		for field in ["radius","lift","bend"]:
			next.erase(field)
	next.merge(options.duplicate(true),true)
	if not next.has("style"):
		return {"ok":false,"code":"options"}
	var cfg := Repeat.Solver.DEFAULT.duplicate(true)
	cfg.merge(next,true)
	if not Repeat.Solver._options(cfg) or cfg.style not in ["direct","loop","flyover","turbine"] or cfg.clearance<Repeat.Audit.DEFAULT_CLEAR:
		return {"ok":false,"code":"options"}
	_document = book
	_settings = next
	return {}


func connect_lanes(book,audit,view,a:Dictionary,b:Dictionary,options:={}) -> Dictionary:
	var error := _select(book,_link,options)
	if not error.is_empty():
		return Retry.describe(error)
	return _track(_link.connect_lanes(book,audit,view,a,b,_settings))


func begin(book,audit,view,id:String,pivot:Vector3,degrees:float,shift:=Vector3.ZERO,options:={},radius:=Repeat.Snap.SNAP) -> Dictionary:
	var style: String = str(options.get("style",_settings.get("style","")))
	var error := _select(book,_fly if style in ["flyover","turbine"] else _link,options)
	if not error.is_empty():
		return Retry.describe(error)
	return Retry.describe(_active.begin(book,audit,view,id,pivot,degrees,shift,_settings,radius))


func choose(ticket:int,book,source:=-1,target:=-1) -> Dictionary:
	if ticket!=_active._ticket or ticket<0: return {"ok":false,"code":"stale"}
	if _active._tx!=null: return {"ok":false,"code":"busy"}
	return _track(_active.choose(ticket,book,source,target,true))


func _track(req:Dictionary) -> Dictionary:
	_retry=null
	if _settings.get("style") not in ["flyover","turbine"]:
		if req.get("code") in ["index","invalid","supports"]:
			req.retry_status="unavailable"
			req.zh="道路数据或支撑索引不可用，请刷新后重试。"
			req.en="Road data or support index unavailable. Refresh and retry."
		return Retry.describe(req)
	if not req.ok and req.get("code")!="space":
		return Retry.describe(req)
	_retry=Retry.new()
	return Retry.describe(_retry.track(_active,req,_active==_fly))


func _tracked(ticket:int) -> bool:
	return _retry!=null and ticket>=0 and ticket==_retry.ticket and ticket==_active._ticket


func suggest_move(ticket:int,book,side:="both") -> Dictionary:
	if _active==_link and _settings.get("style") in ["direct","loop"]:
		return Retry.describe(_link.suggest_move(ticket,book,side))
	if not _tracked(ticket): return Retry.describe({"ok":false,"code":"pick" if ticket==_active._ticket else "stale"})
	return Retry.describe(_retry.offer(_active,book,side))


func accept_move(ticket:int,book,index:int) -> Dictionary:
	if _settings.get("style") in ["flyover","turbine"]:
		if not _tracked(ticket): return Retry.describe({"ok":false,"code":"stale"})
		return Retry.describe(_retry.accept(_active,book,index))
	return Retry.describe(_active.accept_move(ticket,book,index))


func advance(ticket:int,book,budget_us:=4000) -> Dictionary:
	if _tracked(ticket):
		return Retry.describe(_retry.advance(_active,book,budget_us))
	var r := _active.advance(ticket,book,budget_us)
	if not r.get("ok",false) and r.get("done",false):
		if str(r.get("code","")).begins_with("mouth_"):
			r.zh = r.get("hint","")
			r.en = "Check the outer lane and move the marked connection along it."
			r.retry = r.get("joint",{}).get("retry",[]).duplicate(true)
		elif r.get("stop")=="budget" and not r.get("exhausted",false):
			r.zh = "本次尝试次数已用完，请调整接点。"
			r.en = "Search budget reached. Adjust the connection points."
		elif r.get("code") in ["clearance","intersection"] and r.get("moves",[]).is_empty():
			r.zh = "标记处净空不足或结构相交，请沿车道调整接点。"
			r.en = "Insufficient clearance or a collision here. Shift the connection along the lane."
		if r.get("exhausted",false):
			var reason:String=r.get("code","")
			if reason=="grade_limit":
				r.zh="纵坡过大，请拉开接点或降低高差。"
				r.en="Grade too steep. Increase the run or reduce the rise."
			elif not reason.begins_with("mouth_") and reason not in ["clearance","intersection"]:
				r.zh=r.get("hint","请检查标记处。")
				r.en="Check the marked location ("+reason+")."
			r.zh+=" 核验次数已用完。"
			r.en+=" Check budget reached."
	return Retry.describe(r)


func begin_commit(ticket:int,book,delta,candidate:Dictionary) -> Dictionary:
	return _active.begin_commit(ticket,book,delta,candidate)


func advance_commit(ticket:int,book,budget_us:=4000) -> Dictionary:
	return _active.advance_commit(ticket,book,budget_us)


func publish(ticket:int,book) -> Dictionary:
	return _active.publish(ticket,book)


func cancel(ticket:=-1) -> Dictionary:
	if ticket<0 or ticket==_active._ticket: _retry=null
	return _active.cancel(ticket)


func release() -> void:
	_retry=null
	_link.release()
	_fly.release()
	_document = null
	_closed = true
