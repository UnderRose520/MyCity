extends "res://road/tools/tool.gd"
## 拆除工具：点路段删路段，点节点删节点；按住拖动连续删除，合并为一步撤销。见 docs/road/04 §5。

const Mat = preload("res://road/view/materials.gd")
const Text = preload("res://road/core/text.gd")

var _target := Vector2i(-1, 0)
var _dragging := false
var _removed := 0


func deactivate() -> void:
	if _dragging:
		_finish()
	super.deactivate()


func pointer(origin: Vector3, dir: Vector3, mouse: Vector2, pressed: bool) -> void:
	_target = snapper.pick(origin, dir, mouse)
	if _dragging and pressed and _target.x >= 0:
		_remove(_target)
		_target = snapper.pick(origin, dir, mouse)
	_show()


func _show() -> void:
	view.clear_highlight()
	info = [[Text.t("拆除"), Color("ff6b5e")]] if _target.x >= 0 else []
	if _target.x == 0 and net.nodes.has(_target.y):
		view.show_highlight(PackedInt32Array([_target.y]), net.nodes[_target.y].segments, Mat.HIGHLIGHT_DEL)
	elif _target.x == 1 and net.segments.has(_target.y):
		view.show_highlight(PackedInt32Array(), PackedInt32Array([_target.y]), Mat.HIGHLIGHT_DEL)


func _remove(target: Vector2i) -> void:
	net.begin(Text.t("拆除"))
	if target.x == 0:
		net.remove_node(target.y)
	else:
		net.remove_segment(target.y)
	if net.commit():
		_removed += 1


func press(origin: Vector3, dir: Vector3, mouse: Vector2) -> void:
	_dragging = true
	_removed = 0
	net.begin_group()
	_target = snapper.pick(origin, dir, mouse)
	if _target.x >= 0:
		_remove(_target)
	pointer(origin, dir, mouse, false)


func release(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> void:
	_finish()


func cancel_press() -> void:
	_finish()


func _finish() -> void:
	if _dragging:
		_dragging = false
		net.end_group(Text.t("拆除"))
