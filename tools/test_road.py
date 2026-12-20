"""新道路引擎回归：无头单元/场景测试 + 带渲染截图（隔离 APPDATA）。

用法（项目根目录）：
    python -X utf8 tools/test_road.py            # 全部
    python -X utf8 tools/test_road.py headless   # 只跑无头
    python -X utf8 tools/test_road.py render     # 只跑截图
环境变量 P1_GODOT 可覆盖引擎路径。截图写入 .local/qa/road/<时间戳>/。
判定：退出码 0、输出含 "failures 0"、无 SCRIPT ERROR / ERROR。见 docs/road/07 §1。
"""
from pathlib import Path
import os
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
ENGINE = os.environ.get("P1_GODOT", r"E:\Godot\Godot_v4.7.2-stable_win64_console.exe")
HEADLESS = [
    "road_compile", "road_network", "road_junction", "road_snapper",
    "road_lanes", "road_planner", "road_phase2", "road_phase3",
    "road_phase4", "road_interchange", "road_studio", "road_bench",
]
RENDER = [
    ("desk", "1440x900", "zh"),
    ("narrow_zh", "844x390", "zh"),
    ("narrow_en", "844x390", "en"),
]


def _env(tmp: Path) -> dict:
    env = os.environ.copy()
    for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
        folder = tmp / key
        folder.mkdir(parents=True, exist_ok=True)
        env[key] = str(folder)
    return env


def _verdict(name: str, text: str, code: int) -> bool:
    bad = [l for l in text.splitlines() if ("SCRIPT ERROR" in l or l.startswith("ERROR:")) and "FAIL:" not in l]
    fails = [l for l in text.splitlines() if "FAIL:" in l]
    summary = [l for l in text.splitlines() if " checks " in l and " failures " in l]
    ok = code == 0 and summary and summary[-1].endswith("failures 0") and not bad and not fails
    print(f"[{'PASS' if ok else 'FAIL'}] {name}: {summary[-1] if summary else '(no summary)'} exit={code}")
    for l in (bad + fails)[:12]:
        print("    " + l)
    return bool(ok)


def run_headless(name: str) -> bool:
    with tempfile.TemporaryDirectory(prefix="roadqa-", ignore_cleanup_errors=True) as tmp:
        args = [ENGINE, "--headless", "--path", str(ROOT), "--audio-driver", "Dummy", "--script", f"res://tests/{name}_test.gd"]
        r = subprocess.run(args, cwd=ROOT, env=_env(Path(tmp)), timeout=600, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        text = r.stdout.decode("utf8", errors="replace")
    (ROOT / ".local/qa/road").mkdir(parents=True, exist_ok=True)
    (ROOT / ".local/qa/road" / f"{name}.log").write_text(text, encoding="utf8")
    return _verdict(name, text, r.returncode)


def run_render(out: Path, prefix: str, size: str, lang: str) -> bool:
    engine = Path(ENGINE)
    gui = engine.with_name(engine.name.replace("_console.exe", ".exe"))
    with tempfile.TemporaryDirectory(prefix="roadqa-", ignore_cleanup_errors=True) as tmp:
        log = Path(tmp) / "engine.log"
        rel = out.relative_to(ROOT).as_posix()
        args = [str(gui), "--path", str(ROOT), "--audio-driver", "Dummy", "--rendering-driver", "opengl3",
                "--resolution", size, "--max-fps", "30", "--log-file", str(log),
                "--script", "res://tests/road_render_test.gd", "--",
                f"--out=res://{rel}", f"--size={size}", f"--lang={lang}", f"--prefix={prefix}"]
        options = {}
        desk = None
        if os.name == "nt":
            import ctypes
            from ctypes import wintypes as wt
            user = ctypes.WinDLL("user32", use_last_error=True)
            user.CreateDesktopW.argtypes = [wt.LPCWSTR, wt.LPCWSTR, wt.LPVOID, wt.DWORD, wt.DWORD, wt.LPVOID]
            user.CreateDesktopW.restype = wt.HANDLE
            user.CloseDesktop.argtypes = [wt.HANDLE]
            start = subprocess.STARTUPINFO()
            start.lpDesktop = "RoadQA" + str(os.getpid())
            desk = user.CreateDesktopW(start.lpDesktop, None, None, 0, 0x1FF, None)
            if not desk:
                raise ctypes.WinError(ctypes.get_last_error())
            options = {"startupinfo": start, "creationflags": subprocess.CREATE_NO_WINDOW}
        try:
            r = subprocess.run(args, cwd=ROOT, env=_env(Path(tmp)), timeout=600, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, **options)
        finally:
            if desk:
                user.CloseDesktop(desk)
        text = log.read_text(encoding="utf8") if log.exists() else r.stdout.decode("utf8", errors="replace")
    (out / f"{prefix}.log").write_text(text, encoding="utf8")
    return _verdict(f"road_render[{prefix} {size} {lang}]", text, r.returncode)


def main() -> int:
    which = sys.argv[1] if len(sys.argv) > 1 else "all"
    ok = True
    if which in ("all", "headless"):
        for name in HEADLESS:
            ok = run_headless(name) and ok
    if which in ("all", "render"):
        out = ROOT / ".local/qa/road" / time.strftime("%Y%m%d_%H%M%S")
        out.mkdir(parents=True, exist_ok=True)
        for prefix, size, lang in RENDER:
            ok = run_render(out, prefix, size, lang) and ok
        print("screenshots:", out)
    print("ROAD QA", "PASS" if ok else "FAIL")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
