"""Build retained candidates without replacing existing artifacts."""
import argparse
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile, ZIP_DEFLATED

from build_android import (GODOT, JAVA, SDK, TOOLS, TEMPLATE_HASH)

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / "build"
VERSIONS = {"p1l": (15, "0.3.9.3"), "p1m": (16, "0.3.9.4"), "p1n": (17, "0.3.9.5"),
            "p1o": (18, "0.3.9.6"), "p1o2": (19, "0.3.9.7"),
            "p1p": (20, "0.3.9.8"), "p1q": (21, "0.3.9.9"), "p1r": (22, "0.3.9.10")}


def configure(target: str) -> None:
    global QA, STEM, WINDOWS, APK, SOURCE, RECEIPT, VERSION, CODE, WIN_VERSION, PACKAGE, LABEL, TAG
    CODE, WIN_VERSION = VERSIONS[target]
    TAG = target.upper()
    VERSION = "0.3.9-" + target
    PACKAGE = "org.interchangestudio.touch." + target
    LABEL = "互通工坊 " + TAG
    QA = ROOT / ".local/qa" / (target + "_height") / "export"
    STEM = "InterchangeStudio-" + VERSION
    WINDOWS = BUILD / (STEM + ".exe")
    APK = BUILD / (STEM + ".apk")
    SOURCE = BUILD / (STEM + "-source.zip")
    RECEIPT = BUILD / TAG / "receipt.json"


configure("p1l")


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
    settings = QA / "appdata/Godot/editor_settings-4.7.tres"
    settings.parent.mkdir(parents=True, exist_ok=True)
    settings.write_text('[gd_resource type="EditorSettings" format=3]\n\n[resource]\n'
        'export/android/shutdown_adb_on_exit = false\n'
        f'export/android/java_sdk_path = "{JAVA.as_posix()}"\n'
        f'export/android/android_sdk_path = "{SDK.as_posix()}"\n', encoding="utf-8")
    return env


