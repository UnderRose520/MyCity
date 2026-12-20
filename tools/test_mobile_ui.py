"""Re-run compact UI checks with personal blueprints and old evidence isolated."""
from pathlib import Path
import json
import os
import subprocess
import tempfile
import hashlib
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
QA = ROOT / ".local/qa/p1i/release/ui"
ENGINE = os.environ.get("P1_GODOT", r"E:\Godot\Godot_v4.7.2-stable_win64_console.exe")
RUN = os.environ.get("CITY_UI_RUN","")
if RUN:
    if not RUN.replace("_","").isalnum() or RUN=="p1i":
        raise ValueError("Choose a fresh QA directory name")
    QA = ROOT / ".local/qa" / RUN / "release/ui"

def replay_script(name):
    script = f"tests/{name}_test.gd"
    if not RUN:
        return "res://"+script
    # Keep inherited tests in the project. Only relocate the entry point's
    # screenshot and report paths, leaving frozen release evidence intact.
    target=QA.parent/"scripts"/(name+"_test.gd")
    target.parent.mkdir(parents=True,exist_ok=True)
    target.write_bytes((ROOT/script).read_bytes().replace(
        b".local/qa/p1i/release/",f".local/qa/{RUN}/release/".encode()))
    if name=="standard_height":
        original=replay_script("mobile")
        target.write_bytes(target.read_bytes().replace(b"res://tests/mobile_test.gd",original.encode()))
    return "res://"+target.relative_to(ROOT).as_posix()

def test(name, category, extra=()):
    target=QA/category
    target.mkdir(parents=True,exist_ok=True)
    # Godot may finish asynchronously flushing its isolated shader cache on
    # Windows after the process exits. Keep the replay verdict and logs even
    # when that final cache file briefly prevents temporary-profile cleanup.
    with tempfile.TemporaryDirectory(dir=QA,prefix="profile-",ignore_cleanup_errors=True) as tmp:
        env=os.environ.copy()
        for key in ("APPDATA","LOCALAPPDATA","TEMP","TMP"):
            folder=Path(tmp)/key
            folder.mkdir()
            env[key]=str(folder)
        profile=Path(env["APPDATA"])/"InterchangeStudio"
        profile.mkdir()
        (profile/"language.cfg").write_text('[ui]\nlanguage="zh"\n',encoding="utf8")
        args=[ENGINE,"--path",str(ROOT),"--audio-driver","Dummy","--resolution","1440x900",
            "--position","-1800,-1800","--script",replay_script(name),*extra]
        options={}
        if os.name=="nt" and "--headless" not in extra:
            # Isolate touch emulation from OS cursor motion and unrelated desktop input.
            engine=Path(ENGINE)
            args[0]=str(engine.with_name(engine.name.replace("_console.exe",".exe")))
            # A previous run may have a longer log. Give this run a fresh file.
            engine_log=Path(tmp)/(name+"-engine.log")
            args[args.index("--position"):args.index("--script")]=["--max-fps","30","--log-file",str(engine_log)]
            import ctypes
            from ctypes import wintypes as wt
            user=ctypes.WinDLL("user32",use_last_error=True)
            user.CreateDesktopW.argtypes=[wt.LPCWSTR,wt.LPCWSTR,wt.LPVOID,wt.DWORD,wt.DWORD,wt.LPVOID]
            user.CreateDesktopW.restype=wt.HANDLE
            user.CloseDesktop.argtypes=[wt.HANDLE]
            start=subprocess.STARTUPINFO()
            start.lpDesktop="InterchangeQA"+str(os.getpid())
            desk=user.CreateDesktopW(start.lpDesktop,None,None,0,0x1ff,None)
            if not desk:raise ctypes.WinError(ctypes.get_last_error())
            options={"startupinfo":start,"creationflags":subprocess.CREATE_NO_WINDOW}
        try:
            result=subprocess.run(args,cwd=ROOT,env=env,timeout=1300,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,**options)
        finally:
            if options:user.CloseDesktop(desk)
        text=engine_log.read_text(encoding="utf8") if options else result.stdout.decode("utf8",errors="replace")
    log=target/(name+".log")
    log.write_text(text+f"\nexit={result.returncode}\n",encoding="utf8")
    print(log,text.strip().splitlines()[-1] if text.strip() else "(empty)",flush=True)
    summary="layout checks " if name=="layout" else name+"_test "
    if result.returncode or summary not in text or any(s in text for s in ("ERROR:","SCRIPT ERROR","FAIL ","WARNING:")):
        raise SystemExit(f"Review {log}")

