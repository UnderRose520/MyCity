extends SceneTree
## Standalone diagnostic for the unguarded legacy sequence. Memory only.
const Book = preload("res://core/blueprint.gd")
const Draft = preload("res://core/road_draft.gd")


func _initialize() -> void:
	var book := Book.new()
	book.data = Book.fresh("empty")
	var a := {"id":"","lane":0,"t":0.0,"x":0,"y":0,"z":0}
	var b := a.duplicate()
	b.x = 120
	var id := book.add_link({"a":a,"b":b,"lanes":2,"bend":0,"lift":0})
	book.generate()
	var pick := {"id":id,"lane":2,"t":0.5}
	var d := Draft.new()
	d.add_point(book.anchor(pick).p)
	d.bind_end(book,true,pick)
	d.add_point(book.anchor(pick).p + Vector3.RIGHT*50.0,"line")
	var refused := d.commit(book)
	if refused.ok or refused.code!="mouth_run":
		quit(1)
		return
	var child:=preload("res://tests/mouth_archive.gd").restore(book,"fixed")
	if not child.ok:
		quit(1)
		return
	book.generate()
	var initial := book.roads.size()
	# Same transform_group call as the old controller, with no preflight.
	book.checkpoint()
	book.transform_group([id], Vector3(0,0,12), 0.0)
	var candidate := book.data.duplicate(true)
	book.generate()
	var reason: String = book.make_custom(candidate.extra[1]).get("path_error","")
	var text := JSON.stringify(candidate,"  ",true,true)
	var valid := Book.valid(candidate)
	var reopened := Book.new().load_json(text)
	var lost := not book.by_id.has(child.id)
	print("legacy before=",initial," after=",book.roads.size()," specs=",candidate.extra.size(),
			" path_error=",reason," missing=",lost," valid=",valid," reopen=",reopened)
	var ok: bool = initial==2 and lost and valid and reason=="join" and not reopened
	print("guard_repro_test reproduced=",ok," failed=",int(not ok))
	quit(int(not ok))
