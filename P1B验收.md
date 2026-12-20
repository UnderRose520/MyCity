# 互通工坊 0.3.2 · P1B 验收

2026-12-17 · Godot 4.7.2 标准版 · 仅覆盖路网、车流和局部编辑。

[Windows x64](build/InterchangeStudio-0.3.2.exe) · [Android ARM64](build/InterchangeStudio-0.3.2.apk) · [源码](build/InterchangeStudio-0.3.2-source.zip) · [操作说明](README.md) · [校验值](build/P1B/sha256.txt)

## 小米 15 已装机

独立调试包 `org.interchangestudio.touch.p1b`，版本 0.3.2-p1b，代码 3。小米 15（24129PN74C，Adreno 830，2670×1200）第一次安装被系统取消，收到用户再次授权后成功安装。[安装哈希](build/P1B/phone/retry.log) 与本地 APK 一致，已核对前台进程。保留旧包，未清数据或改变系统安全设置。APK 通过 v2/v3 签名及 16 KiB 对齐校验。Windows 发行版完成 [60 帧启动](build/P1B/windows/release.log)，退出码 0。

从工坊进入设置再点「分级性能测试」，每轮 3 次点击。内置基准三轮都恢复原蓝图，每轮每档都验证 24 次选路、36 步节点拖动、提交后位移、车辆数量与实例数相等。下表取各轮相应指标的中位数，单位毫秒。历史数取自 [0.3.0 同机记录](build/P1/performance/xiaomi15.json)，0.3.1 未在该手机安装。

| 段 / 点 / 活动车 | 路段提交到下一帧 旧→新 | 节点提交到下一帧 旧→新 | 节点同步 | 选路 CPU P50 | 节点拖动帧 P95 | 平移 / 缩放帧 P95 | 静态内存 MiB |
|---|---|---|---|---|---|---|---|
| 12 / 1,212 / 24 | 202.96 → 30.77 | 212.65 → 38.43 | 32.88 | 9.88 | 17.22 | 17.73 / 17.91 | 92.93 |
| 48 / 4,848 / 96 | 788.63 → 32.03 | 796.27 → 36.21 | 31.43 | 9.36 | 17.31 | 17.51 / 17.66 | 119.51 |
| 144 / 14,544 / 288 | 2292.39 → 43.48 | 2308.84 → 43.92 | 37.05 | 8.70 | 17.52 | 17.31 / 17.40 | 189.50 |

[第一轮](build/P1B/phone/run1.json) · [第二轮](build/P1B/phone/run2.json) · [第三轮](build/P1B/phone/run3.json) · [操作、温度与帧耗](build/P1B/phone/device.log)

144 段节点提交分别为 50.00、43.92、41.69 ms，首次生成 CPU 中位 956.01 ms。真机采用应用内编辑函数到下一次 process_frame，PC 下表另测实际按钮事件到绘制及读回。两者都不等于手指接触屏幕到画面发光的总延迟。

- [反向横屏](build/P1B/phone/restored.png) 和 [正向横屏](build/P1B/phone/flip.png) 的逻辑安全区分别从 x=8 和 x=52 开始，宽 761、高 357，y=3。视图 → 切换横屏方向共 2 次点击。各 120 帧的中位数为 16.68 / 16.56 ms，P95 为 18.46 / 18.50 ms。首次启动窗口另有 2,743 ms 单次长间隔，包含启动及前后台变化，保留原值，无法确定具体原因。
- [点交叉口](build/P1B/phone/selected.png) → [分层 6](build/P1B/phone/layers.png) → [选 0 m 主线](build/P1B/phone/layer_ground.png) → [并行参数](build/P1B/phone/parallel.png) → 取消，共 5 次点击。高架为 9 m，选中点随抽屉避让。抽查未见主要控件被切口或选中标签覆盖。自动横屏入口需滚动一次，已[恢复自动横屏](build/P1B/phone/auto.png)。没有提交并行或写入手机蓝图。
- 同一应用进程的首末记录相距约 40 分钟，包含前后台切换、浏览和三轮短测。电池温度间歇读数 40.2、36.9、35.9、35.9、34.5、36.3 °C，采样时系统热状态均为 0。未控制室温、散热或前台负载，无法证明持续满载不降频。未在手机上跑 288 / 432、四层密集档或物理输入延迟测试。真机截图是中文，双语、键盘占位和全流程回放另见模拟记录。

## Windows 同机对照

[分项报告](build/P1B/bench/实测.md) · [300 组分位数与卡顿计数](build/P1B/bench/metrics.csv) · [旧版原始数据](build/P1B/bench/old.json) · [新版原始数据](build/P1B/bench/new.json)

对照工程来自原 0.3.1 源码包。i7-1165G7、Iris Xe，OpenGL 兼容模式，1440×900 图形窗口，逻辑 800×500，60 FPS 上限。统一脚本各跑 6 档，每档 3 次提交。时钟从注入「应用」事件开始，首帧到 frame_post_draw，完成上界再计一次同步纹理读回。单位毫秒。

| 场景 | 真实活动车 | 提交同步中位 旧→新 | 首帧中位 旧→新 | 完成上界中位 旧→新 | 道路块更新 |
|---|---|---|---|---|---|
| 12 | 24 | 171.26 → 28.77 | 207.44 → 61.71 | 212.74 → 65.83 | 3 / 5 |
| 48 | 96 | 493.55 → 33.02 | 527.31 → 67.99 | 530.95 → 72.19 | 3 / 25 |
| 144 | 288 | 1659.39 → 26.08 | 1696.36 → 58.81 | 1699.74 → 62.10 | 3 / 65 |
| 288 | 576 | 3539.41 → 30.41 | 3584.26 → 65.00 | 3589.62 → 69.33 | 3 / 125 |
| 432 | 864 | 4608.32 → 29.73 | 4659.24 → 66.22 | 4664.23 → 69.88 | 3 / 185 |
| 四层 48 | 96 | 898.09 → 310.71 | 939.77 → 344.72 | 944.18 → 348.53 | 3 / 11 |

