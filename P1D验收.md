# 互通工坊 0.3.4 · 手机曲线验收

2026-12-17　Godot 4.7.2 标准版。验收范围为从空白画单条 270° 环道、接入既有车道、保存和改线。**小米 15 已安装并复验 0.3.4-p1d.1，versionCode 6**。整座苜蓿叶与涡轮的手工建造留待后续。

[Windows 单文件](build/InterchangeStudio-0.3.4.exe) · [Android ARM64 测试包](build/InterchangeStudio-0.3.4.apk) · [源码](build/InterchangeStudio-0.3.4-source.zip) · [实机与模拟图册](build/P1D/index.html) · [SHA-256](build/P1D/sha256.txt) · [操作说明](README.md)

## 在小米 15 上做了什么

仅在授权设备 24129PN74C 上通过无线 ADB 发送单指点击、滑动和键盘点击。2670 × 1200、520 dpi，逻辑视口 821 × 369，Adreno 830。应用包名 `org.interchangestudio.touch.p1d`。两次从菜单选空白再画道路。没有调用建造接口、导入夹具或加载预制路网。操作经过应用的触控与保存流程。旧版和新版保存结果只读取本次测试文件做离线比较。

| 阶段 | 触控 | 复验画面 |
|---|---:|---|
| 工坊 → 方案 → 空白，确认，视图 → 俯视 | 6 | [空白](build/P1D/phone/r6_blank.png) |
| 从左向右画直线，参数设两车道，建造并返回 | 9 | [线形](build/P1D/phone/r6_line_options.png) |
| 偏左下方起步，单道抬到 9 米，向上接第二点并建造 | 10 | [升高](build/P1D/phone/r6_lift_curve.png) · [两条宿主](build/P1D/phone/r6_two_roads.png) |
| 选圆弧，吸附 C1 第 2 道，右转 270° | 5 | [圆弧](build/P1D/phone/r6_arc.png) |
| 调半径 58 米，弧尾升到 9 米，沿切线延长 35 米，点 C2 第 1 道 | 4 | [接道预览](build/P1D/phone/r6_join.png) |
| 建造 | 1 | [建成](build/P1D/phone/r6_built.png) |

两轮各 **32 次点击、3 次滑动**。修正版第一笔触控到建造点击约 185 秒，含无线往返、截图、画面核对和等待，无法据此估计真人耗时。保存弹窗在建造后出现，打开这一动作没有记入修正版自动触控日志。核对新文件名后确认，重开，点弧线改线，保持草稿切英文，输入半径 50 米，反向横屏核对参数，撤销重做。两向截图中主操作可见，数字键盘展开时输入、取消、确认在上方，地图暂时大幅缩小。

[修正版安装与输入日志](build/P1D/phone/revision.log) · [首包输入日志](build/P1D/phone/device.log) · [保存](build/P1D/phone/r6_save.png) · [重开](build/P1D/phone/r6_reopen.png) · [英文](build/P1D/phone/r6_english.png) · [键盘](build/P1D/phone/r6_ime.png) · [反向横屏](build/P1D/phone/r6_reverse_edit.png) · [撤销](build/P1D/phone/r6_undo.png) · [重做](build/P1D/phone/r6_redo.png)

| 手机保存结果 | 曲线长度 | 采样数 | 最大采样坡度 | 入口 / 出口缝隙 | 最小路面高差 | 全量检查提示 |
|---|---:|---:|---:|---:|---:|---:|
| [半径 58 米，修正版](build/P1D/phone/r6-plan-58.json) | 442.913 m | 179 | 4.9391% | 0 / 0 m | 9 m | 0 |
| [半径 50 米，首包](build/P1D/phone/plan-50.json) | 404.137 m | 164 | 5.7300% | 0 / 0 m | 9 m | 0 |

修正版 58 米文件与[首包同半径文件](build/P1D/phone/plan-58.json)逐字节相同。50 米改线在修正版核对到应用、撤销重做，离线数据来自首包保存。两个不同半径的文件均用最终代码重开，核对点列、切向、重编码后几何及历史，400 项断言通过。起止站位约 0.621354、0.872498，入口和出口解析切向点积为 1，采样车道方向点积最低 0.999398。全程未见反坡。空白图没有规定出入口，通行计数 0/0，不能推断车辆可跨路段分流。[离线核验](build/P1D/tests/phone_plan.log)

