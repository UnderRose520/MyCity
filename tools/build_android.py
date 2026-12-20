"""Build and verify the independent ARM64 touch APK. Does not install it."""
from concurrent.futures import ThreadPoolExecutor
from hashlib import sha256
from pathlib import Path
import os
import shutil
import struct
import subprocess
import tempfile
import time
from urllib.request import Request, urlopen
from zipfile import ZipFile
import zlib

ROOT = Path(__file__).resolve().parents[1]
QA = ROOT / ".local/qa/p1i/release/android"
APPDATA = QA / "appdata"
GODOT = Path(os.environ.get("P1_GODOT", r"E:\Godot\Godot_v4.7.2-stable_win64_console.exe"))
PLAYER = Path(r"D:\Unity\Install\Unity 6000.6.11f1\Editor\Data\PlaybackEngines\AndroidPlayer")
SDK = Path(os.environ.get("P1_ANDROID_SDK", PLAYER / "SDK"))
JAVA = Path(os.environ.get("P1_JDK", PLAYER / "OpenJDK"))
TOOLS = SDK / "build-tools/36.0.0"
APK = ROOT / "build/InterchangeStudio-0.3.9.apk"
TEMPLATE = APPDATA / "Godot/export_templates/4.7.2.stable/android_debug.apk"
TEMPLATE_HASH = "59e0073f0fa59f552684a861d8f4266b0b34b488a140d6657eac7dd70d1a0a0d"
ARCHIVE = ("https://godot-releases.nbg1.your-objectstorage.com/"
           "4.7.2-stable/Godot_v4.7.2-stable_export_templates.tpz")


def download_android_template():
    # In the pinned official 4.7.2 Windows-compatible TPZ, the first entry
    # is the non-Mono Android template. Avoid a 1.28 GB multi-platform fetch.
    chunk = 4194304
    length = 125834961

    def fetch(start):
        stop = min(start + chunk, length)
        req = Request(ARCHIVE, headers={"Range": f"bytes={start}-{stop-1}"})
        for i in range(4):
            try:
                with urlopen(req, timeout=45) as res:
                    if res.status != 206:
                        raise ValueError("HTTP Range required")
                    data = res.read(chunk + 1)
                    if len(data) != stop-start:
                        raise ValueError("Incomplete template chunk")
                    return data
            except OSError:
                if i == 3:
                    raise
                time.sleep(i + 1)

    with ThreadPoolExecutor(6) as pool:
        raw = b"".join(pool.map(fetch, range(0, length, chunk)))
    head = struct.unpack("<4s5H3I2H", raw[:30])
    if raw[30:30+head[-2]] != b"templates/android_debug.apk":
        raise ValueError("Unexpected Godot template archive")
    data = zlib.decompress(raw[30+head[-2]+head[-1]:], -15)
    if sha256(data).hexdigest() != TEMPLATE_HASH:
        raise ValueError("Template SHA-256 mismatch")
    TEMPLATE.write_bytes(data)


