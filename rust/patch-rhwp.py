#!/usr/bin/env python3
"""상류 rhwp 에 애플TV 용 패치를 적용한다 — 멱등. 두 번 돌려도 같은 결과.

0단계에서 확인한 것: tvOS 빌드를 막는 것은 `ring`(C·어셈블리) 한 건뿐이고,
그것은 `ureq`→`rustls`→`ring` 경로로 들어온다. `ureq`·`wuff` 를 쓰는 곳은
`src/renderer/native_webfonts.rs` 한 파일(웹폰트 내려받기)뿐이고 애플TV에서는
쓰지 않는 기능이므로, 선택 feature(`webfonts`)로 돌려 기본 그래프에서 끊는다.
결과: 의존성 227 → 210, `ring`·`rustls`·`webpki` 소거.

고치는 곳은 **세 파일**이다.
  1. `Cargo.toml` — ureq·wuff 를 선택 feature(`webfonts`)로 돌려 `ring` 을 끊는다.
  2. `src/renderer/mod.rs` — `native_webfonts` 에 그 feature 를 건다.
  3. `bindings/Native/Cargo.toml` — crate-type 을 **staticlib 하나로** 줄인다.
     상류는 `["cdylib","staticlib"]` 인데, tvOS 에서 쓰지도 않는 cdylib 을 링크하다 깨질 수 있다.
  4. `rust-toolchain.toml` — nightly + rust-src. tvOS 는 Tier 3 이라 `-Z build-std` 가 필요하다.
그 밖의 상류 파일은 건드리지 않는다(설계 4.3.1 격리 원칙).
`src/lib.rs` 는 고치지 않고 **전제만 검사**한다.

적용할 자리를 못 찾으면 **조용히 넘어가지 않고 실패**한다. 상류 버전을 올렸을 때
패치가 헛돌아 `ring` 이 그대로 들어오는 것이 가장 위험하기 때문이다.
"""
import pathlib
import re
import sys

FEATURE_BLOCK = """# [tvOS] 웹폰트 내려받기. ureq→rustls→ring(C·어셈블리)을 끌고 오므로
# 애플TV 빌드에서는 끈다. 쓰는 곳은 src/renderer/native_webfonts.rs 한 파일뿐이다.
webfonts = ["dep:ureq", "dep:wuff"]
"""


class PatchError(RuntimeError):
    pass


