extends "res://tests/ramp_supports_test.gd"
const Tail=preload("res://core/tail_seam.gd")

func same_full(f:Dictionary,id:String,label:String)->void:
	var full:=Book.new()
	full.data=f.book.data.duplicate(true)
	full.generate()
	expect(full.roads==f.book.roads and full.by_id==f.book.by_id,label+" full blueprint")
	var fresh:=Roads.new()
	fresh.terrain=Check.Snapshot.probe(f.view.terrain)
	fresh.rebuild(full.roads)
	var local=f.view.support_snapshot()
	fresh._support_changed=f.view._support_changed.duplicate()
	var rebuilt=fresh.support_snapshot()
	expect(local.items==rebuilt.items and local.beams==rebuilt.beams,label+" local supports")
	expect(render_data(f.view)==render_data(fresh),label+" local meshes")
	var candidate:Dictionary=full.by_id[id]
	var audit:=Audit.new()
	audit.rebuild(full.roads,fresh.terrain)
	var full_report=audit.check_affected(candidate,rebuilt)
	var local_report=f.audit.check_affected(f.book.by_id[id],local)
	expect(full_report==local_report,label+" affected audit")
	fresh.free()


func _initialize()->void:
	if not OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/"):
		quit(2)
		return
	var book:=Book.new()
	book.data=Book.fresh("empty")
	var line:=Draft.new()
	line.lanes=4
	var axis:=Vector3.RIGHT.rotated(Vector3.UP,deg_to_rad(27))
	var start:=Vector3(73,4,-29)
	line.add_point(start)
	line.add_point(start+axis*148,"line")
	var saved=line.commit(book)
	expect(saved.ok,"draw four-lane host")
	book.generate()
	var delta:=Delta.new()
	delta.apply(book)
	var forked:Variant=book.split_tail(saved.id,2)
	expect(forked==null,"split into two independent branches")
	book.generate()
	var branch_dirty=delta.apply(book)
	expect(branch_dirty.size()==2,"delta adds sibling branches")
	var full_split:=Book.new()
	full_split.data=book.data.duplicate(true)
	full_split.generate()
	expect(book.roads==full_split.roads,"fork pair local/full parity")
	var view:=Roads.new()
	view.rebuild(book.roads)
	var audit:=Audit.new()
	audit.rebuild(book.roads)
	var f:={"book":book,"delta":delta,"view":view,"audit":audit}
	var child:Dictionary=book.roads[-1]
	var free=Tail.available(book,child.id)
	expect(free.ok and free.lanes==2,"same-direction branch has open tail")
	if not free.ok:
		view.free()
		quit(1)
		return
	var draft:=Draft.new()
	draft.lanes=free.lanes
	draft.add_point(free.p)
	draft.add_point(free.p+free.d*72.0,"line")
	var bound=draft.bind_end(book,true,free.pick)
	expect(bound.ok,"bind to selected branch tail")
	var before:Dictionary=book.data.duplicate(true)
	var history_before:=book.past.size()
	var guard:=Guard.new(book)
	var built=draft.commit(guard.stage)
	var ready=guard.check()
	expect(built.ok and ready.ok,"guarded single continuation")
	var committed=guard.commit()
	expect(committed.ok and book.past.size()==history_before+1,"one history publication")
	if committed.ok:
		var dirty=apply(f)
		expect(dirty.has(built.id),"incremental append rebuilds tail dependent")
		same_full(f,built.id,"two-branch append")
		expect(Guard.encode(book).ok,"save appended branch")
		var used=Tail.available(book,child.id)
		expect(not used.ok and used.code=="tail_used","claimed branch tail refuses second continuation")
		var attempt:=Draft.new()
		attempt.lanes=free.lanes
		attempt.add_point(free.p)
		attempt.add_point(free.p+free.d*54.0,"line")
		var before_attempt:int=book.data.extra.size()
		var rejected=attempt.bind_end(book,true,free.pick)
		print("duplicate branch claimant ",rejected," extra_before=",before_attempt," extra_after=",book.data.extra.size())
		expect(not rejected.ok and rejected.code=="tail_used" and book.data.extra.size()==before_attempt,
			"no duplicate claimant side effect")
		var kept=book.data.duplicate(true)
		expect(book.undo() and apply(f).has(built.id) and Guard.encode(book).ok,"undo append and release tail")
		expect(book.undo(true) and apply(f).has(built.id) and book.data==kept,"redo reclaims tail")
		same_full(f,built.id,"redo two-branch append")
		var proof=FileAccess.open("user://branch_transaction.json",FileAccess.WRITE)
		proof.store_string(JSON.stringify({"fork_dirty":branch_dirty.keys(),"append_dirty":dirty.keys(),
			"occupied":used,"history":book.past.size(),"saved":Guard.encode(book).ok}," ",true,true))
		proof.close()
	else:
		book.data=before
	expect(failed==0,"branch transaction completed")
	view.free()
	print("branch_tail_transaction passed=",passed," failed=",failed)
	quit(int(failed>0))
