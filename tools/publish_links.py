"""Archive verified local P1G evidence without touching P1F or personal profiles."""
from pathlib import Path
from hashlib import sha256
from statistics import median
from zipfile import ZipFile, ZIP_DEFLATED
import json, shutil, sys, html
ROOT=Path(__file__).resolve().parents[1]
Q=ROOT/".local/qa/p1g"
OLD=ROOT/"build/P1F"
OUT=ROOT/"build/P1G"
STEM=ROOT/"build/InterchangeStudio-0.3.7"
PRE=ROOT/"build/InterchangeStudio-0.3.6-source.zip"
def data(f):return json.loads(f.read_text(encoding="utf8"))
def save(f,obj):
    f.parent.mkdir(exist_ok=True,parents=True)
    f.write_text(json.dumps(obj,ensure_ascii=False,indent=2)+"\n",encoding="utf8")
def copy(f,dest):
    dst=OUT/dest
    dst.parent.mkdir(parents=True,exist_ok=True)
    shutil.copy2(f,dst)
def digest(f):return sha256(f.read_bytes()).hexdigest()
def log(f,dest="tests"):
    s=f.read_text(encoding="utf8")
    assert s.strip().endswith("exit=0") and not any(x in s for x in ["FAIL ","ERROR:","WARNING:"]),f
    assert f.stem+"_test " in s and any(x in s for x in ("failed=0","failures=0",'"failures": []')),f
    copy(f,dest+"/"+f.name)
def verify_previous():
    assert digest(PRE)=="28e484c5a7f3dfed2e367bbaf8c95c82b34e942009835a2f6d4b5e0ef20a8bac"
    lines=(OLD/"sha256.txt").read_text(encoding="utf8").splitlines()
    with ZipFile(PRE) as z:
        for row in lines:
            h,name=row.split("  ",1)
            actual=sha256(z.read(name)).hexdigest() if name in z.namelist() else digest(ROOT/name)
            assert h==actual,name
    return len(lines)
def phases(report):
    info={}
    for phase in ["ten","ordinary"]:
        rows=[r for r in report["counts"] if r["phase"]==phase]
        assert len(rows)==12 and all(r["tool_entries"]==1 and not r["repeated_settings"] for r in rows)
        info[phase]={k:median(r[k] for r in rows) for k in ["actions","action_ms","picks","confirms","menu","tool_entries","returns","repeated_settings"]}
        info[phase]["retries_total"]=sum(r["retries"] for r in rows)
    return info