首包 versionCode 5 的 [APK 与日志](build/P1D/ondevice/) 单独保留。修正版补上保存误报修复、曲线提交和变更车道的接缝保护、辅助标注避让。更新前将手机原有双环路网另存，更新后已重新打开该图，恢复跟随系统和自动横屏。重新打开会重置镜头和会话撤销栈。该图原有的 3 项检查提示仍在，未纳入测试图册或交付存档。未改设备安全设置、清数据或卸载旧包。

## 代码与安全边界

- [合入记录](build/P1D/merge.json) 记录各文件基线和取舍。沿用 P1C 触控、P1B 局部更新。新增道路草稿、线形、纵断面计算、采样、车道中心和编辑保护。手机曲线草稿独立管理，曲线入口在「画路 → 曲线」，PC 按 F8。桌面原工具继续使用。
- 旧命令先创建 Guard 事务，仅修改暂存蓝图。曲线提交复制草稿后复核，成功才写入一次历史。移动、升降、缩减车道若会导致支路断开或消失，拒绝整项操作。参数曲线使用改线入口，避免旧节点操作破坏定义。[控制器](build/P1D/tests/controller_guard.log) · [保护测试](build/P1D/tests/road_guard.log)
- 读取格式 1，缺省标记和 lane_frame=0 保持旧规则，lane=0 仍为中线。新建和显式重绑使用真实车道中心。非整数弯道测试误差从 0.272748 米降到 0。[逐道接缝](build/P1D/tests/lane_joint.log) · [曲线核心](build/P1D/tests/road_draft.log)
- 写文件前先编码和复核。仅起止站位允许 JSON 浮点回读误差 1e-13。先写同目录临时文件并读回，再替换目标。旧版重存可能丢失曲线定义，请保留旧图副本。
- [故意绕过保护的反例](build/P1D/tests/guard_repro.log) 中支路丢失，正式提交会拦截。[保存误报](build/P1D/diagnostics/p1c.log) 和 [原失败画面](build/P1D/diagnostics/zh_640_0_reopened.png) 保留。另有 [英文分层回放失败](build/P1D/diagnostics/p1c_layer.log)，短按跨渲染帧有超时可能，未证实唯一原因。普通模拟短按改为同帧注入，保留生产阈值和独立的跨帧曲线手势回放。

## 电脑回归

640 × 360、780 × 360、844 × 390、915 × 412，加 821 × 369 左右各一档安全区，分别运行中文和英文。以下为图形窗口模拟。检查矩形热区、触控归属和截图，关键画面人工抽查。热区最小 48 × 48 逻辑单位，按手机报告的密度换算。地图可操作比例按面板占用计算，圆弧展开最低 58.2%，接道预览 87.7%，建成后 90%。

- [曲线](build/P1D/curve/render/report.json) 有 12 组、1,699 步、3,436 条触控记录和 156 张图。直线、三点、连续、拖点和手柄、改高、双指打断、反向圆弧、延长、改选车道后取消、撤销重做、重开改线和即时双语。把 S 弯侧移设为 199 米时保留草稿和历史，修到 22 米后翻转、提交。[失败](build/P1D/curve/render/en_640_0_failure.png) · [修正](build/P1D/curve/render/en_640_0_s.png)
- 12 条环道的预览与提交点列一致，逐端缝隙为 0，采样最大坡度 4.97% 至 5.08%，全量与增量检查一致。提交 CPU 中位 36.22 毫秒，点击至回放稳定中位 103.20 毫秒，含脚本等待。原始报告中的 steps、touch、timings_ms、ramps、rejected 可逐项复核。
- [误触与纠正](build/P1D/after/report.json) 252 张，[常用手机界面](build/P1D/ui/sizes/mobile-report.json) 924 次按钮、226 张，[桌面键鼠](build/P1D/ui/logs/edit.log) 及[双语画面](build/P1D/ui/desktop/) 26 张。六车道、并行、分层、端点、升降、切割、参数输入、冲突、保存键盘和两向安全区按场景回归。[旧图与跨语言重载](build/P1D/ui/locale/plan_locale.log) · [语言键](build/P1D/ui/logs/i18n.log)
- 17 份[核心与离线日志](build/P1D/tests/)和 8 组界面及配套脚本均退出 0。生成器另测 180 组，137 组无警告，43 组有坡度警告。Windows 导出后 1280 × 800 运行 60 帧，正常退出。[启动日志](build/P1D/release.log) · [Android 清单](build/P1D/android/manifest.log) · [签名](build/P1D/android/signature.log)

