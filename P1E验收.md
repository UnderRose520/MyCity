# 互通工坊 0.3.5 · 双向主线与逐车道通行

2026-12-17　Godot 4.7.2 标准版　[双语实景图册](build/P1E/index.html) · [上手步骤](README.md) · [Windows](build/InterchangeStudio-0.3.5.exe) · [Android 独立测试包](build/InterchangeStudio-0.3.5.apk) · [源码](build/InterchangeStudio-0.3.5-source.zip) · [校验清单](build/P1E/sha256.txt)

## 小米 15 上从空白到右转

实机 24129PN74C，2670×1200，520 dpi，逻辑 821×369。独立包 org.interchangestudio.touch.p1e，0.3.5-p1e，版本号 7，ARM64 调试签名 v2/v3。首次安装被系统取消，经用户现场再次确认后[安装并校验哈希](build/P1E/phone/install-retry.log)。[版本记录](build/P1E/phone/revision.log)中的非前台状态发生于用户交出手机之前，之后已[启动并核对包名](build/P1E/phone/launch.log)。未写旧版存档、清数据或修改系统设置。

- 无线 ADB 通过公开界面单指点击、拖画。启动后选工坊 → 方案 → 空白，确认并切到俯视。画路 → 主线 → 拖画地面 → 切 9 米 → 再拖。两组共五步，检查显示[四口直行 4/12](build/P1E/phone/07_overpass.png)。交叉点没有自动建接头。
- 把地面入口配到上层出口，[应用被拦截](build/P1E/phone/09_wrong.png)。换回同侧出口并应用，保留四口手配。普通连接第一次选点虽到 5/12，仍出现 [0.9 米高差](build/P1E/phone/15_issue.png)。撤销并重选两端，结果为 [5/12，冲突 0](build/P1E/phone/17_adjusted.png)。
- [金色路径](build/P1E/phone/18_route.png)为 C1 第 2 道 → C5 第 1 道 → C3 第 2 道。右转全程 325.7 米，含两段主线。另一个[缺失方向](build/P1E/phone/19_missing.png)有原因提示。用[系统键盘](build/P1E/phone/21_keyboard.png)打开输入框并保留默认名称保存，英文重开后手配和路径相同。已恢复跟随系统语言，最后[重开测试图](build/P1E/phone/38_restored.png) Plan-2026-12-17-151514.json。
- [实机保存结果](build/P1E/phone/public-drawing.json)仅供事后离线复核。用正式引擎加载、检查、保护编码、再次加载，[15 项通过](build/P1E/tests/phone_ports.log)。两处接缝三维位置差均为 0 米，方向偏角约 0.23° 和 0.45°。全图最大纵坡 8.63%，采样最小路面高差 9 米。无预制输入。
- 第二次从空白选一次工具，连续 [10 次拖画](build/P1E/phone/33_ten.png)生成 20 幅单向路，[20 口、20/380 可达](build/P1E/phone/34_twenty.png)。期间无确认、重新选工具、菜单、重复设参或重试。十次指令累计 12.437 秒，含无线往返、前台检查和每次 0.42 秒等待。密集时部分标牌让位，仍可从列表逐项查看。返回存档时一次前台状态不明，自动中止输入，核对前台和画面后才重新打开。该阶段只保留截图和操作记录，未覆盖已保存的转向图。
- 共 [89 次输入，含 76 次点按和 13 次滑动](build/P1E/phone/actions.jsonl)，38 张实机图。[两向安全区与帧耗](build/P1E/phone/app-frames.log)各 120 帧，安全区均为 761×357，左边距 52 或 8，右边距相反。左开孔方向中位 16.61 ms，P95 18.28 ms，右开孔 16.80 / 18.02 ms。两向均能查路线。仅为小图切换方向后的短采样，未测真机大路网、长时间发热、真机双指或真人学习成本。

## 桌面模拟与回归

[主线原始记录](build/P1E/mainlines/render/report.json)包含按步输入、触点、阶段用时、参数、路径和接缝。[日志](build/P1E/ui/logs/mainlines.log)记录 33,003 项断言、2,733 步、5,900 条触摸事件、74 次端口核对、288 张图。640×360、780×360、844×390、915×412 及 821×369 左右安全区，各测中英两种语言。每组从公开空白按钮开始，实际注入触摸事件。测试中固定的手势用于可重复输入，程序没有写入测试路网。

| 每组任务 | 手势与步骤 | 自动回放耗时中位 |
|---|---|---|
| 旧双线工具画两组 | 14 步 | 1.86 秒 |
| 主线拖画两组 | 5 步，含进入和切层 | 1.14 秒 |
| 主线点两端建两组 | 7 步 | 0.72 秒 |
| 连续画十组 | 10 次拖画，20 个端点，0 确认、返回、重设、重试 | 1.52 秒 |
| 普通连接连续三条 | 6 个选点、3 次进入、3 次确认、2 次返回，共 14 步，0 菜单、重设、重试 | 1.48 秒 |

前三行按阶段含等待和截图，后两行按逐操作计时求和，均含程序等待。连续十组之前另有 9 步进入和自定义参数，结束一步退出。120 组拖画保持镜头、参数和工具，每组只占一条历史。普通连接仍在建成后退出。36 次连接逐次从 4 增到 5、6、7 个可达方向，72 处接缝位置差为 0。每组第三条封闭、删除时均降至 6，分别撤销恢复 7。第一个转向 10/12 组无几何提示，第三个完成后 8/12 组无提示。780 宽两语第三条有 10.2% 纵坡，821 右开孔场景两语有 0.9 米高差和 10.7% 纵坡。检查阈值未放宽。

