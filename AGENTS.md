# 互通工坊开发约定

此目录是 Godot 立交编辑器。`project.godot` 就在根目录，主场景为 `main.tscn`。按本项目 `README.md` 选择 Godot 4.7.2 命令和导出模板。勿套用其他 City 工程或 Samsara 的路径。

- `core/layout.gd` 生成线形，`core/blueprint.gd` 管理可编辑草稿和历史，`core/inspect.gd` 检查连接与几何。`main.gd` 接收编辑命令，`ui/` 管理面板，`view/` 显示道路与车流。
- 涉及编辑或导出时，区分可编辑 JSON 蓝图与展示用 GLB。检查变更涉及的撤销、保存重开、车道连接或导出回读。保留用户蓝图和既有发布包。
- 从本目录运行相关测试。用独立的测试进程隔离 `APPDATA`，并核对断言汇总、错误日志与退出码。可用 `$godot-isolated-qa`。布局测试示例为

```powershell
$qa = Join-Path $HOME '.codex\skills\godot-isolated-qa\scripts\run_check.py'
$godot = 'E:\Godot\Godot_v4.7.2-stable_win64_console.exe'
python -X utf8 $qa --godot $godot --project . --script tests/layout_test.gd
```

- 几何检查用 `tests/inspect_test.gd -- --sweep`，节点或车道改动对应 `nodes_test.gd`、`lanes_test.gd` 或 `road_section_test.gd`，编辑流程用 `studio_test.gd`。脚本均位于 `tests/`。
- 每次新增功能都要复查手机 UI/UX。对新状态补充 `tests/mobile_test.gd` 的按键路径及截图，再用 `python -X utf8 tools/test_mobile_ui.py` 做隔离回归。对照窄屏双语截图检查地图遮挡、操作步数、热区、双指导航、键盘和草稿保留，区分模拟与真机证据。
- 视觉或交互变更另做带渲染的对应验证，参考 `README.md` 和 `tests/edit_test.gd`、`tests/mobile_test.gd`、`tests/i18n_test.gd` 的参数。报告分辨率和实际观察。桌面窄屏回放只证明模拟场景。道路采样用于创作预览，不能证明全组合净空、真实交通容量或工程安全。
- 新道路引擎位于 `road/`，入口 `road/app/road_studio.tscn`，以 `docs/road/` 为设计依据，先改文档再改代码。回归用 `python -X utf8 tools/test_road.py`（无头 + 带渲染截图，隔离 APPDATA），并更新 `docs/road/07-测试验收与路线图.md` 的对标状态和 `docs/road/进度.md`。旧引擎（`core/`、`view/`、`ui/`）冻结为经典模式，只修缺陷。
- PowerShell 5.1 读写中文文件会乱码：读取用 `Get-Content -Encoding UTF8`，写入不用 `Set-Content`/`Out-File`，Python 一律加 `-X utf8`。