**剩余瓶颈**　四层密集样例的一条路变动会触发 30 条相邻道路的几何重算，26 条参与局部检查。432 段静态内存末值从 103.4 升至 418.0 MiB，累计峰值从 481.7 降至 427.9 MiB。常驻网格缓存增加内存占用。144 段远景平移 P95 首轮 35.63 → 294.19 ms，出现明显长帧。[追加新版完整回放](build/P1B/bench/repeat/new.json) 的该项为 35.72 ms，首帧提交中位 57.68 ms。速度波动大，两次结果都保留。额外重跑中途有拖动或导航中断，未通过动作计数的整轮作废，未用局部样本补齐。正式对照完整通过，两版使用同一脚本。

## 实现与边界

- [控制器](main.gd) 按 [道路规格与依赖](core/network_delta.gd) 识别变动，保留未变化的道路对象，跟踪前后端点、并行和分流关系。主线编辑重新求解有限模板族，再传播实际差异。滑块任务按版本号丢弃过期预览。提交各阶段同步完成，last_update 保存耗时和工作量。
- [拾取](core/pick_index.gd) 由道路 ID 反查 48 m 单元，在命中范围内按原顺序精算采样段。小网、特殊投影及超大范围保守退回逐段拾取。[网格](view/roads.gd) 按 256 × 96 m 分块，按变更前后占用检查邻接桥墩与护栏，比较后只上传有变化的材质批次。GLB 仍可导出。
- [植被](view/site.gd) 使用定种子和占用计数，树木位置与 0.3.1 有变化。[高度缓存](core/terrain_cache.gd) 采用 144 m 分块，支持精确坐标查询、跨界失效及桥墩和林地更新。默认高程 0，地面视觉仍是平面，不含地形编辑。
- [检查器](core/inspect.gd) 清除涉及旧几何的碰撞记录，保留未受影响的接触点。完整连接、转向和报告仍全局汇总。蓝图历史、规格差分及部分模块仍遍历道路元数据。显式全景仍扫描所有点。新文档、导入、整体参数及模板变化或调用 rebuild(false,true) 执行全量重建。自动比选与自动连接候选继续做全量分析。
- [车流](view/cars.gd) 保留未改车辆、行程及实例槽位。近景逐帧，远景每两帧、屏外最多六帧错开昂贵运算，累积模拟时间。变更车道后实际数量依通行条件和线路长度计算。模型实例数改变时需重写该车型批次。示意交通不能用于真实通行能力评估。

## 回归与复测

[主控 20 状态 / 1,001 项](build/P1B/tests/network_local.log) · [网格 456 次](build/P1B/tests/chunk_mesh.log) · [报告 107 次](build/P1B/tests/inspect_local.log) · [拾取 333 次](build/P1B/tests/pick_index.log) · [植被 14,266 次](build/P1B/tests/site_local.log) · [图形车流 401 项](build/P1B/tests/traffic_local_test-render.log)。覆盖旧冲突移除与新冲突出现、删除、撤销重做、并行、分流、切割、旧预览取消、高程失效和全量回退。180 组模板检查中 43 组有纵坡提示，均保留。检查基于采样，无工程安全保证。

手机模拟覆盖 640×360、780×360、844×390、915×412 双语和 821×369 双向安全区。19,187 项通过，最小按钮 49×49 逻辑单位。浏览态可操作地图占比 92.0% 至 95.3%。[780 次点击及页面记录](build/P1B/ui/sizes/mobile-report.json) · [中文并行](build/P1B/ui/sizes/zh_640_parallel.png) · [英文六车道](build/P1B/ui/sizes/en_640_lanes.png) · [键盘](build/P1B/ui/sizes/zh_780_keyboard.png) · [双语旧蓝图 644 项](build/P1B/ui/locale/plan_locale.log)。桌面双语 2,820 项、编辑 33 项、流程 34 项通过。[桌面中文](build/P1B/ui/desktop/zh_layout.png) · [桌面英文](build/P1B/ui/desktop/en_pair.png)。首次桌面编辑回放出现 7 项失败，注入额外 D 键可复现，首次来源未确定。已隔离该窗口外部输入并增加画笔参数断言，保留所有回放操作。

使用独立 APPDATA 和 LOCALAPPDATA，按 README 的 Godot 路径运行。对照前把 0.3.1 源码包解压到空的 `.local/qa/p1b/old`，先对两份工程各执行一次 --headless --import。性能脚本仅向旧副本复制相同测试驱动。运行时勿切焦点，复测请保留原始证据副本。

```powershell
$env:APPDATA = Join-Path (Get-Location) ".local/qa/p1b/manual"
$env:LOCALAPPDATA = Join-Path (Get-Location) ".local/qa/p1b/manual-local"
$godot = "E:\Godot\Godot_v4.7.2-stable_win64_console.exe"
foreach ($name in 'network_local','inspect_local','pick_index','chunk_mesh','site_local','traffic_local') {
    & $godot --headless --path . --script "res://tests/${name}_test.gd"
}
python -X utf8 tools/test_mobile_ui.py
python -X utf8 tools/bench_p1b.py both
```
