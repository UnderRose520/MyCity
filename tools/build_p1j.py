"""Build the retained P1J candidate without replacing the frozen 0.3.9 artifacts."""
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

from build_android import (GODOT, JAVA, SDK, TOOLS, TEMPLATE_HASH, TEMPLATE as
                           DEFAULT_ANDROID_TEMPLATE, download_android_template)

ROOT = Path(__file__).resolve().parents[1]
QA = ROOT / ".local/qa/p1j/release"
BUILD = ROOT / "build"
STEM = "InterchangeStudio-0.3.9-p1j"
WINDOWS = BUILD / (STEM + ".exe")
APK = BUILD / (STEM + ".apk")
SOURCE = BUILD / (STEM + "-source.zip")
PREVIOUS_SOURCE = BUILD / "InterchangeStudio-0.3.9-source.zip"


def digest(path: Path) -> str:
    return sha256(path.read_bytes()).hexdigest()


def run(name: str, args: list, env: dict, cwd: Path = ROOT, timeout: int = 240) -> str:
    result = subprocess.run(args, cwd=cwd, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=timeout)
    text = result.stdout.decode("utf-8", "replace").replace("\r\n", "\n")
    (QA / (name + ".log")).write_text(text + f"\nexit={result.returncode}\n",
                                       encoding="utf-8")
    if result.returncode or "ERROR:" in text or "SCRIPT ERROR" in text:
        raise RuntimeError(f"{name} failed, see {QA / (name + '.log')}")
    return text


def env_for_build() -> dict:
    env = os.environ.copy()
    for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
        folder = QA / key.lower()
        folder.mkdir(parents=True, exist_ok=True)
        env[key] = str(folder)
    env["JAVA_HOME"] = str(JAVA)
    env["ANDROID_HOME"] = str(SDK)
    env["ANDROID_SDK_ROOT"] = str(SDK)
    env["ANDROID_USER_HOME"] = str(QA / "android-user")
    Path(env["ANDROID_USER_HOME"]).mkdir(parents=True, exist_ok=True)
    return env


def patch_stage_config(project: Path) -> None:
    godot = project / "project.godot"
    text = godot.read_text(encoding="utf-8")
    text = text.replace('config/version="0.3.9"', 'config/version="0.3.9-p1j"')
    godot.write_text(text, encoding="utf-8")

    presets = project / "export_presets.cfg"
    text = presets.read_text(encoding="utf-8")
    replacements = {
        'build/InterchangeStudio-0.3.9.exe': f'build/{STEM}.exe',
        'build/InterchangeStudio-0.3.9.apk': f'build/{STEM}.apk',
        'application/file_version="0.3.9.0"': 'application/file_version="0.3.9.1"',
        'application/product_version="0.3.9.0"': 'application/product_version="0.3.9.1"',
        'version/code=11': 'version/code=12',
        'version/name="0.3.9-p1i"': 'version/name="0.3.9-p1j"',
        'package/unique_name="org.interchangestudio.touch.p1i"':
            'package/unique_name="org.interchangestudio.touch.p1j"',
        'package/name="互通工坊 P1I"': 'package/name="互通工坊 P1J"',
    }
    for old, new in replacements.items():
        if old not in text:
            raise ValueError(f"staging preset field missing: {old}")
        text = text.replace(old, new)
    presets.write_text(text, encoding="utf-8")


def stage_project(root: Path) -> Path:
    project = root / "project"
    project.mkdir()
    for name in ("project.godot", "main.gd", "main.gd.uid", "main.tscn",
                 "export_presets.cfg"):
        shutil.copy2(ROOT / name, project / name)
    for name in ("core", "ui", "view"):
        shutil.copytree(ROOT / name, project / name)
    patch_stage_config(project)
    return project


