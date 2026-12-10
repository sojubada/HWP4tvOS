"""Place keyed layers into one canvas so they line up, scale the foreground group, crop to 5:3.
Writes final layer PNGs (full 5:3 canvas each) + composite previews."""
import sys
from PIL import Image

OUT = sys.argv[1]
W, H = 2720, 1530
CW = round(H * 5 / 3)            # 2550 — 5:3 잘라 낼 폭
CX0 = (W - CW) // 2

# 미세 조정 값 (원본 좌표)
TILE_SQUASH = 0.60
TILE_CX = 1410
TILE_WSCALE = 1.15
BLOCK_BASE_Y = 1017
BASE_DEPTH = 0.55            # 블록 바닥이 받침판 윗면의 어느 깊이에 서는가
CUR_SCALE = 0.72
CUR_LEFT, CUR_BOTTOM = 1790, 1068
GROUP_SCALE = float(sys.argv[2]) if len(sys.argv) > 2 else 1.12
GROUP_DY = int(sys.argv[3]) if len(sys.argv) > 3 else 0

def crop_obj(im):
    bb = im.getchannel("A").getbbox()
    return im.crop(bb), bb

tile, tbb = crop_obj(Image.open(f"{OUT}/L2_tile.png"))
blocks, bbb = crop_obj(Image.open(f"{OUT}/L3_blocks.png"))
cur, cbb = crop_obj(Image.open(f"{OUT}/L4_cursor.png"))

tile = tile.resize((round(tile.width * TILE_WSCALE), round(tile.height * TILE_SQUASH)), Image.LANCZOS)
top_face = tile.height * (1 - 65 / 838)                      # 두께 띠 제외한 윗면 깊이
tile_pos = (TILE_CX - tile.width // 2, round(BLOCK_BASE_Y - BASE_DEPTH * top_face))
blocks_pos = (bbb[0], bbb[1])
cur = cur.resize((round(cur.width * CUR_SCALE), round(cur.height * CUR_SCALE)), Image.LANCZOS)
cur_pos = (CUR_LEFT, CUR_BOTTOM - cur.height)

# 받침판 위 접지 그림자(받침판 겹에 그려 받침판과 함께 움직인다)
from PIL import ImageDraw, ImageFilter
def contact_shadow(tile, tile_pos, feet, strength=90, blur=28):
    sh = Image.new("L", tile.size, 0)
    d = ImageDraw.Draw(sh)
    for (x0, x1, y, ry) in feet:
        d.ellipse((x0 - tile_pos[0], y - ry - tile_pos[1], x1 - tile_pos[0], y + ry - tile_pos[1]), fill=strength)
    sh = sh.filter(ImageFilter.GaussianBlur(blur))
    a = tile.getchannel("A")
    from PIL import ImageChops
    sh = ImageChops.multiply(sh, a)
    shade = Image.new("RGBA", tile.size, (40, 60, 120, 0)); shade.putalpha(sh)
    out = tile.copy(); out.alpha_composite(shade); return out
feet = [(1110, 1330, BLOCK_BASE_Y - 8, 22),      # ㄱ 세로획 바닥
        (1345, 1560, BLOCK_BASE_Y - 8, 22),      # ㅏ 바닥
        (CUR_LEFT + 10, CUR_LEFT + cur.width - 10, CUR_BOTTOM - 10, 16)]
tile = contact_shadow(tile, tile_pos, feet)

# 무리 전체의 경계 → 확대·가운데 정렬
items = [(tile, tile_pos), (blocks, blocks_pos), (cur, cur_pos)]
x0 = min(p[0] for _, p in items); y0 = min(p[1] for _, p in items)
x1 = max(p[0] + i.width for i, p in items); y1 = max(p[1] + i.height for i, p in items)
gcx, gcy = (x0 + x1) / 2, (y0 + y1) / 2
print("group bbox", (x0, y0, x1, y1), "size", x1 - x0, y1 - y0)

def place(img, pos):
    s = GROUP_SCALE
    im = img.resize((round(img.width * s), round(img.height * s)), Image.LANCZOS)
    nx = round(W / 2 + (pos[0] - gcx) * s)
    ny = round(H / 2 + GROUP_DY + (pos[1] - gcy) * s)
    canvas = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    canvas.alpha_composite(im, (nx, ny))
    return canvas.crop((CX0, 0, CX0 + CW, H))

back = Image.open(f"{OUT}/L1_back.png").convert("RGBA").crop((CX0, 0, CX0 + CW, H))
layers = {"1_back": back, "2_tile": place(*items[0]), "3_blocks": place(*items[1]), "4_cursor": place(*items[2])}
for k, im in layers.items():
    im.save(f"{OUT}/final_{k}.png")
comp = back.copy()
for k in ["2_tile", "3_blocks", "4_cursor"]:
    comp.alpha_composite(layers[k])
comp.save(f"{OUT}/final_composite.png")
gw, gh = (x1 - x0) * GROUP_SCALE, (y1 - y0) * GROUP_SCALE
print(f"group fills {gw / CW:.0%} width, {gh / H:.0%} height")
