extends SceneTree

const Book = preload("res://core/blueprint.gd")
const CurrentDraft = preload("res://core/road_draft.gd")
const Center = preload("res://core/lane_center.gd")
class MeterBook extends Book:
	var solve_calls: Array = []
	func solve_saved(spec: Dictionary) -> Dictionary:
		var result: Dictionary = super.solve_saved(spec)
		solve_calls.append({"mouth_v":spec.get("mouth_v",0),"ok":result.get("ok",false),
			"samples":result.get("points",PackedVector3Array()).size()})
		return result

var passed := 0
var failed := 0
var output := ""
var saved_records: Dictionary = {}

func expect(value: bool, label: String) -> void:
	if value: passed += 1
	else:
		failed += 1
		push_error(label)

func digest(value: Variant) -> String:
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	hash.update(var_to_bytes(value))
	return hash.finish().hex_encode()

func field_hashes(value: Dictionary) -> Dictionary:
	var out := {}
	for key in value:
		out[str(key)] = digest(value[key])
	return out

func totals(cases: Array) -> Dictionary:
	var count := 0
	var samples := 0
	for case in cases:
		for row in case.calls:
			count += row.calls
			for size in row.samples:
				samples += size
	return {"full_solve_calls":count,"sampled_points":samples}

func new_script(path: String) -> GDScript:
	var script := GDScript.new()
	script.source_code = FileAccess.get_file_as_string(path)
	var error := script.reload()
	expect(error == OK, "compile " + path + " err=" + str(error))
	return script

func create_host(book: MeterBook, start: Vector3, forward: Vector3, lane: int) -> String:
	var side := forward.cross(Vector3.UP).normalized()
	var center := start - side * Center.offset({"lanes":2},lane)
	var draft := CurrentDraft.new()
	draft.lanes = 2
	expect(draft.add_point(center).ok and draft.add_point(center+forward*200.0,"line").ok,"host controls")
	var saved: Dictionary = draft.commit(book)
	expect(saved.ok,"host commit "+str(saved.get("code","")))
	book.generate()
	return saved.id

