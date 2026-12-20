"""Run identical Windows rendered replays, validate the raw data and compare."""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import math
import os
import re
import shutil
import statistics
import subprocess
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = Path("tests/p1b_benchmark.gd")
OLD = ROOT / ".local/qa/p1b/old"
WORK = ROOT / ".local/qa/p1b/bench"
OUT = ROOT / ".local/qa/p1b/replay"
LOCAL_BASELINE = False
PAIR=("0.3.2","0.3.3")
STAGE="P1C"
CASES = ["grid_12", "grid_48", "grid_144", "grid_288", "grid_432", "dense_48"]
NAV = ["far_pan", "far_zoom", "near_pan", "near_zoom"]
TASKS = NAV + ["pick", "snap", "drag"]
LABELS = ["远景平移", "远景缩放", "近景平移", "近景缩放", "拾取", "吸附", "节点拖动"]
VERSIONS = {"old": "旧版", "new": "新版"}


def require(ok, note):
    if not ok:
        raise ValueError(note)


def validate(data, log, version):
    require("P1B complete failures=0" in log and not re.search(
        r"\b(?:ERROR|WARNING|Exception|FATAL|CRASH)\b|CHECK FAILED|SCRIPT ERROR", log, re.I),
        "Godot log contains an error or lacks completion marker")
    require(not data["errors"] and data["mobile"] and data["pixels"] == [1440, 900]
            and data["display"] != "headless", "Wrong environment")
    require(data["local_api"] == (LOCAL_BASELINE or version == "new"), "Unexpected project revision")
    if LOCAL_BASELINE:
        require(data["version"] == PAIR[0 if version=="old" else 1],"Wrong comparison version")
    require(data["script_sha256"] == hashlib.sha256((ROOT / SCRIPT).read_bytes()).hexdigest(),
            "Benchmark source changed")
    require([r["case"] for r in data["tiers"]] == CASES, "Missing tiers")
    for r in data["tiers"]:
        name = r["case"]
        require(r["moving"] == r["cars"] == r["instances"] == r["roads"] * 2, name)
        # Floating-point chainage near an exact 3 m multiple may add one
        # interval. Compare observed counts across revisions in the report.
        require(r["roads"] * 101 <= r["samples"] <= r["roads"] * 102 and len(r["commits"]) == 3, name)
        for action in TASKS[:-1]:
            key, n = ("changes", 60) if action in NAV else ("hits", 24)
            require(r[action][key] == n and len(r[action]["frame_ms"]) == n, name + action)
        for trial in r["commits"]:
            require(trial["drag"]["steps"] == len(trial["drag"]["frame_ms"]) == 36, name)
            require(0 < trial["sync_ms"] <= trial["first_draw_ms"] <= trial["complete_ms"], name)
            require(trial["displacement_m"] > 1 and trial["issues"] == 0, name)
            if LOCAL_BASELINE or version == "new":
                update = trial["update"]
                require(update["mode"] == "local" and update["dirty_count"] == 1 and
                        update["traffic"]["cars"] == r["cars"], f"{name} expected local edit")


def collect(version, folder):
    log = (folder / "run.log").read_bytes()
    text = log.decode("utf-16") if log.startswith(b"\xff\xfe") else log.decode("utf-8-sig")
    raw = folder / "appdata/InterchangeStudio/p1b_benchmark.json"
    data = json.loads(raw.read_text(encoding="utf8"))
    validate(data, text, version)
    OUT.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(raw, OUT / f"{version}.json")
    (OUT / f"{version}.log").write_text(text, encoding="utf8")
    print(f"{version} validated {len(data['tiers'])} tiers, 18 commits")


