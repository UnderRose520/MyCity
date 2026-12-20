# 互通工坊 P1J · 预览裁口补修候选

2026-12-19，基于正式 0.3.9 源码。此候选只保留预览求解优化和正式工程自包含回归修正，旧的 0.3.9 包、源码和 P1I 证据没有覆盖。

## 已验证

- `preview_solve` 正式工程回归 151/151。手绘单车道开口复用第一次完整路线采样执行裁口求解，预览结果和提交路径保持一致。
- `manual_through` 470/470，`curve_precision` 38/38。
- 完整核心合并回归 34 套全部通过。记录见 `.local/qa/p1j/release/core/checks.json`。
- 手机与桌面公开回放保持通过。主线 34,486/34,486，曲线 22,317/22,317，P1C 31,408/31,408，六档小屏 27,699/27,699，国际化 3,478/3,478，编辑 33/33。记录见 `.local/qa/p1i/release/ui/`。

## 候选包

- Windows：`build/InterchangeStudio-0.3.9-p1j.exe`，SHA-256 `b9df4b641a9538e0c35b6b17bdba1d526a88f325a7f60daaa776ec7e092bd11b`。
- Android ARM64：`build/InterchangeStudio-0.3.9-p1j.apk`，包名 `org.interchangestudio.touch.p1j`，versionCode 12，v2/v3 签名和 16 字节对齐通过，SHA-256 `44436cad1c7b6c00d0e36bb18fe5002ee4fcb4c6563dade15e345014f1c2209d`。
- 源码包和完整收据见 `build/InterchangeStudio-0.3.9-p1j-source.zip`、`build/P1J/receipt.json`。

## 未覆盖

小米 15 仍处于锁屏或休眠保护，本轮没有安装、唤醒、清数据或修改设备设置。苜蓿叶和涡轮从空白地图的真机 12/12 通行验收、大路网真实车流、热降频和长时间稳定性仍未完成。桌面模拟和自动触控结果不能替代真机体验。
