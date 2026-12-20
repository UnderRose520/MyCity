extends RefCounted
## Persistent, sliced clearance index for the current road identities. RampCommit
## exchanges this same instance on publication. No second delta or mesh update.
const Preview=preload("res://core/ramp_preview.gd")
const Commit=preload("res://core/ramp_commit.gd")
const CopyJob=preload("res://ui/repeat_copy_job.gd")
const Snapshot=preload("res://core/support_snapshot.gd")
const Direction=preload("res://core/direction_refit.gd")
const BUDGET=4000
const COMMIT_BUDGET=14000
signal sampled(stage:String,at:int,us:int)
var fast_commit:=false
var failed_preview:={}
var guide:={}
var selected:=[-1,-1]
var change:={}
var move_index:=0
var owners:=[]
var alternatives:=[]
var parked:={}
var fallback:=false
var app
var audit
var preparing
var index_revision:=-1
var job=Direction.new()
var ticket:=-1
var tx
var progress:={}
var publish_count:=0
var search:={}
var request:={}
var picked:={}
var failure:={}
var pending:={}
var rejected:=[]
var attempted_radii:=[]
var done:=false
var choices:=[]
var phase:=""
var last:={}
var started:=0
var first_option:=0
var confirmed:=0
var elapsed:=0
var last_us:=0

func _matches()->bool:
	return audit!=null and index_revision==app.network.revision and audit._terrain==app.terrain and audit._terrain_version==Snapshot.terrain_version(app.terrain)

func _build(slice):
	var building=Preview.Audit.new()
	building.rebuild([],app.terrain)
	var roads=app.book.roads.duplicate()
	await slice.resume
	if slice.cancelled:return
	building._fork_ends=Preview.Audit.Geo.Boundary.ends(roads)
	for road in roads:
		if slice.cancelled:return
		await building.add_sliced(road,true,app.terrain,slice)
		if slice.cancelled:return
		if slice.due("index"):await slice.resume
	if not slice.cancelled:
		audit=building
		index_revision=app.network.revision
		preparing=null

func _discard():
	fallback=false
	for owner in owners:
		if owner.job!=job:owner.job.release()
	owners=[]
	parked={}
	alternatives=[]
	change={}
	move_index=0

func clear():
	if tx!=null:return
	if preparing!=null:
		preparing.cancelled=true
		preparing.resume.emit()
		preparing=null
	_discard()
	job.cancel()
	guide={}
	selected=[-1,-1]
	progress={}
	ticket=-1
	search={}
	rejected=[]
	attempted_radii=[]
	request={}
	picked={}
	pending={}
	failed_preview={}
	failure={}
	choices=[]
	done=false
	phase=""
	last={}
	first_option=0
	confirmed=0
	elapsed=0

func begin(a:Dictionary,b:Dictionary,opts:Dictionary):
	clear()
	if job is CopyJob:
		job.release()
		job=Direction.new()
	started=Time.get_ticks_usec()
	request={"a":a.duplicate(),"b":b.duplicate(),"opts":opts.duplicate(),
		"version":app.network.revision,"terrain":Snapshot.terrain_version(app.terrain)}
	if not _matches():
		phase="index"
		preparing=Preview.Slice.new()
		_build(preparing)
	else:phase="begin"

func rotate(id:String,pivot:Vector3,degrees:float,shift:Vector3,style:String,previous:=[],do_refit:=false):
	begin({},{},{"style":style})
	job.release()
	job=Direction.new() if do_refit else CopyJob.new()
	request.rotation={"id":id,"pivot":pivot,"degrees":degrees,"shift":shift,"previous":previous,"refit":do_refit}

func _scan():
	var r=request.rotation
	var g=job.begin(app.book,audit,app.road_view,r.id,r.pivot,r.degrees,r.shift,request.opts)
	if not g.ok:
		_fail(g)
		return
	guide=g
	ticket=g.ticket
	var cross_promoted:=false
	for i in 2:
		var side=g["source" if i==0 else "target"]
		selected[i]=side.auto
		if selected[i]<0 and r.get("cross_level_auto",true) and side.get("cross_level",false) and r.previous.is_empty():
			selected[i]=0
			cross_promoted=true
		if not r.previous.is_empty():
			var old=r.previous[i]
			var matches=[]
			for k in side.candidates.size():
				var q=side.candidates[k]
				if q.id==old.id and q.lane==old.lane:matches.append(k)
			if matches.is_empty() and r.get("keep_lanes",false) and old.id!="":
				# A pivot correction cannot silently substitute another host or lane.
				selected[i]=-1
			if not matches.is_empty():
				selected[i]=matches[0]
				for k in matches:
					if absf(side.candidates[k].t-old.t)<absf(side.candidates[selected[i]].t-old.t):selected[i]=k
	if cross_promoted and not selected.has(-1) and not r.refit:
		# Rotating across levels (e.g. 0m->9m rotated 90 deg onto 9m->0m) needs
		# automatic elevation refit via DirectionRefit instead of fixed CopyJob.
		var pair=[]
		for i in 2:
			pair.append(g["source" if i==0 else "target"].candidates[selected[i]])
		rotate(r.id,r.pivot,r.degrees,r.shift,request.opts.style,pair,true)
		request.rotation.auto_refit=true
		return
	if selected.has(-1):
		phase="lanes"
		done=true
	else:phase="bind"