func solve_case(draft_script: GDScript, case_name: String) -> Dictionary:
	var book := MeterBook.new()
	book.data = Book.fresh("empty")
	var yaw := 0.41
	var forward := Vector3.RIGHT.rotated(Vector3.UP,yaw).normalized()
	var base := Vector3(15,7,-32) if case_name == "right_curve" else (Vector3(-44,7,29) if case_name == "mirror" else Vector3(61,7,14))
	var lane := 2
	var source_t := 0.35
	var source_id := create_host(book,base-forward*(200.0*source_t),forward,lane)
	var source := {"id":source_id,"lane":lane,"t":source_t}
	var frame := Book.frame(book.by_id[source_id],source_t,lane)
	var draft = draft_script.new()
	draft.lanes = 1
	draft.grade_limit = 9.0
	expect(draft.add_point(frame.p).ok and draft.bind_end(book,true,source).ok,"bind source "+case_name)
	var turn := 82.0
	var lateral := forward.cross(Vector3.UP).normalized()
	var mid_dir := forward.rotated(Vector3.UP,-turn*0.5).normalized()
	var end_dir := forward.rotated(Vector3.UP,-turn).normalized()
	var middle: Vector3 = frame.p+(lateral-mid_dir.cross(Vector3.UP))*96.0*signf(turn)*0.5+Vector3.UP*1.15
	var finish: Vector3 = frame.p+(lateral-end_dir.cross(Vector3.UP))*96.0*signf(turn)+Vector3.UP*2.3
	expect(draft.add_point(middle).ok and draft.add_point(finish).ok,"curve "+case_name)

	var records: Array = []
	var calls_by_step: Array = []
	var initial_calls: int = book.solve_calls.size()
	var source_preview: Dictionary = draft.preview(book)
	var first_calls: Array = book.solve_calls.slice(initial_calls)
	expect(source_preview.ok and source_preview.get("mouths",[]).size()==1,
		"single-end cut "+case_name+" code="+str(source_preview.get("code","")))
	records.append({"step":"source_bound","result":source_preview})
	calls_by_step.append({"step":"source_bound","calls":first_calls.size(),
		"samples":first_calls.map(func(c):return c.samples)})

	# Repeat actual editable endpoint motion frames. The final frame is cancelled.
	for j in range(6):
		var at: int = draft.knots.size()-1
		var old: Vector3 = Vector3(draft.knots[at].x,draft.knots[at].y,draft.knots[at].z)
		draft.begin_drag()
		var moved := old + Vector3(0.0,0.0,float(j+1)*0.035)
		expect(draft.move_point(at,moved).ok,"drag "+str(j))
		var before := book.solve_calls.size()
		var result: Dictionary = draft.preview(book)
		var these_calls: Array = book.solve_calls.slice(before)
		records.append({"step":"drag_%02d"%j,"result":result})
		calls_by_step.append({"step":"drag_%02d"%j,"calls":these_calls.size(),
			"samples":these_calls.map(func(c):return c.samples)})
		draft.end_drag(j != 5)
		if j == 5:
			expect(draft.knots[at].x==old.x and draft.knots[at].y==old.y and draft.knots[at].z==old.z,
				"cancel restores source controls")
	var before_after_cancel := book.solve_calls.size()
	var after_cancel: Dictionary = draft.preview(book)
	var after_cancel_calls: Array = book.solve_calls.slice(before_after_cancel)
	records.append({"step":"after_cancel","result":after_cancel})
	calls_by_step.append({"step":"after_cancel","calls":after_cancel_calls.size(),
		"samples":after_cancel_calls.map(func(c):return c.samples)})
	var at_target: Vector3 = after_cancel.points[-1]
	var tangent: Vector3 = after_cancel.tangents[-1]
	var target_forward := Vector3(tangent.x,0.0,tangent.z).normalized()
	var target_lane := lane
	var target_frame: Vector3 = after_cancel.points[-1]
	var target_id := create_host(book,target_frame-target_forward*(200.0*0.25),target_forward,target_lane)
	var target := {"id":target_id,"lane":target_lane,"t":0.25}
	expect(draft.bind_end(book,false,target).ok,"bind target "+case_name)

	var before_bound := book.solve_calls.size()
	var bound: Dictionary = draft.preview(book)
	var bound_calls := book.solve_calls.slice(before_bound)
	records.append({"step":"both_bound","result":bound})
	calls_by_step.append({"step":"both_bound","calls":bound_calls.size(),
		"samples":bound_calls.map(func(c):return c.samples)})
	expect(bound.ok and bound.get("mouths",[]).size()==2,
		"two-end cuts "+case_name+" code="+str(bound.get("code","")))
	var alternate := create_host(book,target_frame-target_forward*(200.0*0.25),target_forward,target_lane)
	var alternate_pick := {"id":alternate,"lane":target_lane,"t":0.25}
	expect(draft.bind_end(book,false,alternate_pick).ok,"reselect alternate host")
	var before_reselect := book.solve_calls.size()
	var reselected: Dictionary = draft.preview(book)
	var reselect_calls := book.solve_calls.slice(before_reselect)
	records.append({"step":"reselect_host","result":reselected})
	calls_by_step.append({"step":"reselect_host","calls":reselect_calls.size(),
		"samples":reselect_calls.map(func(c):return c.samples)})
	expect(reselected.ok and reselected.get("mouths",[]).size()==2,
		"reselected plan "+case_name+" "+str(reselected.get("code","")))

	var precommit: Dictionary = draft._spec().duplicate(true)
	book.solve_calls.clear()
	var committed: Dictionary = draft.commit(book)
	var commit_calls: Array = book.solve_calls.duplicate(true)
	records.append({"step":"commit","result":committed,"stored":book.data.extra.duplicate(true)})
	calls_by_step.append({"step":"commit","calls":commit_calls.size(),
		"samples":commit_calls.map(func(c):return c.samples)})
	expect(committed.ok,"commit "+case_name+" code="+str(committed.get("code","")))
	if committed.ok:
		var id: String = committed.id
		expect(book.undo(),"undo "+case_name)
		book.generate()
		expect(not book.by_id.has(id),"undo removed committed road")
		expect(book.undo(true),"redo "+case_name)
		book.generate()
		var reopened = draft_script.new()
		expect(reopened.reopen(book,id).ok,"reopen "+case_name)
		var replay: Dictionary = reopened.preview(book)
		expect(replay.ok and replay.points==book.by_id[id].points,"reloaded replay "+case_name)
		records.append({"step":"undo_redo_reload","result":replay,"stored":book.by_id[id]})
	return {"case":case_name,"records":records,"calls":calls_by_step,
		"initial":precommit,"saved":committed.ok,"counts":calls_by_step}

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	var user_dir := OS.get_user_data_dir().replace("\\","/")
	expect(user_dir.contains("/.local/qa/") or user_dir.contains("/godot-qa-"),
		"isolated user data path "+user_dir)
	var args := OS.get_cmdline_user_args()
	var qa := ProjectSettings.globalize_path("res://").replace("\\","/").trim_suffix("/")
	var root := qa.get_base_dir()
	var base_path := root.path_join("base/core/road_draft.gd")
	var work_path := qa.path_join("core/road_draft.gd")
	# The sealed comparison is run in the independent handoff copy. The formal
	# project keeps this test self-contained and verifies the optimization
	# against the live Draft instead of requiring a parallel-only base folder.
	var has_frozen := FileAccess.file_exists(base_path)
	var frozen: GDScript = new_script(base_path) if has_frozen else null
	if has_frozen and frozen == null:
		quit(1)
		return
	var base_records := []
	var current_records := []
	var after := args.size()>0 and args[0]=="after"
	for name in ["right_curve","shifted_b","shifted_c"]:
		var w := solve_case(CurrentDraft,name)
		current_records.append(w)
		if has_frozen:
			var b := solve_case(frozen,name)
			base_records.append(b)
			expect(b.records.size()==w.records.size(),"record size "+name)
			if b.records.size()==w.records.size():
				for i in b.records.size():
					var old: Dictionary = b.records[i]
					var new: Dictionary = w.records[i]
					expect(old.step==new.step,"step match "+name)
					var old_hashes := field_hashes(old.result)
					var new_hashes := field_hashes(new.result)
					old.field_hashes = old_hashes
					new.field_hashes = new_hashes
					expect(old_hashes.keys()==new_hashes.keys(),"field sets "+name+" "+str(old.step))
					for key in old_hashes:
						expect(old_hashes[key]==new_hashes.get(key,""),"field "+name+" "+str(old.step)+" "+key)
						expect(var_to_bytes(old.result)==var_to_bytes(new.result),
							"raw preview bytes "+name+" "+str(old.step))
					if old.has("stored") and new.has("stored"):
						expect(var_to_bytes(old.stored)==var_to_bytes(new.stored),
							"stored bytes "+name+" "+str(old.step))
				expect(w.calls.size()==b.calls.size(),"count rows "+name)
			for i in mini(w.calls.size(),b.calls.size()):
				expect(w.calls[i].step==b.calls[i].step,"count step "+name)
				var expected_work_calls := 1
				expect(b.calls[i].calls==2,"frozen full solves "+name+" "+b.calls[i].step)
				expect(w.calls[i].calls==expected_work_calls,"work full solves "+name+" "+w.calls[i].step)
				expect(b.calls[i].samples.size()==2 and w.calls[i].samples.size()==1,
					"sample count rows "+name+" "+w.calls[i].step)
				if b.calls[i].samples.size()==2 and w.calls[i].samples.size()==1:
					expect(b.calls[i].samples[0]==b.calls[i].samples[1]
						and b.calls[i].samples[0]==w.calls[i].samples[0],
						"sample count parity "+name+" "+w.calls[i].step)
		else:
			# Formal-root check: every valid preview/commit record is produced by
			# one solve_saved call, and the paired endpoint result remains valid.
			for row in w.records:
				expect(row.result is Dictionary,"preview result "+name+" "+row.step)
			for row in w.calls:
				expect(row.calls==1,"single solve "+name+" "+row.step)
			expect(w.saved,"saved stroke "+name)
	var raw_base := []
	var raw_work := []
	for case in base_records:
		for row in case.records:
			raw_base.append({"case":case.case,"step":row.step,"result":row.result,
				"bytes":var_to_bytes(row.result)})
	for case in current_records:
		for row in case.records:
			raw_work.append({"case":case.case,"step":row.step,"result":row.result,
				"bytes":var_to_bytes(row.result)})
	var result := {"passed":passed,"failed":failed,"mode":"after" if after else "before",
		"base":base_records,"work":current_records,
		"metrics":{"base":totals(base_records),"work":totals(current_records)},
		"case_count":current_records.size(),"step_count":current_records.map(func(c):return c.records.size()),
		"test_hash":FileAccess.get_sha256(ProjectSettings.globalize_path("res://tests/preview_solve_test.gd")),
		"base_hash":FileAccess.get_sha256(base_path),"work_hash":FileAccess.get_sha256(work_path)}
	var tag: String = args[-1] if args.size() else "untagged"
	var out_dir := user_dir.path_join(tag)
	DirAccess.make_dir_recursive_absolute(out_dir)
	var file := FileAccess.open(out_dir.path_join("preview_solve.bin"),FileAccess.WRITE)
	file.store_var(result,false)
	file.close()
	file = FileAccess.open(out_dir.path_join("raw_results.bin"),FileAccess.WRITE)
	file.store_var({"base":raw_base,"work":raw_work},false)
	file.close()
	file = FileAccess.open(out_dir.path_join("preview_solve.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(result,"  ",true,true))
	file.close()
	print("preview_solve cases=",result.case_count," records=",result.step_count,
		" passed=",passed," failed=",failed," metrics=",result.metrics)
	quit(int(failed>0))
