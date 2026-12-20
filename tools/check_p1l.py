"""Run P1L–P1R geometry checks in fresh profiles, from the project or its source ZIP."""
from datetime import datetime
import json
import os
from pathlib import Path
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
ENGINE = os.environ.get("P1_GODOT", r"E:\Godot\Godot_v4.7.2-stable_win64_console.exe")
CHECKS = ("tail_index", "tail_grade", "tail_height_safety", "link_safety", "grade_repair", "curb_roundtrip", "curb", "tail_seam",
          "branch_tail_transaction", "inspect_local", "inspect", "ramp_supports",
          "road_guard", "sibling", "merge_siblings", "curve_precision", "refit_direction", "skew102_replay",
          "fly_retry_family", "mesh_locality", "direct_grade_offer")


def profile(folder):
    folder.mkdir()
    env = os.environ.copy()
    for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
        dest = folder / key
        dest.mkdir()
        env[key] = str(dest)
    return env


def ensure_imported(target):
    if any((ROOT / ".godot/imported").glob("mark.svg-*.ctex")):
        return
    folder = target / "import"
    env = profile(folder)
    prefs = Path(env["APPDATA"]) / "Godot/editor_settings-4.7.tres"
    prefs.parent.mkdir()
    prefs.write_text('[gd_resource type="EditorSettings" format=3]\n\n[resource]\n'
                     'export/android/shutdown_adb_on_exit = false\n', encoding="utf8")
    result = subprocess.run([ENGINE, "--headless", "--path", str(ROOT), "--import"],
                            cwd=ROOT, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=180)
    log = folder / "import.log"
    log.write_bytes(result.stdout)
    if result.returncode or b"ERROR:" in result.stdout or not any((ROOT / ".godot/imported").glob("mark.svg-*.ctex")):
        raise RuntimeError(f"Review {log}")


def check(name, target):
    folder = target / name
    env = profile(folder)
    script = name if name == "skew102_replay" else name + "_test"
    param = ("res://tests/fixtures/skew102_retry_raw.json"
             if name in ("refit_direction", "skew102_replay") else "--profile-output")
    args = [ENGINE, "--headless", "--path", str(ROOT), "--script",
            f"res://tests/{script}.gd", "--", param]
    if name == "inspect":
        args.append("--sweep")
    result = subprocess.run(args, cwd=ROOT, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=360)
    log = folder / "test.log"
    text = result.stdout.decode("utf8", "replace").replace("\r\n", "\n")
    log.write_text(text + f"\nexit={result.returncode}\n", encoding="utf8")
    ok = re.search(r"(?m)^" + name + r"(?:_test)?\s+.*?passed=[1-9]\d*\s+failed=0\b.*$", text)
    summary = ok.group().split(" outcome=")[0] if ok else ""
    if name == "refit_direction":
        line = next((s for s in text.splitlines() if s.startswith("refit_direction_test ")), "")
        details = json.loads(line.partition(" ")[2] or "{}")
        if details.get("passed", 0) > 0 and details.get("failed") == 0:
            summary = f"refit_direction_test passed={details['passed']} failed=0"
    if result.returncode or not summary or any(s in text for s in ("ERROR:", "WARNING:", "FAIL ")):
        raise RuntimeError(f"Review {log}")
    print(summary, flush=True)


if __name__ == "__main__":
    root = ROOT / ".local/qa/p1l_checks" / datetime.now().strftime("%Y%m%d-%H%M%S-%f")
    root.mkdir(parents=True)
    print(root, flush=True)
    ensure_imported(root)
    for suite in CHECKS:
        check(suite, root)
