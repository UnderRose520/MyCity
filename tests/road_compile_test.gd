extends "res://tests/road_check.gd"
## 编译检查：加载 road/ 下全部脚本，任何解析或编译错误都会失败。

func _scan(dir: String, out: Array) -> void:
	var d := DirAccess.open(dir)
	if d == null:
		return
	for f in d.get_files():
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))
	for sub in d.get_directories():
		_scan(dir.path_join(sub), out)


func _cases() -> void:
	var files := []
	_scan("res://road", files)
	check(files.size() >= 20, "found road scripts: %d" % files.size())
	for f in files:
		var s = load(f)
		check(s is GDScript and s.can_instantiate(), "compiles: " + f)
