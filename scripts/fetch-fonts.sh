#!/usr/bin/env bash
# 앱 번들 글꼴을 CI 에서 받아 ./Fonts 에 둔다. 저장소에는 글꼴 파일을 넣지 않는다(.gitignore).
#   - 고딕: Pretendard 1.3.9 (SIL OFL 1.1) — 결정 1
#   - 명조: 나눔명조 (SIL OFL 1.1) — 2026-12-09 Rob 확정
#   - 한자: Noto Serif KR (SIL OFL 1.1) — 위 두 글꼴에는 한자가 없어 덧말·한자 변환이 빈칸으로 나왔다
#   - 수식: STIX Two Math (SIL OFL 1.1) — 한/글 수식 글꼴 대신 쓴다
# 받은 파일은 SHA-256 으로 고정한다. 출처가 바뀌면 조용히 다른 글꼴이 들어가지 않고 빌드가 멈춘다.
# project.yml 에서 Fonts 를 폴더 참조(type: folder)로 넣어 번들에 `Fonts/` 로 들어간다.
# 앱은 BundledFonts.paths(PageRenderPipeline.swift) 로 이 폴더를 읽어 renderPagePdf 에 넘긴다.
set -euo pipefail

OUT="${1:-Fonts}"
WORK="$(mktemp -d)"
mkdir -p "$OUT"

PRETENDARD_URL="https://github.com/orioncactus/pretendard/releases/download/v1.3.9/Pretendard-1.3.9.zip"
PRETENDARD_SHA="04be351a74d6bf7d60c480a3087e51d185485d35a52023142af1df19eb8c428a"
NANUM_BASE="https://raw.githubusercontent.com/google/fonts/main/ofl/nanummyeongjo"
NOTO_BASE="https://raw.githubusercontent.com/notofonts/noto-cjk/main/Serif"
STIX_BASE="https://raw.githubusercontent.com/google/fonts/main/ofl/stixtwomath"

fetch() {  # url  dest  sha256
  curl -fsSL --retry 6 --retry-delay 20 --retry-all-errors -o "$2" "$1"      # 429(잠깐 몰림)도 기다렸다 다시
  echo "$3  $2" | shasum -a 256 -c -
}

# 이미 다 있으면 건너뛴다(캐시 적중).
want=(Pretendard-Regular.otf Pretendard-Bold.otf NanumMyeongjo-Regular.ttf NanumMyeongjo-Bold.ttf NotoSerifKR-Regular.otf STIXTwoMath-Regular.ttf)
have=0
for f in "${want[@]}"; do [ -s "$OUT/$f" ] && have=$((have + 1)); done
if [ "$have" = "${#want[@]}" ]; then
  echo "글꼴 캐시 적중 — ${#want[@]}개"
else
  fetch "$PRETENDARD_URL" "$WORK/pretendard.zip" "$PRETENDARD_SHA"
  unzip -q -o -j "$WORK/pretendard.zip" \
    public/static/Pretendard-Regular.otf public/static/Pretendard-Bold.otf LICENSE.txt -d "$WORK/p"
  cp "$WORK/p/Pretendard-Regular.otf" "$WORK/p/Pretendard-Bold.otf" "$OUT/"
  cp "$WORK/p/LICENSE.txt" "$OUT/LICENSE-Pretendard.txt"

  fetch "$NANUM_BASE/NanumMyeongjo-Regular.ttf" "$OUT/NanumMyeongjo-Regular.ttf" \
    7ed9e8653a8ed04285d51dc343ffea6eb3d9c73afc27383ea8929ee4ffd03205
  fetch "$NANUM_BASE/NanumMyeongjo-Bold.ttf" "$OUT/NanumMyeongjo-Bold.ttf" \
    bc9ed8e60d93fe6db054b8fb988481b625f2eef8cb2317ad0e9834681b8fe3f3
  fetch "$NANUM_BASE/OFL.txt" "$OUT/LICENSE-NanumMyeongjo.txt" \
    8eb1c1019fe7fe6d0b6e7d7bbbba1d9cbdd969d8c5f26455708f6cfb8a77284c

  fetch "$NOTO_BASE/SubsetOTF/KR/NotoSerifKR-Regular.otf" "$OUT/NotoSerifKR-Regular.otf" \
    5ea012e15cb7eacc1f680aee1703f3b164791b1443ea3e52b65080cca5d179cf
  fetch "$NOTO_BASE/LICENSE" "$OUT/LICENSE-NotoSerifKR.txt" \
    6a73f9541c2de74158c0e7cf6b0a58ef774f5a780bf191f2d7ec9cc53efe2bf2
  fetch "$STIX_BASE/STIXTwoMath-Regular.ttf" "$OUT/STIXTwoMath-Regular.ttf" \
    562551b15b836e6e01d1b7350909baf3c8c8d83260c1190fbf4544333e6936de
  fetch "$STIX_BASE/OFL.txt" "$OUT/LICENSE-STIXTwoMath.txt" \
    0c8825913b60d858aacdb33c4ca6660a7d64b0d6464702efbb19313f5765861a
fi

echo "--- 번들 글꼴 ---"
ls -l "$OUT"
