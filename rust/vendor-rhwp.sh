#!/usr/bin/env bash
# 상류 rhwp 를 고정 커밋으로 받아 vendor/rhwp 에 두고 우리 패치를 적용한다.
#
# - 저장소에 남의 코드를 넣지 않는다. vendor/ 는 .gitignore 에 있다.
# - 로컬 맥에서 돌리지 않는다 — CI(또는 컨테이너)에서만 돌린다(플레이북 0절).
# - 얕은 전체 클론이다(작업 트리 약 2GB). src/ 가 assets·ttfs·saved 를
#   include_bytes! 로 컴파일 시점에 박아 넣으므로 트리를 함부로 줄이면 빌드가 깨진다.
#   줄이려면 RHWP_SPARSE=1 로 시험해 보고, 깨지지 않는 것을 확인한 뒤에 기본값을 바꾼다.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/rust/rhwp.pin"
DEST="$ROOT/vendor/rhwp"

fetch_into() {
  git -C "$DEST" fetch --depth 1 origin "$RHWP_REF"
  git -C "$DEST" checkout --force FETCH_HEAD
}

if [ -d "$DEST/.git" ] && [ "$(git -C "$DEST" rev-parse HEAD 2>/dev/null || true)" = "$RHWP_REF" ]; then
  echo "vendor/rhwp 이미 $RHWP_REF — 원상태로 되돌린 뒤 패치를 다시 적용한다"
  # 캐시에서 꺼낸 트리에는 **지난번 패치**가 남아 있다. 패치는 "이미 있음"이면 건너뛰므로
  # 그대로 두면 바뀐 패치(예: 디스패치 arm)가 반영되지 않는다 → 추적 파일을 되돌리고 새 파일을 지운다.
  # (.gitignore 대상인 target/ 등은 git clean -fd 가 지우지 않는다.)
  git -C "$DEST" reset -q --hard HEAD
  git -C "$DEST" clean -fdq
else
  rm -rf "$DEST"
  mkdir -p "$DEST"
  git init -q "$DEST"
  git -C "$DEST" remote add origin "$RHWP_REPO"
  if [ "${RHWP_SPARSE:-0}" = "1" ]; then
    # 시험용. 빌드가 깨지면 기본값(전체)으로 돌아간다.
    git -C "$DEST" config core.sparseCheckout true
    git -C "$DEST" sparse-checkout set --no-cone \
      '/*' '!/samples/' '!/tools/' '!/fuzz/' '!/rhwp-studio/' '!/npm/' '!/typescript/'
  fi
  fetch_into
fi

echo "상류 커밋: $(git -C "$DEST" rev-parse HEAD)  ($RHWP_TAG_NOTE)"
python3 "$ROOT/rust/patch-rhwp.py" "$DEST"
