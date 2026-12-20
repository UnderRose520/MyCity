# 互通工坊 P1P　多层路网的局部编辑

2026-12-20，Godot 4.7.2。候选 0.3.9-p1p，独立 Android 调试包 org.interchangestudio.touch.p1p，版本号 20。本轮保留 P1O2 的操作和蓝图格式。

## 玩家操作

选中一条路，点「升降」再应用，单独一条单车道路也能整段移动。画自由道路或曲线时，点完两端，在「线形」或曲线参数中选「整段升降」。只想改变终点时用落点标高。已经吸附的端点保留绑定。多车道路里单独一条车道上下分离尚未开放。

普通路超出建议坡度时可看提示继续调整。已有道路在「检查」中可预览匀坡，核对原线、建议线及最大改高后再决定是否应用。续画可预览自由端建议。保持车道禁行、逆接、接缝、支撑与空间冲突检查。智能匝道另有候选校验。

## 本轮改动

- 修改 view/roads.gd 和 core/ramp_commit_stage.gd。仍按改动道路新旧位置的并集找到邻路。对普通主路和自绘路，按空间格重新检查路缘、灯和桥墩原来用过的遮挡位置。只有结果全部相同才复用邻路。任一点变化、复杂开口、续画接头、分叉、缺少记录或高度版本改变，保守地重建相关道路。受影响的支撑检查集合不缩减。
- 每个空间格只记录索引。坐标保留 Vector3，检测上下界和半径保留 64 位浮点，命中标记用字节保存。事务可借用已完成的只读记录，取消和回滚都恢复原视图。新增缓存不写入蓝图。若调用方局部更新地形或道路，仍须提交完整的改动范围。
- 本轮核对 mesh_locality 交付的 base 46、work 48、证据 64 项哈希并重算对照。原始增量在 .local/parallel/p1e/mesh_locality/qa/product.patch。正式版另做内存压缩和事务断言。测试日志 .local/qa/p1p_mesh/check_packed/ 是测试变量类型推断失败的首轮记录，修正后在 check_packed2 及正式核心套件均通过。

## Windows 带渲染对照

同一台 i7-1165G7、Iris Xe、OpenGL 兼容渲染，1440×900，逻辑视口 800×500。按改前、初次合入、压缩后三个独立进程串行测量。每版各 18 次提交、144 次拾取、144 次吸附、648 步节点拖动。逐次核对移距、检查计数、拾取、植被、车辆及上传块。所有车辆在导航期间都移动，每次提交问题数为零。

| 道路段数 | 采样点 | 活动车 | 同步中位，改前→最终 ms | 最终提交到首帧 ms | 最终拖动帧间隔中位 / P95 ms |
|---|---|---|---|---|---|
| 12 | 1,212 | 24 | 26.05 → 38.88 | 74.35 | 36.04 / 39.47 |
| 48 | 4,848 | 96 | 30.02 → 33.40 | 69.30 | 36.14 / 39.12 |
| 144 | 14,544 | 288 | 40.15 → 50.25 | 85.63 | 37.08 / 40.91 |
| 288 | 29,104 | 576 | 95.45 → 51.15 | 86.15 | 37.26 / 41.01 |
| 432 | 43,786 | 864 | 89.19 → 70.95 | 107.29 | 37.98 / 40.17 |
| 四层 48 | 4,848 | 96 | 650.10 → 97.40 | 132.24 | 35.78 / 37.81 |

密集场景修改一条路，每次仍涉及 30 条，重放 1,211 个检测点，复用 29 条，只重建 1 条。仍上传 3 块、12 个网格。网格阶段中位 614.40 → 62.42 ms。历史 P1O 同步中位 546.26 ms，本次改前为 650.10 ms，有明显波动。初次合入为 94.79 ms，最终压缩版为 97.40 ms。三次样本只说明此次测量。最终同步加绘制及读回中位 135.62 ms，密集区吸附至绘制 P95 为 53.88 ms，24 次里有 6 次超过 50 ms，仍有可感知等待。

独立直道不涉及邻路复用。12、48、144 段的同步耗时本次上升，需继续分离冷启动、系统负载与记录开销。432 段场景结束时静态内存分别为 459.19、484.51、465.84 MiB。压缩后较改前多 6.64 MiB。此值取自 Godot 分配统计。未测设备工作集或热稳定性。原始文件在 .local/qa/p1p_mesh/ 下 before、after、packed 各自的 verified/new.json 和 new.log。比较结果 comparison.json 含导航、拾取、吸附、输入、拖动、提交、内存和长帧计数。

## 正确性与触控

