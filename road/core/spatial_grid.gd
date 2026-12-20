extends RefCounted
## 均匀网格空间索引（水平面）。见 docs/road/01“性能”、06 §6。
## 每个条目按其包围盒登记到覆盖的所有格子。

var cell := 32.0
var _cells: Dictionary = {}   # Vector2i -> PackedInt32Array
var _boxes: Dictionary = {}   # id -> Rect2


func _init(cell_size := 32.0) -> void:
	cell = cell_size


func clear() -> void:
	_cells.clear()
	_boxes.clear()


func _range(r: Rect2) -> Rect2i:
	var lo := Vector2i(floori(r.position.x / cell), floori(r.position.y / cell))
	var hi := Vector2i(floori(r.end.x / cell), floori(r.end.y / cell))
	return Rect2i(lo, hi - lo)


func has(id: int) -> bool:
	return _boxes.has(id)


func insert(id: int, box: Rect2) -> void:
	if _boxes.has(id):
		remove(id)
	_boxes[id] = box
	var r := _range(box)
	for x in range(r.position.x, r.end.x + 1):
		for y in range(r.position.y, r.end.y + 1):
			var k := Vector2i(x, y)
			var list: PackedInt32Array = _cells.get(k, PackedInt32Array())
			list.append(id)
			_cells[k] = list


func remove(id: int) -> void:
	if not _boxes.has(id):
		return
	var r := _range(_boxes[id])
	_boxes.erase(id)
	for x in range(r.position.x, r.end.x + 1):
		for y in range(r.position.y, r.end.y + 1):
			var k := Vector2i(x, y)
			if not _cells.has(k):
				continue
			var list: PackedInt32Array = _cells[k]
			var i := list.find(id)
			if i >= 0:
				list.remove_at(i)
			if list.is_empty():
				_cells.erase(k)
			else:
				_cells[k] = list


## 包围盒与 box 相交的条目 id（去重）。
func query(box: Rect2) -> PackedInt32Array:
	var out := PackedInt32Array()
	var seen := {}
	var r := _range(box)
	for x in range(r.position.x, r.end.x + 1):
		for y in range(r.position.y, r.end.y + 1):
			var list = _cells.get(Vector2i(x, y))
			if list == null:
				continue
			for id in list:
				if not seen.has(id) and (_boxes[id] as Rect2).grow(0.001).intersects(box):
					seen[id] = true
					out.append(id)
	return out


func query_point(p: Vector2, radius: float) -> PackedInt32Array:
	return query(Rect2(p - Vector2(radius, radius), Vector2(radius, radius) * 2.0))
