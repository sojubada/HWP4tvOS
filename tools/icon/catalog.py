"""Build tvOS Assets.xcassets: App Icon image stacks (4 layers) + Top Shelf images."""
import json, os, sys
import numpy as np
from PIL import Image

OUT, SRC, DEST = sys.argv[1], sys.argv[2], sys.argv[3]
BRAND = "App Icon & Top Shelf Image.brandassets"
INFO = {"author": "xcode", "version": 1}

def wjson(path, obj):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        json.dump(obj, f, indent=2, ensure_ascii=False); f.write("\n")

LAYERS = [("Front", "final_4_cursor.png"), ("Middle", "final_3_blocks.png"),
          ("Lower", "final_2_tile.png"), ("Back", "final_1_back.png")]

def imagestack(name, sizes):
    """sizes: list of (scale, w, h)"""
    base = f"{DEST}/{BRAND}/{name}.imagestack"
    wjson(f"{base}/Contents.json", {"info": INFO,
          "layers": [{"filename": f"{ln}.imagestacklayer"} for ln, _ in LAYERS]})
    for ln, fn in LAYERS:
        lay = f"{base}/{ln}.imagestacklayer"
        wjson(f"{lay}/Contents.json", {"info": INFO})
        imgs = []
        src = Image.open(f"{OUT}/{fn}").convert("RGBA")
        for scale, w, h in sizes:
            f = f"{ln.lower()}-{w}x{h}.png"
            im = src.resize((w, h), Image.LANCZOS)
            if ln == "Back":
                im = im.convert("RGB")          # 뒤판은 불투명이어야 한다
            im.save(f"{lay}/Content.imageset/{f}") if os.path.isdir(f"{lay}/Content.imageset") else (
                os.makedirs(f"{lay}/Content.imageset"), im.save(f"{lay}/Content.imageset/{f}"))
            imgs.append({"idiom": "tv", "filename": f, "scale": f"{scale}x"})
        wjson(f"{lay}/Content.imageset/Contents.json", {"images": imgs, "info": INFO})

imagestack("App Icon", [(1, 400, 240), (2, 800, 480)])
imagestack("App Icon - App Store", [(1, 1280, 768)])

# ---- Top Shelf ----
ts = Image.open(f"{SRC}/topshelf.png").convert("RGB")
a = np.asarray(ts).astype(np.float32)
H, W = a.shape[:2]
# 오른쪽 아래 ✦ 워터마크: 바로 왼쪽 배경 띠를 옮겨 덮는다(배경은 완만한 그라데이션)
y0, y1, x0, x1 = int(H * 0.86), int(H * 0.97), int(W * 0.935), int(W * 0.985)
patch = a[y0:y1, x0 - (x1 - x0) - 20:x0 - 20].copy()
a[y0:y1, x0:x1] = patch
ts = Image.fromarray(a.clip(0, 255).astype(np.uint8))

def shelf(name, ratio, sizes):
    ch = round(W / ratio); top = (H - ch) // 2
    crop = ts.crop((0, top, W, top + ch))
    d = f"{DEST}/{BRAND}/{name}.imageset"; os.makedirs(d, exist_ok=True)
    imgs = []
    for scale, w, h in sizes:
        f = f"{name.lower().replace(' ', '-')}-{w}x{h}.png"
        crop.resize((w, h), Image.LANCZOS).save(f"{d}/{f}")
        imgs.append({"idiom": "tv", "filename": f, "scale": f"{scale}x"})
    wjson(f"{d}/Contents.json", {"images": imgs, "info": INFO})

shelf("Top Shelf Image", 1920 / 720, [(1, 1920, 720), (2, 3840, 1440)])
shelf("Top Shelf Image Wide", 2320 / 720, [(1, 2320, 720), (2, 4640, 1440)])

wjson(f"{DEST}/{BRAND}/Contents.json", {"assets": [
    {"filename": "App Icon - App Store.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "1280x768"},
    {"filename": "App Icon.imagestack", "idiom": "tv", "role": "primary-app-icon", "size": "400x240"},
    {"filename": "Top Shelf Image Wide.imageset", "idiom": "tv", "role": "top-shelf-image-wide", "size": "2320x720"},
    {"filename": "Top Shelf Image.imageset", "idiom": "tv", "role": "top-shelf-image", "size": "1920x720"},
], "info": INFO})
wjson(f"{DEST}/Contents.json", {"info": INFO})
print("ok")
