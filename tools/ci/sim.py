#!/usr/bin/env python3
"""macOS 러너: 시뮬레이터에 앱을 깔고 tests/sim/*.txt 의 오른쪽 단추 시험을 돌린다. 사용: sim.py 앱.app [이름에 든 글(|로 여럿)]
한 줄 = 이름 | M | 앱에서 하는 법 | 시험 문서 | 명령; 명령.  결과·화면은 out/ 에."""
import glob, json, os, plistlib, re, shutil, struct, subprocess, sys, time, zlib
app, only = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else ""
OUT = os.path.abspath("out"); shutil.rmtree(OUT, ignore_errors=True); os.makedirs(OUT)
def sh(*a, check=True):
    p = subprocess.run(a, capture_output=True, text=True, timeout=900)
    if check and p.returncode: raise RuntimeError(f"{a[:5]} {p.stdout[-800:]} {p.stderr[-800:]}")
    return p.stdout
sim = lambda *a, **k: sh("xcrun", "simctl", *a, **k)
def png(path, rgb, w=600, h=400):
    c = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    open(path, "wb").write(b"\x89PNG\r\n\x1a\n" + c(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + c(b"IDAT", zlib.compress((b"\0" + bytes(rgb) * w) * h)) + c(b"IEND", b""))

steps, cases, group = [], [], ""
for f in sorted(glob.glob("tests/sim/*.txt")):
    for l in open(f, encoding="utf-8"):
        l = l.rstrip("\n")
        if l.startswith("["): group = l.strip("[]")
        if not l.strip() or l[0] in "#[": continue
        name, _, _, doc, cmds = [x.strip() for x in l.split(" | ", 4)]
        if only and not re.search(only, group + " " + name): continue
        cases.append((group, name))
        steps += [f"case {name}", f"new {doc}" if doc in ("hwp", "hwpx") else f"open {doc}"] + [c.lstrip() for c in cmds.split("; ")]
rts = [r for r in json.loads(sim("list", "-j", "runtimes"))["runtimes"] if r.get("isAvailable") and "tvOS" in r["name"]]
rt = max(rts, key=lambda r: [int(x) for x in r["version"].split(".")])
types = [t for t in (rt.get("supportedDeviceTypes") or json.loads(sim("list", "-j", "devicetypes"))["devicetypes"]) if "Apple-TV" in t["identifier"]]
types.sort(key=lambda t: ("1080" in t["name"], "3rd" not in t["name"], "4K" not in t["name"]))
U = sim("create", "hwp", types[0]["identifier"], rt["identifier"]).strip()
t0 = time.time(); sim("bootstatus", U, "-b"); print("시뮬레이터", types[0]["name"], rt["version"], f"{time.time() - t0:.0f}초", flush=True)
info = plistlib.load(open(f"{app}/Info.plist", "rb")); bid, exe = info["CFBundleIdentifier"], info["CFBundleExecutable"]
sim("install", U, app)
caches = sim("get_app_container", U, bid, "data").strip() + "/Library/Caches"
os.makedirs(f"{caches}/NasDocs", exist_ok=True)
for f in glob.glob("prebuilt/seed/*"): shutil.copy(f, f"{caches}/NasDocs")
png(f"{caches}/NasDocs/photo.png", (40, 120, 200)); png(f"{caches}/NasDocs/photo2.png", (200, 80, 40), 300, 300)
ap = f"{caches}/autopilot"; shutil.rmtree(ap, ignore_errors=True); os.makedirs(ap)
open(f"{ap}/steps.txt", "w", encoding="utf-8").write("\n".join(steps))
for _ in range(3):
    sim("terminate", U, bid, check=False); time.sleep(3)
    sim("launch", U, bid, "-keyboard.setupOffered", "YES", "-autopilot")
    end = time.time() + 40
    while time.time() < end and not os.path.exists(f"{ap}/result.txt"): time.sleep(0.3)
    if os.path.exists(f"{ap}/result.txt"): break
end, seen, last = time.time() + 120 + 5 * len(steps), 0, time.time()
def read(): return open(f"{ap}/result.txt", encoding="utf-8").read().splitlines() if os.path.exists(f"{ap}/result.txt") else []
while time.time() < end and not os.path.exists(f"{ap}/done"):
    for r in glob.glob(f"{ap}/*.req"):
        sim("io", U, "screenshot", "--type=jpeg", f"{OUT}/{os.path.basename(r)[:-4]}.jpg", check=False); os.remove(r)
    n = len(read())
    if n != seen: seen, last = n, time.time()
    if time.time() - last > 90: break          # 1분 반 동안 아무 일도 없으면 멈췄거나 꺼진 것
    time.sleep(0.2)
res, done = read(), os.path.exists(f"{ap}/done")
if not done: sim("io", U, "screenshot", "--type=jpeg", f"{OUT}/STUCK.jpg", check=False)
bad = 0
for g, n in cases:
    l = [x for x in res if x[5:].startswith(n + " › ")]
    f = [x for x in l if x.startswith("FAIL")]
    ok = bool(l) and not f; bad += not ok
    print("PASS" if ok else "FAIL", f"[{g}] {n} ({len(l)}단계)", " ".join(x[5 + len(n) + 3:] for x in f) or ("" if l else "돌지 못함"), flush=True)
print(f"묶음 {len(cases)} · 실패 {bad} · 단계 {len(res)} · 완주 {done}")
json.dump({n: ("통과" if any(x[5:].startswith(n + " › ") for x in res) and not any(x.startswith("FAIL " + n + " › ") for x in res) else "실패") for _, n in cases}, open(f"{OUT}/result.json", "w"), ensure_ascii=False)
open(f"{OUT}/result.txt", "w").write("\n".join(res))
for f in glob.glob(f"{caches}/Diag/*"): shutil.copy(f, OUT)
time.sleep(3)
crash = [f for f in glob.glob(os.path.expanduser("~/Library/Logs/DiagnosticReports/**/*.ips"), recursive=True) if os.path.getmtime(f) >= t0 and os.path.basename(f).startswith(exe)]
for f in crash: shutil.copy(f, OUT)
print("PASS" if not crash else "FAIL", "크래시", len(crash), "건")
sim("shutdown", U, check=False); sim("delete", U, check=False)
sys.exit(bool(bad or crash or not done))
