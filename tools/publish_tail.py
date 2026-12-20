"""Assemble the local 0.3.9 evidence directory without changing frozen builds."""
from hashlib import sha256
import json, shutil, re, tempfile
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
from test_tail import Q, ROOT, PRE, PRE_HASH
from publish_links import phases

BUILD=ROOT/"build"
STEM="InterchangeStudio-0.3.9"
OUT=BUILD/"P1I"
ARCHIVE=BUILD/(STEM+"-source.zip")
def read(p):return json.loads(p.read_text(encoding="utf8"))
def digest(p):return sha256(p.read_bytes()).hexdigest()
def previous():
    assert digest(PRE)==PRE_HASH
    rows=(BUILD/"P1G/sha256.txt").read_text(encoding="utf8").splitlines()
    with ZipFile(PRE) as z:
        for line in rows:
            h,n=line.split("  ",1)
            assert h==(sha256(z.read(n)).hexdigest() if n in z.namelist() else digest(ROOT/n)),n
    return len(rows)

def stage(out):
    def copy(p,name):
        target=out/name
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copy2(p,target)
    def write(name,doc):
        (out/name).write_text(json.dumps(doc,ensure_ascii=False,indent=2),encoding="utf8")
    for kind in ["seam_old","seam_new"]:
        for p in (Q/kind/"APPDATA/InterchangeStudio").iterdir():
            if p.suffix in (".json",".bin"):copy(p,kind+"/"+p.name)
    for name in ["seams.json","safety.json","ux.jpg","thumb.jpg","more2.log","replay2.log","paired.log"]:
        copy(Q/name,name)
    for folder in ["ui/core","ui/logs","ui/touch","ui/continuous","ui/branches","ui/reject",
                   "ui/locale","ui/sizes","seam_new","seam_old"]:
        for f in (Q/folder).glob("*.log"):
            text=f.read_text(encoding="utf8")
            assert text.strip().endswith("exit=0") and not any(x in text for x in ("FAIL ","ERROR:","WARNING:")),f
            assert any(x in text for x in ("failed=0","failures=0",'"failures": []',"failures 0")),f
            copy(f,"tests/"+folder+"/"+f.name)
    for path in ["first/logs/mainlines.log","first/history/continuous.log","first/history/report.json",
                 "first/mainlines/render/en_640_0_ambiguous.png","first/tail_touch/render/quick/en_640_0_selected.png",
                 "ui/formal/tail_seam.log","ui/pilot/tail_touch.log","ui/pilot_render/tail_touch.log",
                 "ui/quick/mobile.log","ui/early/continuous.log","core.log","ui/core2/layout.log","benchmark.log","benchmark3.log"]:
        copy(Q/path,"attempts/"+path)
    reports={}
    for dest,src in {"touch":"tail_touch/render","links":"mainlines/render","continuous":"continuous_replay/new/render",
                     "mobile":"ui/sizes","branches":"touch/render","reject":"touch/logic/reject",
                     "curves":"curve/render","compact":"after"}.items():
        root=Q/src
        f=root/("mobile-report.json" if dest=="mobile" else "report.json")
        reports[dest]=r=read(f)
        assert not r["failed"],src
        copy(f,dest+"/report.json")
        photos=list(root.glob("*.png"))
        if dest!="reject":assert len(photos)==r["screenshots"],(src,len(photos),r["screenshots"])
        for p in photos:copy(p,dest+"/"+p.name)
    for p in (Q/"ui/desktop").glob("*.png"):copy(p,"desktop/"+p.name)
    for p in (Q/"ui/locale").glob("*.json"):copy(p,"tests/ui/locale/"+p.name)
    for p in (Q/"touch/render").glob("*_*.json"):copy(p,"branches/"+p.name)
    compare=read(Q/"touch/formal.json")
    assert len(compare)==12 and len(reports["branches"]["lane_sweeps"])==216
    for row in compare:
        assert row["branch_overlap_m2"][1]<0.001 and len(row["after"])==4
        assert digest(out/"branches"/(row["tag"]+"_plan.json"))==row["sha256"][1]
    copy(Q/"touch/formal.json","branches/formal.json")
    assert len(reports["reject"]["rejected"])==12
    assert len(reports["touch"]["joints"])==56 and all(r["verify"]["ok"] for r in reports["touch"]["joints"])
    assert all(r["labels"][:6]==["map","extend","curve","via_smooth","map","ok"]
               for r in reports["touch"]["counts"] if r["phase"]=="resume")
    assert len(reports["continuous"]["builds"])==156 and not reports["continuous"]["misses"]
    safety=reports["links"]["safety"]
    assert len(safety)==10 and all(r["corrected"]["ok"] for r in safety)
    perf={}
    for kind in ("links","branches"):
        for folder in sorted((Q/"latency"/kind).iterdir()):
            docs={}
            clean=True
            for variant in ("old","new"):
                here=folder/variant
                report=here/("link.json" if kind=="links" else "report.json")
                if not report.is_file():clean=False;continue
                r=read(report)
                docs[variant]=r
                events=(here/"concurrent.log").read_text(encoding="utf8").splitlines()
                clean=clean and bool(events) and all(x.endswith(" -") for x in events) and not r["failed"]
                clean=clean and r["version"]==("0.3.7" if variant=="old" else "0.3.9")
            if clean:
                if kind=="links":
                    assert [(r["a"],r["b"]) for r in docs["old"]["rows"]]==[(r["a"],r["b"]) for r in docs["new"]["rows"]]
                    assert all(len(d["rows"])==18 and not d["misses"] for d in docs.values())
                else:
                    assert all(all(x["valid_samples"]==180 and x["valid"]==5 for x in d["summary"]) for d in docs.values())
                perf[kind]={label:r["summary"] for label,r in docs.items()}
            for variant in ("old","new"):
                for p in (folder/variant).glob("*"):
                    if p.name in ("run.log","concurrent.log","link.json","report.json"):
                        copy(p,"performance/"+kind+"/"+("clean-" if clean else "excluded-")+folder.name+"/"+variant+"/"+p.name)
    assert set(perf)=={"links","branches"}
    write("comparison.json",dict(seams=read(Q/"seams.json"),performance=perf,old=phases(read(BUILD/"P1G/continuous/report.json")),
        new=phases(reports["continuous"]),counts={k:{n:r[n] for n in ("passed","failed","screenshots")} for k,r in reports.items()}))
    html=['''<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>互通工坊 0.3.9 · 续画与换道</title>
<style>body{max-width:1240px;margin:auto;background:#10272c;color:#f7faf8;padding:24px;font:16px/1.7 system-ui}
section{display:grid;gap:18px;grid-template-columns:repeat(auto-fit,minmax(min(100%,470px),1fr))}
figure{margin:0}a{color:#85efd1}img{width:100%;border-radius:9px}figcaption{color:#c7dcd9}
h2{margin-top:2em;border-top:1px solid #436064;padding-top:12px}nav{display:flex;gap:20px;flex-wrap:wrap}</style>
<h1>互通工坊 0.3.9 · 续画与换道</h1>
<p>Windows 渲染与手机触控模拟。点截图查看原图。小米 15 验收待补。</p>
<nav><a href="touch/report.json">手势与坐标</a><a href="comparison.json">几何与耗时</a><a href="branches/formal.json">双支网格</a><a href="safety.json">风险反例</a><a href="sha256.txt">校验清单</a></nav>''']
    for title,images in [
        ("整幅续画 · 先选道路，再点续画",[("touch/zh_640_0_selected","从旧路继续或接入某道"),("touch/en_640_30_resume","向前预留画路空间"),
          ("touch/zh_640_0_turn","直线转弯"),("touch/en_640_30_rise","弯接弯并起坡"),("touch/zh_821_52_built","已建成，留在原工具"),
          ("touch/en_821_8_reopened","跨语言重开后仍能修改")]),
        ("起终点换道 · 保留另一端与沿线位置",[("touch/zh_640_0_two_ends","起点和终点分别选道"),("touch/en_640_30_end_lanes","六车道快捷选择"),
          ("touch/zh_640_0_closed","封闭道受阻，保留草稿"),("mobile/en_640_lanes","整段车道数与单道用途")]),
        ("连续建造与风险纠正",[("continuous/zh_821_52_10","连续画十段"),("continuous/en_821_8_built2","第三次连接"),
          ("links/zh_821_8_blocked_0","发现净空风险"),("links/en_821_8_corrected_0","采纳后重新检查"),
          ("branches/zh_640_0_close_top","相邻双支俯视"),("branches/en_640_0_close_oblique","斜视检查路缘"),
          ("mobile/en_640_keyboard99","模拟键盘"),("continuous/zh_821_8_width_blocked","整幅接头拒绝单侧改宽")])]:
        html.append(f"<h2>{title}</h2><section>")
        for stem,caption in images:
            file=stem+".png"
            html.append(f'<figure><a href="{file}"><img loading="lazy" alt="{caption}" src="{file}"></a><figcaption>{caption}</figcaption></figure>')
        html.append("</section>")
    page="".join(html)+"</html>"
    assert all((out/f).is_file() or f=="sha256.txt" for f in re.findall('(?:href|src)="([^"]+)"',page))
    (out/"index.html").write_text(page,encoding="utf8")
    for f in [Q/"build.log",Q/"import.log",*(Q/"build").glob("*.log"),*(Q/"android").glob("*.log")]:
        assert "ERROR:" not in f.read_text(encoding="utf8")
        copy(f,"release/"+f.relative_to(Q).as_posix())
    copy(Q/"build/runtime.json","release/runtime.json")
    for path,h in read(Q/"build/runtime.json").items():assert digest(ROOT/path)==h,path
    return reports

