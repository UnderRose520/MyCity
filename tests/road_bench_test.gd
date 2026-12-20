extends "res://tests/road_check.gd"
## 基准：约 2000 路段的网格路网。测量全量建网格、鼠标移动试算、提交后局部重建、存读档。
## 预算见 docs/road/01“性能预算”。无头运行只测 CPU 时间，不含 GPU 帧耗。

const Network = preload("res://road/core/network.gd")
const NetView = preload("res://road/view/net_view.gd")
const Anchor = preload("res://road/build/anchor.gd")
const Plan = preload("res://road/build/plan.gd")
const Planner = preload("res://road/build/planner.gd")

const N := 32
const SPACING := 64.0


func ms(t0: int) -> float:
	return (Time.get_ticks_usec() - t0) / 1000.0


func _ends(net, segs: PackedInt32Array) -> PackedInt32Array:
	var out := {}
	for sid in segs:
		out[net.segments[sid].a] = true
		out[net.segments[sid].b] = true
	return PackedInt32Array(out.keys())


func _cases() -> void:
	var net := Network.new()
	net.begin("grid")
	var ids := []
	for i in N:
		var row := []
		for j in N:
			row.append(net.add_node(Vector3(i * SPACING, 0, j * SPACING)))
		ids.append(row)
	for i in N:
		for j in N:
			if i + 1 < N:
				net.add_straight(ids[i][j], ids[i + 1][j], &"road_medium" if j % 4 == 0 else &"road_small")
			if j + 1 < N:
				net.add_straight(ids[i][j], ids[i][j + 1], &"road_small")
	net.commit()
	print("grid segments ", net.segments.size(), " nodes ", net.nodes.size())
	check(net.segments.size() >= 1900, "about 2000 segments")

	var view := NetView.new()
	root.add_child(view)
	var t0 := Time.get_ticks_usec()
	view.bind(net)
	var full := ms(t0)
	print("full mesh build ms ", full, " chunks ", view.chunk_count())
	check(view.entity_count() == net.segments.size() + net.nodes.size(), "all entities meshed")

	# 鼠标移动试算：跨过两条网格线的新路，含幽灵网格
	var times := []
	for k in 20:
		var p := Plan.new()
		p.profile = &"road_small"
		var y := 10.0 * SPACING + 32.0 + k * 0.25
		p.start = Anchor.free_at(Vector3(5.0 * SPACING + 20.0, 0, y))
		p.end = Anchor.free_at(Vector3(7.0 * SPACING + 20.0, 0, y))
		var t1 := Time.get_ticks_usec()
		Planner.preview(net, p, func(plan): view.show_ghost(_ends(net, plan.new_segments), plan.new_segments, plan.ok))
		times.append(ms(t1))
	times.sort()
	var median: float = times[times.size() / 2]
	print("preview ms median ", median, " max ", times[-1])

	# 提交后局部重建
	var p2 := Plan.new()
	p2.profile = &"road_small"
	p2.start = Anchor.free_at(Vector3(5.0 * SPACING + 20.0, 0, 9.0 * SPACING + 32.0))
	p2.end = Anchor.free_at(Vector3(7.0 * SPACING + 20.0, 0, 9.0 * SPACING + 32.0))
	var t2 := Time.get_ticks_usec()
	var built := Planner.build(net, p2)
	var commit_ms := ms(t2)
	check(built, "bench road builds " + str(p2.errors))
	print("commit + local rebuild ms ", commit_ms, " view rebuild ms ", view.stats.last_ms, " chunks rebuilt ", view.stats.rebuilt_chunks)

	# 存读档
	var t3 := Time.get_ticks_usec()
	var text := net.to_json()
	var save_ms := ms(t3)
	var other := Network.new()
	var t4 := Time.get_ticks_usec()
	check(other.load_json(text) == "", "bench load")
	var load_ms := ms(t4)
	print("save ms ", save_ms, " load ms ", load_ms, " bytes ", text.length())

	# 预算（01）：超出时失败，便于发现回退。无头 CPU 计时，留 3 倍余量对应慢机。
	check(median <= 12.0, "preview median %.2f ms (budget 4 ms, limit 12)" % median)
	check(view.stats.last_ms <= 48.0, "local rebuild %.2f ms (budget 16 ms, limit 48)" % view.stats.last_ms)
	check(load_ms <= 4500.0, "load %.0f ms (budget 1500 ms, limit 4500)" % load_ms)
	view.queue_free()
