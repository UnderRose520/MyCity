"""Replay unmodified 0.3.6, then add read-only instrumentation to its test."""
from pathlib import Path
import hashlib, os, subprocess, sys, zipfile
from test_mobile_ui import ROOT, ENGINE
p=ROOT/".local/qa/p1g/base"
a=ROOT/"build/InterchangeStudio-0.3.6-source.zip"
assert hashlib.sha256(a.read_bytes()).hexdigest()=="28e484c5a7f3dfed2e367bbaf8c95c82b34e942009835a2f6d4b5e0ef20a8bac"
with zipfile.ZipFile(a) as source:source.extractall(p)
env=os.environ.copy()
for key in ("APPDATA","LOCALAPPDATA","TEMP","TMP"):
    dest=p/".local/qa/import"/key
    dest.mkdir(parents=True,exist_ok=True)
    env[key]=str(dest)
subprocess.run([ENGINE,"--path",str(p),"--headless","--import"],env=env,check=True,timeout=180)
import test_mobile_ui as t
t.ROOT=p
t.QA=p/".local/qa/p1f/ui"
args=["--headless","--max-fps","500","--quit-after","30000"]
t.test("mainlines","baseline",args)
s=(p/"tests/mainlines_test.gd").read_text(encoding="utf8")
s=s[:s.index("\t\t\t_directions(idx)")]+"""			await _three_links(idx,lang)
"""+s[s.index('\t\t\tcheckpoint("")'):]
s=s.replace("p1f/mainlines","p1g/probe").replace("mainlines_test passed","probe_test passed")
s=s.replace("		var preview=ui.preview_points", """		var spec=app.link_spec(app.last)
		spec.id="C%d"%app.book.data.serial
		var index=preload("res://core/ramp_clearance.gd").new()
		index.rebuild(app.book.roads,app.terrain)
		for bend in [0,-6,6,-12,12,-22,22,-35,35,-55,55]:
			spec.bend=bend
			var candidate=app.book.make_custom(spec)
			var track=Inspect.Track.new(candidate,0)
			var rr={"length":0.0,"grade":0.0,"issues":[]}
			track.audit_profile(rr)
			var check1=Inspect.analyze(app.book.roads+[candidate])
			var conflicts=check1.issues.filter(func(a):return a.id==candidate.id or a.get("other")==candidate.id)
			var snap=app.road_view.preview_supports(candidate)
			var gap=index.check_affected(candidate,snap)
			var by={}
			for hit in gap.issues:
				var k=hit.id+"/"+hit.other+" "+hit.code+" "+hit.upper_kind+" "+hit.lower_kind
				by[k]=by.get(k,0)+1
			print("AUDIT ",JSON.stringify({"case":tag,"j":j,"bend":bend,"g":rr.grade,"conflicts":conflicts,"hit":by,"un":gap.unchecked.slice(0,2),"min":gap.minimum,"exempt":index.stats.exempt,"ok":gap.clear and conflicts.is_empty()}))
			if bend==0:
				var doc={"spec":spec,"input":app.book.data,"trace":Array(candidate.points),"deck":gap,"piers":snap.items,"width":2*track.width,"hosts":[2*Inspect.Track.new(source,0).width,2*Inspect.Track.new(target,0).width]}
				var f=FileAccess.open(out_dir+tag+"_"+candidate.id+".json",FileAccess.WRITE)
				f.store_string(JSON.stringify(doc," ",true,true))
				f.close()
			if gap.clear and conflicts.is_empty():break
		var preview=ui.preview_points""")
s=s.replace("for idx in CASES.size():","for idx in [5,1,0,2,3,4]:")
(p/"tests/probe_test.gd").write_text(s,encoding="utf8")
t.test("probe","probe",args)
