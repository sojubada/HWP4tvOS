#!/usr/bin/env bash
# 앱 번들 글꼴을 CI 에서 받아 ./Fonts 에 둔다. 저장소에는 글꼴 파일을 넣지 않는다(.gitignore).
#   - 고딕: Pretendard 1.3.9 (SIL OFL 1.1) — 결정 1
#   - 명조: 나눔명조 (SIL OFL 1.1) — 2026-12-09 Rob 확정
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

fetch() {  # url  dest  sha256
  curl -fsSL --retry 3 -o "$2" "$1"
  echo "$3  $2" | shasum -a 256 -c -
}

# 이미 다 있으면 건너뛴다(캐시 적중).
want=(Pretendard-Regular.otf Pretendard-Bold.otf NanumMyeongjo-Regular.ttf NanumMyeongjo-Bold.ttf)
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
fi

echo "--- 번들 글꼴 ---"
ls -l "$OUT"