def build():
    for tool in (GODOT, JAVA / "bin/java.exe", JAVA / "bin/keytool.exe",
                 TOOLS / "aapt.exe", TOOLS / "lib/apksigner.jar", SDK / "platform-tools/adb.exe"):
        if not tool.is_file():
            raise FileNotFoundError(tool)
    TEMPLATE.parent.mkdir(parents=True, exist_ok=True)
    cached = ROOT / ".local/qa/android" / TEMPLATE.relative_to(QA)
    if not TEMPLATE.exists() and cached.exists() and sha256(cached.read_bytes()).hexdigest() == TEMPLATE_HASH:
        shutil.copy2(cached,TEMPLATE)
    APK.parent.mkdir(exist_ok=True)
    if not TEMPLATE.is_file():
        download_android_template()
    if sha256(TEMPLATE.read_bytes()).hexdigest() != TEMPLATE_HASH:
        raise ValueError("Expected standard Godot 4.7.2 stable Android debug template")
    (TEMPLATE.parent / "version.txt").write_text("4.7.2.stable\n", encoding="utf-8")
    env = os.environ.copy()
    env.update(APPDATA=str(APPDATA), LOCALAPPDATA=str(QA / "localdata"),
               TEMP=str(QA / "tmp"), TMP=str(QA / "tmp"), JAVA_HOME=str(JAVA),
               ANDROID_HOME=str(SDK), ANDROID_SDK_ROOT=str(SDK),
               ANDROID_USER_HOME=str(QA / "android-user"))
    for key in ("LOCALAPPDATA", "TEMP", "ANDROID_USER_HOME"):
        Path(env[key]).mkdir(exist_ok=True)
    settings = APPDATA / "Godot/editor_settings-4.7.tres"
    settings.write_text(
        '[gd_resource type="EditorSettings" format=3]\n\n[resource]\n'
        'export/android/shutdown_adb_on_exit = false\n'
        f'export/android/java_sdk_path = "{JAVA.as_posix()}"\n'
        f'export/android/android_sdk_path = "{SDK.as_posix()}"\n',
        encoding="utf-8")

    def run(name, cmd):
        task = subprocess.run(cmd, env=env, cwd=ROOT, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, timeout=180)
        log = task.stdout.decode("utf-8", "replace").replace("\r\n","\n")
        (QA / (name+".log")).write_text(log, encoding="utf-8")
        if task.returncode or "SCRIPT ERROR:" in log or "\nERROR:" in log:
            raise RuntimeError(f"{name} failed, see {QA / (name+'.log')}")
        return log

    # Isolate import and build caches from the live editor. Nothing in the
    # working copy is resaved, including the presets and project settings.
    with tempfile.TemporaryDirectory(prefix="stage-", dir=QA) as td:
        staging = Path(td)
        project = staging / "project"
        project.mkdir()
        for source in ROOT.iterdir():
            if source.name.startswith(".") or source.name in {"tests","tools","build"}:
                continue
            if source.is_dir():
                shutil.copytree(source, project / source.name)
            elif source.suffix not in {".md", ".log", ".apk", ".exe"}:
                shutil.copy2(source, project / source.name)
        candidate = staging / APK.name
        # Android needs mobile texture variants. Enable them in this isolated
        # staging project only, while leaving project.godot untouched.
        staged = project / "project.godot"
        config = staged.read_text(encoding="utf-8")
        if "textures/vram_compression/import_etc2_astc=true" not in config:
            config = config.replace("textures/vram_compression/import_etc2_astc=false", "")
            staged.write_text(config.replace("[rendering]", "[rendering]\ntextures/vram_compression/import_etc2_astc=true", 1), encoding="utf-8")
        command = [GODOT, "--headless", "--path", project]
        run("import", [*command, "--import"])
        run("export", [*command, "--export-debug", "Android P1", candidate])
        manifest = run("manifest", [TOOLS / "aapt.exe","dump","badging",candidate])
        if not all(field in manifest for field in ("package: name='org.interchangestudio.touch.p1i'",
                "versionCode='11'", "versionName='0.3.9-p1i'", "application-label:'互通工坊 P1I'")):
            raise ValueError("Unexpected package name")
        with ZipFile(candidate) as archive:
            names = archive.namelist()
            abis = {s.split("/")[1] for s in names if s.startswith("lib/") and s.endswith(".so")}
            if abis != {"arm64-v8a"} or any(s.startswith(("assets/tests/", "assets/build/",
                    "assets/.local/", "assets/tools/")) for s in names):
                raise ValueError("Unexpected APK contents")
        signature = run("signature", [JAVA / "bin/java.exe", "-jar", TOOLS / "lib/apksigner.jar",
                                      "verify","--verbose",candidate])
        if "Verified using v2 scheme (APK Signature Scheme v2): true" not in signature:
            raise ValueError("Expected APK v2 signature")
        run("alignment",[TOOLS / "zipalign.exe","-c","-P","16","4",candidate])
        os.replace(candidate,APK)
    print(manifest.splitlines()[0])
    print("\n".join(line for line in signature.splitlines() if line.startswith("Verified using v")))
    print("ARM64 debug APK", APK, APK.stat().st_size)
    print("SHA-256",sha256(APK.read_bytes()).hexdigest())


if __name__=="__main__":
    build()
