"""Isolated, sequential 0.3.4 vs 0.3.5 replay using the P1B measurements."""
from pathlib import Path
from datetime import datetime
from zipfile import ZipFile
import hashlib
import os
import time
import threading
import subprocess
import psutil
import bench_p1b as bench

ROOT=bench.ROOT
ENGINE=Path(os.getenv("P1_GODOT",r"E:\Godot\Godot_v4.7.2-stable_win64_console.exe"))
BASE=ROOT/".local/qa/p1e/perf"/datetime.now().strftime("%Y%m%d-%H%M%S")
OLD=BASE/"0.3.4"
def monitor(stop, trace):
    me=psutil.Process()
    with trace.open("w",encoding="utf8") as f:
        while not stop.is_set():
            family={p.pid for p in me.children(recursive=True)}
            others=[]
            for p in psutil.process_iter(["pid","name"]):
                name=p.info["name"] or ""
                if name.lower().startswith("godot") and p.pid not in family:
                    others.append(str(p.pid)+"/"+name)
            print(datetime.now().isoformat(),",".join(others) or "-",file=f,flush=True)
            stop.wait(1)

def run():
    OLD.mkdir(parents=True)
    archive=ROOT/"build/InterchangeStudio-0.3.4-source.zip"
    assert hashlib.sha256(archive.read_bytes()).hexdigest()=="90f2cbb3c6b79f08f7364a4365db9b7646527593b774d0553749bd42d0b52ad0"
    with ZipFile(archive) as z:
        for item in z.namelist():
            assert (OLD/item).resolve().is_relative_to(OLD.resolve())
        z.extractall(OLD)
    env=os.environ.copy()
    for key in ("APPDATA","LOCALAPPDATA","TEMP","TMP"):
        folder=BASE/key
        folder.mkdir()
        env[key]=str(folder)
    subprocess.run([ENGINE,"--headless","--path",OLD,"--import"],env=env,check=True,stdout=subprocess.DEVNULL)
    bench.LOCAL_BASELINE=True
    bench.STAGE="P1E"
    bench.PAIR=("0.3.4","0.3.5")
    bench.OLD=OLD
    bench.WORK=BASE
    bench.OUT=BASE/"bench"
    bench.OUT.mkdir()
    print(BASE,flush=True)
    incomplete=[]
    for version in ("old","new"):
        stop=threading.Event()
        thread=threading.Thread(target=monitor,args=(stop,bench.OUT/(version+"-concurrent.log")))
        thread.start()
        try:
            bench.launch(version,ENGINE)
        except (subprocess.CalledProcessError,ValueError) as exc:
            print(version,exc,flush=True)
            incomplete.append(version)
        finally:
            stop.set()
            thread.join()
    if incomplete:
        raise SystemExit("Incomplete input replay, see run.log: "+", ".join(incomplete))
    bench.report()
    report=bench.OUT/"实测.md"
    report.write_text(report.read_text(encoding="utf8").split("在工程根目录执行以下命令。")[0].replace(
        "窗口置于屏幕外并禁用焦点","Windows 使用独立桌面和不主动获取焦点的窗口")+
        "运行 `python -X utf8 tools/bench_p1e.py`。每轮单独建目录。并发日志每秒列出一次其他 Godot 进程，横线表示未发现。\n",encoding="utf8")

if __name__=="__main__":
    run()
