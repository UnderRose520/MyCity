extends RefCounted
## Bilingual in-game recreation & reuse guides for built-in interchange templates.
## Practical references for city-builder games (e.g. Cities: Skylines I/II).

static func get_guide(kind: String, params: Dictionary = {}) -> Dictionary:
	var h := float(params.get("height", 9.0))
	var sc := float(params.get("scale", 1.0))
	var ln := int(params.get("lanes", 3))
	match kind:
		"clover":
			return {
				"title_zh": "苜蓿叶立交 · 游戏复用说明",
				"title_en": "Cloverleaf · Game Reuse Guide",
				"tag_zh": "经典对称 · 2 层 · 占地中",
				"tag_en": "Classic · 2 Tiers · Medium Footprint",
				"footprint_zh": "约 %.0f × %.0f m (游戏内约 %.0f × %.0f 格)" % [580 * sc, 580 * sc, 72 * sc, 72 * sc],
				"footprint_en": "~%.0f × %.0f m (~%.0f × %.0f units)" % [580 * sc, 580 * sc, 72 * sc, 72 * sc],
				"levels_zh": "1F 0 m (东西主线)  · 2F %.0f m (南北主线)" % h,
				"levels_en": "1F 0 m (W-E) · 2F %.0f m (N-S)" % h,
				"lanes_zh": "主线双向各 %d 道 · 右转/环道各 1 道 · 建议环道半径 ≈ %.0f m" % [ln, 49 * sc],
				"lanes_en": "%d lanes each way · 1-lane ramps/loops · Loop R ≈ %.0f m" % [ln, 49 * sc],
				"steps_zh": [
					"1. 先铺设两条正交双向高速：一条 0 m, 一条抬升 %.0f m." % h,
					"2. 四个象限各拉一条约 270° 的单向内环 (半径约 %.0f m), 先入后出." % (49 * sc),
					"3. 在四条内环外侧拉平滑单向右转匝道, 形成对称四角." ,
					"4. 出口与入口交织段务必留出 ≥ 40 m 缓冲, 或加集散辅道."
				],
				"steps_en": [
					"1. Lay two crossing highways: one at 0 m, one elevated to %.0f m." % h,
					"2. Add four ~270° one-way loops (R ≈ %.0f m) in each quadrant." % (49 * sc),
					"3. Connect four smooth one-way right-turn ramps outside the loops.",
					"4. Leave ≥ 40 m weaving space between loop exits and entries, or add collector lanes."
				],
				"tips_zh": "最适合中低车流高速枢纽.游戏里车流变大后, 内环入/出交织最易堵车, 建议用节点工具拉长分流口, 或升级为定向式/涡轮式.",
				"tips_en": "Best for light-to-medium traffic. Under heavy load, loop weaving jams first—lengthen slip lanes or upgrade to Stack/Turbine."
			}
		"stack":
			return {
				"title_zh": "定向式四层立交 · 游戏复用说明",
				"title_en": "4-Tier Stack · Game Reuse Guide",
				"tag_zh": "高容量 · 4 层 · 无交织",
				"tag_en": "High Capacity · 4 Tiers · Zero Weaving",
				"footprint_zh": "约 %.0f × %.0f m (游戏内约 %.0f × %.0f 格)" % [960 * sc, 960 * sc, 120 * sc, 120 * sc],
				"footprint_en": "~%.0f × %.0f m (~%.0f × %.0f units)" % [960 * sc, 960 * sc, 120 * sc, 120 * sc],
				"levels_zh": "1F 0 m · 2F %.0f m · 3F %.1f m · 4F %.1f m" % [h, h + 7.2, h + 14.4],
				"levels_en": "1F 0 m · 2F %.0f m · 3F %.1f m · 4F %.1f m" % [h, h + 7.2, h + 14.4],
				"lanes_zh": "主线双向各 %d 道 · 右转/飞跨各 1–2 道 · 全方向高速直达" % ln,
				"lanes_en": "%d lanes each way · 1–2 lane directional flyovers" % ln,
				"steps_zh": [
					"1. 建立东西 0 m、南北 %.0f m 两条十字主干." % h,
					"2. 四角先连大半径右转匝道 (无交叉).",
					"3. 第一组对角左转 (西→北、东→南) 抬升至 %.1f m 飞跨中心." % (h + 7.2),
					"4. 第二组对角左转 (北→东、南→西) 抬升至 %.1f m 跨过第三层." % (h + 14.4)
				],
				"steps_en": [
					"1. Build W-E at 0 m and N-S at %.0f m." % h,
					"2. Add four sweeping outer right-turn ramps.",
					"3. Run the first opposing left-turn pair (W→N, E→S) at %.1f m." % (h + 7.2),
					"4. Run the perpendicular pair (N→E, S→W) over them at %.1f m." % (h + 14.4)
				],
				"tips_zh": "都市天际线主力高速枢纽首选.中心墩柱较密集, 游戏里可开启道路吸附后关闭碰撞微调桥墩位置.",
				"tips_en": "Top choice for heavy city-builder highways. No weaving conflicts; adjust bridge pillars slightly after snapping for cleaner symmetry."
			}
		"turbine":
			return {
				"title_zh": "三层涡轮立交 · 游戏复用说明",
				"title_en": "3-Tier Turbine · Game Reuse Guide",
				"tag_zh": "优雅顺畅 · 3 层 · 省高度",
				"tag_en": "Smooth Sweep · 3 Tiers · Lower Profile",
				"footprint_zh": "约 %.0f × %.0f m (游戏内约 %.0f × %.0f 格)" % [1060 * sc, 1060 * sc, 132 * sc, 132 * sc],
				"footprint_en": "~%.0f × %.0f m (~%.0f × %.0f units)" % [1060 * sc, 1060 * sc, 132 * sc, 132 * sc],
				"levels_zh": "1F 0 m (东西)  · 2F %.0f m (南北)  · 3F %.1f m (风车拱顶)" % [h, h + 7.2],
				"levels_en": "1F 0 m (W-E) · 2F %.0f m (N-S) · 3F %.1f m (blade crown)" % [h, h + 7.2],
				"lanes_zh": "主线双向各 %d 道 · 4 条左转风车臂 (R ≈ 160–180 m)" % ln,
				"lanes_en": "%d lanes each way · 4 sweeping left-turn blades (R ≈ 160–180 m)" % ln,
				"steps_zh": [
					"1. 先铺设 0 m 与 %.0f m 正交十字主线." % h,
					"2. 四角拉大弧度右转匝道, 先完成 8/12 连通.",
					"3. 选「涡轮大弯」画一条 0m→9m 的左转风车臂, 在中心环保持 %.1f m 顶高过桥后晚降." % (h + 7.2),
					"4. 用「×4 补全」旋转复制到其余三个方向, 即得 12/12 对称风车."
				],
				"steps_en": [
					"1. Place crossing mainlines at 0 m and %.0f m." % h,
					"2. Add four sweeping outer right-turn ramps.",
					"3. Draw one ascending turbine blade holding %.1f m across the center ring." % (h + 7.2),
					"4. Rotate-copy ×4 to complete all 12/12 directions symmetrically."
				],
				"tips_zh": "比四层定向式更矮、颜值更高, 转弯速度也快.注意风车臂一定要成对错开升降时机, 避免在中心对角线相撞.",
				"tips_en": "Lower profile and smoother look than a 4-tier stack. Keep opposing blades' climb/drop timing staggered so they clear the ring cleanly."
			}
		"panlong":
			return {
				"title_zh": "盘龙五层立交 · 游戏复用说明",
				"title_en": "Panlong 5-Tier · Game Reuse Guide",
				"tag_zh": "重庆地标 · 5 层 · 双车道飞跨",
				"tag_en": "Landmark · 5 Tiers · 2-Lane Flyovers",
				"footprint_zh": "约 %.0f × %.0f m (游戏内约 %.0f × %.0f 格)" % [1320 * sc, 1320 * sc, 165 * sc, 165 * sc],
				"footprint_en": "~%.0f × %.0f m (~%.0f × %.0f units)" % [1320 * sc, 1320 * sc, 165 * sc, 165 * sc],
				"levels_zh": "1F 0 m · 2F %.0f m · 3F %.1f m · 4F %.1f m · 5F %.1f m" % [h, h + 7.2, h + 14.4, h + 21.6],
				"levels_en": "1F 0 m · 2F %.0f m · 3F %.1f m · 4F %.1f m · 5F %.1f m" % [h, h + 7.2, h + 14.4, h + 21.6],
				"lanes_zh": "主线各 %d 道 · 主力左转飞跨 2 道 · 外环高架 1 道 · 最小高差 7.2 m" % ln,
				"lanes_en": "%d-lane mainlines · 2-lane primary flyovers · 1-lane 5F express arcs" % ln,
				"steps_zh": [
					"1. 预留大块平坦地块或利用山谷高差, 先建 0 m / %.0f m 十字主干." % h,
					"2. 铺设四角基础右转与 3F (%.1f m) 2 车道主力左转飞跨." % (h + 7.2),
					"3. 在垂直方向叠加 4F (%.1f m) 高架飞跨, 避开 3F 桥面." % (h + 14.4),
					"4. 最外侧叠加 5F (%.1f m) 外环定向高架, 完成五层盘旋结构." % (h + 21.6)
				],
				"steps_en": [
					"1. Reserve a large site (or valley) and build 0 m / %.0f m mainlines." % h,
					"2. Add 4 outer right turns and the 3F (%.1f m) 2-lane left-turn flyovers." % (h + 7.2),
					"3. Layer the perpendicular 4F (%.1f m) high flyovers above 3F." % (h + 14.4),
					"4. Top with the outer 5F (%.1f m) express arcs for the signature spiral." % (h + 21.6)
				],
				"tips_zh": "在游戏里非常考验纵坡控制：每升一层 7.2–9 m 建议至少留出 80–100 m 直线/缓弯引坡.可开启「极速建造」并善用 1F–5F 快捷层高.",
				"tips_en": "Grade control is key in-game: give 80–100 m per 7.2–9 m tier climb. Use Fast Build and 1F–5F quick floor chips when customizing."
			}
		"trumpet":
			return {
				"title_zh": "喇叭形 T 型立交 · 游戏复用说明",
				"title_en": "Trumpet T-Interchange · Game Reuse Guide",
				"tag_zh": "三向主力 · 2 层 · 占地小",
				"tag_en": "3-Way Main · 2 Tiers · Compact",
				"footprint_zh": "约 %.0f × %.0f m (游戏内约 %.0f × %.0f 格)" % [660 * sc, 520 * sc, 82 * sc, 65 * sc],
				"footprint_en": "~%.0f × %.0f m (~%.0f × %.0f units)" % [660 * sc, 520 * sc, 82 * sc, 65 * sc],
				"levels_zh": "1F 0 m (东西主线)  · 2F %.0f m (南向支线上跨)" % h,
				"levels_en": "1F 0 m (W-E) · 2F %.0f m (South spur overpass)" % h,
				"lanes_zh": "主线各 %d 道 · 支线单向进出各 1 道 · 环道 R ≈ %.0f m" % [ln, 49 * sc],
				"lanes_en": "%d lanes each way · 1-lane spur entry/exit · Loop R ≈ %.0f m" % [ln, 49 * sc],
				"steps_zh": [
					"1. 铺设东西向主干 (0 m), 在南侧留出垂直支线位置.",
					"2. 南进口分出右转 (→东) 和上跨左转 (→西, 抬升 %.0f m)." % h,
					"3. 主线西→南用平缓右转汇入南出口；东→南用单侧 270° 环道回转.",
					"4. 出口后保留一段并道缓冲带, 防止主线减速."
				],
				"steps_en": [
					"1. Build the W-E highway at 0 m and mark the south spur axis.",
					"2. Split the south entry into a right turn (→E) and overpass left turn (→W, %.0f m)." % h,
					"3. Connect W→S with a gentle right turn and E→S via one 270° loop.",
					"4. Keep a short merge buffer on the outbound spur."
				],
				"tips_zh": "最适合高速出入口、收费站、机场/港口/工业区接入.6/6 全通且零交织冲突, 性价比极高.",
				"tips_en": "Ideal for highway exits, toll gates, airports, and industrial spurs. Full 6/6 access with zero weaving."
			}
		"cross":
			return {
				"title_zh": "双层跨线桥 (空白骨架)  · 游戏复用说明",
				"title_en": "2-Tier Crossing · Game Reuse Guide",
				"tag_zh": "DIY 起点 · 2 层 · 自由拓展",
				"tag_en": "DIY Starter · 2 Tiers · Open-Ended",
				"footprint_zh": "约 %.0f × %.0f m (可随匝道扩展)" % [420 * sc, 420 * sc],
				"footprint_en": "~%.0f × %.0f m (expands with ramps)" % [420 * sc, 420 * sc],
				"levels_zh": "1F 0 m (东西主线)  · 2F %.0f m (南北主线)" % h,
				"levels_en": "1F 0 m (W-E) · 2F %.0f m (N-S)" % h,
				"lanes_zh": "主线双向各 %d 道 · 仅直行 4/12, 待补全转向匝道" % ln,
				"lanes_en": "%d lanes each way · 4/12 straight only, ready for ramps" % ln,
				"steps_zh": [
					"1. 先在最外侧用「连接 → 智能推荐」加 1 条右转, 再点「×4 补全」.",
					"2. 再根据需求选择「环道」 (做苜蓿叶) 、「涡轮」 (做涡轮式) 或「飞跨」 (做定向式).",
					"3. 需要改造成盘龙/立交群时, 切换到「画路 → 主线」用 1F–5F 快捷层高继续叠加."
				],
				"steps_en": [
					"1. Add one outer right turn via Link → Auto, then tap ×4 Fill.",
					"2. Pick Loop (Cloverleaf), Turbine, or Flyover (Stack) for left turns.",
					"3. Use Draw → Mainline with 1F–5F quick chips to stack custom tiers."
				],
				"tips_zh": "从零手搓任意立交的最佳起点.先导出 JSON 保存草稿, 再用「导出 GLB」放进游戏或演示场景对照摆路.",
				"tips_en": "Best base for custom designs. Save JSON for editing and export GLB as a 3D visual reference."
			}
		_:
			return {
				"title_zh": "空白场地 · 游戏复用说明",
				"title_en": "Blank Canvas · Game Reuse Guide",
				"tag_zh": "完全自由 · 支持 1F–5F 多向",
				"tag_en": "Freeform · 1F–5F Multi-Direction",
				"footprint_zh": "无限拓展平面 (建议先确定 1F 与 2F 主轴)",
				"footprint_en": "Open canvas (establish 1F and 2F axes first)",
				"levels_zh": "支持快捷 0 m / 9 m / 18 m / 27 m / 36 m 五档层高",
				"levels_en": "Quick floor chips: 0 m / 9 m / 18 m / 27 m / 36 m",
				"lanes_zh": "主线 1–6 道可调 · 匝道 1–3 道可调",
				"lanes_en": "Mainlines 1–6 lanes · Ramps 1–3 lanes",
				"steps_zh": [
					"1. 点「画路 → 主线」, 拖动画出第一条 0 m 双向高速.",
					"2. 点快捷层高「9m」, 再拖动画出第二条跨线主干.",
					"3. 点「连接 → 匝道」, 选「智能推荐」或「涡轮大弯」连接并「×4 补全」.",
					"4. 需要 1+1 分流时, 选中任意自绘道路后点「末端分叉」."
				],
				"steps_en": [
					"1. Tap Draw → Mainline and drag a 0 m divided highway.",
					"2. Tap the 9m floor chip and drag the crossing highway.",
					"3. Tap Link → Ramp (Auto or Turbine), build one, then ×4 Fill.",
					"4. Select any custom road and tap Fork split for 1+1 Y-splits."
				],
				"tips_zh": "完成设计后建议同时保存 JSON 蓝图 (可继续编辑) 与 GLB 展示模型 (供游戏参考或 Blender 二次加工).",
				"tips_en": "Save both JSON (editable blueprint) and GLB (3D reference for games or Blender)."
			}
