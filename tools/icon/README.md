# 앱 아이콘·Top Shelf 만드는 법

결과물: `HWP4tvOS/Resources/Assets.xcassets/App Icon & Top Shelf Image.brandassets`
(build setting `ASSETCATALOG_COMPILER_APPICON_NAME`)

## 디자인

- 시안 C "가 블록": 말랑한 3D(클레이) 장난감 블록 ㄱ(파랑)·ㅏ(살구)이 맞물려 '가'를 이루고, 옆에 하늘색 글자 커서(I빔).
- 그림은 나노바나나(Gemini 이미지)로 Rob이 생성, 2026-12-10. 한컴 아이콘(ㅎ·리본)을 닮지 않게, 글자는 블록 모양으로만.
- 색: 배경 파스텔 하늘색→페리윙클 그라데이션, 블록 `#2F6FED` 계열 파랑·살구, 커서 하늘색.

## 겹 (tvOS 이미지 스택, 앞→뒤)

| 겹 | 내용 | 원본 |
|---|---|---|
| Front | 커서 | `icon_L4_cursor.png` (마젠타 바탕) |
| Middle | ㄱ·ㅏ 블록 | `icon_L3_blocks.png` (마젠타 바탕) |
| Lower | 흰 받침판 + 접지 그림자 | `icon_L2_tile.png` (마젠타 바탕) |
| Back | 그라데이션 | `icon_L1_back.png` → 평면 맞춤으로 다시 그림(워터마크·띠 제거) |

## 다시 만들 때

원본 6장은 저장소에 넣지 않았다(생성 이미지 원본, 용량). 같은 이름으로 `src/`에 두고:

```
python3 -I key.py     src out          # 마젠타 키·디스필, 뒤판 평면 맞춤
python3 -I compose.py out 1.10 25      # 받침판 납작하게·넓게, 커서 축소·배치, 무리 1.10배, 아래로 25px
python3 -I catalog.py out src <repo>/HWP4tvOS/Resources/Assets.xcassets
```

- `compose.py` 위쪽 상수(TILE_SQUASH, CUR_LEFT …)로 배치를 고친다. 커서가 ㅏ 얼굴을 가리지 않게 ㅏ 오른쪽 팔 밖에 둔다.
- 무리는 폭 58%·높이 70% — 포커스 확대 시 가장자리가 잘려도 안전.
- Top Shelf: `topshelf.png`(21:9, '한글' 블록)를 8:3·3.22:1로 위아래만 자른다. 오른쪽 아래 ✦ 워터마크는 왼쪽 배경 띠로 덮는다.
- @2x Top Shelf(3840·4640 폭)는 원본 3061 폭을 확대한 것이라 약간 부드럽다.