def patch_stage_config(project: Path) -> None:
    godot = project / "project.godot"
    text = godot.read_text(encoding="utf-8")
    if 'config/version="0.3.9"' not in text:
        raise ValueError("Unexpected project base version")
    text = text.replace('config/version="0.3.9"', f'config/version="{VERSION}"')
    godot.write_text(text, encoding="utf-8")

    presets = project / "export_presets.cfg"
    text = presets.read_text(encoding="utf-8")
    replacements = {
        'build/InterchangeStudio-0.3.9.exe': f'build/{STEM}.exe',
        'build/InterchangeStudio-0.3.9.apk': f'build/{STEM}.apk',
        'application/file_version="0.3.9.0"': f'application/file_version="{WIN_VERSION}"',
        'application/product_version="0.3.9.0"': f'application/product_version="{WIN_VERSION}"',
        'version/code=11': f'version/code={CODE}',
        'version/name="0.3.9-p1i"': f'version/name="{VERSION}"',
        'package/unique_name="org.interchangestudio.touch.p1i"':
            f'package/unique_name="{PACKAGE}"',
        'package/name="互通工坊 P1I"': f'package/name="{LABEL}"',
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
        smoke = QA / "windows_engine.log"
        run("windows_smoke", [candidate, "--headless", "--audio-driver", "Dummy",
                              "--quit-after", "8", "--log-file", smoke], env)
        if "ERROR:" in smoke.read_text(encoding="utf-8"):
            raise RuntimeError("Windows smoke reported an engine error")
        candidate.rename(WINDOWS)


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
        expected = (f"package: name='{PACKAGE}'", f"versionCode='{CODE}'",
                    f"versionName='{VERSION}'", f"application-label:'{LABEL}'")
        if not all(field in manifest for field in expected):
            raise ValueError(f"Unexpected {TAG} Android manifest")
        with ZipFile(candidate) as archive:
            names = archive.namelist()
            if CODE >= 16 and not {"assets/core/tail_grade.gdc", "assets/ui/tail_review.gdc"}.issubset(names):
                raise ValueError("Missing continuation height tools")
            if CODE >= 17 and not {"assets/ui/pocket_guides.gdc", "assets/ui/mobile_ramp.gdc",
                                  "assets/core/signed_turn.gdc"}.issubset(names):
                raise ValueError("Missing mobile ramp tools")
            if CODE >= 18 and not {"assets/ui/draft_lift.gdc", "assets/core/fly_retry.gdc"}.issubset(names):
                raise ValueError("Missing draft lift or flyover retry tools")
            if CODE >= 20 and not {"assets/view/roads.gdc", "assets/core/ramp_commit_stage.gdc"}.issubset(names):
                raise ValueError("Missing mesh update or transaction code")
            if CODE >= 21 and not {"assets/ui/mobile_repeat.gdc", "assets/ui/repeat_pivot.gdc",
                                   "assets/ui/ramp_session.gdc", "assets/core/repeat_road.gdc"}.issubset(names):
                raise ValueError("Missing mobile spin copy or lane verification code")
            if CODE >= 22 and not {"assets/core/link_move.gdc", "assets/core/link_retry.gdc",
                                   "assets/core/outer_turn.gdc", "assets/ui/mobile_ramp.gdc"}.issubset(names):
                raise ValueError("Missing ramp grade previews or shift verification")
            abis = {item.split("/")[1] for item in names
                    if item.startswith("lib/") and item.endswith(".so")}
            if abis != {"arm64-v8a"} or any(item.startswith(("assets/tests/", "assets/build/",
                    "assets/.local/", "assets/tools/")) for item in names):
                raise ValueError("Unexpected APK contents")
        signature = run("android_signature", [JAVA / "bin/java.exe", "-jar",
            TOOLS / "lib/apksigner.jar", "verify", "--verbose", candidate], env)
        if "Verified using v2 scheme (APK Signature Scheme v2): true" not in signature:
            raise ValueError("Expected APK v2 signature")
        if "Verified using v3 scheme (APK Signature Scheme v3): true" not in signature:
            raise ValueError("Expected APK v3 signature")
        run("android_alignment", [TOOLS / "zipalign.exe", "-c", "-P", "16", "4", candidate], env)
        candidate.rename(APK)


def sources():
    files = [ROOT / item for item in ("main.gd", "main.gd.uid", "main.tscn", "project.godot",
                                       "export_presets.cfg", "README.md", "AGENTS.md", "P1L验收.md")]
    for tag, (code, _) in VERSIONS.items():
        if 15 < code <= CODE:
            files.append(ROOT / (tag.upper() + "验收.md"))
    for folder in ("core", "view", "ui", "tests", "tools"):
        files.extend(p for p in (ROOT / folder).rglob("*") if p.is_file() and
                     p.suffix in {".gd", ".gdshader", ".svg", ".import", ".uid", ".py", ".json"})
    # The ordinary-link test replays the historical format-1 inputs on a
    # fresh checkout. Include just the test fixtures, never the old binaries.
    probes = sorted((BUILD / "P1G/original/probe").glob("*.json"))
    if len(probes) != 36:
        raise ValueError("Historical ordinary-link samples missing")
    files.extend(probes)
    return {p.relative_to(ROOT).as_posix():digest(p) for p in sorted(files)}


def main():
    for path in (WINDOWS, APK, SOURCE, RECEIPT):
        if path.exists():
            raise FileExistsError(f"Existing candidate preserved at {path}")
    manifest = sources()
    env = env_for_build()
    prepare_templates(env)
    with tempfile.TemporaryDirectory(prefix="stage-", dir=QA) as td:
        project = stage_project(Path(td))
        build_windows(project, env)
        build_android(project, env)
    if sources() != manifest:
        raise RuntimeError("Source files changed during export")
    with ZipFile(SOURCE, "x", ZIP_DEFLATED) as archive:
        for name in manifest:
            archive.write(ROOT / name, name)
    with ZipFile(SOURCE) as archive:
        if archive.testzip() or {n:sha256(archive.read(n)).hexdigest() for n in archive.namelist()} != manifest:
            raise ValueError("Source archive verification failed")
    RECEIPT.parent.mkdir(parents=True, exist_ok=True)
    (RECEIPT.parent / "sources.sha256").write_text("".join(
        f"{h}  {n}\n" for n,h in manifest.items()),encoding="utf-8")
    receipt = {"version":VERSION,"version_code":CODE,"package":PACKAGE,
               "source_files":len(manifest), "artifacts":{p.name:digest(p) for p in (APK, WINDOWS, SOURCE)},
               "device":"not tested by export", "evidence_root":QA.parent.relative_to(ROOT).as_posix()}
    RECEIPT.write_text(json.dumps(receipt,indent=2,ensure_ascii=False)+"\n",encoding="utf-8")
    print(RECEIPT.read_text(encoding="utf-8"))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--target", choices=VERSIONS, default="p1l")
    configure(parser.parse_args().target)
    main()
