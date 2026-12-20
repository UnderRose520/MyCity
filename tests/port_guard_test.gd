extends "res://tests/custom_passage_test.gd"
## Isolated topology regressions. User-facing builds are covered in mainlines_test.
const Guard=preload("res://core/road_guard.gd")
const Trace=preload("res://core/passage_trace.gd")

func fixture():
	var b=Book.new()
	b.data=Book.fresh("empty")
	var reference=bare(11,0.9,2.07)
	for r in reference.roads:
		add(b,free_point(r.points[0]),free_point(r.points[-1]),r.lanes)
	b.generate()
	return b

func changes():
	var b=fixture()
	var base=Passage.analyze(b.roads)
	var tx=Guard.new(b)
	var config=Ports.settings(base)
	tx.stage.data.passage=config.duplicate(true)
	check(tx.commit().ok and b.past.size()==1,"pin once")
	b.generate()
	var id=b.roads[0].id
	var stable=config.ports.map(func(p):return p.id)
	var pinned=Passage.analyze(b.roads,config)
	check(pinned.reachable==4 and pinned.required==12,"manual initial")
	var bad=config.duplicate(true)
	var old=bad.ports[0].exit
	bad.ports[0].exit=bad.ports[2].exit
	bad.ports[2].exit=old
	var crossed=Passage.analyze(b.roads,bad)
	check(not crossed.complete and crossed.paths.is_empty() and crossed.problems.any(func(p):return p.code=="wrong_pair"),"mixed returns rejected")
	var forged=pinned.duplicate(true)
	forged.ports=bad.ports
	var probe=Trace.new()
	probe.bind(b.by_id,forged,bad)
	check(probe.trace(pinned.routes[0]).error.get("code")=="wrong_pair","stale route cannot validate a swapped exit")
	tx=Guard.new(b)
	var tail=Book.Nodes.split(tx.stage,id,0.4321)
	check(not tail.is_empty() and tx.commit().ok,"split")
	if tail.is_empty():return
	b.generate()
	var r=Passage.analyze(b.roads,b.data.passage)
	check(r.ports.map(func(p):return p.id)==stable and r.ports.any(func(p):return p.exit==tail),"exit follows tail")
	check(r.reachable==4 and r.required==12 and r.problems.is_empty(),"four movements after cut")
	probe.bind(b.by_id,r,b.data.passage)
	var first=probe.trace(key(id,b.roads[2].id))
	check(first.ok and first.segments.size()==2,"two physical pieces")
	var encoded=Guard.encode(b)
	var restored=Book.new()
	check(encoded.ok and restored.load_json(encoded.get("text","")),"guard protected save")
	restored.generate()
	check(Passage.analyze(restored.roads,restored.data.passage)==r,"same paths on reload")
	check(b.undo() and b.data.passage==config,"undo cut restores pins")
	b.generate()
	var history=[b.data,b.past,b.future].duplicate(true)
	tx=Guard.new(b)
	tx.stage.data.passage.ports[1].id=config.ports[0].id
	check(not tx.commit().ok and history==[b.data,b.past,b.future],"duplicate pin preserves future")
	check(b.undo(true),"redo split still works")
	b.generate()
	tx=Guard.new(b)
	check(tx.remove([tail]).ok and tx.commit().ok,"delete tail")
	b.generate()
	var loss=Passage.analyze(b.roads,b.data.passage)
	check(not loss.complete and loss.required==12 and loss.ports.size()==4,"no denominator shrink")
	check(loss.problems.any(func(p):return p.code=="missing_port_road"),"missing exit visible")
	check(b.undo(),"undo delete")
	b.generate()
	check(Passage.analyze(b.roads,b.data.passage)==r,"undo restores deleted routes")
	check(b.undo(),"undo split again")
	b.generate()
	tx=Guard.new(b)
	tx.stage.data.passage.blocked=[id]
	tx.stage.data.passage.mainlines=[id]
	var new_tail=Book.Nodes.split(tx.stage,id,0.617)
	check(tx.commit().ok and new_tail in b.data.passage.blocked and new_tail in b.data.passage.mainlines,"blocked and main follow cut")
	b.generate()
	check(Passage.analyze(b.roads,b.data.passage).reachable==3,"blocked cut cannot be driven")
	print("cut ",tail," stable ",stable," missing ",loss.problems," back ",r.routes)

func stacked():
	var b=bare()
	var cfg=Ports.settings(Passage.analyze(b.roads))
	var roads=b.roads.duplicate(true)
	# Two oppositely laid out decks. A closer endpoint belongs to the wrong group.
	for i in roads.size():
		var a=roads[i].points
		for j in a.size():
			var t=float(j)/(a.size()-1)
			a[j]=Vector3(300*(t if i%2==0 else 1-t),9*(i>>1),20*[0,1,1,0][i])
	var auto=Passage.analyze(roads)
	var manual=Passage.analyze(roads,cfg)
	check(auto.problems.any(func(p):return p.code=="wrong_pair") and auto.reachable==0,"auto cannot count wrong deck")
	check(manual.problems.is_empty() and manual.reachable==4,"manual restores true return")
	var prev=Passage.new()
	prev.rebuild(roads)
	check(prev.update_local(roads,{},cfg)==manual,"local hand correction")
	check(prev.update_local(roads,{},{})==auto,"local revert")
	print("stacked auto ",auto.problems," corrected ",manual.routes)

func _initialize():
	changes()
	stacked()
	print("port_guard_test passed=",passed," failed=",failed)
	quit(mini(failed,1))