def launch(version, godot):
    project = OLD if version == "old" else ROOT
    require((project / "project.godot").is_file(), f"Missing {project}")
    if project == OLD:
        shutil.copyfile(ROOT / SCRIPT, project / SCRIPT)
    folder = WORK / f"{version}-{datetime.now():%Y%m%d-%H%M%S}"
    env = os.environ.copy()
    for name in ("APPDATA", "LOCALAPPDATA", "TEMP", "TMP"):
        path = folder / {"APPDATA": "appdata", "LOCALAPPDATA": "localdata"}.get(name, "temp")
        path.mkdir(parents=True, exist_ok=True)
        env[name] = str(path)
    args = [str(godot), "--path", str(project), "--resolution", "1440x900",
            "--position", "-1900,-1400", "--audio-driver", "Dummy", "--quit-after", "6000",
            "--script", "res://" + SCRIPT.as_posix(), "--", "--mobile"]
    if STAGE in ("P1D","P1E") and os.name=="nt":
        # Avoid unrelated focus and mouse events interrupting a 60-step pinch.
        import ctypes
        from ctypes import wintypes as wt
        user=ctypes.WinDLL("user32",use_last_error=True)
        user.CreateDesktopW.argtypes=[wt.LPCWSTR,wt.LPCWSTR,wt.LPVOID,wt.DWORD,wt.DWORD,wt.LPVOID]
        user.CreateDesktopW.restype=wt.HANDLE
        user.CloseDesktop.argtypes=[wt.HANDLE]
        start=subprocess.STARTUPINFO()
        start.lpDesktop="RoadBench"+str(os.getpid())
        desktop=user.CreateDesktopW(start.lpDesktop,None,None,0,0x1ff,None)
        if not desktop:raise ctypes.WinError(ctypes.get_last_error())
        try:
            args[0]=str(godot).replace("_console.exe",".exe")
            args[args.index("--position"):args.index("--audio-driver")]=["--log-file",str(folder/"run.log")]
            subprocess.run(args,env=env,cwd=ROOT,startupinfo=start,creationflags=subprocess.CREATE_NO_WINDOW,timeout=1500,check=True)
        finally:
            user.CloseDesktop(desktop)
    else:
        with (folder / "run.log").open("wb") as log:
            proc = subprocess.Popen(args, env=env, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            for line in proc.stdout:
                log.write(line)
                log.flush()
                print(line.decode("utf8", "replace").rstrip(), flush=True)
            require(proc.wait() == 0, f"Godot failed. See {folder}")
    collect(version, folder)


def summary(samples):
    values = sorted(samples)
    return {"n": len(values), "p50": round(statistics.median(values), 3),
            "p95": values[math.ceil(0.95 * len(values)) - 1],
            "p99": values[math.ceil(0.99 * len(values)) - 1], "max": values[-1],
            "gt33_3": sum(x > 1000 / 30 for x in values), "gt50": sum(x > 50 for x in values),
            "gt100": sum(x > 100 for x in values)}


def table(title, headings, rows):
    return ["", f"## {title}", "", "| " + " | ".join(headings) + " |",
            "|" + "---|" * len(headings)] + ["| " + " | ".join(map(str, r)) + " |" for r in rows]


def samples(row, action, metric):
    if action == "commit":
        return [c[metric] for c in row["commits"]]
    if action == "drag":
        return [x for c in row["commits"] for x in c[action][metric]]
    return row[action][metric]


def report():
    raw = {}
    stats = {}
    series = []
    for ver in VERSIONS:
        raw[ver] = json.loads((OUT / f"{ver}.json").read_text(encoding="utf8"))
        validate(raw[ver], (OUT / f"{ver}.log").read_text(encoding="utf8"), ver)
        for r in raw[ver]["tiers"]:
            for action in TASKS + ["commit"]:
                metrics = (["sync_ms", "first_draw_ms", "complete_ms", "readback_ms"] if action == "commit"
                           else ["cpu_ms", "input_draw_ms", "frame_ms"])
                for metric in metrics:
                    stats[ver, r["case"], action, metric] = s = summary(samples(r, action, metric))
                    series.append({"version": ver, "case": r["case"], "action": action, "ms": metric, **s})
    old, new = raw["old"], raw["new"]
    for key in ("cpu", "gpu", "threads", "engine", "script_sha256", "viewport", "pixels", "max_fps", "vsync", "renderer"):
        require(old[key] == new[key], "Mismatched " + key)
    commits, nav, latency, blocks, memory = [], [], [], [], []
    for base, r in zip(old["tiers"], new["tiers"]):
        case = r["case"]
        for field in ("samples", "roads", "moving", "instances", "length_m", "layers"):
            require(base[field] == r[field], f"Mismatched {case} {field}")
        for name in NAV:
            require(abs(base[name]["span_m"] - r[name]["span_m"]) < 0.001, f"Camera mismatch {case}")
        for a, b in zip(base["commits"], r["commits"]):
            require(abs(a["displacement_m"] - b["displacement_m"]) < 0.001, f"Edit mismatch {case}")
        label = "四层 48" if r["layers"] == 4 else str(r["roads"])

        def pair(action, metric, stat="p50"):
            return " → ".join(f"{stats[v, case, action, metric][stat]:.2f}" for v in VERSIONS)

        commits.append([label, f"{r['samples']:,}", r["moving"],
                        pair("commit", "sync_ms"), pair("commit", "first_draw_ms"),
                        pair("commit", "complete_ms"), pair("commit", "complete_ms", "max")])
        nav.append([label] + [pair(action, "frame_ms", "p95") for action in NAV])
        for action, title in zip(TASKS[4:], LABELS[4:]):
            latency.append([label, title, pair(action, "cpu_ms"), pair(action, "input_draw_ms"),
                            pair(action, "input_draw_ms", "p95"), pair(action, "frame_ms", "p95")])

        def mid(*keys):
            vals = []
            for trial in r["commits"]:
                value = trial["update"]
                for k in keys:
                    value = value[k]
                vals.append(value)
            return statistics.median(vals)

        blocks.append([label, mid("dirty_count"), mid("mesh", "roads_rebuilt"),
                       f"{mid('mesh', 'blocks_rebuilt')}/{mid('mesh','blocks_total')}",
                       f"{mid('site','blocks_rebuilt')}/{mid('site','blocks_total')}",
                       mid("audit", "checked"), mid("pick", "rebuilt"), mid("traffic", "instance_writes"),
                       f"{mid('mesh_ms'):.2f}", f"{mid('audit_ms'):.2f}"])
        memory.append([label] + [" → ".join(f"{row['memory_end'][key] / (1024**2):.1f}" for row in (base, r))
                                 for key in ["static_bytes", "static_peak_bytes", "video_bytes", "buffer_bytes"]])

    with (OUT / "metrics.csv").open("w", encoding="utf-8-sig", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=series[0])
        writer.writeheader()
        writer.writerows(series)

    lines = ["# " + (STAGE if LOCAL_BASELINE else "P1B") + " · 同机道路编辑性能对照", "",
             f"表中顺序均为 {old['version']} → {new['version']}，时间单位为毫秒。"
             "两版均实测六个场景，逐次核验 18 次节点提交、144 次拾取、144 次车道吸附和 648 步连续拖动。"
             "每个场景均确认实例与活动车数相同，所有车辆在导航期间改变了行驶位置。",
             "", "[旧版原始记录](old.json) ｜ [新版原始记录](new.json) ｜ [旧版日志](old.log) ｜ "
             "[新版日志](new.log) ｜ [各动作分位数及卡顿计数](metrics.csv)"]
    lines += table("点击应用后等待多久", ["段数", "采样点", "活动车", "同步中位", "首帧中位", "完成上界中位", "完成上界最慢"], commits)
    lines += ["", "每档三次提交，按窗口内「应用」按钮的真实位置触发。同步耗时到输入处理返回，含所有编辑计算。"
              "首帧耗时到引擎发出 frame_post_draw。完成上界再加一次同步纹理读回，以确认可读到完成的帧。"
              "读回增加了额外开销，见原始 readback_ms。三次样本只报告中位和最慢值。"]
    lines += table("新版每次提交的局部工作量中位数",
                   ["段数", "变更段", "重算网格段", "道路块重建/总量", "场地块重建/总量", "检查段", "索引重建段", "车实例写入", "网格耗时", "检查耗时"], blocks)
    lines += ["", ("两版均为局部重建。" if LOCAL_BASELINE else "旧版全部重建，未划分区块。") +
              "新版单段变动会涉及相邻几何与跨层检查。"
              "原始 commits[].update 包含各阶段耗时、索引候选、几何和车辆计数。"
              "密集区需单独看，简单直道的速度不能直接套用于相交道路。"]
    lines += table("平移和缩放帧间隔 P95", ["段数"] + LABELS[:4], nav)
    lines += table("选路、吸附和节点拖动", ["段数", "操作", "输入处理 P50", "至绘制 P50", "至绘制 P95", "帧间隔 P95"], latency)
    rows = []
    for i, case in enumerate(CASES):
        for ver in VERSIONS:
            frames = [x for task in TASKS for x in samples(raw[ver]["tiers"][i], task, "frame_ms")]
            s = summary(frames)
            rows.append([commits[i][0], VERSIONS[ver], s["n"]] + [f"{s[k]:.2f}" for k in ["p50", "p95", "p99", "max"]] +
                        [s[k] for k in ["gt33_3", "gt50", "gt100"]])
    lines += table("交互长帧统计", ["段数", "版本", "帧数", "P50", "P95", "P99", "最慢", ">33⅓", ">50", ">100"], rows)
    lines += ["", "每档交互包含 240 帧导航、48 次点击和 108 步拖动。提交单列，不计入上表。"
              "卡顿按帧间隔超过各阈值的次数累计，三列有包含关系。尾部采用最近秩分位数，保留所有长帧。"]
    lines += table("场景结束时的引擎内存计数（MiB）", ["段数", "静态内存", "进程内累计静态峰值", "显存", "图形缓冲"], memory)
    lines += ["", "静态内存采用 Godot 的分配统计，未测系统进程工作集。峰值从进程启动累计，四层样例在 432 段之后。"
              "图形缓冲已包含在显存计数内，不宜叠加。", "",
              "## 复测条件", "",
              f"- {new['platform']}，{new['cpu']}，{new['threads']} 逻辑线程，{new['gpu']}，"
              f"Godot {new['engine']}，{new['renderer']}，帧率上限 {new['max_fps']}，VSync 枚举值 {new['vsync']}。"
              "两版均使用 1440×900 图形窗口与 --mobile，逻辑视口 "
              f"{int(new['viewport'][0])}×{int(new['viewport'][1])}。分别采集于 {old['utc']}Z 和 {new['utc']}Z。",
              "- 普通场景每幅道路长 300 m，双车道，三列、横向相邻列中心间距 350 m，行距 24 m。"
              "密集区共四层，层高差 10 m，每层 12 幅，间距 20 m，邻层正交。采样点取自实际生成结果。",
              "- 每档在远景全图尺度和近景 165 m 视野分别注入单指平移与双指缩放，各 60 步。"
              "随后在道路中心附近分别拾取和吸附 24 次，交替点选两条车道。连续三次从 50% 处拖动节点，每次 36 步并提交。"
              "每次提交后核验节点位移、草稿清空与检查结果。",
              "- 输入延迟从 Godot 注入事件开始，到本帧绘制结束，含界面与渲染。帧间隔按相邻绘制结束时刻计算。"
              "窗口置于屏幕外并禁用焦点，走真实图形管线。系统调度与后台负载会影响峰值。"
              "未覆盖物理触屏、显示扫描、移动设备或长时间热稳定性。",
              "- 每版运行一个独立进程，按固定顺序测六档。耗时分布只代表本轮，不推断各次长帧的单一原因。"
              "原始数据保存完整帧序列和每次提交详情，可按操作分别核对。",
              "", "在工程根目录执行以下命令。旧版源快照放在 `.local/qa/p1b/old`，两份工程先完成 Godot 导入。"
              "脚本只向旧快照复制同一份基准文件，两个进程分别使用新的隔离用户目录。", "",
              "```powershell", "python -X utf8 tools/bench_p1b.py both", "python -X utf8 tools/bench_p1b.py report", "```", "",
              f"[Godot 回放](../../../tests/p1b_benchmark.gd) ｜ [运行与统计](../../../tools/bench_p1b.py)  ",
              f"基准脚本 SHA-256 为 `{new['script_sha256']}`。"]
    (OUT / "实测.md").write_text("\n".join(lines) + "\n", encoding="utf8")
    print("Wrote", OUT / "实测.md", "and", len(series), "metric series")



def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("old", "new", "both", "report"))
    parser.add_argument("--godot", type=Path, default=Path(r"E:\Godot\Godot_v4.7.2-stable_win64_console.exe"))
    parser.add_argument("--collect", type=Path, help="Validate an existing isolated run folder")
    args = parser.parse_args()
    if args.collect:
        require(args.mode in VERSIONS, "Use old or new with --collect")
        collect(args.mode, args.collect)
    elif args.mode != "report":
        for version in VERSIONS if args.mode == "both" else [args.mode]:
            launch(version, args.godot)
    if args.mode in ("both", "report"):
        report()


if __name__ == "__main__":
    main()