def archive():
    total=verify_previous()
    base=Q/"base/.local/qa"
    log(base/"p1f/ui/baseline/mainlines.log","original")
    log(base/"p1f/ui/probe/probe.log","original")
    copy(base/"p1f/mainlines/logic/report.json","original/inputs.json")
    copy(OLD/"tests/mainlines_touch.log","original/mainlines_touch.log")
    original=base/"p1g/probe/logic"
    inputs=list(original.glob("*_C*.json"))
    assert len(inputs)==36
    for f in inputs:copy(f,"original/probe/"+f.name)
    for f in (Q.parent/"p1f/mainlines/render").glob("*_821_8_turn_[13].png"):copy(f,"original/"+f.name)
    for f in (Q/"ui/checks").glob("*.log"):
        if f.stem=="link_safety":copy(f,"attempts/initial_safety_assertion.log")
        else:log(f,"tests/unit")
    for f in (Q/"interrupted").glob("*"):
        if f.is_file():copy(f,"attempts/"+f.name)
    for f in (Q/"takeover").glob("click_*.log"):
        copy(f,"tests/desktop/"+f.name)
    for name in ["ports_0.log","rerun.log"]:
        if (Q/"takeover"/name).exists():copy(Q/"takeover"/name,"attempts/"+name)
    for folder in ["logs","sizes","locale","verified"]:
        for f in (Q/"ui"/folder).glob("*.log"):log(f)
    for group in ["mainlines","continuous","link_safety","branch_touch","branch_mesh","curve_ui","p1c","touch_map","mobile","studio","plan_locale","i18n","edit","desktop_ports"]:
        assert (OUT/"tests"/(group+".log")).is_file(),group
    copy(Q/"phone_status.log","tests/phone_status.log")
    copy(Q/"safety.json","tests/safety.json")
    safety=data(Q/"safety.json")
    assert not safety["failed"] and len(safety["samples"])>=82
    sources={"links":"mainlines/render","continuous":"continuous_replay/new/render","branches":"touch/render","reject":"touch/logic/reject","curves":"curve/render","compact":"after","mobile":"ui/sizes"}
    reports={}
    for dest,src in sources.items():
        root=Q/src
        f=root/("mobile-report.json" if dest=="mobile" else "report.json")
        reports[dest]=data(f)
        assert not reports[dest]["failed"],src
        copy(f,dest+"/report.json")
        for img in root.glob("*.png"):
            if dest=="links" and "_offer_" in img.stem:
                if not any(img.stem==r["case"]+"_offer_"+str(r["index"]) and "offer" in r for r in reports[dest]["safety"]):continue
            if dest in ("compact","curves") and not img.stem.startswith(("zh_640","en_640")):continue
            if dest=="branches" and not img.stem.endswith(("close_top","close_oblique","built_3","reload","keyboard")):continue
            if dest=="continuous" and not img.stem.endswith(("_10","built2","draft0","reopened","redo")):continue
            copy(img,dest+"/"+img.name)
    for f in (Q/"ui/desktop").glob("*link*.png"):copy(f,"desktop/"+f.name)
    for f in (Q/"ui/locale").glob("*.json"):copy(f,"tests/"+f.name)
    for f in (Q/"touch/render").glob("*_plan.json"):copy(f,"branches/"+f.name)
    matches=data(Q/"touch/formal.json")
    assert len(matches)==12 and len({row["tag"] for row in matches})==12
    for row in matches:
        tag=row["tag"]
        mesh=Q/"touch/render"/(tag+"_mesh.json")
        assert row["sha256"][1]==data(mesh)["sha256"]==digest(Q/"touch/render"/(tag+"_plan.json"))
        assert len(row["after"])==4 and row["branch_overlap_m2"][1]<0.001
        copy(mesh,"branches/"+mesh.name)
    copy(Q/"touch/formal.json","branches/formal.json")
    assert len(reports["branches"]["lane_sweeps"])==216
    ui=reports["mobile"]
    assert len(ui["button_events"])==ui["clicks"]>=780 and ui["screenshots"]>=194
    assert all(v["visible_buttons"]<=5 and v["active_map_fraction"]>=.90 for v in ui["pages"] if v["page"]=="overview")
    current=reports["links"]
    links=[r for r in current["reuse"] if r["kind"]=="link"]
    assert len(links)==36 and all(not r["issues"] and r["remains_active"] and all(not j["code"] for j in r["joints"]) for r in links)
    bad=current["safety"]
    assert len(bad)==10 and all(r["corrected"]["verified"] and r["corrected"]["ok"] for r in bad)
    results={}
    for case in sorted({r["case"] for r in links}):
        rows=[r for r in links if r["case"]==case]
        assert sum(r["tool_opens"] for r in rows)==1
        results[case]={k:sum(r[k] for r in rows) for k in ["gestures","elapsed_ms","tool_opens","point_taps","build_confirms","rejected","setting_edits","menu"]}
        results[case]["new_pick_failed"]=sum(not r["repick"]["audit"]["ok"] for r in bad if r["case"]==case and "repick" in r)
    old_flow=Q.parent/"p1f/continuous_replay/new/render/report.json"
    copy(old_flow,"original/continuous.json")
    summary=dict(previous_hashes=total,archived_inputs=len(inputs),rejected=len(bad),corrected=sum(r["corrected"]["ok"] for r in bad),
        direct_repicks=sum(r.get("repick",{}).get("audit",{}).get("ok",False) for r in bad),
        adopted=sum("offer" in r for r in bad),by_case=results,previous=phases(data(old_flow)),current=phases(reports["continuous"]),
        counts={k:{field:r.get(field) for field in ["passed","failed","minimum","screenshots"]} for k,r in reports.items()})
    save(OUT/"comparison.json",summary)
    print(json.dumps(summary,ensure_ascii=False))
def release():
    for f in [Q/"build.log",Q/"final_import.log",*(Q/"build").glob("*.log"),*(Q/"android").glob("*.log")]:
        assert not "ERROR:" in f.read_text(encoding="utf8"),f
        copy(f,"release/"+f.name)
    files=data(Q/"build/runtime.json")
    for n,h in files.items():assert digest(ROOT/n)==h,n
    copy(Q/"build/runtime.json","release/runtime.json")
    for ext in [".exe",".apk"]:assert Path(str(STEM)+ext).stat().st_size>10000000
    with ZipFile(PRE) as z:names=set(z.namelist())
    names.update(["P1G验收.md","core/link_check.gd","tests/link_latency.gd","tests/link_safety_test.gd",
                  "tools/bench_links.py","tools/build_links.py","tools/publish_links.py","tools/replay_036.py"])
    names.update([x+".uid" for x in names if x.endswith(".gd")])
    names=sorted(names)
    archive=Path(str(STEM)+"-source.zip")
    with ZipFile(archive,"w",ZIP_DEFLATED) as z:
        for item in names:z.write(ROOT/item,item)
    with ZipFile(archive) as z:
        assert z.testzip() is None
        for n in names:assert z.read(n)==(ROOT/n).read_bytes()
    paths=[str(STEM.name)+ext for ext in [".exe",".apk","-source.zip"]]
    receipt={"version":"0.3.7","package":"org.interchangestudio.touch.p1g","source_files":len(names),
        "artifacts":{n:digest(ROOT/"build"/n) for n in paths},"previous_verified":verify_previous()}
    save(OUT/"receipt.json",receipt)
    listing=OUT/"sha256.txt"
    files=[ROOT/n for n in names]+[ROOT/"build"/n for n in paths]+[p for p in OUT.rglob("*") if p.is_file() and p!=listing]
    listing.write_text("".join(digest(f)+"  "+f.relative_to(ROOT).as_posix()+"\n" for f in sorted(files)),encoding="utf8")
    for line in listing.read_text(encoding="utf8").splitlines():
        h,n=line.split("  ",1)
        assert digest(ROOT/n)==h,n
    print("verified",len(files),receipt)