def patch_cargo_toml(path: pathlib.Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    done: list[str] = []

    # ① ureq·wuff 를 optional 로
    #    상류는 `ureq = "3.3.0"` 처럼 문자열로 적는다(v0.9.1 확인). 표 형태도 받는다.
    for crate in ("ureq", "wuff"):
        table = re.compile(rf'^{crate}\s*=\s*\{{(?P<body>[^}}]*)\}}[ \t]*$', re.M)
        plain = re.compile(rf'^{crate}\s*=\s*"(?P<version>[^"]+)"[ \t]*$', re.M)

        match = table.search(text)
        if match is not None:
            if "optional" in match.group("body"):
                done.append(f"{crate}: 이미 optional")
                continue
            body = match.group("body").strip().rstrip(",")
            replacement = f"{crate} = {{ {body}, optional = true }}"
            text = text[: match.start()] + replacement + text[match.end():]
            done.append(f"{crate}: 표 형태 → optional")
            continue

        match = plain.search(text)
        if match is None:
            raise PatchError(
                f"Cargo.toml 에서 `{crate}` 의존성 줄을 못 찾았습니다. "
                f"상류가 표기를 바꿨을 수 있습니다 — 손으로 확인하십시오."
            )
        replacement = f'{crate} = {{ version = "{match.group("version")}", optional = true }}'
        text = text[: match.start()] + replacement + text[match.end():]
        done.append(f"{crate}: 문자열 형태 → optional")

    # ② [features] 에 webfonts 추가
    if re.search(r'^webfonts\s*=', text, re.M):
        done.append("webfonts feature: 이미 있다")
    else:
        anchor = re.search(r'^native-skia\s*=', text, re.M)
        if anchor is None:
            raise PatchError("[features] 에서 `native-skia =` 줄을 못 찾아 webfonts 를 넣을 자리를 잡지 못했습니다.")
        text = text[: anchor.start()] + FEATURE_BLOCK + text[anchor.start():]
        done.append("webfonts feature 추가")

    # ③ 기본 feature 에 webfonts 가 섞여 들어가면 패치가 무의미해진다
    default = re.search(r'^default\s*=\s*\[(?P<list>[^\]]*)\]', text, re.M)
    if default and "webfonts" in default.group("list"):
        raise PatchError("상류 기본 feature 에 webfonts 가 들어 있습니다 — 그러면 ring 이 다시 들어옵니다.")

    path.write_text(text, encoding="utf-8")
    return done


def patch_renderer_mod(path: pathlib.Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    target = "pub mod native_webfonts;"
    if target not in text:
        raise PatchError(f"{path.name} 에서 `{target}` 을 못 찾았습니다.")
    index = text.index(target)
    head = text[:index]
    if 'feature = "webfonts"' in head[-200:]:
        return ["renderer/mod.rs: 이미 cfg 가 붙어 있다"]
    text = head + '#[cfg(feature = "webfonts")]\n' + text[index:]
    path.write_text(text, encoding="utf-8")
    return ["renderer/mod.rs: native_webfonts 에 cfg 추가"]


def patch_native_crate_type(path: pathlib.Path) -> list[str]:
    """`bindings/Native` 를 staticlib 만 내게 한다.

    **왜 이 크레이트를 직접 빌드하는가.** C ABI 심볼 8개는 이 크레이트가 `#[no_mangle]` 로
    정의하고, 그 함수들이 사는 `mod session` 은 **비공개**다. 그래서 다른 크레이트에서
    Rust 경로로 닿을 수 없고, `extern "C"` 로만 선언하면 rustc 가 이 크레이트를
    **죽은 코드로 통째로 걷어낸다**(2026-12-08 CI 실측: 아카이브 1.9MB, 심볼 0개).
    상류가 이미 staticlib 타깃을 갖고 있으므로 그것을 그대로 쓴다.

    cdylib 은 애플TV 에서 쓰지 않는다. 남겨 두면 링크 단계가 하나 더 생겨 깨질 여지만 는다.
    """
    text = path.read_text(encoding="utf-8")
    if re.search(r'^crate-type\s*=\s*\["staticlib"\]\s*$', text, re.M):
        return ["bindings/Native: 이미 staticlib 하나"]
    match = re.search(r'^crate-type\s*=\s*\[[^\]]*\][ \t]*$', text, re.M)
    if match is None:
        raise PatchError("bindings/Native/Cargo.toml 에서 crate-type 줄을 못 찾았습니다.")
    if "staticlib" not in match.group(0):
        raise PatchError(f"bindings/Native 의 crate-type 에 staticlib 이 없습니다: {match.group(0)}")
    text = text[: match.start()] + 'crate-type = ["staticlib"]' + text[match.end():]
    path.write_text(text, encoding="utf-8")
    return ["bindings/Native: crate-type → staticlib 하나"]


def patch_toolchain(path: pathlib.Path) -> list[str]:
    """nightly + rust-src 로 바꾼다.

    상류는 1.93.1 stable 을 못박고 targets 에 wasm32 만 둔다. tvOS 는 Tier 3 이라
    nightly 와 `-Z build-std` 가 필요하고 build-std 는 rust-src 를 요구한다.
    명령줄 `cargo +nightly` 가 이 파일을 덮지만, rustup 의 우선순위에 기대지 않고 못박는다.
    """
    wanted = '[toolchain]\nchannel = "nightly"\ncomponents = ["rust-src"]\n'
    if path.is_file():
        text = path.read_text(encoding="utf-8")
        if 'channel = "nightly"' in text and "rust-src" in text:
            return ["rust-toolchain.toml: 이미 nightly + rust-src"]
    path.write_text(wanted, encoding="utf-8")
    return ["rust-toolchain.toml: nightly + rust-src 로 바꿨다"]


def check_cli_not_in_lib(path: pathlib.Path) -> list[str]:
    """`src/cli` 가 라이브러리에 들어오지 않는다는 전제를 검사한다.

    0단계에서는 `src/cli/outputs/mod.rs` 의 cfg 도 좁혔습니다. 그것은 `cargo check` 가
    **실행 파일까지** 검사했기 때문이고, 애플TV 빌드와는 무관합니다. 우리가 tvOS 로 빌드하는
    것은 `rhwp-native-ffi` 의 staticlib 하나이고, `src/lib.rs` 에 `mod cli` 가 없으므로
    그 파일은 **컴파일되지 않습니다.**

    그래서 패치하지 않습니다. 대신 **그 전제를 여기서 검사**합니다. 상류가 cli 를 라이브러리로
    끌어들이면 이 검사가 터지고, 그때 비로소 그 파일을 어떻게 다룰지 정합니다.
    (그 파일의 cfg 를 단순히 좁히면 webfonts 가 꺼진 비-wasm 빌드에서 `native` 를 돌려주는
    분기가 없어 형이 어긋납니다. 좁히는 것만으로는 옳은 패치가 아닙니다.)
    """
    text = path.read_text(encoding="utf-8")
    if re.search(r'^\s*(pub\s+)?mod\s+cli\s*;', text, re.M):
        raise PatchError(
            "상류 src/lib.rs 가 `mod cli` 를 선언했습니다. src/cli/outputs/mod.rs 의 "
            "webfonts cfg 를 어떻게 다룰지 다시 정해야 합니다(설계 4.3.1)."
        )
    return ["src/lib.rs: cli 가 라이브러리에 없다 — cli 쪽 패치는 필요 없다"]


def main() -> int:
    if len(sys.argv) != 2:
        print("사용법: patch-rhwp.py <vendor/rhwp 경로>", file=sys.stderr)
        return 2
    root = pathlib.Path(sys.argv[1])
    if not (root / "Cargo.toml").is_file():
        print(f"{root} 가 rhwp 작업공간이 아닙니다.", file=sys.stderr)
        return 2

    steps = [
        (root / "Cargo.toml", patch_cargo_toml),
        (root / "src/renderer/mod.rs", patch_renderer_mod),
        (root / "bindings/Native/Cargo.toml", patch_native_crate_type),
        (root / "rust-toolchain.toml", patch_toolchain),
        (root / "src/lib.rs", check_cli_not_in_lib),
    ]
    try:
        for path, fn in steps:
            if not path.is_file():
                raise PatchError(f"{path} 가 없습니다.")
            for line in fn(path):
                print(f"  - {line}")
    except PatchError as error:
        print(f"\n패치 실패: {error}", file=sys.stderr)
        print("상류 버전을 올렸다면 rust/rhwp.pin 을 되돌리거나 패치를 고치십시오.", file=sys.stderr)
        return 1
    print("패치 적용 완료")
    return 0


if __name__ == "__main__":
    sys.exit(main())
