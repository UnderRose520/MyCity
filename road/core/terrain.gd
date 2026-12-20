extends RefCounted
## 地面高度。阶段 1 为平地 y = 0；后续接入高度图时只改这里。

static func height(_x: float, _z: float) -> float:
	return 0.0


static func height_at(p: Vector3) -> float:
	return height(p.x, p.z)