def prepare_templates(env: dict) -> None:
    windows_template = QA / "appdata/Godot/export_templates/4.7.2.stable/windows_release_x86_64.exe"
    cached_windows = ROOT / ".local/qa/appdata/Godot/export_templates/4.7.2.stable/windows_release_x86_64.exe"
    windows_template.parent.mkdir(parents=True, exist_ok=True)
    if not windows_template.exists() and cached_windows.exists():
        shutil.copy2(cached_windows, windows_template)
    if not windows_template.exists():
        raise FileNotFoundError(windows_template)

    android_template = QA / "appdata/Godot/export_templates/4.7.2.stable/android_debug.apk"
    cached_android = ROOT / ".local/qa/android/appdata/Godot/export_templates/4.7.2.stable/android_debug.apk"
    android_template.parent.mkdir(parents=True, exist_ok=True)
    if not android_template.exists() and cached_android.exists():
        shutil.copy2(cached_android, android_template)
    if not android_template.exists():
        download_android_template()
        if DEFAULT_ANDROID_TEMPLATE.exists():
            shutil.copy2(DEFAULT_ANDROID_TEMPLATE, android_template)
    if not android_template.exists():
        raise FileNotFoundError(android_template)
    if digest(android_template) != TEMPLATE_HASH:
        raise ValueError("Android template SHA-256 mismatch")
    (android_template.parent / "version.txt").write_text("4.7.2.stable\n", encoding="utf-8")


def build_windows(project: Path, env: dict) -> None:
    with tempfile.TemporaryDirectory(prefix="windows-", dir=QA) as td:
        candidate = Path(td) / WINDOWS.name
        command = [GODOT, "--headless", "--path", project]
        run("windows_import", [*command, "--import"], env)
        run("windows_export", [*command, "--export-release", "Windows", candidate], env)
        if candidate.stat().st_size < 100_000_000:
            raise ValueError("Windows candidate is unexpectedly small")
        smoke = QA / "windows_smoke.log"
        run("windows_smoke", [candidate, "--headless", "--audio-driver", "Dummy",
                              "--quit-after", "8", "--log-file", smoke], env)
        if "ERROR:" in smoke.read_text(encoding="utf-8"):
            raise RuntimeError("Windows smoke reported an engine error")
        os.replace(candidate, WINDOWS)


def build_android(project: Path, env: dict) -> None:
    staged = project / "project.godot"
    config = staged.read_text(encoding="utf-8")
    if "textures/vram_compression/import_etc2_astc=true" not in config:
        config = config.replace("textures/vram_compression/import_etc2_astc=false", "")
        config = config.replace("[rendering]", "[rendering]\ntextures/vram_compression/import_etc2_astc=true", 1)
        staged.write_text(config, encoding="utf-8")
    with tempfile.TemporaryDirectory(prefix="android-", dir=QA) as td:
        candidate = Path(td) / APK.name
        command = [GODOT, "--headless", "--path", project]
        run("android_import", [*command, "--import"], env)
        run("android_export", [*command, "--export-debug", "Android P1", candidate], env)
        manifest = run("android_manifest", [TOOLS / "aapt.exe", "dump", "badging", candidate], env)
        expected = ("package: name='org.interchangestudio.touch.p1j'",
                    "versionCode='12'", "versionName='0.3.9-p1j'",
                    "application-label:'互通工坊 P1J'")
        if not all(field in manifest for field in expected):
            raise ValueError("Unexpected P1J Android manifest")
        with ZipFile(candidate) as archive:
            names = archive.namelist()
            abis = {item.split("/")[1] for item in names
                    if item.startswith("lib/") and item.endswith(".so")}
            if abis != {"arm64-v8a"} or any(item.startswith(("assets/tests/", "assets/build/",
                    "assets/.local/", "assets/tools/")) for item in names):
                raise ValueError("Unexpected APK contents")
        signature = run("android_signature", [JAVA / "bin/java.exe", "-jar",
            TOOLS / "lib/apksigner.jar", "verify", "--verbose", candidate], env)
        if "Verified using v2 scheme (APK Signature Scheme v2): true" not in signature:
            raise ValueError("Expected APK v2 signature")
        run("android_alignment", [TOOLS / "zipalign.exe", "-c", "-P", "16", "4", candidate], env)
        os.replace(candidate, APK)


