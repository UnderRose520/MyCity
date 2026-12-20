"""Run GUI replays without touching prior release evidence or personal profiles."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import test_mobile_ui as ui
from test_merges import QA, ROOT, digest


def main():
    QA.mkdir(exist_ok=True, parents=True)
    out = Path(tempfile.mkdtemp(dir=QA, prefix="touch-"))
    print(out, flush=True)
    suites = sys.argv[1:] or ["merge_touch", "curve_ui", "mobile", "branch_touch", "tail_touch", "continuous"]
    with tempfile.TemporaryDirectory(dir=out) as td:
        stage = Path(td)
        for f in ("main.tscn", "project.godot", "main.gd", "main.gd.uid"):
            shutil.copy2(ROOT / f, stage)
        for d in ("core", "ui", "view", "tests"):
            shutil.copytree(ROOT / d, stage / d)
        files = {p.relative_to(stage).as_posix(): digest(p) for p in stage.rglob("*")
                 if p.is_file() and p.suffix != ".import"}
        (out / "source.json").write_text(json.dumps(files, indent=2), encoding="utf8")
        env = os.environ.copy()
        for key in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
            (out / key).mkdir()
            env[key] = str(out / key)
        run = subprocess.run([ui.ENGINE, "--headless", "--path", td, "--import"],
                             cwd=stage, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
        (out / "import.log").write_bytes(run.stdout + f"\nexit={run.returncode}\n".encode())
        assert not run.returncode and b"ERROR:" not in run.stdout
        for uid in (stage / "tests").glob("*.gd.uid"):
            target = ROOT / "tests" / uid.name
            if not target.exists() and target.with_suffix("").exists():
                shutil.copy2(uid, target)
        ui.ROOT, ui.QA = stage, out / "logs"
        failed = []
        try:
            for spec in suites:
                name, *args = spec.split(":")
                options = ["--" + a for a in args]
                if name == "branch_touch":
                    options.append("--reject")
                try:
                    ui.test(name, "render", (["--"] + options) if options else [])
                    assert "failed=0" in (ui.QA / "render" / (name + ".log")).read_text(encoding="utf8")
                except (SystemExit, AssertionError, subprocess.TimeoutExpired) as error:
                    print(name, str(error), flush=True)
                    failed.append(name)
        finally:
            captures = stage / ".local/qa/p1i/release"
            if captures.exists():
                shutil.copytree(captures, out / "captures")
        assert all(digest(stage / name) == sha for name, sha in files.items()), "Staged source drift"
        if failed:
            raise SystemExit("Review " + str(failed))


if __name__ == "__main__":
    main()