# Ask for a manual flyover shift before the first advance. A filtered
# response can have sparse original indices, so keep the returned records.
func offer_rotation(side:String):
	if tx!=null or not request.has("rotation") or request.opts.style!="flyover" or selected.has(-1):return
	var r=request.rotation
	var pair=[]
	for i in 2:
		pair.append(guide["source" if i==0 else "target"].candidates[selected[i]])
	rotate(r.id,r.pivot,r.degrees,r.shift,"flyover",pair,true)
	request.rotation.offer=side

func select_lane(i:int,n:int):
	if tx!=null or guide.is_empty():return
	var side=guide["source" if i==0 else "target"]
	if n<0 or n>=side.candidates.size():return
	var pair=[]
	for j in 2:
		var list=guide["source" if j==0 else "target"].candidates
		var k=n if j==i else selected[j]
		pair.append(list[k] if k>=0 else {"id":"","lane":-1,"t":-1.0})
	var r=request.rotation
	rotate(r.id,r.pivot,r.degrees,r.shift,request.opts.style,pair,r.refit)

func _use(index:int):
	fallback=false
	var owner=owners[index]
	job=owner.job
	ticket=owner.ticket
	change=owner.change
	picked=choices[index]
	done=true
	phase="option"
	failure={}
	pending={}
	failed_preview={}
	parked={}

func cycle():
	if tx!=null or not done or choices.size()<2:return
	_use((choices.find(picked)+1)%choices.size())

func another():
	if tx!=null or not done or picked.is_empty() or alternatives.is_empty():return
	fallback=false
	parked={"index":choices.find(picked)}
	picked={}
	pending={}
	ticket=-1
	job=Direction.new()
	search={}
	done=false
	phase="begin"

func _receive(r):
	if not r.ok:
		_fail(r)
		return
	ticket=r.ticket
	change=r.change
	phase="search"

func retry():
	var previous=rejected
	if previous.is_empty():
		begin(request.a,request.b,request.opts)
		return
	var attempted=attempted_radii
	var radius=previous[0].radius
	for factor in [1.15,0.85,1.45,0.65]:
		var other=snappedf(radius*factor,0.1)
		if other>=20 and other<=120 and not attempted_radii.has(other) and not rejected.any(func(plan):return is_equal_approx(plan.radius,other)):
			# One explicit retry per radius, even if geometry fails before confirmation.
			begin(request.a,request.b,request.opts)
			rejected=previous
			attempted_radii=attempted
			attempted_radii.append(other)
			request.opts.radius=other
			return
	_fail({"code":"exhausted"})

func move()->bool:
	if not done or tx!=null or ticket<0 or failure.get("moves",[]).is_empty():return false
	if request.version!=app.network.revision or request.terrain!=Snapshot.terrain_version(app.terrain):
		_fail({"code":"stale"})
		return false
	started=Time.get_ticks_usec()
	var r=job.accept_move(ticket,app.book,failure.moves[move_index].get("index",move_index))
	sampled.emit("accept_move",started,Time.get_ticks_usec()-started)
	if not r.ok or r.ticket==ticket:
		_fail(r if not r.ok else {"code":"stale"})
		return false
	for i in 2:
		var a=r.change.anchors[i]
		request["a" if i==0 else "b"]={"id":a.id,"lane":a.lane,"t":a.t,"lane_frame":1,"x":a.pos.x,"y":a.pos.y,"z":a.pos.z}
	search={}
	failure={}
	pending={}
	done=false
	move_index=0
	_receive(r)
	return true

func confirm():
	if tx!=null or picked.is_empty() or not picked.verified or not picked.selectable:return
	var i=choices.find(picked)
	if i<0 or owners[i].ticket!=ticket or owners[i].job!=job:return
	if fast_commit and request.version==app.network.revision and request.terrain==Snapshot.terrain_version(app.terrain):
		done=false
		confirmed=Time.get_ticks_usec()
		publish_count=0
		tx=self
		progress={"ticket":ticket,"can_publish":true,"can_cancel":false,"state":"post"}
		phase="post"
		return
	done=false
	confirmed=Time.get_ticks_usec()
	progress=job.begin_commit(ticket,app.book,app.network,picked)
	sampled.emit("confirm",confirmed,Time.get_ticks_usec()-confirmed)
	publish_count=0
	if not progress.ok:_finish(progress)
	else:
		tx=job
		ticket=progress.ticket
		phase=progress.state

func stop():
	if tx!=null and progress.can_cancel:
		_finish(job.cancel(progress.ticket))

func release():
	if tx!=null:stop()
	clear()
	job.release()

