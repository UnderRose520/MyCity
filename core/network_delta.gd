extends RefCounted
## The editable specification is mutable. Store private snapshots of the inputs,
## but share immutable results with the pick, traffic, mesh and inspection caches.
const Book = preload("res://core/blueprint.gd")
var _owner
var _kind := ""
var _params := {}
var _edits := {}
var _specs := {}
var _parents := {}
var _base_ids := []
var _committed := {}
var full := true
var revision := 0
var reason := ""

func _binding(spec: Dictionary, resolved: Dictionary) -> Array:
	# Match make_custom's ordered resolution, including forward references
	# in old plans and empty-ID free anchors.
	var ids := []
	for id in [spec.a.id, spec.b.id, spec.get("parallel",""), spec.get("fork","")]:
		if not id.is_empty() and resolved.has(id):
			ids.append(id)
	return ids

func _remember(book) -> void:
	_owner = book
	_kind = book.data.kind
	_params = book.data.params.duplicate()
	_edits = book.data.edits.duplicate(true)
	_committed = book.by_id.duplicate()

func _all(book) -> Dictionary:
	book.generate()
	var dirty := {}
	_specs.clear()
	_parents.clear()
	_base_ids.clear()
	for id in _committed:
		dirty[id] = true
	var resolved := {}
	for r in book.roads:
		dirty[r.id] = true
		if r.role != "custom":
			_base_ids.append(r.id)
			resolved[r.id] = true
	for s in book.data.extra:
		_specs[s.id] = s.duplicate(true)
		_parents[s.id] = _binding(s,resolved)
		if book.by_id.has(s.id):
			resolved[s.id] = true
	_remember(book)
	return dirty

func _append(book, road: Dictionary) -> void:
	book.by_id[road.id] = road
	book.roads.append(road)

func _base(book, dirty: Dictionary) -> void:
	var changed := false
	for id in dirty:
		if not id.begins_with("C"):
			changed = true
			break
	if not changed:
		for id in _base_ids:
			_append(book,_committed[id])
		return
	# Only the small procedural template knows its implicit ramp dependencies.
	# Regenerate this family in isolation, then propagate actual changes.
	book.generate_base()
	for id in _base_ids:
		if not book.by_id.has(id):
			dirty[id] = true
	_base_ids.clear()
	for i in book.roads.size():
		var r: Dictionary = book.roads[i]
		_base_ids.append(r.id)
		if r == _committed.get(r.id,{}):
			book.roads[i] = _committed[r.id]
			book.by_id[r.id] = _committed[r.id]
			dirty.erase(r.id)
		else:
			dirty[r.id] = true

func apply(book, force := false) -> Dictionary:
	revision += 1
	reason = ""
	if force: reason = "forced"
	elif book != _owner: reason = "document"
	elif book.data.kind != _kind: reason = "template"
	elif book.data.params != _params: reason = "parameters"
	full = not reason.is_empty()
	if full:
		return _all(book)
	var dirty := {}
	for id in _edits:
		if not book.data.edits.has(id):
			dirty[id] = true
	for id in book.data.edits:
		if not _edits.has(id) or book.data.edits[id] != _edits[id]:
			dirty[id] = true
	# Rebuild the ordered list of references, not their sample buffers.
	book.roads = []
	book.by_id = {}
	_base(book,dirty)
	var specs := {}
	var parents := {}
	var tails:=Book.Tail.Occupancy.new()
	for s in book.data.extra:
		var id: String = s.id
		var bound := _binding(s,book.by_id)
		parents[id] = bound
		var changed:bool = dirty.has(id) or s != _specs.get(id,{}) or bound != _parents.get(id,[])
		# A late claimant may change the validity of an earlier continuation
		# without touching its own spec or its parent. Retry omitted roads
		# when a conflict disappears, propagating changes to descendants.
		if not changed and s.a.has("tail_v"):
			changed = tails.used(book.data,s.a.id,id) == _committed.has(id)
		if not changed:
			for parent in bound:
				if dirty.has(parent):
					changed = true
					break
		if changed:
			dirty[id] = true
			specs[id] = s.duplicate(true)
			book.add_road(book._make_custom(s,tails))
		else:
			specs[id] = _specs[id]
			if _committed.has(id):
				_append(book,_committed[id])
	for id in _specs:
		if not specs.has(id):
			dirty[id] = true
	_specs = specs
	_parents = parents
	_remember(book)
	return dirty

## No committed road or lookup is modified by a transient slider or node drag.
func preview(book, ids: Array) -> Array:
	var temp := Book.new()
	temp.data = book.data
	var tails:=Book.Tail.Occupancy.new()
	var result := []
	for id in ids:
		if _specs.has(id):
			var road: Dictionary = book._make_custom(_specs[id],tails)
			if book.apply_edit(road):
				result.append(road)
		else:
			if temp.by_id.is_empty():
				temp.generate_base()
			if temp.by_id.has(id):
				result.append(temp.by_id[id])
	return result

## A locale change only touches labels. No render or spatial caches are replaced.
func relabel(book) -> void:
	var temp := Book.new()
	temp.data = book.data
	temp.generate_base()
	for road in temp.roads:
		if book.by_id.has(road.id):
			book.by_id[road.id].name = road.name
	for s in book.data.extra:
		if not book.by_id.has(s.id):
			continue
		var r: Dictionary = book.by_id[s.id]
		var bound: Array = _parents[s.id]
		r.name = Book.custom_label(s,s.get("fork","") in bound,s.get("parallel","") in bound)
