extends RefCounted
## 网格顶点缓冲：顶点、法向、颜色。三角形按 Godot 约定（正面顺时针）写入。
## 颜色以 sRGB 传入，写入时转为线性（gl_compatibility 下材质的 vertex_color_is_srgb 不可靠）。
## 见 docs/road/03 §3。

var verts := PackedVector3Array()
var normals := PackedVector3Array()
var colors := PackedColorArray()


func clear() -> void:
	verts.clear()
	normals.clear()
	colors.clear()


func is_empty() -> bool:
	return verts.is_empty()


func append(other) -> void:
	verts.append_array(other.verts)
	normals.append_array(other.normals)
	colors.append_array(other.colors)


## 三角形，法向尽量与 facing 同向（自动调整顶点顺序）。
func tri(a: Vector3, b: Vector3, c: Vector3, color: Color, facing := Vector3.UP) -> void:
	var n := (c - a).cross(b - a)
	if n.length_squared() < 1e-14:
		return
	if n.dot(facing) < 0.0:
		var t := b
		b = c
		c = t
		n = -n
	n = n.normalized()
	color = color.srgb_to_linear()
	verts.append(a)
	verts.append(b)
	verts.append(c)
	normals.append(n)
	normals.append(n)
	normals.append(n)
	colors.append(color)
	colors.append(color)
	colors.append(color)


## 四边形 p0-p1-p2-p3（按周边顺序给出即可）。法向按整面计算一次。
func quad(p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, color: Color, facing := Vector3.UP) -> void:
	var n := (p2 - p0).cross(p1 - p3)
	if n.length_squared() < 1e-14:
		tri(p0, p1, p2, color, facing)
		tri(p0, p2, p3, color, facing)
		return
	if n.dot(facing) < 0.0:
		var t := p1
		p1 = p3
		p3 = t
		n = -n
	n = n.normalized()
	color = color.srgb_to_linear()
	verts.append(p0)
	verts.append(p1)
	verts.append(p2)
	verts.append(p0)
	verts.append(p2)
	verts.append(p3)
	for i in 6:
		normals.append(n)
		colors.append(color)


## 竖直墙面：沿折线 top 从 top.y 向下到 bottom（逐点高度），面朝 outward 一侧。
func wall(top: PackedVector3Array, bottom_y: PackedFloat32Array, outward: PackedVector3Array, color: Color) -> void:
	for i in top.size() - 1:
		var a := top[i]
		var b := top[i + 1]
		var a2 := Vector3(a.x, bottom_y[i], a.z)
		var b2 := Vector3(b.x, bottom_y[i + 1], b.z)
		if a.y - a2.y < 0.01 and b.y - b2.y < 0.01:
			continue
		quad(a, b, b2, a2, color, (outward[i] + outward[i + 1]).normalized())


## 立方体（中心、三个半轴向量）。
func box(center: Vector3, ax: Vector3, ay: Vector3, az: Vector3, color: Color) -> void:
	var c := [
		center - ax - ay - az, center + ax - ay - az, center + ax - ay + az, center - ax - ay + az,
		center - ax + ay - az, center + ax + ay - az, center + ax + ay + az, center - ax + ay + az,
	]
	quad(c[4], c[5], c[6], c[7], color, ay)
	quad(c[0], c[1], c[2], c[3], color, -ay)
	quad(c[0], c[1], c[5], c[4], color, -az)
	quad(c[3], c[2], c[6], c[7], color, az)
	quad(c[0], c[3], c[7], c[4], color, -ax)
	quad(c[1], c[2], c[6], c[5], color, ax)


func to_arrays() -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_NORMAL] = normals
	arr[Mesh.ARRAY_COLOR] = colors
	return arr