func _finish(outcome:Dictionary):
	last=outcome
	elapsed=Time.get_ticks_usec()-confirmed
	tx=null
	phase=outcome.get("state","failed")
	done=true
	_discard()
	job.cancel()
	ticket=-1
	if outcome.ok and outcome.done:
		index_revision=app.network.revision
		return
	failure=outcome
	if outcome.get("code") in ["cache","reload"]:
		rejected.append(picked.plan.duplicate(true))
	picked={}
	choices=[]
	pending={}

func _fail(issue):
	if issue.get("code")=="stale":guide={}
	if not parked.is_empty() and issue.get("code") not in ["stale","busy","index","supports"]:
		job.release()
		_use(parked.index)
		fallback=true
		return
	_discard()
	failure=issue
	done=true
	phase="failed"
	job.cancel()
	ticket=-1
	picked={}
	choices=[]
	pending={}

func _alternatives(radius:float):
	if request.opts.radius!=0:return
	for factor in [0.85,1.15,0.65,1.45,0.5]:
		var other=snappedf(radius*factor,0.1)
		if other>=20 and other<=120 and not is_equal_approx(other,radius):
			alternatives.append(other)
			if alternatives.size()==3:break

func tick():
	var start=Time.get_ticks_usec()
	var stage=phase
	if tx==self:
		stage="publish"
		var guard=app.Guard.new(app.book)
		var saved=guard.commit_curve(picked.draft)
		if saved.ok:
			var dirty={saved.id:true}
			app.network.apply(app.book,false)
			app.road_view.update_local(app.book.roads,dirty)
			app.junction.changed(app.book.roads,dirty,false)
			if audit!=null:
				audit.rebuild(app.book.roads,app.terrain)
			publish_count=1
			_finish({"ok":true,"done":true,"state":"complete","id":saved.id,"dirty":dirty,"actual":picked.snapshot})
		else:
			_finish(saved)
	elif tx!=null:
		var id=progress.ticket
		if progress.can_publish:
			stage="publish"
			publish_count+=1
			progress=tx.publish(id,app.book)
		else:progress=tx.advance_commit(id,app.book,COMMIT_BUDGET)
		if progress.get("ticket",-1)!=id or progress.get("done",false) or not progress.ok:_finish(progress)
		else:phase=progress.state
	elif not request.is_empty() and not done:
		if request.version!=app.network.revision or request.terrain!=Snapshot.terrain_version(app.terrain):
			if preparing!=null:
				preparing.cancelled=true
				preparing.resume.emit()
				preparing=null
			_fail({"code":"stale"})
		elif preparing!=null:
			preparing.deadline=start+BUDGET
			preparing.resume.emit()
		elif phase=="bind":
			if request.rotation.refit:_receive(job.choose(ticket,app.book,selected[0],selected[1]))
			else:_receive(job.choose_exact(ticket,app.book,selected[0],selected[1]))
			if not done and request.rotation.has("offer"):
				var offered=job.suggest_move(ticket,app.book,request.rotation.offer)
				if offered.ok:
					failure=offered
					done=true
					phase="offer"
				elif offered.get("code") in ["stale","busy"]:_fail(offered)
				else:
					failure=offered
					phase="failed"
					done=true
		elif ticket<0 and request.has("rotation"):_scan()
		elif ticket<0:
			var opts=request.opts.duplicate()
			if not parked.is_empty():opts.radius=alternatives.pop_front()
			_receive(job.connect_lanes(app.book,audit,app.road_view,request.a,request.b,opts))
		else:
			var id=ticket
			var result=job.advance(id,app.book,BUDGET)
			if id!=ticket:return
			if result.get("ticket",-1)!=id or not result.has("done"):
				_fail(result)
			else:
				search=result
				pending=result.get("pending",{})
				if result.has("failed_road"):failed_preview=result.failed_road
				done=result.done
				for c in result.get("candidates",[]):
					# Public tickets belong to DirectionRefit. A candidate carries
					# the inner solver token and must be passed back by identity.
					if c.verified and c.selectable and not rejected.has(c.plan) and not choices.any(func(item):return item.plan==c.plan):
						owners.append({"job":job,"ticket":id,"change":change})
						choices.append(c)
						if picked.is_empty():
							picked=c
							if first_option==0:
								first_option=Time.get_ticks_usec()-started
								if not request.has("rotation"):_alternatives(c.plan.radius)
				if not picked.is_empty():
					phase="option"
					parked={}
				elif done:
					if not parked.is_empty():_fail(result)
					else:
						failure=result if not result.ok else {"code":"exhausted"}
						phase="failed"
				elif not pending.is_empty():phase="pending"
				else:phase="search"
	last_us=Time.get_ticks_usec()-start
	sampled.emit(stage,start,last_us)

func update_editor(changed=null):
	var dirty=last.dirty if changed==null else changed
	var roads=app.book.roads
	app.index.update_local(roads,dirty)
	app._inspect_roads(false,dirty)
	app.site.update_local(roads,dirty)
	app.cars.update_local(roads,dirty)
	app.last_update={"mode":"local","reason":"ramp","revision":app.network.revision,
		"dirty_count":dirty.size(),"dirty":dirty.keys()}
	app.candidates=[]
	app.hover={}
	app.selected=""
	app.show_selection()
	app.hud.sync()
	app._cam_moved()
