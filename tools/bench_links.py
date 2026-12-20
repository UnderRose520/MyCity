"""Run in isolation. Replays the same touch path on both independent editors."""
import os, hashlib, subprocess, threading, time, json
from pathlib import Path
from zipfile import ZipFile
from datetime import datetime
import psutil
from bench_p1e import monitor
from test_mobile_ui import ENGINE, ROOT

def run(links=False,tail=False):
    from ctypes import WinDLL, get_last_error, WinError, wintypes as wt
    previous,current=('0.3.8','0.3.9') if tail else ('0.3.6','0.3.7')
    assert f'config/version="{current}"' in (ROOT/'project.godot').read_text(encoding='utf8'),"Run with --tail for 0.3.9"
    archive=ROOT/f'build/InterchangeStudio-{previous}-source.zip'
    expected='5b02a1b921634b73c4430b20c5b0db7d2cb0f069deb3e5a06d63c0542345d11d' if tail else '28e484c5a7f3dfed2e367bbaf8c95c82b34e942009835a2f6d4b5e0ef20a8bac'
    assert hashlib.sha256(archive.read_bytes()).hexdigest()==expected
    qa_root=ROOT/'.local/qa'/('p1i' if tail else 'p1g')
    target=qa_root/('release' if tail else '')/'latency'/('links' if links else 'branches')
    base=target/datetime.now().strftime('%Y%m%d-%H%M%S')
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
    def idle():
        for _ in range(120):
            if not any((p.info['name'] or '').lower().startswith('godot') for p in psutil.process_iter(['name'])):return
            time.sleep(3)
        raise RuntimeError("No isolated window for performance tests")
    for label,project in [('old',old),('new',ROOT)]:
        dest=base/label
        env=os.environ.copy()
        for key in ('APPDATA','LOCALAPPDATA','TEMP','TMP'):
            (dest/key).mkdir(parents=True)
            env[key]=str(dest/key)
        idle()
        if label=='old':
            subprocess.run([ENGINE,'--headless','--path',project,'--import'],env=env,check=True,stdout=subprocess.DEVNULL)
        idle()
        start=subprocess.STARTUPINFO()
        start.lpDesktop='Junction'+str(os.getpid())+label
        desk=user.CreateDesktopW(start.lpDesktop,None,None,0,0x1ff,None)
        if not desk: raise WinError(get_last_error())
        stop=threading.Event()
        observer=threading.Thread(target=monitor,args=(stop,dest/'concurrent.log'))
        observer.start()
        # Give the monitor one sample to settle before the isolated Godot
        # process is launched. Windows can expose the just-created child
        # before Process.children() reports it, which would look like an
        # unrelated renderer in the first line.
        time.sleep(1.2)
        try:
            log=dest/'run.log'
            args=[ENGINE.replace('_console.exe','.exe'),'--path',project,'--audio-driver','Dummy',
                  '--log-file',log,'-s',ROOT/('tests/link_latency.gd' if links else 'tests/branch_latency.gd'),'--','--runs=5','--moves=36','--dest='+dest.as_posix()]

            result=subprocess.run(args,cwd=project,env=env,startupinfo=start,creationflags=subprocess.CREATE_NO_WINDOW,timeout=400)
        finally:
            stop.set()
            observer.join()
            user.CloseDesktop(desk)
        text=log.read_text(encoding='utf8')
        if result.returncode or any(x in text for x in ['ERROR:', 'FAIL ', 'WARNING:']):raise RuntimeError(log)
        report=json.loads((dest/('link.json' if links else 'report.json')).read_text(encoding='utf8'))
        assert not report['failed']
        assert report['version']==(previous if label=='old' else current)
        if links:
            assert len(report['rows'])==18 and not report['misses']
            assert all(not r['issues'] for r in report['rows'])
        else:
            assert len(report['builds'])==12 and all(x['valid_samples']==180 and x['valid']==5 for x in report['summary'])
        trace=(dest/'concurrent.log').read_text().splitlines()
        assert trace and all(x.endswith(' -') for x in trace),dest
        print(label,report['summary'],flush=True)
if __name__=='__main__':
    import sys
    run('--links' in sys.argv,'--tail' in sys.argv)
