"""Legacy 0.3.0 evidence collector. Only run from its original checkout."""
from pathlib import Path
from hashlib import sha256
import shutil
import json
import re
from PIL import Image

BASE = Path(__file__).resolve().parents[1]
if 'config/version="0.3.0"' not in (BASE/"project.godot").read_text(encoding="utf8"):
    raise SystemExit("The archived P1 evidence belongs to 0.3.0. Use tools/test_mobile_ui.py for 0.3.1.")
QA = BASE / ".local/qa"
OUT = BASE / "build/P1"
for folder in ("phone", "desktop", "sizes", "tests", "performance"):
    (OUT/folder).mkdir(exist_ok=True, parents=True)

def copy(path, new):
    shutil.copy2(QA/path, OUT/new)

def read(path):
    return json.loads(path.read_text(encoding="utf-8-sig"))

for log in (QA/"final").glob("*.log"):
    text = log.read_text(encoding="utf-8-sig")
    assert "SCRIPT ERROR" not in text and "ERROR:" not in text, log
    copy(log, "tests/"+log.name)
for name in ("release.log", "export.log", "p1/mobile-report.json", "plan_locale/mobile-strings.json",
             "plan_locale/report.json", "android/signature.log", "xiaomi/taps.log", "xiaomi/install.log", "xiaomi/launch.log"):
    copy(name, "tests/"+name.split("/")[-1])
for f in (QA/"final").glob("*-initial.json"):
    copy(f, "performance/"+f.name)
copy("phone/p1_baseline_android.json", "performance/xiaomi15.json")
for name in ("benchmark","benchmark_preview"):
    copy("final/"+name+"/InterchangeStudio/p1_baseline.json","performance/"+name+".json")

def metrics(record):
    return f'{record["p50"]:.2f} / {record["p95"]:.2f}'

report = ["# 互通工坊 P1 分级性能实测", "",
    "2026-12-17 · Godot 4.7.2 · OpenGL Compatibility · 上限 60 FPS。Windows 使用标准版引擎运行源码，Android 使用安装到手机的 ARM64 调试包。以下耗时以毫秒表示，成对数值为中位数 / 第 95 百分位。每档各执行一次路段变形提交，触屏界面再执行一次节点提交。", "",
    "每档采用三列互相错开的双车道直路，每段 300 m、101 个采样点。全景预热 20 帧后，平移与缩放各 60 帧，拾取 24 次。连续拖动采集 36 帧，使用 160 m 的视野高度。手机和 PC 预览另测 24 次含选中与界面更新的点选和 36 次局部节点拖动。所有车辆保持启用，逐档核对活动车辆与 MultiMesh 实例数。每次提交均生成网格、执行完整检查、更新场地与车流。", "",
    "拾取与拖动 CPU 数值仅含同步调用。帧时间包含渲染、调度和帧率上限。每次提交为一次采样，原始 JSON 还记录提交到下一帧的时长。内存以 MiB 记录提交后引擎静态分配 / 引擎报告的显存，两者不能相加作为进程总内存。静态峰值为进程运行以来的峰值。", ""]
