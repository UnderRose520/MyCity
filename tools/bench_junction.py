"""Run in isolation. Replays the same touch path on both independent editors."""
import os, hashlib, subprocess, threading, time, json
from pathlib import Path
from zipfile import ZipFile
from datetime import datetime
import psutil
from bench_p1e import monitor
from test_mobile_ui import ENGINE, ROOT

def run():
    from ctypes import WinDLL, get_last_error, WinError, wintypes as wt
    archive=ROOT/'build/InterchangeStudio-0.3.5-source.zip'
    assert hashlib.sha256(archive.read_bytes()).hexdigest()=='6eab0ed6eadf31d1fb8ad206e5ab44c4200c57d9a1bf150b4dbb6fa1eac12f0b'
    base=ROOT/'.local/qa/p1f/latency'/datetime.now().strftime('%Y%m%d-%H%M%S')
    old=base/'source'
    old.mkdir(parents=True)
    with ZipFile(archive) as z:
        assert all((old/name).resolve().is_relative_to(old) for name in z.namelist())
        z.extractall(old)
    user=WinDLL("user32",use_last_error=True)
    user.CreateDesktopW.argtypes=[wt.LPCWSTR,wt.LPCWSTR,wt.LPVOID,wt.DWORD,wt.DWORD,wt.LPVOID]
    user.CreateDesktopW.restype=wt.HANDLE
    user.CloseDesktop.argtypes=[wt.HANDLE]
    print(base,flush=True)
    for label,project in [('old',old),('new',ROOT)]:
        dest=base/label
        env=os.environ.copy()
        for key in ('APPDATA','LOCALAPPDATA','TEMP','TMP'):
            (dest/key).mkdir(parents=True)
            env[key]=str(dest/key)
        if label=='old':
            subprocess.run([ENGINE,'--headless','--path',project,'--import'],env=env,check=True,stdout=subprocess.DEVNULL)
        for wait in range(120):
            if not any((p.info['name'] or '').lower().startswith('godot') for p in psutil.process_iter(['name'])):break
            time.sleep(5)
        else:raise RuntimeError('Another Godot process is running')
        start=subprocess.STARTUPINFO()
        start.lpDesktop='Junction'+str(os.getpid())+label
        desk=user.CreateDesktopW(start.lpDesktop,None,None,0,0x1ff,None)
        if not desk: raise WinError(get_last_error())
        stop=threading.Event()
        observer=threading.Thread(target=monitor,args=(stop,dest/'concurrent.log'))
        observer.start()
        try:
            log=dest/'run.log'
            args=[ENGINE.replace('_console.exe','.exe'),'--path',project,'--audio-driver','Dummy',
                  '--log-file',log,'-s',ROOT/'tests/branch_latency.gd','--','--runs=5','--moves=36','--dest='+dest.as_posix()]
            if label=='old':args.append('--old')
            result=subprocess.run(args,cwd=project,env=env,startupinfo=start,creationflags=subprocess.CREATE_NO_WINDOW,timeout=400)
        finally:
            stop.set()
            observer.join()
            user.CloseDesktop(desk)
        text=log.read_text(encoding='utf8')
        if result.returncode or any(x in text for x in ['ERROR:', 'FAIL ', 'WARNING:']):raise RuntimeError(log)
        report=json.loads((dest/'report.json').read_text(encoding='utf8'))
        assert not report['failed'] and len(report['builds'])==12 and all(x['valid_samples']==180 and x['valid']==5 for x in report['summary'])
        assert all(x.endswith(' -') for x in (dest/'concurrent.log').read_text().splitlines())
        print(label,report['summary'],flush=True)
if __name__=='__main__':run()
