"""Windows release smoke test and isolated Android ARM64 debug export."""
import os, subprocess, shutil, tempfile, hashlib, json
from pathlib import Path
from build_android import GODOT, ROOT, build as android
qa=ROOT/".local/qa/p1i/release/build"
target=ROOT/"build/InterchangeStudio-0.3.9.exe"
def run(name,args,env):
    r=subprocess.run(args,env=env,cwd=qa,capture_output=True,timeout=220)
    text=(r.stdout+r.stderr).decode("utf8","replace").replace("\r\n","\n")
    (qa/(name+".log")).write_text(text+"\nexit="+str(r.returncode),encoding="utf8")
    if r.returncode or "ERROR:" in text:
        raise RuntimeError(name)
    print(name,"OK",flush=True)
def build():
    if target.exists() or target.with_suffix(".apk").exists():
        raise FileExistsError("Preserve the previous build. Set a new version or use an isolated checkout.")
    env=os.environ.copy()
    for k in ["APPDATA","LOCALAPPDATA","TEMP","TMP"]:
        d=qa/k.lower()
        d.mkdir(parents=True,exist_ok=True)
        env[k]=str(d)
    t=Path("Godot/export_templates/4.7.2.stable")
    cached=ROOT/".local/qa/appdata"/t/"windows_release_x86_64.exe"
    template=qa/"appdata"/t
    template.mkdir(parents=True,exist_ok=True)
    if cached.exists():shutil.copy2(cached,template/cached.name)
    (template/"version.txt").write_text("4.7.2.stable\n")
    target.parent.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=qa) as td:
        stage=Path(td)/"project"
        stage.mkdir()
        for n in ["project.godot","main.gd","main.gd.uid","main.tscn","export_presets.cfg"]:
            shutil.copy2(ROOT/n,stage/n)
        for n in ["core","ui","view"]:
            shutil.copytree(ROOT/n,stage/n)
        (qa/"runtime.json").write_text(json.dumps({p.relative_to(stage).as_posix():hashlib.sha256(p.read_bytes()).hexdigest() for p in stage.rglob("*") if p.is_file()},indent=2),encoding="utf8")
        cmd=[GODOT,"--headless","--path",stage]
        run("windows_import",[*cmd,"--import"],env)
        candidate=Path(td)/target.name
        run("windows_export",[*cmd,"--export-release","Windows",candidate],env)
        assert candidate.stat().st_size>100000000 and not candidate.with_suffix(".pck").exists()
        smoke=qa/"engine.log"
        run("windows_smoke",[candidate,"--headless","--audio-driver","Dummy","--quit-after","8","--log-file",smoke],env)
        assert "ERROR:" not in smoke.read_text(encoding="utf8")
        os.replace(candidate,target)
        print(target,hashlib.sha256(target.read_bytes()).hexdigest(),flush=True)
    android()
    for name,digest in json.loads((qa/"runtime.json").read_text(encoding="utf8")).items():
        assert hashlib.sha256((ROOT/name).read_bytes()).hexdigest()==digest,name
if __name__=="__main__":build()
