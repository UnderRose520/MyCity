# 互通工坊 P1N 手机匝道预览与坡度

2026-12-19，Godot 4.7.2，版本 0.3.9-p1n。含 P1M 的整段升降、普通连接坡度选择、检查页匀坡、续画标高建议及旧蓝图回读修复。具体操作见 P1M验收.md。

## 本版变化

- 在连接工具中进入「匝道」，选「反弯飞跨」后点出发道和目标道。可用上方的「出发」和「目标」换道。地图以箭头、车道高亮及实际轨迹显示当前候选。待验阶段不能建造。可建时显示半径、两位小数的最大纵坡。确认后独立撤销，空闲时点「完成」退出。
- 修复智能匝道提示和预览没有显示的问题。此前选定两端仍显示“点选起点”。接回匝道自己的绘制入口，提示避让两端、候选线和手势放大区，保留普通连接、续画和主线工具。未新增常驻按钮。
- 飞跨求解和重算能识别两种反弯组合，在自动模式下保留原草稿转向的同时尝试另一种绕行。显式选择仍受约束。候选须满足车道方向、接缝、纵坡、支撑与净空要求。

## 正式工程证据

所有 UI 数据来自 Windows 隔离触控模拟。以下路径相对工程根目录。

- `.local/qa/p1n_height/core.log` 记录 18 套、10,054 项通过。目录 `.local/qa/p1l_checks/20261219-205055-046859/` 保存分项日志和原始数据。另在 `.local/qa/p1n_direction/knot/test.log` 复核历史输入精度及保存重开，541 项通过。此额外测试依赖本机冻结输入，未计入源码包可复测的 18 套。
- `.local/qa/p1n_direction/direction/APPDATA/InterchangeStudio/refit_direction_results.json` 的 228 项覆盖两种转向、镜像、旋转平移、层高互换、84° 锐角、116° 钝角及弯曲宿主。对照样本镜像最大坐标差为 0，旋转平移约 0.124 mm，层高互换约 1.05 mm。手指扰动反例因接入口不满足宿主条件而拒绝。
- `.local/qa/p1n_direction/skew102/APPDATA/InterchangeStudio/skew102_replay.json` 保存原 102° 斜交失败样本。首种反弯 5 个方案均因净空或相交被拒，另一种 1 个超坡、4 个接入口不合。试算 10 次达到预算，原图和历史不变。这次搜索没有找到方案，不能证明场地无解。独立 102° 案例可以生成。
- `.local/qa/p1n_fly2/release/ui/logs/fly_touch.log` 的 7 次失败暴露预览遗漏。修复后 `.local/qa/p1n_touch/release/fly_touch/render/report.json` 记录 10,984 项通过、12 组、144 图、439 步、964 个输入事件。640×360、780×360、844×390、915×412 及 821×369 两种横屏安全区各中英文。通过公开触控新建空白、拖两组分离主线、选择两端、建一条飞跨、撤销重做、保存重开、调控制点高度并取消。各组使用首个方案，发布一次，峰值约 9.95%，最小净空约 5.301 m，问题数为 0。屏幕输入由真实车道投影加手指偏移生成。12 组均为 4 条直行加 1 条转向，单图通行 5/12。此组首案均为外弯与净转角异号，另一类只在核心配对中验证。
- 画面比较可查看 `.local/qa/p1n_fly2/release/fly_touch/render/zh_640_0_flyover_verified.png` 和 `.local/qa/p1n_touch/release/fly_touch/render/zh_640_0_flyover_verified.png`。后者目录另有 `en_821_8_flyover_verified.png` 和 `zh_640_0_flyover_reedit.png`。触控模拟同时有其他回归和截图读回，计时不作为独占性能基线。
- 续画标高建议再次通过 3,468 项、24 例、48 图，见 `.local/qa/p1n_touch/release/tail_height/render/`。

## 复测方法与边界

在新解压目录先执行核心脚本，再执行触控回放。测试隔离 APPDATA，不需要用户蓝图。

```powershell
python -X utf8 tools/check_p1l.py
$env:CITY_UI_RUN='verify_'+(Get-Date -Format 'yyyyMMdd_HHmmss')
python -X utf8 -c "import sys;sys.path.insert(0,'tools');import test_mobile_ui as t;t.test('fly_touch','logs');t.test('tail_height','logs');t.test('continuous','logs');t.test('mobile','sizes');t.test('plan_locale','locale',['--headless'])"
```

本地构建命令为 `python -X utf8 tools/build_p1l.py --target p1n`。Windows 与独立 Android 调试包、源码包的 SHA-256 见 `build/P1N/receipt.json`。包名 `org.interchangestudio.touch.p1n`，版本号 17。手机安装及真机回放须单独记录，不能以旧版启动、桌面或自动化模拟替代。P1 仍缺大规模真机车流与从空白建成两座完整立交的 12/12 通行验收。绘制中整段自由草稿升降、同路单个车道独立标高、双端锁定改线与完整的旋转复制 UI 不在本包内。
