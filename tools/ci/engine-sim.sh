#!/usr/bin/env bash
# 시뮬레이터용 엔진과 표본 문서. 산출물은 prebuilt/ 에 남아 캐시된다(엔진을 바꾸지 않으면 다시 짓지 않는다).
set -euo pipefail
OUT=vendor/rhwp/target/aarch64-apple-tvos/release     # project.yml 이 보는 자리
if [ ! -s prebuilt/librhwp_native_ffi.a ]; then
  rustup toolchain install nightly --component rust-src --profile minimal
  bash rust/vendor-rhwp.sh
  mkdir -p prebuilt/seed; S=vendor/rhwp/samples
  cp "$S/20250130-hongbo.hwp" prebuilt/seed/1-hongbo.hwp; cp "$S/SO-SUEOP.hwpx" prebuilt/seed/2-sueop.hwpx; cp "$S/form-01.hwp" prebuilt/seed/3-form.hwp
  A=$(uname -m); T=aarch64-apple-tvos-sim; [ "$A" = arm64 ] || T=x86_64-apple-tvos; U=${T//-/_}; R="$(xcrun --sdk appletvsimulator --show-sdk-path)"
  export SDKROOT="$R" CARGO_TARGET_DIR="$HOME/cargo-sim"
  export "CC_$U=$(xcrun --sdk appletvsimulator --find clang)" "AR_$U=$(xcrun --sdk appletvsimulator --find ar)" "CFLAGS_$U=-arch $A -isysroot $R -mtvos-simulator-version-min=16.0"
  cargo +nightly build --release --manifest-path vendor/rhwp/bindings/Native/Cargo.toml --target "$T" -Z build-std=std,panic_abort
  cp "$CARGO_TARGET_DIR/$T/release/librhwp_native_ffi.a" prebuilt/
fi
mkdir -p "$OUT" && cp prebuilt/librhwp_native_ffi.a "$OUT/"
ls -lh prebuilt prebuilt/seed
