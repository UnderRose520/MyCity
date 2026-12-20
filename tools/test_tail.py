"""Isolated, paired full-width seam measurement and public touch replays."""
from pathlib import Path
from zipfile import ZipFile
import hashlib, json, os, subprocess, sys, tempfile
from test_mobile_ui import ENGINE, ROOT, test

Q = ROOT / ".local/qa/p1i/release"
PRE = ROOT / "build/InterchangeStudio-0.3.7-source.zip"
PRE_HASH = "4b1560a66b3c45948e1e34f10fc8d62595b9c5b4bf504d05753f4441af8390be"

def geometry(project, name, legacy):
    dest=Q/name
    env=os.environ.copy()
    for key in ("APPDATA","LOCALAPPDATA","TEMP","TMP"):
        path=dest/key
        path.mkdir(parents=True,exist_ok=True)
        env[key]=str(path)
    args=[ENGINE,"--path",project,"--headless","--audio-driver","Dummy",
        "--script","res://tests/tail_seam_test.gd"]
    if legacy:args+=["--","base"]
    r=subprocess.run(args,cwd=project,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=120)
    log=r.stdout.decode("utf8","replace").replace("\r\n","\n")
    (dest/"tail_seam.log").write_text(log+f"\nexit={r.returncode}\n",encoding="utf8")
    assert not r.returncode and "joints=22" in log and "failed=0" in log
    assert not any(s in log for s in ("WARNING:", "ERROR:", "FAIL "))
    data=json.loads((dest/"APPDATA/InterchangeStudio/measure.json").read_text(encoding="utf8"))
    rows=data["rows"]
    result={"cases":len(data["cases"]),"joints":len(rows),"missing":sum(t["missing"] for t in rows),
        "paired":sum(len(t["pairs"]) for t in rows),"rejected":[t[0] for t in data["rejects"] if t[0]!="single"]}
    for kind in ("lane","white","rail","deck"):
        ends=[v for t in rows for v in t["lanes"]] if kind=="lane" else [
            p["actual"] for t in rows for p in t["sides"] if p["part"]==kind and "actual" in p]
        result[kind]=dict(samples=len(ends),max_mm=max((x["gap"]*1000 for x in ends),default=None),
            max_degrees=max((x["degrees"] for x in ends),default=None))
        if not legacy:
            assert len(ends)==(59 if kind=="lane" else 44)
            assert result[kind]["max_mm"]<=5 and result[kind]["max_degrees"]<=0.5
    print(name,result,flush=True)
    return result,[r["case"] for r in rows]

def paired():
    Q.mkdir(parents=True,exist_ok=True)
    assert hashlib.sha256(PRE.read_bytes()).hexdigest()==PRE_HASH
    with tempfile.TemporaryDirectory(dir=Q,prefix="archive-") as tmp:
        project=Path(tmp)
        with ZipFile(PRE) as z:
            assert all((project/p).resolve().is_relative_to(project) for p in z.namelist())
            z.extractall(project)
        # The archived renderer has no _edge_blocked. Dynamic dispatch avoids
        # resolving the method in the unused new-only counterexample.
        script=(ROOT/"tests/tail_seam_test.gd").read_text(encoding="utf8")
        (project/"tests/tail_seam_test.gd").write_text(script.replace("view._edge_blocked(", 'view.call("_edge_blocked",'),encoding="utf8")
        before,old_cases=geometry(project,"seam_old",True)
    after,new_cases=geometry(ROOT,"seam_new",False)
    assert old_cases==new_cases and after["paired"]==59 and after["missing"]==0
    (Q/"seams.json").write_text(json.dumps(dict(before=before,after=after),indent=2),encoding="utf8")

def core():
    for name in ("layout inspect lanes nodes road_section road_guard road_draft controller_guard "
                 "lane_joint custom_passage link_safety network_local pick_index chunk_mesh mouth_edges "
                 "sibling sibling_legacy guard_repro inspect_local traffic_local").split():
        test(name,"core",["--headless"]+(["--","--sweep"] if name=="inspect" else []))

def branches():
    test("branch_touch","branches")
    test("branch_mesh","branches",["--headless","--","res://.local/qa/p1i/release/touch/render"])
    old=ROOT/".local/qa/p1f/touch/previous/.local/qa/p1f/touch/logic/previous"
    subprocess.run([sys.executable,"-X","utf8",ROOT/"tools/branch_compare.py",Q/"touch/render",old,
                    Q/"touch/formal.json"],check=True)
    test("branch_touch","reject",["--headless","--","--reject"])

if __name__=="__main__":
    for action in sys.argv[1:] or ["paired","core","touch","continuous","branches"]:
        {"paired":paired,"core":core,"touch":lambda:test("tail_touch","touch"),
         "continuous":lambda:test("continuous","continuous"),"branches":branches}[action]()