## 性能与限制

[小米 15 修正版原始数据](build/P1D/phone/r6/p1_baseline_android.json) · [首包数据](build/P1D/phone/p1_baseline_android.json) · [电脑同机对照](build/P1D/bench/实测.md) · [逐项分位数](build/P1D/bench/metrics.csv)

| 小米 15 修正版 | 采样点 | 活动车 | 平移 / 缩放 P95 | 拖动 P95 | 提交至下一帧 | 引擎静态内存 |
|---|---:|---:|---:|---:|---:|---:|
| 12 段 | 1,212 | 24 | 18.19 / 18.08 ms | 18.73 ms | 38.81 ms | 95.7 MiB |
| 48 段 | 4,848 | 96 | 18.01 / 18.36 ms | 18.13 ms | 66.03 ms | 122.7 MiB |
| 144 段 | 14,544 | 288 | 18.17 / 17.74 ms | 17.53 ms | 46.18 ms | 193.4 MiB |

应用内直道分级基准每档 36 步节点拖动、各 60 步平移与缩放，移动提交各一次，检查通过并恢复原图。144 段首包同项提交 44.60 毫秒。修正版短测前后电池温度读数均为 35.5°C，热状态均为 0。未验证持续发热、真人单手操作体验和真机双指手势。

Windows i7-1165G7、Iris Xe，0.3.3 与最终代码各 6 档、18 次提交，活动车核对到 864 辆。144 段首帧中位从 70.79 到 67.22 毫秒，432 段从 69.38 到 91.89 毫秒，四层 48 段从 360.00 到 348.91 毫秒。四层单改一段仍牵涉 30 段网格。新版 432 段远景平移和缩放 P95 为 44.28 和 43.72 毫秒。密集区和远景仍有卡顿。

两个版本顺序运行，未同时跑本轮截图。并发监测在旧版 148/148、新版 116/116 个采样点都观察到其他 Godot 进程，不能据此归因版本快慢。[较早一轮](build/P1D/repeat/实测.md) 在最终修正前，四层首帧中位为 627.04 和 989.29 毫秒，波动明显。[诊断目录](build/P1D/diagnostics/) 留有五轮出现导航或拖动步数不足的日志和数据，均排除在正式统计外。部分中断时触控跟踪已丢失，确切原因未确定，未跳过断言。

## 复测

在独立工程根目录使用 Godot 4.7.2。先运行 `python -X utf8 tools/test_mobile_ui.py`，结束后单独运行 `python -X utf8 tools/bench_p1d.py`。后者需要 psutil 及上版源码 ZIP。文件导出用 `python -X utf8 tools/build_android.py`。源码 ZIP 不带实机存档及旧版构建，复测下列命令需保留本目录的 build/P1D/phone 两份原始测试文件。

```powershell
$env:APPDATA = Join-Path (Get-Location) '.local/qa/p1d/manual/appdata'
$env:LOCALAPPDATA = Join-Path (Get-Location) '.local/qa/p1d/manual/localdata'
$godot = 'E:\Godot\Godot_v4.7.2-stable_win64_console.exe'
foreach ($case in 'controller_guard','road_draft','road_guard','lane_joint','phone_plan') {
    & $godot --headless --path . --script "res://tests/${case}_test.gd"
    if ($LASTEXITCODE -ne 0) { throw $case }
}
```

本轮只验单条曲线和编辑保护。高级手绘、自动圆角、独立纵坡入口、智能匝道、分流和整座手工建造未验收。采样和冲突提示供创作使用，不能证明实际道路安全或通行能力。
