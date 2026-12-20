extends RefCounted
## Test input only. Load a real serialized document, never synthesize a commit.
const Book=preload("res://core/blueprint.gd")
const Draft=preload("res://core/road_draft.gd")
const Guard=preload("res://core/road_guard.gd")
const PATH="res://tests/mouth_history/"

static func restore(book, key:String) -> Dictionary:
	var path:=PATH+key+".json"
	var disk:=FileAccess.get_file_as_string(path)
	var prior:Dictionary=book.data.duplicate(true)
	var n:int=book.past.size()
	var bad:={"ok":false,"code":"archive","id":"","points":PackedVector3Array()}
	if not book.load_json(disk):return bad
	book.generate()
	var id:String=book.data.extra[-1].id
	var editor:=Draft.new()
	if not editor.reopen(book,id).ok:return bad
	var p:=editor.preview(book)
	if not p.ok or p.points!=book.by_id[id].points or p.spec.has("mouth_v"):return bad
	if book.past.size()!=n+1 or book.past[-1]!=prior or not book.future.is_empty():return bad
	var saved:=Guard.encode(book)
	if not saved.ok:return bad
	var check:=Book.new()
	if not check.load_json(saved.text):return bad
	check.generate()
	if check.roads!=book.roads:return bad
	print("HISTORY load ",key," ",disk.sha256_text()," ",id)
	return {"ok":true,"code":"","id":id,"points":book.by_id[id].points}

static func start_allowed() -> bool:
	return OS.get_user_data_dir().replace("\\","/").contains("/.local/qa/")

static func out_file(key:String) -> String:
	return "user://"+key.get_file()
