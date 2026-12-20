extends SceneTree
## 新道路引擎无头测试基类。子类实现 _run()，用 check() 断言。
## 输出“<name> checks N failures M”，失败时退出码 1。见 docs/road/06 §9。

var cases := 0
var failed := 0


func check(ok: bool, description: String) -> void:
	cases += 1
	if not ok:
		failed += 1
		push_error("FAIL: " + description)


func near(a: float, b: float, tol := 1e-3) -> bool:
	return absf(a - b) <= tol


func vnear(a: Vector3, b: Vector3, tol := 1e-3) -> bool:
	return a.distance_to(b) <= tol


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	await _cases()
	print("%s checks %d failures %d" % [_name(), cases, failed])
	quit(1 if failed else 0)


func _name() -> String:
	return get_script().resource_path.get_file().get_basename()


func _cases() -> void:
	pass
