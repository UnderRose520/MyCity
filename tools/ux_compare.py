"""Aggregate tests/ux_compare.gd results without rescaling the rendered images.

The old source is extracted separately from build/InterchangeStudio-P1-source.zip
to .local/qa/ux/old with the same test script copied into its tests/ directory.
Use a separate APPDATA for each Godot process. Run the script with
--path PROJECT --resolution 960x600 -s tests/ux_compare.gd -- old|new ABSOLUTE_OUT
where ABSOLUTE_OUT is this project's .local/qa/ux/compare directory.
"""
from pathlib import Path
from hashlib import sha256
from statistics import mean
import csv
import json
from PIL import Image, ImageFont, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / ".local/qa/ux/compare"
ZIP = ROOT / "build/InterchangeStudio-P1-source.zip"
SIZES = [(640,360),(780,360),(844,390),(915,412)]
LANGS = {"zh":"中文","en":"英文"}
STATES = {"browse":"浏览","selected":"选中"}
METRICS = {"interactive":"可操作","clear":"可视","both":"可视且可操作"}


def load(release):
    data = json.loads((OUT/(release+".json")).read_text(encoding="utf-8"))
    assert not data["errors"] and len(data["rows"])==16
    rows={}
    for r in data["rows"]:
        key=(r["width"],r["height"],r["lang"],r["state"])
        assert key not in rows and r["version"]==release
        assert r["total"]==r["width"]*r["height"]
        assert not r["selected"] if r["state"]=="browse" else (
            r["selected"]=="W_E" and r["lane"]==2 and r["lane_steps"]==2)
        with Image.open(OUT/r["image"]) as im:
            assert im.size==key[:2]
            im.verify()
        rows[key]=r
    return rows


def percent(r, key):
    return r[key]*100/r["total"]


def chart(w,h,lang,old,new):
    pad,gap=28,20
    canvas=Image.new("RGB",(2*w+pad*2+gap,2*h+288),"#0c1c23")
    ink=ImageDraw.Draw(canvas)
    def label(x,y,text,pt,color,bold=False):
        font=ImageFont.truetype("C:/Windows/Fonts/msyh"+("bd" if bold else "")+".ttc",pt)
        ink.text((x,y),text,font=font,fill=color,anchor="lm")
    white="#eff5f6"
    mint="#83e4c5"
    muted="#bdcad2"
    label(pad,39,"互通工坊  /  地图空间对照",27,white,True)
    label(2*w+pad+gap-306,39,f"{w} × {h}    ·    {LANGS[lang]}    ·    同机位",19,mint)
    ink.line((pad,75,canvas.width-pad,75),fill="#33515b")
    for j,state in enumerate(STATES):
        k=(w,h,lang,state)
        for i,(rows,version) in enumerate([(old,"旧版"),(new,"新版")]):
            r=rows[k]
            x=pad+i*(w+gap)
            y=137+j*(h+78)
            label(x,y-30,f"{version}  /  {STATES[state]}",19,mint if i else white,True)
            label(x+164,y-30,
                  f"地图可操作 {percent(r,'interactive'):.1f}%      可视 {percent(r,'clear'):.1f}%",
                  17,muted)
            with Image.open(OUT/r["image"]) as shot:
                canvas.paste(shot,(x,y))
    label(pad,canvas.height-36,"桌面横屏回放    ·    面积按安全区计算    ·    选中西向东主线第 2 道    ·    两版从浏览到打开车道页均需 2 次点按",16,muted)
    name=f"对照_{w}x{h}_{lang}.png"
    canvas.save(OUT/name)
    return name


