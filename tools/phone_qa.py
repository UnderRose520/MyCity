"""Guarded QA commands for a single already-authorized, unlocked Xiaomi 15.

python -X utf8 tools/phone_qa.py check
python -X utf8 tools/phone_qa.py install
python -X utf8 tools/phone_qa.py launch
python -X utf8 tools/phone_qa.py focus
python -X utf8 tools/phone_qa.py shot home
python -X utf8 tools/phone_qa.py tap 500 300
python -X utf8 tools/phone_qa.py swipe 200 300 450 300 500
python -X utf8 tools/phone_qa.py bench

Use physical screenshot pixels. No pairing, unlocking, permission changes,
screen wake, app-data clearing, automatic button presses, or global log clearing.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
SDK = Path(os.environ.get("P1_ANDROID_SDK", r"D:\Unity\Install\Unity 6000.6.11f1\Editor\Data\PlaybackEngines\AndroidPlayer\SDK"))
APK = ROOT / "build/InterchangeStudio-0.3.9.apk"
PKG = "org.interchangestudio.touch.p1i"
OUT = ROOT / ".local/qa/p1i/release/phone"
ADB = os.environ.get("P1_ADB") or shutil.which("adb") or str(SDK / "platform-tools/adb.exe")


def command(*args, binary=False, timeout=20):
    proc = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=timeout)
    data = proc.stdout if binary else proc.stdout.decode("utf-8", "replace").strip()
    err = proc.stderr.decode("utf-8", "replace")
    report = err if binary else err + "\n" + data
    if proc.returncode or re.search("SecurityException|Permission Denial|Permission denied|INJECT_EVENTS|^Failure ", report, re.M):
        if "INJECT_EVENTS" in report or "SecurityException" in report:
            raise RuntimeError("设备未允许这项 ADB 操作，已停止，未更改权限或安全设置")
        raise RuntimeError("命令失败 " + report.strip()[:350])
    return data


def unlocked(policy):
    active = re.search(r"\b(?:mAwake=true|mInteractive=true|interactiveState=INTERACTIVE_STATE_AWAKE|mScreenOnFully=true)\b",policy)
    lock = re.findall(r"\b(?:isStatusBarKeyguard|mShowingLockscreen|mKeyguardShowing|mDreamingLockscreen|mKeyguardLocked|mShowingKeyguard)=(true|false)\b",policy)
    delegate = re.search(r"(?:KeyguardServiceDelegate|KeyguardStateMonitor)[^\n]*\n(?:[^\n]*\n){0,3}?\s*(?:mShowing|showing)=(true|false)\b",policy)
    if delegate:
        lock.append(delegate.group(1))
    sleep = re.search(r"\b(?:mAwake=false|mInteractive=false|mScreenOnFully=false|interactiveState=INTERACTIVE_STATE_ASLEEP)\b",policy)
    return bool(active and lock and "true" not in lock and not sleep)


class Phone:
    def __init__(self):
        lines = [line.split() for line in command(ADB,"devices").splitlines()
                 if line.strip() and not line.startswith("List of devices")]
        if len(lines)!=1 or lines[0][1:]!=["device"]:
            raise RuntimeError("需要唯一一台已授权且在线的设备，未执行手机操作")
        self.serial = lines[0][0]
        if "._adb-tls-connect" not in self.serial:
            raise RuntimeError("仅在已配对的无线设备上运行")
        brand, self.model, device = (self.shell("getprop","ro.product."+name) for name in ("manufacturer","model","device"))
        if (brand.casefold()!="xiaomi" or device.lower()!="dada" or
                not re.fullmatch(r"(?:24129PN74[CGI]|Xiaomi 15)",self.model,re.I)):
            raise RuntimeError(f"无法核实为小米 15，已停止。厂商 {brand} 型号 {self.model} 代号 {device}")
        self.check()

    def adb(self,*args,**kwargs):
        return command(ADB,"-s",self.serial,*args,**kwargs)

    def shell(self,*args):
        return self.adb("shell",*args)

    def check(self, foreground=False):
        if not unlocked(self.shell("dumpsys","window","policy")):
            raise RuntimeError("设备已锁屏、休眠或无法核验解锁状态，已停止")
        if foreground:
            state = self.shell("dumpsys","window","windows")
            match = re.search(r"mCurrentFocus=[^\n]*",state)
            if not match:
                match = re.search(r"mCurrentFocus=[^\n]*",self.shell("dumpsys","window","displays"))
            if not match or PKG+"/" not in match.group():
                raise RuntimeError("互通工坊 P1 当前不在前台或被弹窗覆盖，已停止")

    def install(self):
        meta = command(str(SDK/"build-tools/36.0.0/aapt.exe"),"dump","badging",str(APK))
        if not meta.startswith("package: name='"+PKG+"'"):
            raise RuntimeError("APK 包名不符")
        report = self.adb("install","-r",str(APK),timeout=120)
        if "Success" not in report:
            raise RuntimeError("安装未完成 "+report[:250])
        paths = self.shell("pm","path",PKG).splitlines()
        base = next((x.removeprefix("package:") for x in paths if x.endswith("/base.apk")),None)
        if not base or not re.fullmatch(r"/data/app/[\w+~=./-]+",base):
            raise RuntimeError("安装后无法定位 base.apk")
        local = hashlib.sha256(APK.read_bytes()).hexdigest()
        if self.shell("sha256sum",base).split()[0]!=local:
            raise RuntimeError("安装后 SHA256 不一致")
        print("安装完成并核对 SHA256",local)

    def launch(self):
        result = self.shell("am","start","-W","-a","android.intent.action.MAIN",
                            "-c","android.intent.category.LAUNCHER","-p",PKG)
        if "Error:" in result:
            raise RuntimeError("启动失败 "+result[:200])
        time.sleep(1.0)
        self.check(True)
        print("已启动并核对前台包",PKG)

    def capture(self):
        self.check(True)
        png = self.adb("exec-out","screencap","-p",binary=True)
        self.check(True)
        if not png.startswith(b"\x89PNG\r\n\x1a\n") or b"IEND" not in png[-20:]:
            raise RuntimeError("截图不完整")
        return png

    def input(self,kind,coords):
        self.check(True)
        if any(v<0 or v>8192 for v in coords):
            raise ValueError("无效坐标或持续时间")
        self.shell("input",kind,*map(str,coords))
        time.sleep(0.35)
        self.check(True)
        print("已发送",kind,*coords)

    def bench(self):
        self.check(True)
        pid = self.shell("pidof",PKG)
        if not pid.isdigit():
            raise RuntimeError("未找到唯一前台进程")
        # Android can truncate long Godot log lines. Read only our debug
        # package's completed file, including the blueprint restore check.
        data = json.loads(self.shell("run-as",PKG,"cat","files/p1_baseline.json"))
        tiers = data["tiers"]
        if data.get("platform")!="Android" or not data.get("restored"):
            raise RuntimeError("缺少 Android 平台或蓝图恢复证据")
        if [t["roads"] for t in tiers]!=[12,48,144]:
            raise RuntimeError(f"尚未取得本次完整三档性能日志，已取得 {len(tiers)} 档")
        if not all(t["pick_hits"]==t["mobile_tap_hits"]==24 and
                   t["preview_steps"]==t["mobile_preview_steps"]==36 and
                   t["cars"]==t["car_instances"]>0 and t["mobile_committed"] and t["committed"]
                   for t in tiers):
            raise RuntimeError("拾取、拖动、提交或车辆数校验未通过")
        self.check(True)
        out = OUT/"p1_baseline_android.json"
        out.write_text(json.dumps({"model":self.model,**data},indent=2,ensure_ascii=False),encoding="utf-8")
        print(out)


def main():
    parser = argparse.ArgumentParser(description=__doc__,formatter_class=argparse.RawDescriptionHelpFormatter)
    actions = parser.add_subparsers(dest="action",required=True)
    for name in ("check","focus","launch","install","bench"):
        actions.add_parser(name)
    actions.add_parser("shot").add_argument("name",nargs="?",default="screen")
    actions.add_parser("tap").add_argument("coords",type=int,nargs=2)
    actions.add_parser("swipe").add_argument("coords",type=int,nargs=5)
    args = parser.parse_args()
    phone = Phone()
    OUT.mkdir(parents=True,exist_ok=True)
    if args.action in ("check","focus"):
        phone.check(args.action=="focus")
        print("唯一在线小米 15",phone.model,"已解锁",PKG if args.action=="focus" else "")
    elif args.action=="shot":
        if not re.fullmatch(r"[\w-]{1,80}",args.name):
            raise ValueError("截图名称只能使用文字、数字、下划线或短横线")
        data = phone.capture()
        path = OUT/(args.name+".png")
        path.write_bytes(data)
        print(path,*struct.unpack(">II",data[16:24]))
    elif args.action in ("tap","swipe"):
        phone.input(args.action,args.coords)
    else:
        getattr(phone,args.action)()


if __name__=="__main__":
    try:
        main()
    except (OSError,ValueError,RuntimeError,subprocess.TimeoutExpired) as exc:
        print(str(exc),file=sys.stderr)
        raise SystemExit(1)
