extends RefCounted
## Own only the history labels for this tool visit. Geometry stays in Blueprint.
var ui
var app
var built:=[]
var undone:=[]
var seed:=""
var initial_tail:=""
var arrows:={}
var cache_key:=[]
var samples:=[]
var tail_stamp:=[]
var cached_tail:={}

func setup(owner):
	ui=owner
	app=ui.app

func enter():
	built.clear()
	undone.clear()
	seed=""
	initial_tail=""

func extend_selected()->bool:
	var id=app.selected
	if not app.book.by_id.has(id) or not app.action("extend"):return false
	initial_tail=id
	seed=id
	ui.picked_end="first"
	ui._reveal(true)
	return true

func record(tail:=""):
	seed=tail
	built.append(seed)
	if built.size()>64:built.pop_front()
	undone.clear()

func history(row:Array):
	if not built.is_empty():row.append(["undo",ui.t("撤销建造","Undo build"),"" if not undone.is_empty() and ui.safe.size.x<700 else ui.t("撤建","Undo")])
	if not undone.is_empty():row.append(["redo",ui.t("重做建造","Redo build")])

func travel(id:String):
	var src=built if id=="undo" else undone
	var dst=undone if id=="undo" else built
	if src.is_empty():return
	var mode=app.mode
	var paired=app.pairing
	app.action(id)
	app.mode=mode
	app.pairing=paired
	dst.append(src.pop_back())
	seed=initial_tail if built.is_empty() else built.back()
	if seed!="" and app.book.by_id.has(seed):
		var rd:Dictionary=app.book.by_id[seed]
		app.pen.lanes=int(rd.lanes)
		if rd.points.size()>0:
			app.pen.y=rd.points[-1].y
	ui.picks=[]
	ui._clear()
	ui.page=""
	ui.return_page=""
	ui.fold=false

func tail_info(id:String)->Dictionary:
	var stamp=[app.network.revision,id,app.book.data.get("passage",{})]
	if stamp!=tail_stamp:
		tail_stamp=stamp.duplicate(true)
		cached_tail=ui.Book.Tail.available(app.book,id)
	return cached_tail

func tail_pick()->Dictionary:
	if seed=="" or not app.book.by_id.has(seed):return {}
	if app.book.by_id[seed].role=="custom":
		return tail_info(seed).get("pick",{}).duplicate()
	var p=ui.Book.frame(app.book.by_id[seed],1.0).p
	return {"id":seed,"t":1.0,"lane":0,"x":p.x,"y":p.y,"z":p.z}

func ordinary(tail:=""):
	ui._clear()
	app.first={}
	app.last={}
	app.candidates=[]
	app.hover={}
	app.selected=""
	app.pick_anchor={}
	ui.picks=[]
	ui.page=""
	ui.return_page=""
	ui.fold=false
	seed=tail
	app.first=tail_pick()
	if app.first.is_empty():seed=""
	if not app.first.is_empty() and app.book.by_id.has(seed):
		app.pen.y=app.first.y
		app.pen.lanes=int(app.book.by_id[seed].lanes)
	ui._preview()

func idle()->bool:
	return app.last.is_empty() and (app.first.is_empty() or (seed!="" and app.first==tail_pick()))

func finish()->Array:
	return ["done",ui.t("完成并退出","Finish and exit"),ui.t("完成","Done"),"primary"]

# Probe a small screen grid against the existing spatial buckets. Never invoke
# the picker's all-roads fallback for overview hints. Cache until camera/road change.
func traffic(g,omit:String):
	var cam=g.cam
	var key=[cam.global_transform,cam.size,ui.safe,ui.map_rect,app.network.revision,omit]
	if key!=cache_key:
		cache_key=key
		_collect(g,omit)
	for sample in samples:
		g._arrow(sample.at-sample.axis*20,sample.axis,g.WHITE)

func _collect(g,omit):
	var cam=g.cam
	samples=[]
	arrows={}
	var index=app.index
	var seen={}
	if index._fallback or index._cells.is_empty():return
	var area=ui.map_rect
	var origin=area.position
	var cell=area.size/Vector2(7,4)
	var visits=0
	for row in 4:
		for col in 7:
			var px=origin+cell*Vector2(col+0.5,row+0.5)
			var ray=cam.project_ray_origin(px)
			var dir=cam.project_ray_normal(px)
			if absf(dir.y)<0.001:continue
			var pos=ray+dir*((clampf(app.site.focus.y,index._low,index._high)-ray.y)/dir.y)
			var home=Vector2i(floori(pos.x/index.CELL),floori(pos.z/index.CELL))
			var radius=clampi(ceili(cell.length()*app.site.span/ui.safe.size.y/index.CELL*0.6),1,4)
			for dx in range(-radius,radius+1):
				for dz in range(-radius,radius+1):
					var bucket=index._cells.get(home+Vector2i(dx,dz),{})
					for id in bucket:
						if id==omit or arrows.has(id):continue
						var line=app.book.by_id[id].points
						for chunk in bucket[id]:
							var stamp=Vector2i(index._entries[id].index,chunk)
							if seen.has(stamp):continue
							seen[stamp]=true
							visits+=1
							if visits>320:return
							var i=mini(line.size()-2,chunk*index.CHUNK+index.CHUNK/2)
							if i<0:continue
							var at=cam.unproject_position(line[i])
							if not area.grow(-10).has_point(at):continue
							if samples.any(func(s):return s.at.distance_squared_to(at)<900):continue
							var axis=at.direction_to(cam.unproject_position(line[i+1]))
							if axis.is_zero_approx():continue
							samples.append({"at":at,"axis":axis})
							arrows[id]=at
							if samples.size()>=14:return
							break
