"""Magenta chroma key + despill + background plane fit. Writes keyed RGBA layers to out/."""
import numpy as np
from PIL import Image

M = np.array([255.0, 0.0, 255.0])

def key(path, t0=70.0, t1=170.0):
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.float32)
    # 배경 마젠타를 실제 값으로 추정(가장자리 표본의 중앙값) — 순수 FF00FF 가 아닐 수 있다
    border = np.concatenate([a[:40].reshape(-1, 3), a[-40:].reshape(-1, 3)])
    m = np.median(border, axis=0)
    d = np.linalg.norm(a - m, axis=2)
    alpha = np.clip((d - t0) / (t1 - t0), 0, 1)
    # 디스필: p = a*f + (1-a)*m  →  f = (p - (1-a)m)/a
    al = np.maximum(alpha, 1e-3)[..., None]
    f = (a - (1 - al) * m) / al
    f = np.clip(f, 0, 255)
    # 워터마크(오른쪽 아래 ✦) 영역은 투명 처리
    h, w = alpha.shape
    alpha[int(h * 0.82):, int(w * 0.88):] = 0
    rgba = np.dstack([f, alpha * 255]).astype(np.uint8)
    return Image.fromarray(rgba, "RGBA"), m

def plane_background(path):
    a = np.asarray(Image.open(path).convert("RGB")).astype(np.float32)
    h, w, _ = a.shape
    yy, xx = np.mgrid[0:h, 0:w]
    mask = ~((yy > h * 0.82) & (xx > w * 0.88))   # 워터마크 제외하고 맞춘다
    X = np.stack([xx[mask], yy[mask], np.ones(mask.sum())], 1).astype(np.float64)
    out = np.empty_like(a)
    for c in range(3):
        coef, *_ = np.linalg.lstsq(X, a[..., c][mask].astype(np.float64), rcond=None)
        out[..., c] = coef[0] * xx + coef[1] * yy + coef[2]
    # 이차 성분 대신 원본과의 저주파 차이를 약하게 더해 단조로움을 덜어낸다 — 생략(띠 방지 우선)
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8), "RGB"), out[0, 0], out[-1, -1]

if __name__ == "__main__":
    import sys
    src, out = sys.argv[1], sys.argv[2]
    for name in ["L2_tile", "L3_blocks", "L4_cursor"]:
        im, m = key(f"{src}/{name}.png")
        im.save(f"{out}/{name}.png")
        bb = im.getchannel("A").point(lambda v: 255 if v > 128 else 0).getbbox()
        print(name, "magenta", m.round(), "bbox", bb)
    bg, c0, c1 = plane_background(f"{src}/L1_back.png")
    bg.save(f"{out}/L1_back.png")
    print("bg corners", c0.round(), c1.round())