for file, title in [("xiaomi15","小米 15 真机"),("benchmark","Windows 桌面键鼠"),("benchmark_preview","Windows 手机预览")]:
    data=read(OUT/"performance"/(file+".json"))
    assert data["restored"] and len(data["tiers"])==3
    first=data["tiers"][0]
    mobile=first["mobile_ui"]
    report += ["## "+title,"",
        f'{first["gpu"]} · {first["pixels"][0]}×{first["pixels"][1]} · [原始 JSON]({file}.json)',"",
        "| 路段 | 采样点 | 活动车 | 拾取 | 路段拖动 CPU | 路段提交 | 平移帧 | 缩放帧 | 静态 / 显存 |",
        "|---:|---:|---:|---:|---:|---:|---:|---:|---:|"]
    for n,r in zip((12,48,144),data["tiers"]):
        assert r["rendered"] and r["cars"]==r["car_instances"]==2*n
        assert r["pick_hits"]==24 and r["committed"] and r["preview_steps"]==36
        assert r["roads"]==n and r["samples"]==101*n
        assert r["validation_issues"]==r["commit_validation_issues"]==0
        m=r["memory_after"]
        report.append(f'| {n} | {r["samples"]} | {r["cars"]} | {metrics(r["pick_cpu_ms"])} | {metrics(r["drag_preview_cpu_ms"])} | {r["commit_rebuild_cpu_ms"]:.1f} | {metrics(r["pan_frame_ms"])} | {metrics(r["zoom_frame_ms"])} | {m["static_bytes"]/1048576:.1f} / {m["video_bytes"]/1048576:.1f} |')
    report.append("")
    if mobile:
        report+=["| 路段 | 点选含界面 CPU | 拖节点 CPU | 拖节点帧 | 节点提交 | 节点提交到下一帧 |",
                 "|---:|---:|---:|---:|---:|---:|"]
        for r in data["tiers"]:
            assert r["mobile_tap_hits"]==24 and r["mobile_preview_steps"]==36 and r["mobile_committed"] and r["mobile_validation_issues"]==0
            report.append(f'| {r["roads"]} | {metrics(r["mobile_tap_cpu_ms"])} | {metrics(r["mobile_node_drag_cpu_ms"])} | {metrics(r["mobile_node_drag_frame_ms"])} | {r["mobile_commit_cpu_ms"]:.1f} | {r["mobile_commit_frame_ms"]:.1f} |')
        report.append("")
report+=["## 结论与限制","",
    "小米 15 在最高档节点拖动时帧时间 P95 为 17.46 ms，整段与节点提交分别花费 2.28 和 2.29 秒。下一阶段最值得先处理提交时的全网重建。当前 144 段的简单直路基准不能外推到密集多层互通、上万条道路或大交通仿真。车辆用于演示道路通行方向。","",
    "表中 Windows 为单独复跑。初轮 Windows 帧时间波动较大，144 段桌面缩放 P95 达 449.49 ms，复跑为 34.63 ms，负载与调度影响尚未隔离。保留[初轮桌面](benchmark-initial.json)与[初轮预览](benchmark_preview-initial.json)供复查。真机与 PC 的屏幕、驱动和调试开销不同。未测长时热降频或整机功耗。"]
(OUT/"performance/实测.md").write_text("\n".join(report)+"\n",encoding="utf8")

labels=dict(overview="全景",menu="工具",lanes="车道断面",lift="升降",nodes="节点",confirm="切割确认",
            parallel="并行参数",draw="画路",layers="分层",check="冲突提示",keyboard="保存与键盘",
            keyboard99="键盘仅余 99 dp",open="打开",safe="安全区",pair="并行",choices="多车道候选",link="智能连接",
            layout="互通方案",select="选路",move="变换",routes="转向",compare="方案比选",help="帮助",
            home="编辑器",ime="系统输入法",saved2="已保存",levels="分层",added="已添加并行道路",located="冲突定位",
            undo="撤销",lanes3="三车道",six="六车道",lane6="第六道公交",node="节点升降",
            drag="节点拖动",tools="工具菜单",restored="测后恢复",new_node="自绘路选点",split="切割确认",
            split2="切割完成",undo_split="撤销切割",load="蓝图列表",reload="跨语言重载")
labels["raise"]="整段抬升"
index = []
def add(path,group,size,expected):
    with Image.open(QA/path) as image:
        assert image.size==expected, (path,image.size)
        image.verify()
    dst=group+"/"+Path(path).name
    copy(path,dst)
    lang,*_,kind=Path(path).stem.split("_")
    if group=="phone":kind=Path(path).stem.split("_",1)[1]
    index.append([dst,size,lang,labels[kind]])