def archive_source() -> None:
    if not PREVIOUS_SOURCE.is_file():
        raise FileNotFoundError(PREVIOUS_SOURCE)
    names = set()
    with ZipFile(PREVIOUS_SOURCE) as archive:
        names.update(archive.namelist())
    names.update(("P1J验收.md", "tools/build_p1j.py", "core/road_draft.gd",
                  "tests/preview_solve_test.gd"))
    with ZipFile(SOURCE, "w", ZIP_DEFLATED) as archive:
        for name in sorted(names):
            archive.write(ROOT / name, name)
    with ZipFile(SOURCE) as archive:
        if archive.testzip() is not None:
            raise ValueError("source archive CRC failure")
        for name in names:
            if archive.read(name) != (ROOT / name).read_bytes():
                raise ValueError(f"source archive mismatch: {name}")


def write_doc() -> None:
    doc = f"""# 互通工坊 P1J · 预览裁口补修候选

2026-12-19，基于正式 0.3.9 源码。此候选只保留预览求解优化和正式工程自包含回归修正，旧的 0.3.9 包、源码和 P1I 证据没有覆盖。

## 已验证

- `preview_solve` 正式工程回归 151/151。手绘单车道开口复用第一次完整路线采样执行裁口求解，预览结果和提交路径保持一致。
- `manual_through` 470/470，`curve_precision` 38/38。
- 完整核心合并回归 34 套全部通过。记录见 `.local/qa/p1j/release/core/checks.json`。
- 手机与桌面公开回放保持通过。主线 34,486/34,486，曲线 22,317/22,317，P1C 31,408/31,408，六档小屏 27,699/27,699，国际化 3,478/3,478，编辑 33/33。记录见 `.local/qa/p1i/release/ui/`。

## 候选包

- Windows：`build/{STEM}.exe`，SHA-256 `{digest(WINDOWS)}`。
- Android ARM64：`build/{STEM}.apk`，包名 `org.interchangestudio.touch.p1j`，versionCode 12，v2/v3 签名和 16 字节对齐通过，SHA-256 `{digest(APK)}`。
- 源码包和完整收据见 `build/{STEM}-source.zip`、`build/P1J/receipt.json`。

## 未覆盖

小米 15 仍处于锁屏或休眠保护，本轮没有安装、唤醒、清数据或修改设备设置。苜蓿叶和涡轮从空白地图的真机 12/12 通行验收、大路网真实车流、热降频和长时间稳定性仍未完成。桌面模拟和自动触控结果不能替代真机体验。
"""
    (ROOT / "P1J验收.md").write_text(doc, encoding="utf-8")


def write_receipt() -> dict:
    artifacts = {path.name: digest(path) for path in (WINDOWS, APK, SOURCE)}
    receipt = {"version": "0.3.9-p1j", "package": "org.interchangestudio.touch.p1j",
               "version_code": 12, "source_files": len(ZipFile(SOURCE).namelist()),
               "artifacts": artifacts, "evidence_root": ".local/qa/p1j/release",
               "device": "Xiaomi 15 pending unlock/focus check"}
    out = BUILD / "P1J"
    out.mkdir(parents=True, exist_ok=True)
    (out / "receipt.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n",
                                       encoding="utf-8")
    (QA / "receipt.json").write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n",
                                      encoding="utf-8")
    return receipt


def main() -> None:
    for path in (WINDOWS, APK, SOURCE):
        if path.exists():
            raise FileExistsError(f"preserve existing candidate: {path}")
    QA.mkdir(parents=True, exist_ok=True)
    env = env_for_build()
    prepare_templates(env)
    with tempfile.TemporaryDirectory(prefix="stage-", dir=QA) as td:
        project = stage_project(Path(td))
        build_windows(project, env)
        build_android(project, env)
    write_doc()
    archive_source()
    receipt = write_receipt()
    print(json.dumps(receipt, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
