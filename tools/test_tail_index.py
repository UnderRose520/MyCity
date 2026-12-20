"""Check endpoint indexing against the sealed build and the current source."""
import hashlib, json, os, shutil, subprocess, tempfile, sys
from pathlib import Path
from zipfile import ZipFile
import test_mobile_ui as ui

ROOT=ui.ROOT
Q=ROOT/".local/qa/p1i"
PRE=ROOT/"build/InterchangeStudio-0.3.8-source.zip"

def measure(source, label, mode):
    dest=Q/label/mode
    env=os.environ.copy()
    for k in ("APPDATA","LOCALAPPDATA","TEMP","TMP"):
        p=dest/k
        p.mkdir(parents=True,exist_ok=True)
        env[k]=str(p)
    with tempfile.TemporaryDirectory(dir=dest) as td:
        project=source
        if mode=="count":
            project=Path(td)
            shutil.copy2(source/"project.godot",project)
            shutil.copytree(source/"core",project/"core")
            f=project/"core/tail_seam.gd"
            code=f.read_text(encoding="utf8")
            def inject(marker,replacement):
                nonlocal code
                assert code.count(marker)==1,marker
                code=code.replace(marker,replacement)
            meter='static func hit(key:String):\n\tvar visits:Dictionary=Engine.get_meta(&"reads")\n\tvisits[key]=visits.get(key,0)+1\n'
            inject("extends RefCounted","extends RefCounted\n"+meter)
            if label=="base":
                inject("for item in book.data.extra:",'for item in book.data.extra:\n\t\thit("occupancy")')
                inject("func(s):return s.id==spec.id and s.a.has",'func(s):hit("existing"); return s.id==spec.id and s.a.has')
            else:
                inject("class Occupancy:", "class Occupancy:\n\t"+meter.replace("\n","\n\t"))
                inject("for item in data.extra:", 'for item in data.extra:\n\t\t\thit("build")')
                inject("var owner = owners.get(id)", 'hit("lookup")\n\t\tvar owner = owners.get(id)')
                inject("for item in book.data.extra:",'for item in book.data.extra:\n\t\t\thit("direct")')
            f.write_text(code,encoding="utf8")
        args=[ui.ENGINE,"--headless","--path",project,"--audio-driver","Dummy","--script",
              ROOT/"tests/tail_index_test.gd","--",label,mode]
        r=subprocess.run(args,env=env,cwd=project,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=180)
    log=r.stdout.decode("utf8","replace").replace("\r\n","\n")
    (dest/"test.log").write_text(log+f"\nexit={r.returncode}\n",encoding="utf8")
    print(label,mode,log.strip().splitlines()[-1],flush=True)
    assert not r.returncode and "failed=0" in log and not any(s in log for s in ("WARNING:","ERROR:","FAIL "))
    return dest/"APPDATA/InterchangeStudio"

def indexed():
    assert hashlib.sha256(PRE.read_bytes()).hexdigest()=="5b02a1b921634b73c4430b20c5b0db7d2cb0f069deb3e5a06d63c0542345d11d"
    results=[]
    Q.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=Q) as td:
        with ZipFile(PRE) as z:
            assert all((Path(td)/f).resolve().is_relative_to(Path(td)) for f in z.namelist())
            z.extractall(td)
        for label,project in [("base",Path(td)),("work",ROOT)]:
            for mode in ("plain","count"):results.append(measure(project,label,mode))
    files={n:hashlib.sha256((results[0]/n).read_bytes()).hexdigest() for n in
           ["roads.bin","chain_4.json","chain_8.json","chain_16.json"]}
    for name,h in files.items():
        assert all(hashlib.sha256((d/name).read_bytes()).hexdigest()==h for d in results)
    a,b=[json.loads((d/"counts.json").read_text(encoding="utf8")) for d in results[1::2]]
    assert len(a)==len(b)
    rows=[]
    for (n,op,left),(m,other,right) in zip(a,b):
        assert (n,op)==(m,other)
        rows.append(dict(segments=n,action=op,before=sum(left.values()),after=right.get("build",0)+right.get("direct",0),lookups=right.get("lookup",0)))
    (Q/"visits.json").write_text(json.dumps(dict(hashes=files,rows=rows),indent=2),encoding="utf8")

def replay():
    # Use the current runtime byte for byte. Redirect legacy QA captures in
    # this temporary copy only. No P1H evidence can be overwritten.
    with tempfile.TemporaryDirectory(dir=Q) as td:
        stage=Path(td)
        for name in ("main.gd","main.tscn","project.godot","main.gd.uid"):shutil.copy2(ROOT/name,stage)
        for folder in ("core","view","ui","tests"):shutil.copytree(ROOT/folder,stage/folder)
        files={f.relative_to(stage).as_posix():hashlib.sha256(f.read_bytes()).hexdigest()
               for f in stage.rglob("*") if f.is_file() and "tests" not in f.relative_to(stage).parts and f.suffix!=".import"}
        for name,h in files.items():assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest()==h
        (Q/"runtime.json").write_text(json.dumps(files,indent=2),encoding="utf8")
        ui.ROOT=stage
        ui.QA=Q/"logs"
        env=os.environ.copy()
        for key in ("APPDATA","LOCALAPPDATA","TEMP","TMP"):
            folder=Q/"import"/key
            folder.mkdir(parents=True,exist_ok=True)
            env[key]=str(folder)
        task=subprocess.run([ui.ENGINE,"--path",stage,"--headless","--import"],env=env,cwd=stage,
                            stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=150)
        log=task.stdout.decode("utf8","replace")
        (Q/"import.log").write_text(log+f"\nexit={task.returncode}\n",encoding="utf8")
        assert not task.returncode and "ERROR:" not in log
        uid=ROOT/"tests/tail_index_test.gd.uid"
        if not uid.exists():shutil.copy2(stage/"tests/tail_index_test.gd.uid",uid)
        for n in ("tail_seam","road_draft","lane_joint","road_guard","network_local","controller_guard","lanes","custom_passage"):
            ui.test(n,"core",["--headless"])
        ui.test("tail_touch","touch")
        ui.test("mobile","touch",["--","--quick"])
        for folder in ("tail_touch/render","ui/sizes"):
            shutil.copytree(stage/".local/qa/p1i/release"/folder,Q/folder,dirs_exist_ok=True)
        for name,h in files.items():assert all(hashlib.sha256((d/name).read_bytes()).hexdigest()==h for d in (ROOT,stage))
        for report in ("tail_touch/render/report.json","ui/sizes/mobile-report.json"):
            doc=json.loads((Q/report).read_text(encoding="utf8"))
            assert not doc["failed"] and doc["screenshots"]>=60

if __name__=="__main__":
    Q.mkdir(parents=True,exist_ok=True)
    for action in sys.argv[1:] or ("indexed","replay"):
        {"indexed":indexed,"replay":replay}[action]()
