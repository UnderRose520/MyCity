"""Stage the sealed reference and test the current working tree in isolated profiles."""
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from test_mobile_ui import ENGINE, ROOT

PRE = ROOT / "build/InterchangeStudio-0.3.8-source.zip"
QA = ROOT / ".local/qa/p1i/merge"
SUITES = ("merge_siblings", "manual_through", "manual_locator", "single_mouth", "single_controls",
          "regression_edit", "regression_risk", "regression_safe", "road_draft", "road_guard",
          "lane_joint", "mouth_edges", "sibling", "tail_seam", "network_local", "controller_guard",
          "custom_passage", "port_guard", "lanes", "road_section", "nodes", "studio", "inspect",
          "layout", "link_safety", "pick_index", "chunk_mesh", "sibling_legacy", "guard_repro",
          "inspect_local", "traffic_local", "movement_slice", "tail_index", "curve_precision")


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def run(dest, name, project=ROOT):
    profile = dest / name
    profile.mkdir()
    env = os.environ.copy()
    for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
        (profile / key).mkdir()
        env[key] = str(profile / key)
    suite = "merge_siblings" if name == "before" else name
    args = [ENGINE, "--headless", "--path", project, "--audio-driver", "Dummy",
            "--script", f"res://tests/{suite}_test.gd"]
    if name == "before":
        args.extend(["--", "before"])
    if name == "inspect":
        args.extend(["--", "--sweep"])
    if name == "link_safety":
        args.extend(["--", "--profile-output"])
    task = subprocess.run(args, env=env, cwd=project, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, timeout=240)
    msg = task.stdout.decode("utf8", "replace").replace("\r\n", "\n")
    (profile / "test.log").write_text(msg + f"\nexit={task.returncode}\n", encoding="utf8")
    last = msg.strip().splitlines()[-1] if msg.strip() else ""
    ok = not task.returncode and not re.search(r"(ERROR:|WARNING:|FAIL )", msg)
    print(name, task.returncode, last[:140], flush=True)
    return bool(ok and last.startswith(suite) and (
        re.search(r"passed=[1-9]\d*\s+fail(?:ed|ures)=0\b", last) or
        re.fullmatch(r"layout checks [1-9]\d* failures 0", last) or
        re.fullmatch(r"chunk_mesh_test comparisons=[1-9]\d* failures=0", last) or
        last in ("road_section_test failures=0", "guard_repro_test reproduced=true failed=0")))


def baseline(dest):
    assert digest(PRE) == "5b02a1b921634b73c4430b20c5b0db7d2cb0f069deb3e5a06d63c0542345d11d"
    with tempfile.TemporaryDirectory(dir=dest) as tmp:
        stage = Path(tmp)
        with ZipFile(PRE) as z:
            assert all((stage / f).resolve().is_relative_to(stage) for f in z.namelist())
            z.extractall(stage)
        shutil.copy2(ROOT / "tests/merge_siblings_test.gd", stage / "tests")
        return run(dest, "before", stage)


def main():
    QA.mkdir(parents=True, exist_ok=True)
    dest = Path(tempfile.mkdtemp(dir=QA, prefix="checks-"))
    print(dest, flush=True)
    tests = sys.argv[1:] or ["before", *SUITES]
    files = [p for d in ("core", "view", "ui", "tests") for p in (ROOT / d).rglob("*.gd")]
    files += [ROOT / "project.godot", ROOT / "main.gd", *sorted((ROOT / "tests/mouth_history").glob("*.json"))]
    sources = {file.relative_to(ROOT).as_posix(): digest(file) for file in files}
    (dest / "source.json").write_text(json.dumps(sources, indent=2), encoding="utf8")
    checks = {}
    for suite in tests:
        checks[suite] = baseline(dest) if suite == "before" else run(dest, suite)
        (dest / "checks.json").write_text(json.dumps(checks, indent=2), encoding="utf8")
    if checks.get("before") and checks.get("merge_siblings"):
        folders = [dest / name / "APPDATA/InterchangeStudio" for name in ("before", "merge_siblings")]
        result = subprocess.run([sys.executable, "-B", "-X", "utf8", ROOT / "tools/measure_merges.py",
                                 *folders], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        (dest / "measure.log").write_bytes(result.stdout + f"\nexit={result.returncode}\n".encode())
        result.check_returncode()
    assert all(digest(ROOT / name) == sha for name, sha in sources.items()), "Source changed during test"
    if not all(checks.values()):
        raise SystemExit("Review " + str([k for k, v in checks.items() if not v]))


if __name__ == "__main__":
    main()