def performance():
    for kind in ["links","branches"]:
        clean=[]
        for path in sorted((Q/"latency"/kind).iterdir()):
            good=True
            docs={}
            for label in ["old","new"]:
                d=path/label
                try:
                    lines=(d/"concurrent.log").read_text().splitlines()
                    r=data(d/("link.json" if kind=="links" else "report.json"))
                    assert lines and all(x.endswith(" -") for x in lines)
                    assert not r["failed"] and r["version"]==("0.3.6" if label=="old" else "0.3.7")
                    assert "ERROR:" not in (d/"run.log").read_text(encoding="utf8")
                    if kind=="links":assert len(r["rows"])==18 and not r["misses"] and all(not row["issues"] for row in r["rows"])
                    else:assert all(s["valid_samples"]==180 and s["valid"]==5 for s in r["summary"])
                    docs[label]=r
                except (FileNotFoundError,AssertionError):good=False
            if good and kind=="links":
                assert [(r["a"],r["b"]) for r in docs["old"]["rows"]]==[(r["a"],r["b"]) for r in docs["new"]["rows"]]
            if good:clean.append(path.name)
            for label in ["old","new"]:
                for f in (path/label).glob("*"):
                    if f.name in ["run.log","concurrent.log","link.json","report.json"]:
                        copy(f,"performance/"+kind+"/"+("clean-" if good else "excluded-")+path.name+"/"+label+"/"+f.name)
        print(kind,clean)
def gallery():
    parts=['<!doctype html><html lang="zh-CN"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>互通工坊 0.3.7 · 普通连接</title><style>body{background:#0e2027;color:#edf5f5;font:16px/1.65 system-ui;max-width:1240px;margin:auto;padding:20px}a{color:#67e3cc}section{display:grid;gap:16px;grid-template-columns:repeat(auto-fit,minmax(min(100%,480px),1fr))}figure{margin:0}img{display:block;width:100%;border-radius:10px}figcaption{padding:5px;color:#a3cbc8}h2{margin-top:38px}</style><h1>互通工坊 0.3.7 · 普通连接</h1><p>Godot 桌面渲染及模拟触控。点击可看原图。小米 15 实机待验。</p><a href="comparison.json">操作计数</a>　<a href="links/report.json">坐标及事件</a>　<a href="tests/safety.json">全量对照</a>　<a href="sha256.txt">哈希</a>']
    for title,rows in [
        ("斜交首条连接 · 821 × 369",[("original","821_8_turn_1","0.3.6 已建成"),("links","821_8_blocked_0","建造前拦截"),("links","821_8_details_0","受阻详情"),("links","821_8_offer_0","寻路仅提出建议"),("links","821_8_corrected_0","采纳后复核"),("links","821_8_turn_1","确认后接下一组")]),
        ("第三条连接 · 保留一端",[("links","780_0_blocked_2","短坡"),("links","780_0_repick_2","单端改选"),("links","821_8_repick_2","镜像改选结果"),("links","821_8_corrected_2","再次检查"),("links","821_8_trace_turn","实际方向与车道"),("links","821_8_corrected_reload","撤销重做与跨语言重开")]),
        ("两种安全区与其他尺寸",[("links","821_52_turn_3","左侧留白"),("links","640_0_turn_3","640"),("links","844_0_turn_3","844"),("links","915_0_details_2","915 盖梁"),("mobile","640_keyboard99","模拟键盘")]),
        ("连续操作与双支接头",[("continuous","821_8_10","连续十段"),("continuous","821_8_built2","独立三次连接"),("branches","821_52_close_top","双支俯视"),("branches","821_8_close_oblique","斜视")]),
        ("桌面",[("desktop","link_risk","选道"),("desktop","link_offer","建议"),("desktop","link_checked","采纳")])]:
        parts.append("<h2>"+title+"</h2><section>")
        for group,key,desc in rows:
            for language in ["zh","en"]:
                rel=group+"/"+language+"_"+key+".png"
                assert (OUT/rel).is_file(),rel
                parts.append(f'<figure><a href="{rel}"><img loading="lazy" alt="{desc}" src="{rel}"></a><figcaption>{language} · {desc}</figcaption></figure>')
        parts.append("</section>")
    (OUT/"index.html").write_text("\n".join(parts)+"</html>",encoding="utf8")
if __name__=="__main__":
    for step in sys.argv[1:]:{"archive":archive,"performance":performance,"gallery":gallery,"release":release}[step]()