- .local/qa/p1p_height/core.log 共 20 套 11,650 项。mesh_locality_test 的 32 次局部更新、双支、存档与反例逐项比对全量及原版。第三路抬高后 12 次车型车道查询仍报护栏侵入。梁底横梁 4.700223 m 小于要求的 5 m，仍拒绝。三处暂存取消及一次安装回滚均通过。
- .local/qa/p1p_dense/release/ui/logs/dense_mesh.log 单独重放相同的四层手势。第三次提交后、撤销、重做分别比较保存再读回后的道路、完整检查、42 个实际网格、360 项支撑、3,600 条梁底。每次均与全量一致，重做还原蓝图哈希。在独立进程中比对，未计入上述计时。
- .local/qa/p1p_touch/release/ui/logs/ 有网格与 GLB 回读 456 次网格比较、控制器 20 次全量对照 1,001 项、带渲染车流 401 项、场地 14,266 次比较。另有双语和旧蓝图、编辑器、桌面、单条飞跨。飞跨 12 组首案均通过，最低梁底间隙约 5.301 m，各图仅 5/12。
- .local/qa/p1p_touch/release/ 的 touch/render 和 merge_touch/render 各含 12 组中英文公开触控。尺寸为 640×360、780×360、844×390、915×412，以及 821×369 两种安全区。相邻两道双支分流 10,357 项，6 次选点、3 次确认、每组 25 步、无重试，三车型扫掠 216 次。双支汇入 9,961 项，24 次中间道反例均留稿，换外道后 72 次扫掠通过。两组均含撤销重做和跨语言保存重开。双支独立网格读回 277 项，12 个平面样例两支路面重叠面积为 0，外侧 24 处四类边缘误差均为 0。鼻端白线与路肩最大共边误差低于 0.015 mm，护栏端最近顶点距离 0.1551–0.1556 m。原始计算见 .local/qa/p1p_mesh/edge-results.json。局部样例不能证明所有空间和曲面组合安全。
- 同目录 ui/sizes/mobile-report.json 的 36,297 项通过，1,468 次点击，354 张图，最小热区 48×48。抽查中文 640 的匀坡预览及英文 640 的整段升降，低频参数需滚动，动作栏可见。中文 640 分流顶视与英文 821 斜视可见两侧开口、外缘和鼻端。入口在 touch/render/zh_640_0_close_top.png 与 en_821_8_close_oblique.png。
- .local/qa/p1p_ten/release/ 的 draft_lift/render/ten/report.json 有 12 组连续十段和三次普通连接，共 156 次建造。各工具只进一次，分别 44 步和 10 步，无额外菜单、重复设置或重试。phone_steps 329 项、4 张图，模拟续画建议从 34 m 到 17.67 m，峰值从 26.89% 到 10.00%。未把模拟结果计作小米 15 验收。

## 复测

工程根目录 PowerShell 使用新的隔离目录。导出仅在无同名候选时运行。手机调试包及 Windows 启动证据另见 build/P1P/验收补充.md。

```powershell
python -B -X utf8 tools/check_p1l.py
$env:CITY_UI_RUN='mesh_'+(Get-Date -Format 'yyyyMMdd_HHmmss')
python -B -X utf8 -c "import sys;sys.path.insert(0,'tools');import test_mobile_ui as t;t.test('dense_mesh','logs',['--','--mobile']);t.test('network_local','logs',['--headless']);t.test('chunk_mesh','logs',['--headless']);t.test('traffic_local','logs');t.test('site_local','logs',['--headless'])"
python -B -X utf8 -c "import sys;sys.path.insert(0,'tools');import test_mobile_ui as t;t.test('branch_touch','logs');t.test('branch_mesh','logs',['--headless','--',str(t.QA.parent/'touch/render')]);t.test('merge_touch','logs');t.test('mobile','sizes');t.test('fly_touch','logs');t.test('draft_lift','logs/ten',['--','--ten']);t.test('phone_steps','logs')"
python -B -X utf8 -c "import sys,os;sys.path.insert(0,'tools');import bench_p1b as b;b.WORK=b.ROOT/'.local/qa'/os.environ['CITY_UI_RUN']/'perf';b.OUT=b.WORK/'verified';assert not b.WORK.exists();b.STAGE='P1E';b.launch('new',b.Path('E:/Godot/Godot_v4.7.2-stable_win64_console.exe'))"
python -B -X utf8 tools/build_p1l.py --target p1p
```

基准中的 STAGE 只选择隔离渲染桌面。后续仍要完成旋转复制、双端改线、真机匝道操作及两张完整图各 12/12 的验证。