def verify_draft_lift():
    """Keep the lift, hazard and repeat-gesture reports separate."""
    if not RUN:
        raise ValueError("Set CITY_UI_RUN to a fresh directory for --draft-lift")
    suites = (("lift", [], 24), ("risk", ["--", "--risk"], 12), ("ten", ["--", "--ten"], 156))
    if (QA.parent / "draft_lift").exists():
        raise FileExistsError("Choose a new CITY_UI_RUN to preserve earlier replays")
    for mode, args, count in suites:
        test("draft_lift", "logs/" + mode, args)
        root = QA.parent / "draft_lift/render" / mode
        data = json.loads((root / "report.json").read_text(encoding="utf8"))
        assert data["passed"] and not data["failed"] and not data["misses"]
        assert len(data["builds"]) == count
        assert len({r["case"] for r in data["builds"]}) == 12
        assert all(r["camera_stable"] and r["preview_matches"] for r in data["builds"])
        assert len(list(root.glob("*.png"))) == data["screenshots"] > 0
        if mode == "risk":
            assert len(data["tail"]) == 24
            assert all(r["checks"] and r["peak"] <= 10 < r["original_peak"] for r in data["tail"])
        if mode == "ten":
            for phase, picks, confirms in (("ten", 20, 10), ("ordinary", 6, 3)):
                rows = [r for r in data["counts"] if r["phase"] == phase]
                assert len(rows) == 12
                assert all(r["tool_entries"] == 1 and not r["menu"] and not r["retries"]
                           and r["picks"] == picks and r["confirms"] == confirms for r in rows)
        else:
            files = [r for r in data["evidence"] if "hash" in r]
            assert len(files) == count and all(r["preview"] == r["actual"] for r in files)
            for row in files:
                label = "curve" if row["phase"] == "spline" else row["phase"]
                plan = root / f"{row['case']}_{label}_plan.json"
                assert hashlib.sha256(plan.read_bytes()).hexdigest() == row["hash"]
                assert row["from"] != row["to"]
            assert all(r["max_dy_error"] < 0.0001 and r["max_plan_error"] < 0.0001
                       for r in data["evidence"] if "delta_y" in r)
    print("Draft lift regression OK", flush=True)

def compare_previous():
    """Replay the previous UI over precisely the same scene, without editing the archive."""
    archive=ROOT/"build/InterchangeStudio-0.3.2-source.zip"
    assert hashlib.sha256(archive.read_bytes()).hexdigest()=="5d08ea1ca7e06d98d276a719792e136ae4e302a8075849b7e7a64c18b0f82c70"
    staging=QA.parent/"previous"
    staging.mkdir(parents=True,exist_ok=True)
    with zipfile.ZipFile(archive) as source:
        for name in ("mobile.gd","pocket_icons.gd","touch_map.gd"):
            script=source.read("ui/"+name)
            script=script.replace(b"res://ui/pocket_icons.gd",("res://"+staging.relative_to(ROOT).as_posix()+"/pocket_icons.gd").encode())
            (staging/name).write_bytes(script)
    test("p1c","baseline",["--","--before"])
    def records(version):
        data=json.loads((QA.parent/version/"report.json").read_text(encoding="utf8"))
        assert data["failed"]==0
        return {(p["case"],p["page"]):p for p in data["pages"]}
    before,after=records("before"),records("after")
    assert len(before)==72
    rows=[]
    for key,old in before.items():
        new=after[key]
        assert all(old[k]==new[k] for k in ("camera","span","safe")),key
        rows.append(dict(case=key[0],page=key[1],before=old["active_map_fraction"],after=new["active_map_fraction"]))
    (QA.parent/"compare.json").write_text(json.dumps(rows,indent=2),encoding="utf8")
    print("Same view comparisons",len(rows))

if __name__=="__main__" and sys.argv[1:]==["--draft-lift"]:
    verify_draft_lift()
elif __name__=="__main__" and sys.argv[1:]==["--compare"]:
    compare_previous()
elif __name__=="__main__":
    if "--legacy-ui" not in sys.argv:test("mainlines","logs")
    mainlines=json.loads((QA.parent/"mainlines/render/report.json").read_text(encoding="utf8"))
    assert not mainlines["failed"] and len(mainlines["port_checks"])>=62
    pairs=[r for r in mainlines["reuse"] if r["kind"]=="pair"]
    links=[r for r in mainlines["reuse"] if r["kind"]=="link"]
    assert len(pairs)==120 and all(r["camera_stable"] and r["retained"] and r["ready"] for r in pairs)
    assert len(links)==36 and all(r["reachable"]==4+r["iteration"] for r in links)
    assert all(r["issues"]==0 and r["remains_active"] for r in links)
    assert all(r["corrected"]["ok"] for r in mainlines["safety"])
    assert {v["risk"]["code"] for v in mainlines["safety"]}>={"grade","surface_gap","support"}
    assert all(len(r["joints"])==2 and not any(j["code"] for j in r["joints"]) for r in links)
    repicks=[r["repick"]["audit"]["ok"] for r in mainlines["safety"] if "repick" in r]
    assert any(repicks) and not all(repicks)
    test("desktop_ports","logs")
    if "--legacy-ui" not in sys.argv:test("curve_ui","logs")
    curve=json.loads((QA.parent/"curve/render/report.json").read_text(encoding="utf8"))
    assert not curve["failed"] and len(curve["ramps"])==len(curve["rejected"])==12
    assert all(r["points_equal"] and not r["audit"]["issues"] and r["grade_percent"]<10 for r in curve["ramps"])
    if "--legacy-ui" not in sys.argv:test("p1c","logs")
    test("mobile","sizes")
    test("plan_locale","locale")
    test("touch_map","logs",["--headless"])
    test("i18n","logs",["--","--capture"])
    test("studio","logs",["--headless"])
    test("edit","logs",["--","--shots"])
    extra=json.loads((QA.parent/"after/report.json").read_text(encoding="utf8"))
    assert not extra["failed"] and len(extra["builds"])==12 and extra["screenshots"]>=192
    data=json.loads((QA/"sizes/mobile-report.json").read_text(encoding="utf8"))
    assert not data["failed"] and data["screenshots"]>=194
    assert len(data["button_events"])==data["clicks"]>=780
    for scene in data["pages"]:
        if scene["page"]=="overview":
            assert scene["visible_buttons"]<=5 and scene["active_map_fraction"]>=0.90,scene
    print("UI regression OK",data["clicks"],"button taps",data["screenshots"],"screenshots")