def main():
    old,new=load("old"),load("new")
    assert old.keys()==new.keys()
    pairs=[]
    for k,previous in old.items():
        current=new[k]
        for prop in ["focus","span","yaw","pitch","position","tap","safe","selected"]:
            assert previous[prop]==current[prop],(k,prop)
        row=dict(zip(("width","height","lang","state"),k))
        row["total"]=previous["total"]
        for metric in METRICS:
            for release,r in [("old",previous),("new",current)]:
                row[f"{metric}_{release}_area"]=r[metric]
                row[f"{metric}_{release}_pct"]=round(percent(r,metric),4)
            row[f"{metric}_gain_pp"]=round(percent(current,metric)-percent(previous,metric),4)
        for release,r in [("old",previous),("new",current)]:
            row[release+"_lane_steps"]=r.get("lane_steps","")
            row[release+"_button_count"]=len(r["buttons"])
        pairs.append(row)
    with (OUT/"compare.csv").open("w",encoding="utf-8-sig",newline="") as file:
        writer=csv.DictWriter(file,fieldnames=list(pairs[0]))
        writer.writeheader()
        writer.writerows(pairs)
    report=["# 互通工坊 · 横屏地图空间对照","",
        "同一座苜蓿叶立交，在 4 档窗口、2 种语言下各检查浏览和选中状态，共 16 对截图。"
        "两版均可在地图上点选西向东主线第 2 道，再点「车道」打开编辑页。每版每组都只需 2 次点按。",
        "","## 界面改动的平均效果","",
        "| 状态 | 指标 | 旧版 | 新版 | 增加的百分点 |","|---|---|---:|---:|---:|"]
    for state,desc in STATES.items():
        group=[p for p in pairs if p["state"]==state]
        for field,label in METRICS.items():
            a,b,g=[mean(p[field+"_"+suffix] for p in group) for suffix in ("old_pct","new_pct","gain_pp")]
            report.append(f"| {desc} | {label} | {a:.1f}% | {b:.1f}% | {g:+.1f} |")
    report+=["","每种状态下 8 组实测等权平均。各项变化按未四舍五入的两版数值相减。",
        "","## 同机位截图",""]
    for w,h in SIZES:
        links=[f"[{desc}]({chart(w,h,lang,old,new)})" for lang,desc in LANGS.items()]
        report.append(f"- {w} × {h}　"+"　".join(links))
    report+=["","## 各档结果","",
        "| 窗口 | 语言 | 状态 | 可操作面积占比 | 可视面积占比 | 可视且可操作占比 |",
        "|---|---|---|---:|---:|---:|"]
    for p in pairs:
        fields=[f"{p[key+'_old_pct']:.1f}% → {p[key+'_new_pct']:.1f}%" for key in METRICS]
        report.append(f"| {p['width']}×{p['height']} | {LANGS[p['lang']]} | {STATES[p['state']]} | "+" | ".join(fields)+" |")
    report+=["","## 测量范围","",
        "- Windows、Godot 4.7.2、OpenGL Compatibility。固定正交相机焦点在世界原点，纵向跨度 620 米，方位角 27°、俯角 54°。冻结车流，按主线长度约 32% 的位置选中第 2 道。逐组比对相机位置、朝向、跨度与投影点。",
        "- 以安全区内每个逻辑像素中心为采样点，分母为安全区总采样数。旧版按地图矩形判断可操作范围，新版逐点调用实际手势入口使用的 accepts_map。未额外设置刘海或系统栏遮挡。",
        "- 可视面积按安全区扣除控件与标签矩形的并集计算。旧版取上下栏实际面板和按绘制代码还原的提示框，新版取 blocks 与 label_rect。忽略投影阴影、圆角切口、方向标记与半透明程度。矩形外能看见地图的部分有时不能接收点按，浮层文字下方有时可点。",
        "- 两版测试先注入单指按下和释放，再点击车道按钮的中心，验证选路编号、车道和面板状态。未计启动与定位耗时。结果仅反映这两种界面状态下的桌面回放，不能推断真机误触率或其他编辑任务的操作步数。",
        "- [逐组数据](compare.csv)　[旧版原始记录](old.json)　[新版原始记录](new.json)",
        "- 旧版源码包 SHA-256 " + sha256(ZIP.read_bytes()).hexdigest(),
        ""]
    (OUT/"地图空间对照.md").write_text("\n".join(report),encoding="utf-8")
    print("\n".join(report[:14]))


if __name__=="__main__":
    main()
