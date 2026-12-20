extends RefCounted
## 工具基类。应用层把统一输入转给当前工具。见 docs/road/04 §1。

var net
var view
var snapper
## 光标信息：每行 [文本, 颜色]
var info: Array = []
## 屏幕叠加标记（世界坐标）：吸附点、导向线、框选矩形，由应用层绘制。
var markers: Array = []
var guides: Array = []
var lane_arcs: Array = []
var lane_dots: Array = []
var marquee := Rect2()


func setup(network, net_view, snap) -> void:
	net = network
	view = net_view
	snapper = snap


func activate() -> void:
	pass


func deactivate() -> void:
	if view:
		view.clear_ghost()
		view.clear_highlight()
	info = []
	markers = []
	guides = []
	lane_arcs.clear()
	lane_dots.clear()
	marquee = Rect2()


## 指针移动（含按住拖动）。
func pointer(_origin: Vector3, _dir: Vector3, _mouse: Vector2, _pressed: bool) -> void:
	pass


func press(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> void:
	pass


func release(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> void:
	pass


## 取消正在进行的按压（触控时第二根手指落下）。
func cancel_press() -> void:
	pass


## 次键：撤一步。返回是否处理。
func secondary(_origin: Vector3, _dir: Vector3, _mouse: Vector2) -> bool:
	return false


func refresh() -> void:
	pass