def release():
    assert not OUT.exists() and not ARCHIVE.exists(),"Never overwrite an earlier release."
    old_count=previous()
    with tempfile.TemporaryDirectory(dir=Q,prefix="publish-") as tmp:
        out=Path(tmp)/"P1I"
        reports=stage(out)
        with ZipFile(PRE) as z:names=set(z.namelist())
        names.update(["P1I验收.md","tools/build_tail.py","tools/test_tail.py","tools/publish_tail.py",
                      "core/tail_seam.gd","tests/tail_seam_test.gd","tests/tail_touch_test.gd"])
        names.update([n+".uid" for n in names if n.endswith(".gd")])
        archive=Path(tmp)/ARCHIVE.name
        with ZipFile(archive,"w",ZIP_DEFLATED) as z:
            for name in sorted(names):z.write(ROOT/name,name)
        with ZipFile(archive) as z:
            assert z.testzip() is None and all(z.read(n)==(ROOT/n).read_bytes() for n in names)
        assets=[BUILD/(STEM+ext) for ext in (".apk",".exe")]+[archive]
        receipt=dict(version="0.3.9",package="org.interchangestudio.touch.p1i",previous_verified=old_count,
                     artifacts={p.name:digest(p) for p in assets},source_files=len(names))
        (out/"receipt.json").write_text(json.dumps(receipt,indent=2),encoding="utf8")
        hashes={n:digest(ROOT/n) for n in names}
        hashes.update({"build/"+p.name:digest(p) for p in assets})
        hashes.update({"build/P1I/"+p.relative_to(out).as_posix():digest(p) for p in out.rglob("*") if p.is_file()})
        (out/"sha256.txt").write_text("".join(h+"  "+n+"\n" for n,h in sorted(hashes.items())),encoding="utf8")
        archive.rename(ARCHIVE)
        out.rename(OUT)
        for n,h in hashes.items():assert digest(ROOT/n)==h,n
        print("verified",len(hashes),receipt)
if __name__=="__main__":release()

