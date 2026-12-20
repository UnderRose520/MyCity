# 互通工坊 0.3.9 · P1I 续画索引与曲线精度

2026-12-19，Godot 4.7.2 标准版。0.3.8 包、源码和 P1H 图册保持不变。本版新增的可发布改动集中在尾端占用索引和新建曲线参数稳定化。

## 当前手机操作

- 已建路选择道路后点「续画」。整幅续画继承末端方向、车道数、标高和起始纵坡。要接另一条路的单道，进入「连接」或「接道」，点底栏「起点 N」「终点 N」后选车道号。
- 曲线工具中点「连续曲线」后直接点下一落点。建成后仍留在工具中，点「另起」切换成新路，点「完成」离开。受阻时草稿、镜头和另一端绑定都会保留。
- 车道面板顶部改整段车道数，选中编号后改用途。确认才写入。续画不会把公交等用途悄悄复制到新段。

## P1I 交付标准和结果

| 范围 | 结果 | 证据 |
|---|---:|---|
| 尾端占用索引 | 16 段重建访问 375→16，检查 240→16，保存 615→16 | `.local/qa/p1i/visits.json` |
| 曲线首次保存和重载 | 38/38，87 个采样点，五轮重开，撤销重做 | `.local/qa/p1i/merge/checks-j8w_c52e/curve_precision/test.log` |
| 核心合并回归 | 34 套通过，含接缝、裁口、索引、局部更新和拒绝反例 | `.local/qa/p1i/merge/checks-dfxu57k8/checks.json` |
| 主线公开触控 | 34,486/34,486，335 张图 | `.local/qa/p1i/release/ui/logs/mainlines.log` |
| 曲线公开触控 | 22,317/22,317，156 张图 | `.local/qa/p1i/release/ui/logs/curve_ui.log` |
| P1C 触控与辅助线 | 31,408/31,408，264 张图 | `.local/qa/p1i/release/ui/logs/p1c.log` |
| 六档小屏双语布局 | 27,699/27,699，274 张图，最小热区 48×48 | `.local/qa/p1i/release/ui/sizes/mobile.log` |
| 国际化、存档、编辑 | 1,388 计划、3,478 国际化、33 编辑、73 桌面端口 | `.local/qa/p1i/release/ui/locale/plan_locale.log`、`logs/i18n.log` |
| 连接性能对照 | 预览中位 27.99→25.02 ms，提交中位 39.74→34.69 ms | `.local/qa/p1i/release/latency/links/20261219-091525` |
| 双支性能对照 | 两支各 180 个有效拖动样本，下一帧 P95 约 17.3 ms | `.local/qa/p1i/release/latency/branches/20261219-092037` |

主线的整套旧版回放也通过 34,486 项。一次单独 780×360 长回放出现 13 条顺序敏感失败，冻结 0.3.8 同样出现。随后完整旧版和当前版回放均为零失败，结果与原失败日志一并保留，未删除异常样本。

## 构建

- Windows：`build/InterchangeStudio-0.3.9.exe`，SHA-256 `7de95704d8cb6e2da95299f40ef1362f08cfb6e472f9308444a31e165454d1cc`。
- Android ARM64 调试包：`build/InterchangeStudio-0.3.9.apk`，包名 `org.interchangestudio.touch.p1i`，versionCode 11，v2/v3 签名通过，SHA-256 `4acbed34ccaa6af3c28fd6a13441214fa1d850cb33dbdbe04b645616cf4565c4e4`。
- 构建日志和运行源哈希在 `.local/qa/p1i/release/build/`。0.3.8 发布包没有被覆盖。

## 尚未验收

- 小米 15 当前被锁屏或休眠保护，`tools/phone_qa.py check` 记录在 `.local/qa/p1i/release/phone/check.log`。没有安装、唤醒、清数据或改变设备设置。
- 尚未把本版从空白地图在真机完成苜蓿叶和涡轮各 12/12 通行验收。桌面模拟、自动触控和真实用户体验分开计量。
- 大路网和实车长时间热降频仍未在小米 15 验收。性能数字是 Windows 模拟回放，不能替代真机结果。
