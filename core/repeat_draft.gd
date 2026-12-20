extends "res://core/road_draft.gd"
## RoadDraft with a guarded commit. The interactive object is never committed
## directly. RampCommit copies its two anchors to a fresh draft on the trial
## book. _end only serializes station, lane, owner and fallback coordinates.
var interactive := false


func attach_section(section: Dictionary) -> void:
	_start["_section"] = section.duplicate(true)


func commit(book) -> Dictionary:
	if interactive or not _start.has("_section") or not _original.is_empty():
		return {"ok":false,"code":"unchecked"}
	var section: Dictionary = _start._section
	var result := super.commit(book)
	if result.ok and not section.is_empty():
		book.data.edits[result.id] = section.duplicate(true)
	return result