- 成对拖画、两点、误触工具区、误点撤回、双指中断、调整已有起点高度、斜视、偏心、镜像、角度、顺序、切层、配对纠错和跨语言重开均有回放。最小热区 48×48 逻辑单位。准备画主线时，可交互地图占安全区 89.3% 至 93.9%，建完为 86.3% 至 92.3%，打开检查为 63.2% 至 77.3%。开抽屉后可滚动内容。
- [曲线](build/P1E/curve/render/report.json)、[纠错](build/P1E/after/report.json)、[旧工具与键盘](build/P1E/ui/sizes/mobile-report.json)、[双语和旧图](build/P1E/ui/locale/report.json)、[F8 与桌面鼠标](build/P1E/ui/logs/desktop_ports.log)、[Windows 启动 60 帧](build/P1E/release.log)均通过。UI 合计 954 张桌面渲染图，含桌面原生界面。已抽查关键图片。早期回放的入口冗余、刷新时按钮失效和桌面弹窗坐标问题保留在 [diagnostics](build/P1E/diagnostics/)。
- [通行](build/P1E/tests/custom_passage.log) 335 项，[路径](build/P1E/tests/passage_trace.log) 399 项，[手配保护](build/P1E/tests/port_guard.log) 25 项。检查局部与全量一致性、切割迁移、封闭、删路、失效配对、历史和存档。另有 [21 份核心测试日志](build/P1E/tests/)及[反例数据](build/P1E/tests/trace.json)。算法反例和压力测试使用独立构造数据。

## 性能与范围

同一台 Windows 电脑，处理器为第 11 代 i7-1165G7、Iris Xe、OpenGL、1440×900，按 0.3.4 → 0.3.5 顺序运行。各版 6 档，18 次提交，拾取和吸附各 144 次，648 步节点拖动。首帧从应用按钮输入算到帧绘制结束，完成上界再含同步纹理读回。

| 场景 | 首轮首帧中位 ms | 首轮完成上界中位 ms | 复测完成上界中位 ms |
|---|---|---|---|
| 144 段 · 288 辆 | 66.09 → 71.31 | 69.95 → 74.39 | 83.03 → 83.51 |
| 432 段 · 864 辆 | 95.49 → 100.96 | 99.50 → 104.96 | 119.12 → 109.55 |
| 四层 48 段 · 96 辆 | 345.93 → 351.90 | 349.41 → 354.86 | 458.29 → 378.06 |

[首轮](build/P1E/bench/实测.md)和[复测](build/P1E/repeat/实测.md)都通过输入、车辆数和局部更新校验。普通网格编辑 1 段，432 段重建 3/185 道路块，四层密集场景涉及 30 段网格。首轮新版 432 段静态内存 422.5 MiB。两轮新版 288 段远景平移 P95 分别为 187.09 和 235.03 ms，复测四层最慢提交 647.87 ms，仍有长帧。每秒采样其他 Godot 进程，首轮旧版 0/123、新版 9/126，复测 23/126 和 22/128。另有[导航中止](build/P1E/diagnostics/repeat2/new-incomplete.log)、[拖动步数不足和缺少应用](build/P1E/diagnostics/repeat3/new-incomplete.log)、[旧版导航中止](build/P1E/diagnostics/repeat4/old-incomplete.log)三次未通过，两版均出现过。第 4 轮旧版发生导航中止，新版单独通过。此前第 3 轮末段与 Android 导出准备有重叠。失败轮不作为成功数据，不能排除负载影响，暂不能认定性能有稳定改善。

端点索引按空间缩小候选，再核对三维距离和组关系。提交后更新通行并绑定路径，点查时才计算该方向的实际车道。仅开放的可用车道和正确里程、方向、接缝能形成直达。配对不增加行驶边，0/0 不判全通。切割普通路迁移出口，联动主线保持原切割限制。手配后删路保留缺口，新增主线须复核。奇数条开放路需要补回程或恢复自动。旧 split_tail 例中 4 道至 2 道错开约 1 米，按原接缝门槛拒接，原几何保持不变。未加入新分流接头、智能匝道、整桥、全网重算或真实车辆变道仿真。路面抽检不含梁厚，不能代替工程验算。

## 重跑

在工程根目录依次执行，先关闭录屏或其他性能任务。旧版源码包作为只读对照。测试目录统一隔离至 .local/qa，手机存档复核需保留 build/P1E/phone 下的实测文件。

```powershell
python -X utf8 tools/test_mobile_ui.py
python -X utf8 tools/bench_p1e.py
$env:APPDATA = Join-Path (Get-Location) '.local/qa/p1e/recheck'
$env:LOCALAPPDATA = Join-Path (Get-Location) '.local/qa/p1e/recheck-local'
$godot = 'E:\Godot\Godot_v4.7.2-stable_win64_console.exe'
foreach ($suite in 'custom_passage','passage_trace','port_guard','phone_ports','inspect_local','network_local') {
    & $godot --headless --path . --script "res://tests/${suite}_test.gd"
    if ($LASTEXITCODE) { throw $suite }
}
```