taps=(QA/"xiaomi/taps.log").read_text(encoding="utf8")
for name in re.findall(r"\d+:\d+:\d+ (\w+) \(2670, 1200\)",taps):
    add("xiaomi/"+name+".png","phone","小米 15",(2670,1200))
assert len(index)==28
for size in [(640,360),(780,360),(844,390),(915,412)]:
    for path in sorted((QA/"p1").glob(f"*_{size[0]}_*.png")):
        add(path,"sizes","×".join(map(str,size)),size)
assert len(index)==164
for kind in "layout select move lanes pair nodes draw check routes compare help".split():
    for lang in ["zh","en"]:
        add(f"desktop/{lang}_{kind}.png","desktop","Windows",(1440,900))
assert len(index)==186
html="""<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>互通工坊 · P1 画面对照</title>
<style>
*{box-sizing:border-box}body{background:#0d2026;color:#edf9f7;font:16px/1.55 system-ui,'Microsoft YaHei',sans-serif;max-width:1550px;margin:auto;padding:24px}h1{font-size:28px;margin-bottom:0}p{color:#b3ccd1}nav{display:flex;gap:12px;flex-wrap:wrap;align-items:center;position:sticky;top:0;background:#0d2026ee;padding:12px 0;z-index:2}
select,a{font:inherit;color:#71efc8}select{padding:10px 20px;background:#1c373d;border-radius:8px;border:1px solid #426365;min-height:48px}main{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(490px,100%),1fr));gap:20px}article{background:#173138;border-radius:12px;overflow:hidden}img{width:100%;display:block}header{padding:10px 16px}small{letter-spacing:2px;color:#68eabf}</style>
<small>INTERCHANGE STUDIO　/　0.3.0</small><h1>互通工坊 · 横屏与双语实测</h1>
<p>点击图片打开原图。小米 15 为 2670×1200 真机，其余四种横屏尺寸为 Windows 触控回放，桌面版为 1440×900。</p>
<nav><select id="device" aria-label="设备"></select><select id="lang" aria-label="语言"><option value="">双语</option><option value="zh">简体中文</option><option value="en">English</option></select><select id="scene" aria-label="页面"></select><span id="count"></span><a href="performance/实测.md">性能报告</a><a href="tests/mobile.log">测试日志</a></nav><main></main>
<script>
const rows=DATA, d=document.querySelector('#device'), l=document.querySelector('#lang'), s=document.querySelector('#scene')
function fill(input,all,items){input.replaceChildren(new Option(all,''));for(const name of new Set(items))input.add(new Option(name,name))}
fill(d,'全部设备',rows.map(r=>r[1]));d.value='小米 15'
function display(){
 const active=rows.filter(r=>(!d.value||r[1]===d.value)&&(!l.value||r[2]===l.value)&&(!s.value||r[3]===s.value))
 document.querySelector('#count').textContent=active.length+' / '+rows.length+' 张'
 document.querySelector('main').innerHTML=active.map(([path,device,lang,name])=>'<article><header>'+device+'　·　'+(lang==='zh'?'简体中文':'English')+'　/　'+name+'</header><a href="'+path+'"><img alt="'+name+'" loading="lazy" src="'+path+'"></a></article>').join('')
}
function refresh(){fill(s,'全部页面',rows.filter(r=>(!d.value||r[1]===d.value)&&(!l.value||r[2]===l.value)).map(r=>r[3]));display()}
d.onchange=l.onchange=refresh;s.onchange=display;refresh()
</script></html>"""
(OUT/"index.html").write_text(html.replace("DATA",json.dumps(index,ensure_ascii=False)),encoding="utf8")
paths=list(OUT.parent.glob("InterchangeStudio*.*"))
(OUT/"sha256.txt").write_text("".join(sha256(p.read_bytes()).hexdigest()+"  "+p.name+"\n" for p in paths if p.suffix in (".exe",".apk")),encoding="utf8")
print("Verified",len(index),"images and 3 benchmark profiles")
