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


# ─────────────────────────────────────────────────────────────────────────
# HWP4tvOS 확장 — 쪽 PDF 렌더 (설계 §5.4 v3.2)
#
# 상류 확인(핀 981ce66b)으로 정한 것:
#   - rhwp 라이브러리는 SVG→PDF 를 하지 않는다. svg2pdf 는 선언만 있고 호출처가 없다.
#   - tvOS 는 native-skia 가 꺼져 있어 래스터 render_page 가 featureDisabled 다.
#   - set_font_sources(폰트 등록·fontGeneration)는 native-skia 전용이라 tvOS 에서 죽는다.
#   - 그러나 DocumentCore::render_page_svg_with_fonts(page, mode, font_paths) 는
#     not(wasm32) 만 걸려 tvOS 에서 살아 있고, 글꼴 파일 경로를 직접 받는다.
#   - svg2pdf 는 usvg 를 재수출(svg2pdf::usvg)하므로 usvg 를 따로 의존하지 않는다
#     (버전 불일치 함정 제거).
# 그래서 쪽 PDF 는: render_page_svg_with_fonts → svg2pdf::usvg 파싱 → svg2pdf::to_pdf.
# 이 모듈을 벤더된 bindings/Native/src 에 써 넣고, Request 에 renderPagePdf 를 더한다.
# ─────────────────────────────────────────────────────────────────────────

EXT_MODULE_SOURCE = '''//! HWP4tvOS 확장 — 쪽 PDF 렌더. **patch-rhwp.py 가 생성한다. 손으로 고치지 말 것.**
//!
//! rhwp 는 SVG→PDF 를 하지 않고, tvOS 는 native-skia 가 꺼져 래스터 렌더도 막혀 있다.
//! 그래서 쪽 그림은 벡터 경로로만 만든다:
//!   DocumentCore::render_page_svg_with_fonts(page, None, font_paths) → 자족 SVG
//!   svg2pdf::usvg::Tree::from_str(svg, options{fontdb=번들폰트})      → usvg 트리
//!   svg2pdf::to_pdf(tree, ..)                                        → PDF 바이트
//! Swift 는 이 PDF 를 CGPDFDocument 로 받아 그린다(설계 §5.4 v3.2).
//!
//! 글꼴: set_font_sources 는 native-skia 전용이라 tvOS 에서 죽으므로 쓰지 않는다.
//! 요청이 번들 폰트 파일 경로를 직접 싣고, 같은 폰트를 usvg fontdb 에도 적재한다
//! (usvg 는 SVG 안 @font-face 를 읽지 않으므로 FontEmbedMode 는 None 으로 충분하다).

use std::path::PathBuf;

use rhwp_core::native_host::NativeHostError;
use rhwp_core::renderer::svg::FontEmbedMode;
use rhwp_core::DocumentCore;

/// 상류의 합성 기울임과 같은 값(renderer/text_transform.rs SYNTHETIC_ITALIC_SKEW — 비공개라 옮겨 적는다).
const ITALIC_SKEW: f64 = -0.333;

/// 기울임 글자를 직접 기울인다. 상류는 기울임을 `font-style="oblique 18.418deg"` 로만 적고 실제 기울이기는
/// 브라우저에 맡기는데, usvg 는 합성 기울임을 하지 않고 번들 글꼴에는 기울임꼴이 없어 곧게 그려졌다.
/// 글자 자리(x, y)는 그대로 두고 기준선을 축으로 기울인다.
fn slant_italic_text(svg: &str) -> String {
    const MARK: &str = "font-style=\\"oblique";
    const TRANSFORM: &str = " transform=\\"";
    if !svg.contains(MARK) {
        return svg.to_string();
    }
    fn number(tag: &str, name: &str) -> f64 {
        let key = format!(" {}=\\"", name);
        tag.find(&key)
            .and_then(|i| tag[i + key.len()..].split('"').next())
            .and_then(|v| v.trim().parse().ok())
            .unwrap_or(0.0)
    }
    let mut out = String::with_capacity(svg.len() + svg.len() / 8);
    let mut rest = svg;
    while let Some(start) = rest.find("<text ") {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        // 여는 태그의 끝 — 따옴표 안의 '>' 는 세지 않는다.
        let mut quoted = false;
        let Some(end) = rest.bytes().position(|b| {
            if b == b'"' { quoted = !quoted; }
            b == b'>' && !quoted
        }) else { break };
        let tag = &rest[..end];
        if tag.contains(MARK) {
            let (x, y) = (number(tag, "x"), number(tag, "y"));
            let slant = format!("translate({x},{y}) matrix(1 0 {ITALIC_SKEW} 1 0 0) translate({},{})", -x, -y);
            if let Some(i) = tag.find(TRANSFORM) {
                // 있던 변환(자리 옮김·장평)은 바깥에 그대로 두고 안쪽에 더한다.
                let from = i + TRANSFORM.len();
                let close = from + tag[from..].find('"').unwrap_or(0);
                out.push_str(&tag[..close]);
                out.push(' ');
                out.push_str(&slant);
                out.push_str(&tag[close..]);
            } else {
                out.push_str("<text transform=\\"");
                out.push_str(&slant);
                out.push_str("\\"");
                out.push_str(&tag["<text".len()..]);
            }
        } else {
            out.push_str(tag);
        }
        rest = &rest[end..];
    }
    out.push_str(rest);
    out
}

/// 한/글 수식 글꼴의 사설 영역 글자를 번들 수식 글꼴(STIX Two Math)의 유니코드 글자로 바꾼다.
/// 상류는 수식을 한/글 글꼴(HYhwpEQ 등)의 글자 번호로 적는데, 그 글꼴은 배포할 수 없어 엉뚱한 글자로 나왔다.
/// 글자 자리와 기울이기는 상류가 정한 값을 그대로 둔다.
fn equation_text(svg: &str) -> String {
    const FONTS: [&str; 4] = ["HyhwpEQ", "HYhwpEQ", "HancomEQN", "RHWP Hancom Legacy Equation"];
    const MATH: &str = "STIX Two Math";
    fn italic(c: char) -> char {
        match c {
            'h' => '\\u{210e}', // 유니코드에 기운 h 자리가 비어 있다(플랑크 상수 자리를 쓴다)
            'a'..='z' => char::from_u32(0x1d44e + c as u32 - 'a' as u32).unwrap_or(c),
            'A'..='Z' => char::from_u32(0x1d434 + c as u32 - 'A' as u32).unwrap_or(c),
            _ => c,
        }
    }
    fn glyph(c: char) -> char {
        let n = c as u32;
        match n {
            0xe000..=0xe019 => (b'A' + (n - 0xe000) as u8) as char,
            0xe034..=0xe03c => (b'1' + (n - 0xe034) as u8) as char,
            0xe03d => '0',
            0xe042 => '%',
            0xe044 => '(',
            0xe045 => ')',
            0xe046 => '\\u{2212}',
            0xe047 => '=',
            0xe048 => '+',
            0xe04d => '|',
            0xe04f => ':',
            0xe050 => '\\u{2032}',
            0xe052 => ',',
            0xe055 => '\\u{2039}',
            0xe056 => '\\u{203a}',
            0xe067 => '\\u{2211}',
            0xe085..=0xe09c => "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩ".chars().nth((n - 0xe085) as usize).unwrap_or(c),
            0xe09d..=0xe0b4 => "αβγδεζηθικλμνξοπρστυφχψω".chars().nth((n - 0xe09d) as usize).unwrap_or(c),
            0xe0e5..=0xe0fe => italic((b'a' + (n - 0xe0e5) as u8) as char),
            _ => c,
        }
    }
    if !svg.contains(MATH) && !FONTS.iter().any(|f| svg.contains(f)) { return svg.to_string(); }
    let mut out = String::with_capacity(svg.len() + svg.len() / 8);
    let mut rest = svg;
    while let Some(start) = rest.find("<text ") {
        out.push_str(&rest[..start]);
        rest = &rest[start..];
        let mut quoted = false;
        let Some(open) = rest.bytes().position(|b| {
            if b == b'"' { quoted = !quoted; }
            b == b'>' && !quoted
        }) else { break };
        let Some(close) = rest[open..].find("</text>").map(|i| i + open) else { break };
        let (tag, words) = (&rest[..open], &rest[open + 1..close]);
        let hancom = FONTS.iter().find(|f| tag.contains(&format!("font-family=\\"{f}")));
        if let Some(font) = hancom {
            out.push_str(&tag.replacen(font, MATH, 1));
            out.push('>');
            for c in words.chars() {
                // '<' 와 '>' 는 XML 부호라 이름으로 적는다.
                match glyph(c) { '\\u{2039}' => out.push_str("&lt;"), '\\u{203a}' => out.push_str("&gt;"), g => out.push(g) }
            }
        } else if tag.contains(MATH) && tag.contains("font-style=\\"italic\\"") && !words.contains('&') {
            // 수식 변수는 기운 수식 글자로 — 수식 글꼴에는 기울임꼴이 따로 없다.
            out.push_str(&tag.replace(" font-style=\\"italic\\"", ""));
            out.push('>');
            out.extend(words.chars().map(italic));
        } else {
            out.push_str(tag);
            out.push('>');
            out.push_str(words);
        }
        rest = &rest[close..];
    }
    out.push_str(rest);
    out
}

/// 쪽 하나를 PDF 바이트로 만든다. 반환: (pdf, widthPt, heightPt).
///
/// `page` 는 0-based(코어 check_page 와 같은 규약). `scale` 은 지금 쓰지 않는다 —
/// PDF 는 벡터라 해상도 독립이고 확대는 Swift 의 CGPDF 그리기에서 한다. 캐시 키의
/// 일부로만 넘어온다.
///
/// TODO(2단계 튜닝): 문서가 요구하는 글꼴명이 번들 폰트와 다르면 usvg 가 대체 폰트로
/// 그린다. 번들 글꼴(Pretendard+명조)의 실제 family 이름이 정해지면 options.font_family
/// 기본값과 별칭을 여기에 건다. 1차는 "글자가 PDF 에 나온다"까지가 목표다.
pub(crate) fn render_page_pdf(
    core: &DocumentCore,
    page: u32,
    _scale: f64,
    font_paths: &[PathBuf],
) -> Result<(Vec<u8>, f64, f64), NativeHostError> {
    // ① 자족 SVG. 폰트는 usvg 가 fontdb 로 따로 해석하므로 임베딩은 켜지 않는다.
    let svg = slant_italic_text(&equation_text(&core.render_page_svg_with_fonts(page, FontEmbedMode::None, font_paths)?));
    svg_pdf(&svg, font_paths)
}

/// 자족 SVG 하나를 PDF 로 — 쪽과 수식 미리보기가 함께 쓴다.
fn svg_pdf(svg: &str, font_paths: &[PathBuf]) -> Result<(Vec<u8>, f64, f64), NativeHostError> {
    // ② usvg 트리. 번들 폰트를 fontdb 에 적재한다(없으면 글자가 빠진다).
    let mut options = svg2pdf::usvg::Options::default();
    {
        let db = options.fontdb_mut();
        for p in font_paths {
            db.load_font_file(p).map_err(|e| {
                NativeHostError::InvalidArgument(format!("font load {:?}: {}", p, e))
            })?;
        }
        // [2026-12-19 글자 빠짐] usvg 는 문서 글꼴 이름(휴먼명조·한양신명조 등)이 없으면 마지막에 일반 글꼴
        // serif 를 찾는데, fontdb 의 serif 기본 이름이 "Times New Roman" 이라 tvOS 에 없어 그 글 덩어리를
        // 통째로 버렸다(쪽 PDF 3.5KB, 쪽 번호만 남음). 일반 글꼴 자리를 번들 글꼴의 실제 family 이름으로 채운다.
        let mut serif: Option<String> = None;
        let mut sans: Option<String> = None;
        let mut first: Option<String> = None;
        for face in db.faces() {
            let Some(name) = face.families.first().map(|f| f.0.clone()) else { continue };
            let hint = match &face.source {
                svg2pdf::usvg::fontdb::Source::File(path) => path.to_string_lossy().to_lowercase(),
                _ => name.to_lowercase(),
            };
            if first.is_none() { first = Some(name.clone()); }
            // 한자용 명조(Noto Serif KR)가 함께 있어도 기본 명조는 나눔명조다.
            if hint.contains("myeongjo") || serif.is_none() && hint.contains("serif") { serif = Some(name.clone()); }
            if sans.is_none() && (hint.contains("pretendard") || hint.contains("gothic") || hint.contains("sans")) { sans = Some(name.clone()); }
        }
        let serif = serif.or_else(|| first.clone());
        let sans = sans.or_else(|| serif.clone());
        if let Some(name) = &serif {
            db.set_serif_family(name.as_str());
            db.set_cursive_family(name.as_str());
            db.set_fantasy_family(name.as_str());
        }
        if let Some(name) = &sans {
            db.set_sans_serif_family(name.as_str());
            db.set_monospace_family(name.as_str());
        }
    }
    // 이름이 안 맞는 글꼴은 이름으로 고딕(돋움·굴림·맑은·헤드라인…) 계열이면 고딕으로, 아니면 명조로 그린다.
    options.font_resolver.select_font = Box::new(|font, db| {
        use svg2pdf::usvg::{fontdb, FontFamily, FontStretch, FontStyle};
        fn looks_sans(name: &str) -> bool {
            let n = name.to_lowercase();
            ["고딕", "돋움", "굴림", "맑은", "헤드라인", "견고딕", "나눔스퀘어", "gothic", "dotum", "gulim",
             "malgun", "sans", "pretendard", "arial", "helvetica", "verdana", "tahoma"]
                .iter().any(|k| n.contains(k))
        }
        // 엔진이 붙이는 대체 글꼴 줄에 Noto Serif KR 이 끼어 있다. 그 글꼴은 한자 채우기용(보통 굵기뿐)이라
        // 본문에 걸리면 굵은 글이 사라진다. 이름에서 빼고, 빠진 글자만 usvg 의 글자별 대체가 찾아 쓰게 둔다.
        let filler = |f: &FontFamily| matches!(f, FontFamily::Named(s) if s.starts_with("Noto Serif"));
        let mut names: Vec<fontdb::Family> = font.families().iter().filter(|f| !filler(*f)).map(|f| match f {
            FontFamily::Serif => fontdb::Family::Serif,
            FontFamily::SansSerif => fontdb::Family::SansSerif,
            FontFamily::Cursive => fontdb::Family::Cursive,
            FontFamily::Fantasy => fontdb::Family::Fantasy,
            FontFamily::Monospace => fontdb::Family::Monospace,
            FontFamily::Named(s) => fontdb::Family::Name(s.as_str()),
        }).collect();
        let sans = font.families().iter().any(|f| match f {
            FontFamily::SansSerif | FontFamily::Monospace => true,
            FontFamily::Named(s) => looks_sans(s),
            _ => false,
        });
        names.push(if sans { fontdb::Family::SansSerif } else { fontdb::Family::Serif });
        names.push(fontdb::Family::Serif);
        let stretch = match font.stretch() {
            FontStretch::UltraCondensed => fontdb::Stretch::UltraCondensed,
            FontStretch::ExtraCondensed => fontdb::Stretch::ExtraCondensed,
            FontStretch::Condensed => fontdb::Stretch::Condensed,
            FontStretch::SemiCondensed => fontdb::Stretch::SemiCondensed,
            FontStretch::Normal => fontdb::Stretch::Normal,
            FontStretch::SemiExpanded => fontdb::Stretch::SemiExpanded,
            FontStretch::Expanded => fontdb::Stretch::Expanded,
            FontStretch::ExtraExpanded => fontdb::Stretch::ExtraExpanded,
            FontStretch::UltraExpanded => fontdb::Stretch::UltraExpanded,
        };
        let style = match font.style() {
            FontStyle::Normal => fontdb::Style::Normal,
            FontStyle::Italic => fontdb::Style::Italic,
            FontStyle::Oblique => fontdb::Style::Oblique,
        };
        db.query(&fontdb::Query { families: &names, weight: fontdb::Weight(font.weight()), stretch, style })
    });
    let tree = svg2pdf::usvg::Tree::from_str(svg, &options)
        .map_err(|e| NativeHostError::InvalidArgument(format!("usvg parse: {}", e)))?;

    let size = tree.size();
    let width_pt = size.width() as f64;
    let height_pt = size.height() as f64;

    // ③ PDF 바이트.
    let pdf = match svg2pdf::to_pdf(&tree, svg2pdf::ConversionOptions::default(), svg2pdf::PageOptions::default()) {
        Ok(pdf) => pdf,
        // 못 읽는 그림 하나 때문에 쪽 전체가 비지 않게, 그림만 빼고 한 번 더 그린다(엔진 시험 indent_align_matrix).
        Err(_) => {
            let bare = svg.replace("<image", "<g").replace("</image>", "</g>");
            let tree = svg2pdf::usvg::Tree::from_str(&bare, &options)
                .map_err(|e| NativeHostError::InvalidArgument(format!("usvg parse: {}", e)))?;
            svg2pdf::to_pdf(&tree, svg2pdf::ConversionOptions::default(), svg2pdf::PageOptions::default())
                .map_err(|e| NativeHostError::InvalidArgument(format!("svg2pdf: {}", e)))?
        }
    };

    Ok((pdf, width_pt, height_pt))
}

// ─────────────────────────────────────────────────────────────────────────
// 4단계 편집 확장 — 글자·문단 모양, 찾기, 모두 바꾸기.
//
// 세션 ABI 의 편집은 기본 캐럿 편집 11종뿐이다(계약서 5절). 모양·찾기는 DocumentCore 에만 있다.
// 코어를 곧바로 고치면 되돌리기 기록과 리비전이 빠지므로, 상류 NativeEditor 에 공개 창구
// `hwp4tvos_transaction` 하나를 더하고(editor.rs 패치) 그 안에서 코어 함수를 부른다.
// 위치는 세션 ABI 와 같은 NativeTextPosition(scalarOffset = 코어 글자 위치, editor.rs 와 같은 규약).
// 본문 문단만 — 표 칸(cellPath)·조판 부호 문단은 edit_transaction 이 먼저 거부한다.
// ─────────────────────────────────────────────────────────────────────────

use rhwp_core::document_core::native_interaction::{NativeTextPosition, NativeTextSelection};
use rhwp_core::native_host::editor::{NativeEditOutcome, NativeEditor};
use serde_json::Value;

fn ordered(selection: &NativeTextSelection) -> (&NativeTextPosition, &NativeTextPosition) {
    if (selection.anchor.paragraph, selection.anchor.scalar_offset)
        <= (selection.focus.paragraph, selection.focus.scalar_offset)
    {
        (&selection.anchor, &selection.focus)
    } else {
        (&selection.focus, &selection.anchor)
    }
}

fn paragraph_len(core: &DocumentCore, section: u32, paragraph: u32) -> Result<usize, NativeHostError> {
    core.document()
        .sections
        .get(section as usize)
        .and_then(|s| s.paragraphs.get(paragraph as usize))
        .map(|p| p.text.chars().count())
        .ok_or_else(|| NativeHostError::InvalidArgument("paragraph out of range".into()))
}

fn parse_json(raw: &str, what: &str) -> Result<Value, NativeHostError> {
    serde_json::from_str(raw)
        .map_err(|e| NativeHostError::InvalidArgument(format!("{} json: {}", what, e)))
}

/// 선택 범위에 글자 모양을 입힌다(굵게·기울임·밑줄·취소선·크기·색 …). props 는 코어 JSON
/// (`{"bold":true}`, `{"fontSize":1200}` = 12pt, `{"textColor":"#C00000"}`).
pub(crate) fn apply_char_format(
    editor: &mut NativeEditor,
    expected_revision: u64,
    props: &str,
) -> Result<NativeEditOutcome, NativeHostError> {
    editor.hwp4tvos_transaction(expected_revision, |core, selection| {
        let (start, end) = ordered(selection);
        if start == end {
            return Err(NativeHostError::InvalidArgument("select text first".into()));
        }
        // 실제로 고친 문단이 없으면 거부한다 — 빈 되돌리기 기록을 남기지 않는다(문단 끝~다음 문단 처음 선택 등).
        let mut changed = 0usize;
        for paragraph in start.paragraph..=end.paragraph {
            let from = if paragraph == start.paragraph { start.scalar_offset as usize } else { 0 };
            let to = if paragraph == end.paragraph {
                end.scalar_offset as usize
            } else {
                paragraph_len(core, start.section, paragraph)?
            };
            if to > from {
                core.apply_char_format_native(start.section as usize, paragraph as usize, from, to, props)?;
                changed += 1;
            }
        }
        if changed == 0 {
            return Err(NativeHostError::InvalidArgument("selection holds no text".into()));
        }
        Ok(selection.clone())
    })
}

/// 선택이 걸친 문단마다 문단 모양을 입힌다(`{"alignment":"center"}` 등).
pub(crate) fn apply_para_format(
    editor: &mut NativeEditor,
    expected_revision: u64,
    props: &str,
) -> Result<NativeEditOutcome, NativeHostError> {
    editor.hwp4tvos_transaction(expected_revision, |core, selection| {
        let (start, end) = ordered(selection);
        for paragraph in start.paragraph..=end.paragraph {
            core.apply_para_format_native(start.section as usize, paragraph as usize, props)?;
        }
        Ok(selection.clone())
    })
}

/// 위치의 글자 모양(코어 JSON 그대로). 굵게 등 켜기/끄기 판정에 쓴다.
pub(crate) fn char_properties_at(
    core: &DocumentCore,
    position: &NativeTextPosition,
) -> Result<Value, NativeHostError> {
    // 표 칸 안이면 칸 함수로(4단계 4차).
    if !position.cell_path.is_empty() {
        let (s, pp, c, cell, cp, off) = cell_target(position)?;
        let raw = core.get_cell_char_properties_at_native(s, pp, c, cell, cp, off)?;
        return parse_json(&raw, "cellCharProperties");
    }
    let raw = core.get_char_properties_at_native(
        position.section as usize,
        position.paragraph as usize,
        position.scalar_offset as usize,
    )?;
    parse_json(&raw, "charProperties")
}

/// 본문에서 찾기(표 안 제외 — 편집도 본문만 되므로). 코어 JSON 그대로:
/// `{"found":true,"sec":0,"para":1,"charOffset":5,"length":3,"totalMatchCount":7}`.
pub(crate) fn find_text(
    core: &DocumentCore,
    query: &str,
    from: &NativeTextPosition,
    forward: bool,
    case_sensitive: bool,
) -> Result<Value, NativeHostError> {
    let raw = core.search_text_native(
        query,
        from.section as usize,
        from.paragraph as usize,
        from.scalar_offset as usize,
        forward,
        case_sensitive,
        false,
    )?;
    parse_json(&raw, "search")
}

// ─────────────────────────────────────────────────────────────────────────
// 표 칸 글 편집 — 세션 편집기는 본문만 된다(validate_selection 이 cellPath 를 거부, 계약 7.1·editor.rs).
// 코어의 칸 함수(insert/delete_text_in_cell_native, split/merge_paragraph_in_cell_native)를
// hwp4tvos_core_transaction 안에서 부른다. 한 단계 표(cellPath 길이 1)만 — 중첩 표는 거부.
// ─────────────────────────────────────────────────────────────────────────

type CellTarget = (usize, usize, usize, usize, usize, usize);

fn cell_target(p: &NativeTextPosition) -> Result<CellTarget, NativeHostError> {
    if p.cell_path.len() != 1 {
        return Err(NativeHostError::Unsupported(
            "only first-level table cells can be edited (nested tables are not supported yet)".into(),
        ));
    }
    let e = &p.cell_path[0];
    Ok((
        p.section as usize,
        p.paragraph as usize,
        e.control as usize,
        e.cell as usize,
        e.paragraph as usize,
        p.scalar_offset as usize,
    ))
}

fn cell_position(p: &NativeTextPosition, cell_paragraph: usize, offset: usize) -> NativeTextPosition {
    let mut q = p.clone();
    q.cell_path[0].paragraph = cell_paragraph as u32;
    q.scalar_offset = offset as u32;
    q
}

/// 칸 안 문단 길이·문단 수 — 화면이 좌우·Home/End 이동을 정한다.
pub(crate) fn cell_info(core: &DocumentCore, position: &NativeTextPosition) -> Result<Value, NativeHostError> {
    let (s, pp, c, cell, cp, _) = cell_target(position)?;
    let length = core.get_cell_paragraph_length_native(s, pp, c, cell, cp)?;
    let count = core.get_cell_paragraph_count_native(s, pp, c, cell)?;
    // 칸 주소(줄·칸, 0부터)와 표의 칸 수 — 상태줄 칸 주소·Tab 칸 이동(4단계 6차).
    // 글상자(도형 안 글)는 줄·칸이 없는 칸 하나짜리로 답한다.
    let Ok(table) = table_at(core, s, pp, c) else {
        return Ok(serde_json::json!({ "paragraphLength": length, "paragraphCount": count, "row": 0, "col": 0,
            "cellCount": 1, "up": null, "down": null, "left": null, "right": null, "textBox": true }));
    };
    let (row, col, rs, cs) = table.cells.get(cell)
        .map(|x| (x.row, x.col, x.row_span.max(1), x.col_span.max(1))).unwrap_or((0, 0, 1, 1));
    let up = row.checked_sub(1).and_then(|r| cell_covering(table, r, col));
    let left = col.checked_sub(1).and_then(|c| cell_covering(table, row, c));
    let down = cell_covering(table, row + rs, col);
    let right = cell_covering(table, row, col + cs);
    Ok(serde_json::json!({ "paragraphLength": length, "paragraphCount": count,
                           "row": row, "col": col, "cellCount": table.cells.len(),
                           "up": up, "down": down, "left": left, "right": right }))
}

/// 칸 글 편집. kind: insert(text) · replace(count 글자를 지우고 text) · deleteBackward · deleteForward · split.
/// 바뀐 것이 없으면(칸 맨 앞에서 지우기 등) 기록 없이 (None, 그대로).
pub(crate) fn cell_edit(
    editor: &mut NativeEditor,
    expected_revision: u64,
    position: &NativeTextPosition,
    kind: &str,
    text: &str,
    count: u32,
    merge: bool,
) -> Result<(Option<NativeEditOutcome>, NativeTextPosition), NativeHostError> {
    let (s, pp, c, cell, cp, off) = cell_target(position)?;
    let core = editor.session().document();
    let length = core.get_cell_paragraph_length_native(s, pp, c, cell, cp)?;
    let paragraphs = core.get_cell_paragraph_count_native(s, pp, c, cell)?;
    if off > length {
        return Err(NativeHostError::InvalidArgument("cell offset out of range".into()));
    }
    let inserted = text.chars().count();
    // (편집, 뒤 캐럿)을 먼저 정한다. 바뀔 것이 없으면 여기서 끝낸다.
    let after: NativeTextPosition;
    let plan: u8;
    match kind {
        "insert" => {
            if text.is_empty() { return Ok((None, position.clone())); }
            plan = 1;
            after = cell_position(position, cp, off + inserted);
        }
        "replace" => {
            if count as usize > length - off {
                return Err(NativeHostError::InvalidArgument("replace count out of range".into()));
            }
            if count == 0 && text.is_empty() { return Ok((None, position.clone())); }
            plan = 2;
            after = cell_position(position, cp, off + inserted);
        }
        "deleteBackward" => {
            if off > 0 {
                plan = 3;
                after = cell_position(position, cp, off - 1);
            } else if cp > 0 {
                let previous = core.get_cell_paragraph_length_native(s, pp, c, cell, cp - 1)?;
                plan = 4;
                after = cell_position(position, cp - 1, previous);
            } else {
                return Ok((None, position.clone()));
            }
        }
        "deleteForward" => {
            if off < length {
                plan = 5;
                after = position.clone();
            } else if cp + 1 < paragraphs {
                plan = 6;
                after = position.clone();
            } else {
                return Ok((None, position.clone()));
            }
        }
        "split" => {
            plan = 7;
            after = cell_position(position, cp + 1, 0);
        }
        other => {
            return Err(NativeHostError::InvalidArgument(format!("unknown cell edit kind {}", other)));
        }
    }
    let text = text.to_string();
    let outcome = editor.hwp4tvos_core_transaction(expected_revision, merge, move |core| {
        match plan {
            1 => { core.insert_text_in_cell_native(s, pp, c, cell, cp, off, &text)?; }
            2 => {
                if count > 0 { core.delete_text_in_cell_native(s, pp, c, cell, cp, off, count as usize)?; }
                if !text.is_empty() { core.insert_text_in_cell_native(s, pp, c, cell, cp, off, &text)?; }
            }
            3 => { core.delete_text_in_cell_native(s, pp, c, cell, cp, off - 1, 1)?; }
            4 => { core.merge_paragraph_in_cell_native(s, pp, c, cell, cp)?; }
            5 => { core.delete_text_in_cell_native(s, pp, c, cell, cp, off, 1)?; }
            6 => { core.merge_paragraph_in_cell_native(s, pp, c, cell, cp + 1)?; }
            _ => { core.split_paragraph_in_cell_native(s, pp, c, cell, cp, off, None)?; }
        }
        Ok(())
    })?;
    Ok((Some(outcome), after))
}

// ─────────────────────────────────────────────────────────────────────────
// 표 다루기 — 만들기·줄/칸 추가·삭제·합치기·나누기. 코어 table_ops 를 hwp4tvos_core_transaction 안에서.
// 결과로 "다음 캐럿 칸"을 돌려준다(칸 번호는 줄/칸이 바뀌면 다시 매겨지므로 (줄, 칸)으로 다시 찾는다).
// ─────────────────────────────────────────────────────────────────────────

fn table_at(core: &DocumentCore, s: usize, pp: usize, c: usize)
    -> Result<&rhwp_core::model::table::Table, NativeHostError>
{
    use rhwp_core::model::control::Control;
    match core.document().sections.get(s).and_then(|x| x.paragraphs.get(pp)).and_then(|p| p.controls.get(c)) {
        Some(Control::Table(table)) => Ok(table),
        _ => Err(NativeHostError::InvalidArgument("no table at that position".into())),
    }
}

/// (줄, 칸)을 덮는 칸의 번호(합친 칸이면 그 칸).
fn cell_covering(table: &rhwp_core::model::table::Table, row: u16, col: u16) -> Option<usize> {
    table.cells.iter().position(|cell| {
        row >= cell.row && row < cell.row + cell.row_span.max(1)
            && col >= cell.col && col < cell.col + cell.col_span.max(1)
    })
}

fn table_caret(s: usize, pp: usize, c: usize, cell: usize) -> NativeTextPosition {
    NativeTextPosition {
        section: s as u32,
        paragraph: pp as u32,
        scalar_offset: 0,
        cell_path: vec![rhwp_core::document_core::native_interaction::NativeCellPathEntry {
            control: c as u32,
            cell: cell as u32,
            paragraph: 0,
        }],
    }
}

/// op(JSON 필드는 action — 요청 갈래 키 op 와 겹치지 않게): create(rows, cols — 본문 캐럿) · insertRowAbove · insertRowBelow · insertColLeft · insertColRight ·
/// deleteRow · deleteCol · merge(other 칸과의 사각형) · split.
pub(crate) fn table_op(
    editor: &mut NativeEditor,
    expected_revision: u64,
    position: &NativeTextPosition,
    op: &str,
    rows: u16,
    cols: u16,
    other: Option<&NativeTextPosition>,
) -> Result<(NativeEditOutcome, NativeTextPosition), NativeHostError> {
    if op == "create" {
        if !position.cell_path.is_empty() {
            return Err(NativeHostError::Unsupported("creating a table inside a table cell is not supported yet".into()));
        }
        if rows == 0 || cols == 0 || rows > 64 || cols > 32 {
            return Err(NativeHostError::InvalidArgument("rows 1..64, cols 1..32".into()));
        }
        let (s, p, off) = (position.section as usize, position.paragraph as usize, position.scalar_offset as usize);
        let mut placed: Option<(usize, usize)> = None;
        let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, |core| {
            let raw = core.create_table_native(s, p, off, rows, cols)?;
            let v = parse_json(&raw, "createTable")?;
            let para = v.get("paraIdx").and_then(Value::as_u64)
                .ok_or_else(|| NativeHostError::InvalidArgument("createTable: no paraIdx".into()))?;
            let ctrl = v.get("controlIdx").and_then(Value::as_u64)
                .ok_or_else(|| NativeHostError::InvalidArgument("createTable: no controlIdx".into()))?;
            placed = Some((para as usize, ctrl as usize));
            Ok(())
        })?;
        let (para, ctrl) = placed.expect("set on success");
        return Ok((outcome, table_caret(s, para, ctrl, 0)));
    }

    let (s, pp, c, cell, _, _) = cell_target(position)?;
    let core = editor.session().document();
    let table = table_at(core, s, pp, c)?;
    let here = table.cells.get(cell).ok_or_else(|| NativeHostError::InvalidArgument("cell out of range".into()))?;
    let (row, col) = (here.row, here.col);
    let (row_count, col_count) = (table.row_count, table.col_count);
    // 합치기 사각형: 두 칸이 덮는 범위 전체.
    let mut span = (row, col, here.row + here.row_span.max(1) - 1, here.col + here.col_span.max(1) - 1);
    if op == "merge" {
        let o = other.ok_or_else(|| NativeHostError::InvalidArgument("merge needs another cell".into()))?;
        let (os, opp, oc, ocell, _, _) = cell_target(o)?;
        if (os, opp, oc) != (s, pp, c) {
            return Err(NativeHostError::InvalidArgument("cells are in different tables".into()));
        }
        let x = table.cells.get(ocell).ok_or_else(|| NativeHostError::InvalidArgument("cell out of range".into()))?;
        span = (
            span.0.min(x.row),
            span.1.min(x.col),
            span.2.max(x.row + x.row_span.max(1) - 1),
            span.3.max(x.col + x.col_span.max(1) - 1),
        );
        if span.0 == span.2 && span.1 == span.3 {
            return Err(NativeHostError::InvalidArgument("select two or more cells to merge".into()));
        }
    }
    if (op == "deleteRow" && row_count <= 1) || (op == "deleteCol" && col_count <= 1) {
        return Err(NativeHostError::Unsupported("cannot delete the last row or column of a table".into()));
    }
    // 끝난 뒤 캐럿이 갈 (줄, 칸).
    let (to_row, to_col) = match op {
        "insertRowAbove" => (row + 1, col),
        "insertColLeft" => (row, col + 1),
        "deleteRow" => (row.min(row_count.saturating_sub(2)), col),
        "deleteCol" => (row, col.min(col_count.saturating_sub(2))),
        "merge" => (span.0, span.1),
        _ => (row, col),
    };
    let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, |core| {
        match op {
            "insertRowAbove" => { core.insert_table_row_native(s, pp, c, row, false)?; }
            "insertRowBelow" => { core.insert_table_row_native(s, pp, c, row, true)?; }
            "insertColLeft" => { core.insert_table_column_native(s, pp, c, col, false)?; }
            "insertColRight" => { core.insert_table_column_native(s, pp, c, col, true)?; }
            "deleteRow" => { core.delete_table_row_native(s, pp, c, row)?; }
            "deleteCol" => { core.delete_table_column_native(s, pp, c, col)?; }
            "merge" => { core.merge_table_cells_native(s, pp, c, span.0, span.1, span.2, span.3)?; }
            "split" => { core.split_table_cell_native(s, pp, c, row, col)?; }
            other => {
                return Err(NativeHostError::InvalidArgument(format!("unknown table op {}", other)));
            }
        }
        Ok(())
    })?;
    let table = table_at(editor.session().document(), s, pp, c)?;
    let target = cell_covering(table, to_row, to_col).unwrap_or(0);
    Ok((outcome, table_caret(s, pp, c, target)))
}

// ─────────────────────────────────────────────────────────────────────────
// 4단계 4차 — 칸 안 범위(복사·자르기·지우기·글자 모양·붙이기)와 문단 모양 조정(본문·칸 공통).
// 칸은 hwp4tvos_core_transaction(되돌리기 기록), 복사는 기록 없이 hwp4tvos_core_mut 로.
// ─────────────────────────────────────────────────────────────────────────

/// 같은 칸 안 두 끝을 (칸 문단, 글자) 순으로. (s, pp, c, cell, 앞 문단, 앞 글자, 뒤 문단, 뒤 글자)
type CellSpan = (usize, usize, usize, usize, usize, usize, usize, usize);

fn cell_span(anchor: &NativeTextPosition, focus: &NativeTextPosition) -> Result<CellSpan, NativeHostError> {
    let (s, pp, c, cell, ap, ao) = cell_target(anchor)?;
    let (s2, pp2, c2, cell2, fp, fo) = cell_target(focus)?;
    if (s, pp, c, cell) != (s2, pp2, c2, cell2) {
        return Err(NativeHostError::InvalidArgument("selection must stay inside one cell".into()));
    }
    let (sp, so, ep, eo) = if (ap, ao) <= (fp, fo) { (ap, ao, fp, fo) } else { (fp, fo, ap, ao) };
    Ok((s, pp, c, cell, sp, so, ep, eo))
}

/// 코어 JSON 결과에서 ok:false 를 오류로.
fn ok_json(raw: &str, what: &str) -> Result<Value, NativeHostError> {
    let v = parse_json(raw, what)?;
    if v.get("ok").and_then(Value::as_bool) == Some(false) {
        let msg = v.get("error").and_then(Value::as_str).unwrap_or("failed");
        return Err(NativeHostError::InvalidArgument(format!("{}: {}", what, msg)));
    }
    Ok(v)
}

/// 칸 안 범위. action: copy · cut · delete · charFormat(props) · paste(내부 클립보드).
/// 돌려줌: (기록, 뒤 캐럿, 복사한 글).
pub(crate) fn cell_range(
    editor: &mut NativeEditor,
    expected_revision: u64,
    anchor: &NativeTextPosition,
    focus: &NativeTextPosition,
    action: &str,
    props: &str,
) -> Result<(Option<NativeEditOutcome>, NativeTextPosition, Option<String>), NativeHostError> {
    let (s, pp, c, cell, sp, so, ep, eo) = cell_span(anchor, focus)?;
    let start = cell_position(anchor, sp, so);
    let collapsed = (sp, so) == (ep, eo);
    let copy = |editor: &mut NativeEditor| -> Result<Option<String>, NativeHostError> {
        let raw = editor.hwp4tvos_core_mut().copy_selection_in_cell_native(s, pp, c, cell, sp, so, ep, eo)?;
        Ok(ok_json(&raw, "cellCopy")?.get("text").and_then(Value::as_str).map(str::to_string))
    };
    match action {
        "copy" => {
            if collapsed {
                return Err(NativeHostError::InvalidArgument("select text first".into()));
            }
            let text = copy(editor)?;
            Ok((None, focus.clone(), text))
        }
        "cut" | "delete" => {
            if collapsed {
                return Ok((None, start, None));
            }
            let text = if action == "cut" { copy(editor)? } else { None };
            let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, move |core| {
                let raw = core.delete_range_in_cell_by_path(s, pp, &[(c, cell, sp)], sp, so, ep, eo)?;
                ok_json(&raw, "cellDeleteRange")?;
                Ok(())
            })?;
            Ok((Some(outcome), start, text))
        }
        "charFormat" => {
            if collapsed {
                return Err(NativeHostError::InvalidArgument("select text first".into()));
            }
            let props = props.to_string();
            let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, move |core| {
                let mut changed = 0usize;
                for cp in sp..=ep {
                    let from = if cp == sp { so } else { 0 };
                    let to = if cp == ep { eo } else { core.get_cell_paragraph_length_native(s, pp, c, cell, cp)? };
                    if to > from {
                        core.apply_char_format_in_cell_native(s, pp, c, cell, cp, from, to, &props)?;
                        changed += 1;
                    }
                }
                if changed == 0 {
                    return Err(NativeHostError::InvalidArgument("selection holds no text".into()));
                }
                Ok(())
            })?;
            Ok((Some(outcome), focus.clone(), None))
        }
        "paste" => {
            if !editor.session().document().has_internal_clipboard_native() {
                return Err(NativeHostError::InvalidArgument("clipboard empty".into()));
            }
            let mut after = start.clone();
            let slot = &mut after;
            let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, |core| {
                if !collapsed {
                    let raw = core.delete_range_in_cell_by_path(s, pp, &[(c, cell, sp)], sp, so, ep, eo)?;
                    ok_json(&raw, "cellDeleteRange")?;
                }
                let raw = core.paste_internal_in_cell_native(s, pp, c, cell, sp, so)?;
                let v = ok_json(&raw, "cellPaste")?;
                let cp = v.get("cellParaIdx").and_then(Value::as_u64).unwrap_or(sp as u64) as usize;
                let off = v.get("charOffset").and_then(Value::as_u64).unwrap_or(so as u64) as usize;
                *slot = cell_position(&start, cp, off);
                Ok(())
            })?;
            Ok((Some(outcome), after, None))
        }
        other => Err(NativeHostError::InvalidArgument(format!("unknown cell range action {}", other))),
    }
}

/// 여백·들여쓰기 한 걸음 = 10pt. 문단 모양 원본 값은 HWPUNIT 의 2배로 담겨 있다(상류 대화상자 값 = 원본/2).
const PARA_STEP_RAW: i32 = 2000;
/// 왼쪽 여백 상한 40걸음 = 400pt(A4 폭 595pt 안).
const PARA_MAX_STEPS: i32 = 40;
/// 문단 위·아래 간격 한 걸음 = 5pt. 여백과 같이 원본 값은 HWPUNIT 의 2배다(style_resolver 의 margin_px). 상한 40걸음 = 200pt.
const SPACING_STEP_RAW: i32 = 1000;

/// 문단 모양 조정 — 본문 또는 같은 칸 안의 문단 범위. action:
/// props(코어 JSON 그대로) · lineSpacing(value %) · margin(value 걸음, ±) · indent(value 걸음, 0 = 없앰) ·
/// bullet(켜기/끄기) · numbering(켜기/끄기 — 번호 형식이 없으면 기본 형식을 만든다).
pub(crate) fn para_adjust(
    editor: &mut NativeEditor,
    expected_revision: u64,
    anchor: &NativeTextPosition,
    focus: &NativeTextPosition,
    action: &str,
    value: i32,
    props: &str,
) -> Result<NativeEditOutcome, NativeHostError> {
    use rhwp_core::model::style::HeadType;
    let core = editor.session().document();
    let doc = core.document();
    // (본문이면 None, 칸이면 Some((pp, c, cell))), 구역, 문단 번호들, 문단 모양 번호들
    let in_cell = !anchor.cell_path.is_empty() || !focus.cell_path.is_empty();
    let (s, cell_key, indices, shape_ids): (usize, Option<(usize, usize, usize)>, Vec<usize>, Vec<u16>) = if in_cell {
        let (s, pp, c, cell, sp, _, ep, _) = cell_span(anchor, focus)?;
        let table = table_at(core, s, pp, c)?;
        let cell_obj = table.cells.get(cell)
            .ok_or_else(|| NativeHostError::InvalidArgument("cell out of range".into()))?;
        let mut ids = Vec::new();
        for cp in sp..=ep {
            ids.push(cell_obj.paragraphs.get(cp)
                .ok_or_else(|| NativeHostError::InvalidArgument("cell paragraph out of range".into()))?
                .para_shape_id);
        }
        (s, Some((pp, c, cell)), (sp..=ep).collect(), ids)
    } else {
        if anchor.section != focus.section {
            return Err(NativeHostError::InvalidArgument("selection spans sections".into()));
        }
        let s = anchor.section as usize;
        let (a, b) = (anchor.paragraph.min(focus.paragraph) as usize, anchor.paragraph.max(focus.paragraph) as usize);
        let section = doc.sections.get(s)
            .ok_or_else(|| NativeHostError::InvalidArgument("section out of range".into()))?;
        let mut ids = Vec::new();
        for p in a..=b {
            ids.push(section.paragraphs.get(p)
                .ok_or_else(|| NativeHostError::InvalidArgument("paragraph out of range".into()))?
                .para_shape_id);
        }
        (s, None, (a..=b).collect(), ids)
    };
    let shape = |id: u16| doc.doc_info.para_shapes.get(id as usize);
    // 머리(글머리표·번호) 켜기/끄기: 모든 문단이 이미 그 머리면 끈다.
    let head_all = |want: HeadType| shape_ids.iter().all(|id| shape(*id).map(|p| p.head_type == want).unwrap_or(false));
    let mut need_bullet = false;
    let mut need_numbering = false;
    let mut jsons: Vec<String> = Vec::with_capacity(shape_ids.len());
    for id in &shape_ids {
        let ps = shape(*id);
        let json = match action {
            "props" => props.to_string(),
            "lineSpacing" => format!(r#"{{"lineSpacing":{},"lineSpacingType":"Percent"}}"#, value.clamp(50, 500)),
            "lineSpacingStep" => {
                // 비율(%) 줄 간격만 한 걸음씩. 고정값 등이면 160% 에서 시작한다.
                let cur = ps.map(|p| p.line_spacing).filter(|v| (50..=500).contains(v)).unwrap_or(160);
                format!(r#"{{"lineSpacing":{},"lineSpacingType":"Percent"}}"#, cur.saturating_add(value).clamp(50, 500))
            }
            "marginRight" => {
                let cur = ps.map(|p| p.margin_right).unwrap_or(0);
                let next = cur.saturating_add(value.saturating_mul(PARA_STEP_RAW));
                format!(r#"{{"marginRight":{}}}"#, next.clamp(0, PARA_MAX_STEPS * PARA_STEP_RAW))
            }
            "margin" => {
                let cur = ps.map(|p| p.margin_left).unwrap_or(0);
                let next = cur.saturating_add(value.saturating_mul(PARA_STEP_RAW));
                format!(r#"{{"marginLeft":{}}}"#, next.clamp(0, PARA_MAX_STEPS * PARA_STEP_RAW))
            }
            "indent" => {
                let cur = ps.map(|p| p.indent).unwrap_or(0);
                let next = if value == 0 {
                    0
                } else {
                    cur.saturating_add(value.saturating_mul(PARA_STEP_RAW)).clamp(-20 * PARA_STEP_RAW, 20 * PARA_STEP_RAW)
                };
                format!(r#"{{"indent":{}}}"#, next)
            }
            "bullet" => {
                if head_all(HeadType::Bullet) {
                    r#"{"headType":"None","numberingId":0}"#.to_string()
                } else {
                    need_bullet = doc.doc_info.bullets.is_empty();
                    // 글머리표 번호는 아래에서 채운다(없으면 만든 뒤).
                    r#"{"headType":"Bullet","numberingId":__BULLET__}"#.to_string()
                }
            }
            "numbering" => {
                if head_all(HeadType::Number) {
                    r#"{"headType":"None","numberingId":0}"#.to_string()
                } else {
                    // 번호 형식이 없는 문서면 아래에서 기본 형식을 만든다(코어 창구 — 패치).
                    need_numbering = doc.doc_info.numberings.is_empty();
                    r#"{"headType":"Number","numberingId":__NUMBER__}"#.to_string()
                }
            }
            "spaceBefore" | "spaceAfter" => {
                let cur = ps.map(|p| if action == "spaceBefore" { p.spacing_before } else { p.spacing_after }).unwrap_or(0);
                let next = cur.saturating_add(value.saturating_mul(SPACING_STEP_RAW)).clamp(0, 40 * SPACING_STEP_RAW);
                let key = if action == "spaceBefore" { "spacingBefore" } else { "spacingAfter" };
                format!(r#"{{"{}":{}}}"#, key, next)
            }
            other => return Err(NativeHostError::InvalidArgument(format!("unknown para action {}", other))),
        };
        jsons.push(json);
    }
    editor.hwp4tvos_core_transaction(expected_revision, false, move |core| {
        let bullet_id: u16 = if need_bullet {
            core.create_bullet_native(r#"{"char":"●"}"#, None)?
        } else {
            1
        };
        let number_id: u16 = if need_numbering { core.hwp4tvos_ensure_numbering_native() } else { 1 };
        for (i, idx) in indices.iter().enumerate() {
            let json = match action {
                "bullet" | "numbering" => jsons[i]
                    .replace("__BULLET__", &bullet_id.to_string())
                    .replace("__NUMBER__", &number_id.to_string()),
                _ => jsons[i].clone(),
            };
            match cell_key {
                Some((pp, c, cell)) => { core.apply_para_format_in_cell_native(s, pp, c, cell, *idx, &json)?; }
                None => { core.apply_para_format_native(s, *idx, &json)?; }
            }
        }
        Ok(())
    })
}

// ─────────────────────────────────────────────────────────────────────────
// 4단계 5차 — 누름틀(목록·값 넣기·새로 넣기·캐럿 자리 판정)과 문서 글꼴 목록.
// 값 넣기·새로 넣기는 hwp4tvos_core_transaction(되돌리기 기록). 누름틀이 든 문단은 세션 편집기가
// 거부하므로(check_body_text_span) 코어 함수로 바로 고친다.
// ─────────────────────────────────────────────────────────────────────────

/// 문서의 모든 필드(코어 JSON 배열 그대로). 화면이 누름틀(ClickHere, cellField=false)만 고른다.
pub(crate) fn field_list(core: &DocumentCore) -> Result<Value, NativeHostError> {
    parse_json(&core.get_field_list_json(), "fieldList")
}

/// 캐럿 자리의 필드 정보 `{"inField":true,"fieldId":..}` 또는 `{"inField":false}`.
pub(crate) fn field_at(core: &DocumentCore, position: &NativeTextPosition) -> Result<Value, NativeHostError> {
    let raw = if position.cell_path.is_empty() {
        core.get_field_info_at(position.section as usize, position.paragraph as usize, position.scalar_offset as usize)
    } else {
        let (s, pp, c, cell, cp, off) = cell_target(position)?;
        core.get_field_info_at_in_cell(s, pp, c, cell, cp, off, false)
    };
    parse_json(&raw, "fieldAt")
}

pub(crate) fn field_set(
    editor: &mut NativeEditor,
    expected_revision: u64,
    field_id: u32,
    value: &str,
) -> Result<NativeEditOutcome, NativeHostError> {
    let value = value.to_string();
    editor.hwp4tvos_core_transaction(expected_revision, false, move |core| {
        let raw = core.set_field_value_by_id(field_id, &value)?;
        ok_json(&raw, "fieldSet")?;
        Ok(())
    })
}

/// 캐럿 자리에 누름틀을 새로 넣는다(안내문·이름). 본문·한 단계 표 칸.
pub(crate) fn field_insert(
    editor: &mut NativeEditor,
    expected_revision: u64,
    position: &NativeTextPosition,
    guide: &str,
    name: &str,
) -> Result<NativeEditOutcome, NativeHostError> {
    if guide.is_empty() {
        return Err(NativeHostError::InvalidArgument("guide text is empty".into()));
    }
    let (guide, name, position) = (guide.to_string(), name.to_string(), position.clone());
    editor.hwp4tvos_core_transaction(expected_revision, false, move |core| {
        let raw = if position.cell_path.is_empty() {
            core.insert_click_here_field_at(position.section as usize, position.paragraph as usize,
                position.scalar_offset as usize, &guide, "", &name, true)?
        } else {
            let (s, pp, c, cell, cp, off) = cell_target(&position)?;
            core.insert_click_here_field_at_in_cell(s, pp, c, cell, cp, off, false, &guide, "", &name, true)?
        };
        ok_json(&raw, "fieldInsert")?;
        Ok(())
    })
}

/// 문서에 등록된 한글 글꼴 이름(겹침 없이, 최대 64개).
pub(crate) fn doc_fonts(core: &DocumentCore) -> Value {
    let mut names: Vec<String> = Vec::new();
    if let Some(korean) = core.document().doc_info.font_faces.first() {
        for font in korean {
            if !font.name.is_empty() && !names.contains(&font.name) && names.len() < 64 {
                names.push(font.name.clone());
            }
        }
    }
    serde_json::json!(names)
}

// ─────────────────────────────────────────────────────────────────────────
// 4단계 6차 — 쪽 나누기, 문서·선택 통계, 글 내보내기, 문단 모양 읽기(모양 복사용).
// ─────────────────────────────────────────────────────────────────────────

/// 캐럿 자리에서 쪽을 나눈다(본문만). 돌려줌: (기록, 새 문단 처음).
pub(crate) fn page_break(
    editor: &mut NativeEditor,
    expected_revision: u64,
    position: &NativeTextPosition,
) -> Result<(NativeEditOutcome, NativeTextPosition), NativeHostError> {
    if !position.cell_path.is_empty() {
        return Err(NativeHostError::Unsupported("page break inside a table cell".into()));
    }
    let (s, p, off) = (position.section as usize, position.paragraph as usize, position.scalar_offset as usize);
    let mut after = position.clone();
    let slot = &mut after;
    let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, |core| {
        let raw = core.insert_page_break_native(s, p, off)?;
        let v = ok_json(&raw, "pageBreak")?;
        let np = v.get("paraIdx").and_then(Value::as_u64).unwrap_or(p as u64 + 1);
        slot.paragraph = np as u32;
        slot.scalar_offset = 0;
        Ok(())
    })?;
    Ok((outcome, after))
}

fn paragraph_chars(text: &str) -> (usize, usize) {
    let all = text.chars().filter(|c| !c.is_control()).count();
    let visible = text.chars().filter(|c| !c.is_control() && !c.is_whitespace()).count();
    (all, visible)
}

/// 문서 통계 — 구역·문단·글자(빈칸 포함/제외)·낱말·표·그림·수식. 표 칸 글도 센다(한 단계).
pub(crate) fn doc_stats(core: &DocumentCore) -> Value {
    use rhwp_core::model::control::Control;
    let doc = core.document();
    let (mut paragraphs, mut chars, mut visible, mut words, mut tables, mut pictures, mut equations) =
        (0usize, 0usize, 0usize, 0usize, 0usize, 0usize, 0usize);
    let mut count = |text: &str| {
        let (a, v) = paragraph_chars(text);
        chars += a;
        visible += v;
        words += text.split_whitespace().count();
    };
    for section in &doc.sections {
        for para in &section.paragraphs {
            paragraphs += 1;
            count(&para.text);
            for control in &para.controls {
                match control {
                    Control::Table(table) => {
                        tables += 1;
                        for cell in &table.cells {
                            for cp in &cell.paragraphs {
                                count(&cp.text);
                            }
                        }
                    }
                    Control::Picture(_) => pictures += 1,
                    Control::Equation(_) => equations += 1,
                    _ => {}
                }
            }
        }
    }
    serde_json::json!({
        "sections": doc.sections.len(), "paragraphs": paragraphs, "chars": chars, "charsNoSpace": visible,
        "words": words, "tables": tables, "pictures": pictures, "equations": equations,
        // 본문 조판 부호 전체 수 — 지우기가 예고한 개체만 없애는지 엔진 시험이 본다.
        "controls": doc.sections.iter().flat_map(|s| &s.paragraphs).map(|p| p.controls.len()).sum::<usize>(),
    })
}

/// 고른 범위의 글(본문 또는 같은 칸). 문단 사이는 줄바꿈. 선택 통계(글자 수)용 — 클립보드는 건드리지 않는다.
pub(crate) fn range_text(
    core: &DocumentCore,
    anchor: &NativeTextPosition,
    focus: &NativeTextPosition,
) -> Result<String, NativeHostError> {
    // 오프셋은 원본 글(조판 부호 문자 포함) 기준이다 — 먼저 자르고 나서 조판 부호를 거른다.
    fn slice(text: &str, from: usize, to: Option<usize>) -> String {
        let cut: Vec<char> = match to {
            Some(to) => text.chars().skip(from).take(to.saturating_sub(from)).collect(),
            None => text.chars().skip(from).collect(),
        };
        cut.into_iter().filter(|c| !c.is_control()).collect()
    }
    let mut out = String::new();
    if !anchor.cell_path.is_empty() || !focus.cell_path.is_empty() {
        let (s, pp, c, cell, sp, so, ep, eo) = cell_span(anchor, focus)?;
        let table = table_at(core, s, pp, c)?;
        let cell = table.cells.get(cell)
            .ok_or_else(|| NativeHostError::InvalidArgument("cell out of range".into()))?;
        for cp in sp..=ep.min(cell.paragraphs.len().saturating_sub(1)) {
            let text = &cell.paragraphs[cp].text;
            let from = if cp == sp { so } else { 0 };
            let to = if cp == ep { Some(eo) } else { None };
            if cp > sp { out.push('\\n'); }
            out.push_str(&slice(text, from, to));
        }
        return Ok(out);
    }
    if anchor.section != focus.section {
        return Err(NativeHostError::InvalidArgument("selection spans sections".into()));
    }
    let a = (anchor.paragraph, anchor.scalar_offset);
    let f = (focus.paragraph, focus.scalar_offset);
    let ((sp, so), (ep, eo)) = if a <= f { (a, f) } else { (f, a) };
    let section = core.document().sections.get(anchor.section as usize)
        .ok_or_else(|| NativeHostError::InvalidArgument("section out of range".into()))?;
    for p in sp..=ep {
        let Some(para) = section.paragraphs.get(p as usize) else { break };
        let from = if p == sp { so as usize } else { 0 };
        let to = if p == ep { Some(eo as usize) } else { None };
        if p > sp { out.push('\\n'); }
        out.push_str(&slice(&para.text, from, to));
    }
    Ok(out)
}

/// 문서 전체 글(txt 내보내기). 표 칸 글은 칸마다 탭, 줄마다 줄바꿈 대신 칸 순서대로 이어 붙인다.
pub(crate) fn plain_text(core: &DocumentCore) -> String {
    use rhwp_core::model::control::Control;
    let mut out = String::new();
    for section in &core.document().sections {
        for para in &section.paragraphs {
            out.push_str(&para.text.chars().filter(|c| !c.is_control()).collect::<String>());
            out.push('\\n');
            for control in &para.controls {
                if let Control::Table(table) = control {
                    let mut row = None;
                    for cell in &table.cells {
                        if row.is_some() && row != Some(cell.row) { out.push('\\n'); } else if row.is_some() { out.push('\\t'); }
                        row = Some(cell.row);
                        let text: Vec<String> = cell.paragraphs.iter()
                            .map(|cp| cp.text.chars().filter(|c| !c.is_control()).collect()).collect();
                        out.push_str(&text.join(" "));
                    }
                    out.push('\\n');
                }
            }
        }
    }
    out
}

/// 문단 모양 읽기(본문·칸) — 모양 복사용. 코어 JSON 그대로.
pub(crate) fn para_properties_at(core: &DocumentCore, position: &NativeTextPosition) -> Result<Value, NativeHostError> {
    let raw = if position.cell_path.is_empty() {
        core.get_para_properties_at_native(position.section as usize, position.paragraph as usize)?
    } else {
        let (s, pp, c, cell, cp, _) = cell_target(position)?;
        core.get_cell_para_properties_at_native(s, pp, c, cell, cp)?
    };
    parse_json(&raw, "paraProperties")
}

// ─────────────────────────────────────────────────────────────────────────
// 키보드만으로 편집(2026-12-22) — 쪽 첫 자리·문서 처음/끝·개체 건너뛰기·문단 글·글자 그대로 넣기.
// 상류 세션은 글자처럼 놓인 개체(그림·표·각주)가 든 문단에 캐럿을 두지 못한다. 방향키가 거기서 막히지 않게
// 그 문단을 건너뛰거나, 표면 칸 안으로 들어간다.
// ─────────────────────────────────────────────────────────────────────────

fn body_position(section: usize, paragraph: usize, offset: usize) -> NativeTextPosition {
    NativeTextPosition {
        section: section as u32,
        paragraph: paragraph as u32,
        scalar_offset: offset as u32,
        cell_path: Vec::new(),
    }
}

/// 문단 하나에서 캐럿을 둘 자리. 글 문단이면 처음(forward)·끝, 표만 있으면 첫·마지막 칸, 둘 다 아니면 None.
fn paragraph_stop(core: &DocumentCore, s: usize, p: usize, forward: bool) -> Option<NativeTextPosition> {
    use rhwp_core::model::control::Control;
    let para = core.document().sections.get(s)?.paragraphs.get(p)?;
    let table = para.controls.iter().enumerate().find_map(|(ci, c)| match c {
        Control::Table(t) if !t.cells.is_empty() => Some((ci, t)),
        _ => None,
    });
    let length = para.text.chars().count();
    let at = body_position(s, p, if forward { 0 } else { length });
    // 글자처럼 놓인 개체만 있는 문단은 건너뛰고, 글자처럼 놓인 표는 글이 있어도 표 칸으로 들어간다.
    let inline = para.controls.iter().any(Control::is_logical_inline);
    let inline_table = para.controls.iter().any(|c| matches!(c, Control::Table(_)) && c.is_logical_inline());
    if !inline_table && (length > 0 || (table.is_none() && !inline)) && core.check_native_interaction_support(&at).is_ok() {
        return Some(at);
    }
    let (ci, t) = table?;
    let cell = if forward { 0 } else { t.cells.len() - 1 };
    let mut q = table_caret(s, p, ci, cell);
    if !forward {
        let last = t.cells[cell].paragraphs.len().saturating_sub(1);
        q = cell_position(&q, last, t.cells[cell].paragraphs.get(last).map(|x| x.text.chars().count()).unwrap_or(0));
    }
    core.check_native_interaction_support(&q).ok().map(|_| q)
}

/// 지금 문단 다음(앞) 문단부터 캐럿을 둘 수 있는 첫 자리. 구역도 넘는다.
pub(crate) fn navigate(core: &DocumentCore, from: &NativeTextPosition, forward: bool) -> Option<NativeTextPosition> {
    let sections = &core.document().sections;
    let (mut s, mut p) = (from.section as usize, from.paragraph as usize);
    loop {
        if forward {
            p += 1;
            while p >= sections.get(s)?.paragraphs.len() {
                s += 1;
                p = 0;
                if s >= sections.len() { return None; }
            }
        } else {
            while p == 0 {
                if s == 0 { return None; }
                s -= 1;
                p = sections.get(s)?.paragraphs.len();
            }
            p -= 1;
        }
        if let Some(found) = paragraph_stop(core, s, p, forward) {
            return Some(found);
        }
    }
}

/// 문서 처음·끝에서 캐럿을 둘 수 있는 자리.
pub(crate) fn doc_edge(core: &DocumentCore, end: bool) -> Option<NativeTextPosition> {
    let sections = &core.document().sections;
    let (s, p) = if end {
        let s = sections.len().checked_sub(1)?;
        (s, sections[s].paragraphs.len().checked_sub(1)?)
    } else {
        (0, 0)
    };
    paragraph_stop(core, s, p, !end).or_else(|| navigate(core, &body_position(s, p, 0), !end))
}

/// 그 쪽(0부터)에서 시작하는 첫 자리. 캐럿 자리의 쪽은 문단 차례대로 커지므로 이분 탐색한다.
pub(crate) fn page_start(core: &DocumentCore, page: u32) -> Option<NativeTextPosition> {
    let mut stops: Vec<(usize, usize)> = Vec::new();
    for (s, section) in core.document().sections.iter().enumerate() {
        stops.extend((0..section.paragraphs.len()).map(|p| (s, p)));
    }
    // 자리를 못 두는 문단은 뒤쪽 첫 자리로 대신한다.
    let locate = |mut i: usize| -> Option<(NativeTextPosition, u32)> {
        while let Some((s, p)) = stops.get(i).copied() {
            if let Some(at) = paragraph_stop(core, s, p, true) {
                if let Ok(rect) = core.native_caret_rect(&at) {
                    return Some((at, rect.page));
                }
            }
            i += 1;
        }
        None
    };
    let (mut lo, mut hi) = (0usize, stops.len());
    while lo < hi {
        let mid = (lo + hi) / 2;
        match locate(mid) {
            Some((_, at_page)) if at_page < page => lo = mid + 1,
            _ => hi = mid,
        }
    }
    locate(lo).filter(|(_, at_page)| *at_page == page).map(|(at, _)| at)
}

/// 문단 글(오프셋이 엔진과 같게 조판 문자는 빈칸으로)과 그 칸·구역의 문단 수. 낱말·문단 이동용.
pub(crate) fn paragraph_text(core: &DocumentCore, position: &NativeTextPosition) -> Result<Value, NativeHostError> {
    let (text, count) = if position.cell_path.is_empty() {
        let section = core.document().sections.get(position.section as usize)
            .ok_or_else(|| NativeHostError::InvalidArgument("section out of range".into()))?;
        let para = section.paragraphs.get(position.paragraph as usize)
            .ok_or_else(|| NativeHostError::InvalidArgument("paragraph out of range".into()))?;
        (&para.text, section.paragraphs.len())
    } else {
        let (s, pp, c, cell, cp, _) = cell_target(position)?;
        let cell = table_at(core, s, pp, c)?.cells.get(cell)
            .ok_or_else(|| NativeHostError::InvalidArgument("cell out of range".into()))?;
        let para = cell.paragraphs.get(cp)
            .ok_or_else(|| NativeHostError::InvalidArgument("cell paragraph out of range".into()))?;
        (&para.text, cell.paragraphs.len())
    };
    let clean: String = text.chars().map(|c| if c.is_control() { ' ' } else { c }).collect();
    Ok(serde_json::json!({ "text": clean, "paragraphCount": count }))
}

/// 본문에 글자를 그대로 넣는다 — 탭·강제 줄 나눔처럼 세션 입력(validate_text)이 받지 않는 글자용.
pub(crate) fn body_insert(
    editor: &mut NativeEditor,
    expected_revision: u64,
    position: &NativeTextPosition,
    text: &str,
    merge: bool,
) -> Result<(NativeEditOutcome, NativeTextPosition), NativeHostError> {
    if !position.cell_path.is_empty() {
        return Err(NativeHostError::InvalidArgument("body position expected".into()));
    }
    // 세션 입력과 같은 규칙 — 글자처럼 놓인 개체·각주가 든 문단(편집기를 세워만 둔 자리 포함)은 거부한다.
    editor.session().document().check_native_interaction_support(position)
        .map_err(|error| NativeHostError::Unsupported(error.to_string()))?;
    let (s, p, off) = (position.section as usize, position.paragraph as usize, position.scalar_offset as usize);
    let owned = text.to_string();
    let outcome = editor.hwp4tvos_core_transaction(expected_revision, merge, move |core| {
        core.insert_text_native(s, p, off, &owned)?;
        Ok(())
    })?;
    Ok((outcome, body_position(s, p, off + text.chars().count())))
}

/// 그 자리가 든 본문 구역 또는 칸의 문단들과 문단 번호.
fn paragraphs_at<'a>(core: &'a DocumentCore, position: &NativeTextPosition)
    -> Result<(&'a [rhwp_core::model::paragraph::Paragraph], usize), NativeHostError>
{
    if position.cell_path.is_empty() {
        let section = core.document().sections.get(position.section as usize)
            .ok_or_else(|| NativeHostError::InvalidArgument("section out of range".into()))?;
        return Ok((&section.paragraphs, position.paragraph as usize));
    }
    let (s, pp, c, cell, cp, _) = cell_target(position)?;
    let cell = table_at(core, s, pp, c)?.cells.get(cell)
        .ok_or_else(|| NativeHostError::InvalidArgument("cell out of range".into()))?;
    Ok((&cell.paragraphs, cp))
}

/// 이 범위를 지우면 함께 없어지는 개체 수. 코어의 지우기 규칙을 그대로 따른다:
/// 처음·끝 문단은 범위에 닿은 표·그림만(delete_paragraph_boundary), 가운데 문단은 통째로.
/// 본문 한 문단 안에서 8자 이하를 8자 이하로 바꿀 때는 개체를 건드리지 않는다(apply_replacement).
pub(crate) fn range_objects(
    core: &DocumentCore,
    anchor: &NativeTextPosition,
    focus: &NativeTextPosition,
    text_length: u32,
) -> Result<Value, NativeHostError> {
    use rhwp_core::model::control::Control;
    let (paragraphs, ap) = paragraphs_at(core, anchor)?;
    let (_, fp) = paragraphs_at(core, focus)?;
    let body = anchor.cell_path.is_empty();
    if body != focus.cell_path.is_empty() || anchor.section != focus.section {
        return Err(NativeHostError::InvalidArgument("selection must stay in one container".into()));
    }
    if !body { cell_span(anchor, focus)?; }
    let (a, f) = ((ap, anchor.scalar_offset as usize), (fp, focus.scalar_offset as usize));
    let ((sp, so), (ep, eo)) = if a <= f { (a, f) } else { (f, a) };
    if ep >= paragraphs.len() {
        return Err(NativeHostError::InvalidArgument("paragraph out of range".into()));
    }
    let (mut tables, mut pictures, mut shapes, mut fields, mut others) = (0u32, 0u32, 0u32, 0u32, 0u32);
    let local = body && sp == ep && eo - so <= 8 && text_length <= 8;
    if (sp, so) != (ep, eo) && !local {
        for index in sp..=ep {
            let para = &paragraphs[index];
            if index > sp && index < ep {
                for control in &para.controls {
                    match control {
                        Control::Table(_) => tables += 1,
                        Control::Picture(_) => pictures += 1,
                        Control::Shape(_) => shapes += 1,
                        Control::Field(_) => fields += 1,
                        _ => others += 1,
                    }
                }
                continue;
            }
            let length = para.text.chars().count();
            let from = if index == sp { so } else { 0 };
            let to = if index == ep { eo } else { length };
            for (control, at) in para.controls.iter().zip(para.control_text_positions()) {
                if at >= from && (at < to || (at == to && to >= length)) {
                    match control {
                        Control::Table(_) => tables += 1,
                        Control::Picture(_) => pictures += 1,
                        _ => {}
                    }
                }
            }
        }
    }
    Ok(serde_json::json!({ "tables": tables, "pictures": pictures, "shapes": shapes, "fields": fields,
                           "others": others }))
}

/// 캐럿이 있는 줄의 처음·끝(문단 안 오프셋)과 줄 번호. 세션의 home/end 는 문단 처음·끝이라 따로 둔다.
pub(crate) fn line_edge(core: &DocumentCore, position: &NativeTextPosition) -> Result<Value, NativeHostError> {
    let (paragraphs, index) = paragraphs_at(core, position)?;
    let length = paragraphs.get(index)
        .ok_or_else(|| NativeHostError::InvalidArgument("paragraph out of range".into()))?
        .text.chars().count();
    let cell = position.cell_path.first().map(|e| (e.control as usize, e.cell as usize, e.paragraph as usize));
    let raw = core.hwp4tvos_line_info(position.section as usize, position.paragraph as usize, cell,
                                      position.scalar_offset as usize)?;
    let v = parse_json(&raw, "lineInfo")?;
    let get = |key: &str| v.get(key).and_then(Value::as_u64).unwrap_or(0) as usize;
    Ok(serde_json::json!({ "start": get("charStart").min(length), "end": get("charEnd").min(length),
                           "line": get("lineIndex"), "lineCount": get("lineCount").max(1) }))
}

/// 조판 부호가 없는 본문 문단(편집기에 들어갈 수 있는 자리) — 표 칸만 누른 문서에서 beginEdit 자리를 찾는다.
/// 상류 check_body_text_span 과 같은 규칙(SectionDef·ColumnDef 만 허용). 최대 64곳.
pub(crate) fn body_candidates(core: &DocumentCore) -> Value {
    use rhwp_core::model::control::Control;
    let mut found = Vec::new();
    // 본문이 표만으로 된 서식 — 글 문단이 없으면 표 문단에 편집기를 '세워만' 두고 칸을 고친다(editor.rs 의 parked).
    let mut parked = Vec::new();
    'outer: for (si, section) in core.document().sections.iter().enumerate() {
        for (pi, paragraph) in section.paragraphs.iter().enumerate() {
            let plain = paragraph
                .controls
                .iter()
                .all(|control| matches!(control, Control::SectionDef(_) | Control::ColumnDef(_)));
            if plain {
                found.push(serde_json::json!({ "section": si, "paragraph": pi }));
                if found.len() >= 64 { break 'outer; }
            } else if parked.len() < 8 {
                parked.push(serde_json::json!({ "section": si, "paragraph": pi }));
            }
        }
    }
    found.extend(parked);
    Value::Array(found)
}

/// 모두 바꾸기 — 되돌리기 한 번으로 전부 되돌아간다.
/// 바꾼 뒤 캐럿은 **지금 선택이 있던 문단의 처음** — 그 문단은 본문 글 문단임이 이미 확인됐고
/// (edit_transaction 의 본문 검사) 모두 바꾸기는 문단 수를 바꾸지 않는다. 문서 처음 (0,0,0)은
/// 첫 문단이 표·개체이면 validate_selection 에서 전체가 롤백된다(Gemini 높음).
/// 찾기 확인은 표 안까지 본다 — 코어 replace_all_native 가 표 안도 바꾸므로 둘을 맞춘다.
/// 바꿀 것이 없으면 기록을 남기지 않는다(outcome 없음, count 0).
pub(crate) fn replace_all(
    editor: &mut NativeEditor,
    expected_revision: u64,
    query: &str,
    text: &str,
    case_sensitive: bool,
) -> Result<(Option<NativeEditOutcome>, u64), NativeHostError> {
    let probe = editor.session().document().search_text_native(query, 0, 0, 0, true, case_sensitive, true)?;
    if !parse_json(&probe, "search")?.get("found").and_then(Value::as_bool).unwrap_or(false) {
        return Ok((None, 0));
    }
    let mut count = 0u64;
    let outcome = editor.hwp4tvos_transaction(expected_revision, |core, selection| {
        let raw = core.replace_all_native(query, text, case_sensitive)?;
        count = parse_json(&raw, "replaceAll")?.get("count").and_then(Value::as_u64).unwrap_or(0);
        let (first, _) = ordered(selection);
        let start = NativeTextPosition {
            section: first.section,
            paragraph: first.paragraph,
            scalar_offset: 0,
            cell_path: Vec::new(),
        };
        Ok(NativeTextSelection { anchor: start.clone(), focus: start })
    })?;
    Ok((Some(outcome), count))
}

// ─────────────────────────────────────────────────────────────────────────
// 5~7단계 — 기능마다 요청을 늘리지 않고 이름 하나로 부르는 창구(rust/hwp4tvos_ops.rs).
// ─────────────────────────────────────────────────────────────────────────

pub(crate) fn op(
    editor: &mut NativeEditor,
    expected_revision: u64,
    name: &str,
    at: Option<&NativeTextPosition>,
    to: Option<&NativeTextPosition>,
    args: &str,
) -> Result<(NativeEditOutcome, Value, Option<NativeTextPosition>), NativeHostError> {
    let args = parse_json(args, "op args")?;
    let mut out = (Value::Null, None);
    let outcome = editor.hwp4tvos_core_transaction(expected_revision, false, |core| {
        out = core.hwp4tvos_op(name, at, to, &args)?;
        Ok(())
    })?;
    Ok((outcome, out.0, out.1))
}

pub(crate) fn query(
    core: &DocumentCore,
    name: &str,
    at: Option<&NativeTextPosition>,
    to: Option<&NativeTextPosition>,
    args: &str,
) -> Result<Value, NativeHostError> {
    let args = parse_json(args, "query args")?;
    // 수식 미리보기는 쪽과 같은 길(SVG → PDF)로 그려 준다. 화면은 CGPDF 로 그린다.
    if name == "equationPdf" {
        let v = core.hwp4tvos_query("equationSvg", at, to, &args)?;
        let fonts: Vec<PathBuf> = args.get("fonts").and_then(Value::as_array)
            .map(|l| l.iter().filter_map(Value::as_str).map(PathBuf::from).collect()).unwrap_or_default();
        // 아직 아무것도 안 쓴 수식은 크기가 0 이라 그릴 것이 없다(오류가 아니다).
        if args.get("script").and_then(Value::as_str).unwrap_or("").trim().is_empty() {
            return Ok(serde_json::json!({ "width": 0, "height": 0, "bytes": 0 }));
        }
        let (pdf, w, h) = svg_pdf(&equation_text(v.get("svg").and_then(Value::as_str).unwrap_or("")), &fonts)?;
        let file = args.get("file").and_then(Value::as_str).unwrap_or("");
        std::fs::write(file, &pdf).map_err(|e| NativeHostError::InvalidArgument(format!("write: {}", e)))?;
        return Ok(serde_json::json!({ "width": w, "height": h, "bytes": pdf.len() }));
    }
    Ok(core.hwp4tvos_query(name, at, to, &args)?)
}
'''


def patch_native_cargo_deps(path: pathlib.Path) -> list[str]:
    """bindings/Native 에 svg2pdf(= rhwp-svg2pdf) 의존성을 더한다.

    상류 루트가 쓰는 것과 **같은 버전**(=0.13.0-rhwp.1), 같은 벤더 경로를 가리킨다.
    버전이 어긋나면 타입이 두 벌이 되어 깨지므로 못박는다. usvg 는 svg2pdf 가
    재수출하므로 따로 적지 않는다.
    """
    text = path.read_text(encoding="utf-8")
    if "rhwp-svg2pdf" in text:
        return ["bindings/Native: svg2pdf 의존성 이미 있음"]
    anchor = "[dependencies]\n"
    if anchor not in text:
        raise PatchError("bindings/Native/Cargo.toml 에서 [dependencies] 를 못 찾았습니다.")
    dep = ('svg2pdf = { package = "rhwp-svg2pdf", path = "../../vendor/svg2pdf", '
           'version = "=0.13.0-rhwp.1" }\n')
    text = text.replace(anchor, anchor + dep, 1)
    path.write_text(text, encoding="utf-8")
    return ["bindings/Native: svg2pdf(= rhwp-svg2pdf, 상류와 동일 버전·경로) 의존성 추가"]


def install_ext_module(lib_path: pathlib.Path) -> list[str]:
    """hwp4tvos_ext.rs 를 써 넣고 lib.rs 에 모듈 선언을 더한다(멱등)."""
    src_dir = lib_path.parent
    ext = src_dir / "hwp4tvos_ext.rs"
    changed = (not ext.is_file()) or ext.read_text(encoding="utf-8") != EXT_MODULE_SOURCE
    if changed:
        ext.write_text(EXT_MODULE_SOURCE, encoding="utf-8")
    notes = ["bindings/Native/src/hwp4tvos_ext.rs: " + ("생성/갱신" if changed else "이미 최신")]

    text = lib_path.read_text(encoding="utf-8")
    if "mod hwp4tvos_ext;" in text:
        notes.append("lib.rs: mod 선언 이미 있음")
        return notes
    anchor = "mod session;\n"
    if anchor not in text:
        raise PatchError("bindings/Native/src/lib.rs 에서 `mod session;` 를 못 찾았습니다.")
    text = text.replace(anchor, anchor + "mod hwp4tvos_ext;\n", 1)
    lib_path.write_text(text, encoding="utf-8")
    notes.append("lib.rs: mod hwp4tvos_ext 선언 추가")
    return notes


def patch_session_request(path: pathlib.Path) -> list[str]:
    """Request 에 renderPagePdf 변종과 디스패치 arm 을 더한다(멱등).

    변종은 enum 머리 바로 뒤에, arm 은 RenderTiledRegion arm 바로 앞에 넣는다.
    serde(rename_all_fields=camelCase)로 JSON 키는 page·scale·fontPaths 가 된다.
    """
    text = path.read_text(encoding="utf-8")
    if "RenderPagePdf" in text:
        return ["session.rs: renderPagePdf 이미 있음"]
    notes = []

    enum_anchor = "enum Request {\n"
    if enum_anchor not in text:
        raise PatchError("session.rs 에서 `enum Request {` 를 못 찾았습니다.")
    variant = (
        "    RenderPagePdf {\n"
        "        page: u32,\n"
        "        scale: f64,\n"
        "        font_paths: Vec<std::path::PathBuf>,\n"
        "    },\n"
    )
    text = text.replace(enum_anchor, enum_anchor + variant, 1)
    notes.append("session.rs: Request::RenderPagePdf 변종 추가")

    arm_anchor = (
        "                Request::RenderTiledRegion { page, x, y, width, height, scale } => {\n"
    )
    if arm_anchor not in text:
        raise PatchError("session.rs 에서 RenderTiledRegion 디스패치 arm 을 못 찾았습니다.")
    arm = (
        '                Request::RenderPagePdf { page, scale, font_paths } => {\n'
        '                    let revision = session.revision();\n'
        '                    let font_generation = session.font_generation();\n'
        '                    let (pdf, width_pt, height_pt) =\n'
        '                        crate::hwp4tvos_ext::render_page_pdf(session.document(), page, scale, &font_paths)?;\n'
        '                    let byte_length = pdf.len();\n'
        '                    let buffer = retain_buffer(&mut host, pdf)?;\n'
        '                    Ok(json!({"ok":true,"buffer":buffer,"byteLength":byte_length,"revision":revision,"fontGeneration":font_generation,"widthPt":width_pt,"heightPt":height_pt,"page":page,"scale":scale}))\n'
        '                }\n'
    )
    text = text.replace(arm_anchor, arm + arm_anchor, 1)
    notes.append("session.rs: RenderPagePdf 디스패치 arm 추가")

    path.write_text(text, encoding="utf-8")
    return notes


EDITOR_HOOK = """    /// [HWP4tvOS 확장 — patch-rhwp.py 가 넣는다] 코어를 직접 고치는 편집(글자·문단 모양,
    /// 모두 바꾸기)을 되돌리기 기록·리비전에 묶는 공개 창구. edit_transaction 이 pub(super) 라
    /// 바인딩 크레이트에서 닿지 않아 이것 하나만 연다. 본문 검사·스냅숏·롤백은 edit_transaction 그대로.
    pub fn hwp4tvos_transaction(
        &mut self,
        expected_revision: u64,
        edit: impl FnOnce(&mut DocumentCore, &NativeTextSelection) -> Result<NativeTextSelection, NativeHostError>,
    ) -> Result<NativeEditOutcome, NativeHostError> {
        let selection = self.selection.clone();
        self.edit_transaction(expected_revision, move |core| edit(core, &selection))
    }

    /// [HWP4tvOS 확장] 편집기 선택(본문)과 상관없는 코어 편집 — 표 칸 글 편집용.
    /// edit_transaction 은 선택이 본문이어야 하므로(validate_selection 이 cellPath 를 거부) 따로 둔다.
    /// 되돌리기 기록은 남기고(선택은 그대로), merge_with_last 이면 바로 앞 기록의 '뒤' 스냅숏만 바꿔
    /// 한글 조합처럼 이어지는 입력을 한 번의 되돌리기로 묶는다. 스냅숏·롤백·리비전은 edit_transaction 과 같다.
    pub fn hwp4tvos_core_transaction(
        &mut self,
        expected_revision: u64,
        merge_with_last: bool,
        edit: impl FnOnce(&mut DocumentCore) -> Result<(), NativeHostError>,
    ) -> Result<NativeEditOutcome, NativeHostError> {
        self.session.check_revision(expected_revision)?;
        self.require_no_composition()?;
        self.check_mutation_capacity()?;
        self.check_snapshot_slots(2)?;
        let before = self.session.core.save_snapshot_native();
        if let Err(error) = edit(&mut self.session.core) {
            return Err(self.rollback_and_discard(before, error));
        }
        if let Err(error) = self.session.did_mutate() {
            return Err(self.rollback_and_discard(before, error));
        }
        let after = self.session.core.save_snapshot_native();
        if merge_with_last && self.redo.is_empty() {
            if let Some(last) = self.undo.back_mut() {
                let old_after = std::mem::replace(&mut last.after, after);
                self.session.core.discard_snapshot_native(old_after);
                self.session.core.discard_snapshot_native(before);
                return Ok(self.outcome(true, true));
            }
        }
        let selection = self.selection.clone();
        self.record(HistoryEntry {
            before,
            after,
            selection_before: selection.clone(),
            selection_after: selection,
        });
        Ok(self.outcome(true, true))
    }

    /// [HWP4tvOS 확장] 기록 없이 코어를 고친다 — 내부 클립보드에 복사만 하는 칸 복사용.
    /// 문서 내용을 바꾸는 일에는 쓰지 않는다(되돌리기·리비전이 안 따라온다).
    pub fn hwp4tvos_core_mut(&mut self) -> &mut DocumentCore {
        &mut self.session.core
    }

"""


CORE_NUMBERING_HOOK = """    /// [HWP4tvOS 확장] 캐럿이 있는 줄 정보(pub(crate) 조회 둘의 공개 창구). cell = (표, 칸, 칸 문단).
    pub fn hwp4tvos_line_info(
        &self,
        section: usize,
        paragraph: usize,
        cell: Option<(usize, usize, usize)>,
        offset: usize,
    ) -> Result<String, HwpError> {
        match cell {
            None => self.get_line_info_native(section, paragraph, offset),
            Some((control, index, inner)) => {
                self.get_line_info_in_cell_native(section, paragraph, control, index, inner, offset)
            }
        }
    }

    /// [HWP4tvOS 확장 — patch-rhwp.py 가 넣는다] 문서에 번호 형식이 없으면 기본 형식 하나를 만들고
    /// 그 번호(1부터)를 돌려준다. 있으면 1. 수준 1·3·5·7 은 아라비아 숫자, 2·4·6 은 가나다(머리 모양
    /// 자동 내어쓰기). DocInfo 를 바꾸므로 raw_stream_dirty 를 세운다(글머리표 만들기와 같은 방식).
    pub fn hwp4tvos_ensure_numbering_native(&mut self) -> u16 {
        use crate::model::style::{Numbering, NumberingHead, NUMBERING_LEVELS};
        let info = &mut self.document.doc_info;
        if !info.numberings.is_empty() {
            return 1;
        }
        let mut numbering = Numbering::default();
        let formats = ["^1.", "^2)", "^3)", "^4)", "^5)", "^6)", "^7)"];
        for (level, format) in formats.iter().enumerate() {
            numbering.level_formats[level] = format.to_string();
            numbering.heads[level] = NumberingHead {
                number_format: if level % 2 == 1 { 8 } else { 0 },
                attr: 1 << 3,
                ..Default::default()
            };
        }
        // 머리 글자 모양은 '문단 글자 모양을 따름'(u32::MAX) — 상류 기본 번호 만들기와 같게. 0 이면 글자 모양 0번에 묶인다.
        for head in numbering.heads.iter_mut() {
            head.char_shape_id = u32::MAX;
        }
        numbering.start_number = 1;
        numbering.level_start_numbers = [1; NUMBERING_LEVELS];
        info.numberings.push(numbering);
        info.raw_stream_dirty = true;
        info.numberings.len() as u16
    }

"""


def install_core_ops(path: pathlib.Path) -> list[str]:
    """rust/hwp4tvos_ops.rs 를 코어 안에 복사하고 모듈로 건다(멱등)."""
    source = (pathlib.Path(__file__).resolve().parent / "hwp4tvos_ops.rs").read_text(encoding="utf-8")
    (path.parent / "hwp4tvos_ops.rs").write_text(source, encoding="utf-8")
    text = path.read_text(encoding="utf-8")
    if "mod hwp4tvos_ops;" in text:
        return ["document_core: 5~7단계 창구 갱신"]
    anchor = "mod commands;\n"
    if text.count(anchor) != 1:
        raise PatchError("document_core/mod.rs 에서 `mod commands;` 를 정확히 한 번 찾지 못했습니다.")
    path.write_text(text.replace(anchor, anchor + "mod hwp4tvos_ops;\n", 1), encoding="utf-8")
    return ["document_core: 5~7단계 창구(hwp4tvos_ops) 추가"]


def open_object_numbers(path: pathlib.Path) -> list[str]:
    """개체 번호 매기기를 코어 안에서 쓸 수 있게 다시 내보낸다(멱등). 상류는 파일을 열 때만 쓴다."""
    text = path.read_text(encoding="utf-8")
    if "assign_object_numbers}" in text:
        return ["parser/mod.rs: 개체 번호 매기기 이미 열림"]
    old = "pub(crate) use auto_numbers::{assign_auto_numbers, assign_auto_numbers_from_fields};\n"
    if text.count(old) != 1:
        raise PatchError("parser/mod.rs 에서 auto_numbers 내보내기 줄을 정확히 한 번 찾지 못했습니다.")
    text = text.replace(old, old.replace("_from_fields}", "_from_fields, assign_object_numbers}"), 1)
    path.write_text(text, encoding="utf-8")
    return ["parser/mod.rs: 개체 번호 매기기를 코어 안에 염"]


FILL_FADE = """/// [HWP4tvOS 확장] 채우기 투명도(0=불투명, 255=완전 투명)를 흰 종이 위에 섞은 색으로 옮긴다.
/// 상류의 테두리/배경 스타일은 투명도를 버려, 옅게 깐 쪽·칸 배경이 원색으로 나왔다.
fn hwp4tvos_fade(color: ColorRef, alpha: u8) -> ColorRef {
    if alpha == 0 || color >> 24 != 0 {
        return color;
    }
    let a = alpha as u32;
    let mix = |shift: u32| (((color >> shift & 0xFF) * (255 - a) + 255 * a + 127) / 255) << shift;
    mix(0) | mix(8) | mix(16)
}

"""


def patch_fill_fade(path: pathlib.Path) -> list[str]:
    """쪽·칸 배경의 투명도를 살린다(멱등)."""
    text = path.read_text(encoding="utf-8")
    if "fn hwp4tvos_fade" in text:
        return ["style_resolver.rs: 배경 투명도 이미 있음"]
    for old, new in (
        ("/// 개별 BorderFill 해소\nfn resolve_single_border_style(", FILL_FADE + "/// 개별 BorderFill 해소\nfn resolve_single_border_style("),
        ("        borders: bf.borders,\n        fill_color,\n", "        borders: bf.borders,\n        fill_color: fill_color.map(|c| hwp4tvos_fade(c, bf.fill.alpha)),\n"),
        ("super::try_expand_gradient_steps(\n                        &g.colors,\n",
         "super::try_expand_gradient_steps(\n                        &g.colors.iter().map(|c| hwp4tvos_fade(*c, bf.fill.alpha)).collect::<Vec<_>>(),\n"),
    ):
        if text.count(old) != 1:
            raise PatchError(f"style_resolver.rs 에서 `{old.strip().splitlines()[0]}` 를 정확히 한 번 찾지 못했습니다.")
        text = text.replace(old, new, 1)
    path.write_text(text, encoding="utf-8")
    return ["style_resolver.rs: 쪽·칸 배경 투명도 반영"]


def open_header_paragraphs(path: pathlib.Path) -> list[str]:
    """머리말 문단 읽기를 코어 안에서 부를 수 있게 연다(멱등)."""
    text = path.read_text(encoding="utf-8")
    if "    pub(crate) fn get_hf_paragraph_ref(" in text:
        return ["header_footer_ops.rs: 머리말 문단 읽기 이미 열림"]
    if text.count("    fn get_hf_paragraph_ref(") != 1:
        raise PatchError("header_footer_ops.rs 에서 get_hf_paragraph_ref 를 정확히 한 번 찾지 못했습니다.")
    path.write_text(text.replace("    fn get_hf_paragraph_ref(", "    pub(crate) fn get_hf_paragraph_ref(", 1), encoding="utf-8")
    return ["header_footer_ops.rs: 머리말 문단 읽기 공개"]


SESSION_CORE_HOOK = """
impl NativeDocumentSession {
    /// [HWP4tvOS 확장] 화면 표시 스위치(조판 부호 보기)용. 문서 내용은 이 길로 바꾸지 않는다.
    pub fn hwp4tvos_core_mut(&mut self) -> &mut DocumentCore {
        &mut self.core
    }
}
"""


def patch_session_core(path: pathlib.Path) -> list[str]:
    text = path.read_text(encoding="utf-8")
    if "impl NativeDocumentSession {\n    /// [HWP4tvOS 확장]" in text:
        return ["editor.rs: 세션 코어 창구 이미 있음"]
    anchor = "\nimpl NativeEditor {\n"
    if text.count(anchor) != 1 or "NativeDocumentSession" not in text:
        raise PatchError("editor.rs 에서 `impl NativeEditor {` 를 정확히 한 번 찾지 못했습니다.")
    path.write_text(text.replace(anchor, SESSION_CORE_HOOK + anchor, 1), encoding="utf-8")
    return ["editor.rs: 세션 코어 창구 추가"]


INLINE_OLD = """        if paragraph.controls.iter().any(Control::is_logical_inline) {
            return Err(NativeInteractionError::Unsupported(
                "inline-object affinity is not supported by scalar interaction positions",
            ));
        }
        Ok(())
"""

INLINE_NEW = """        // [HWP4tvOS 확장] 상류는 각주·글자처럼 놓인 그림이 든 문단의 캐럿을 거부했다. 자리는 웹 편집기와 같이
        // 글자 수로 세고, 개체의 앞뒤는 가리지 않는다(각주를 넣은 뒤에도 그 문단을 이어서 쓸 수 있게).
        let _ = paragraph;
        Ok(())
"""

BOX_PATH_OLD = """            let Control::Table(table) = control else {
                return Err(NativeInteractionError::Unsupported(
                    "only table-cell paths are supported",
                ));
            };
"""

BOX_PATH_NEW = """            // [HWP4tvOS 확장] 글상자 안 글도 칸 하나짜리로 본다.
            if let Control::Shape(shape) = control {
                paragraph = super::helpers::get_textbox_at(shape, entry.cell as usize)
                    .and_then(|text_box| text_box.paragraphs.get(entry.paragraph as usize))
                    .ok_or_else(invalid)?;
                continue;
            }
            let Control::Table(table) = control else {
                return Err(NativeInteractionError::Unsupported(
                    "only table-cell paths are supported",
                ));
            };
"""


FLOW_OLD = """    fn native_validate_page(&self, page: u32) -> Result<(), NativeInteractionError> {
"""

FLOW_NEW = """    /// [HWP4tvOS 확장] 글자 자리 → 조판 쪽 자리. 캐럿 계산은 앞에 있는 글자처럼 놓인 개체를 한 칸씩 센다.
    fn hwp4tvos_flow_offset(&self, position: &NativeTextPosition) -> usize {
        let offset = position.scalar_offset as usize;
        let Ok(paragraph) = self.native_text_paragraph(position) else { return offset };
        if !paragraph.controls.iter().any(Control::is_treat_as_char_object) {
            return offset;
        }
        let places = paragraph.control_text_positions();
        offset + paragraph.controls.iter().enumerate()
            .filter(|(i, c)| c.is_treat_as_char_object() && places.get(*i).is_some_and(|p| *p < offset))
            .count()
    }

    fn native_validate_page(&self, page: u32) -> Result<(), NativeInteractionError> {
"""

DECODE_OLD = """        let position = NativeTextPosition {
            section: legacy.section_index,
            paragraph: legacy.parent_para_index.unwrap_or(legacy.paragraph_index),
            scalar_offset: legacy.char_offset,
            cell_path,
        };
"""

DECODE_NEW = """        let mut position = NativeTextPosition {
            section: legacy.section_index,
            paragraph: legacy.parent_para_index.unwrap_or(legacy.paragraph_index),
            scalar_offset: 0,
            cell_path,
        };
        // [HWP4tvOS 확장] 문단 끝 개체의 뒤를 가리키면 글자 수보다 큰 자리가 온다 — 문단 끝으로 맞춘다.
        let length = self.native_text_paragraph(&position)?.text.chars().count() as u32;
        position.scalar_offset = legacy.char_offset.min(length);
"""


def patch_interaction(path: pathlib.Path) -> list[str]:
    """글자처럼 놓인 개체가 든 문단과 글상자 안에도 캐럿을 둔다(멱등)."""
    text = path.read_text(encoding="utf-8")
    if "[HWP4tvOS 확장]" in text:
        return ["native_interaction.rs: 개체 문단·글상자 캐럿 이미 열림"]
    box = "        if legacy.is_text_box || legacy.inner_control_idx.is_some() {"
    for old in (INLINE_OLD, BOX_PATH_OLD, box, FLOW_OLD, DECODE_OLD):
        if text.count(old) != 1:
            raise PatchError("native_interaction.rs 의 자리 검사 모양이 바뀌었습니다.")
    text = text.replace(INLINE_OLD, INLINE_NEW, 1).replace(BOX_PATH_OLD, BOX_PATH_NEW, 1)
    text = text.replace(box, "        if legacy.inner_control_idx.is_some() {", 1)
    text = text.replace(DECODE_OLD, DECODE_NEW, 1)
    # 캐럿·세로 이동 네 곳만 바꾼다(고름 상자는 글자 자리를 쓴다).
    if text.count("                position.scalar_offset as usize,\n") != 4:
        raise PatchError("native_interaction.rs 의 캐럿 계산 모양이 바뀌었습니다.")
    text = text.replace("                position.scalar_offset as usize,\n", "                self.hwp4tvos_flow_offset(position),\n")
    text = text.replace(FLOW_OLD, FLOW_NEW, 1)
    # is_text_box 는 이제 읽지 않는다 — 응답 모양 확인용으로만 남긴다.
    text = text.replace("    #[serde(default)]\n    is_text_box: bool,", "    #[serde(default)]\n    #[allow(dead_code)]\n    is_text_box: bool,", 1)
    path.write_text(text, encoding="utf-8")
    return ["native_interaction.rs: 개체 문단·글상자 캐럿 허용"]


def patch_core_numbering(path: pathlib.Path) -> list[str]:
    """DocumentCore 에 번호 형식 만들기 창구를 더한다(멱등). document 가 pub(crate) 라 바인딩에서 못 닿는다."""
    text = path.read_text(encoding="utf-8")
    if "fn hwp4tvos_ensure_numbering_native" in text:
        return ["bullet_create.rs: 번호 형식 창구 이미 있음"]
    anchor = "impl DocumentCore {\n"
    if text.count(anchor) != 1:
        raise PatchError("bullet_create.rs 에서 `impl DocumentCore {` 를 정확히 한 번 찾지 못했습니다.")
    for needed in ("info.bullets.push(", "raw_stream_dirty = true"):
        if needed not in text:
            raise PatchError(f"bullet_create.rs 전제가 바뀌었습니다: `{needed}` 가 없습니다.")
    text = text.replace(anchor, anchor + CORE_NUMBERING_HOOK, 1)
    path.write_text(text, encoding="utf-8")
    return ["bullet_create.rs: 번호 형식 만들기 창구 추가"]


BODY_SPAN_OLD = """            if paragraph.controls.iter().any(|control| {
                // Blank documents carry these section/column definitions; core
                // text editing preserves them. Other controls (including fields,
                // bookmarks, headers and unknown controls) are not plain text.
                !matches!(control, Control::SectionDef(_) | Control::ColumnDef(_))
            }) {
"""

BODY_SPAN_NEW = """            // [HWP4tvOS 확장] 상류는 조판 부호(쪽 번호·머리말·책갈피·누름틀·떠 있는 표·그림)가 하나라도 든
            // 문단의 글 편집을 모두 거부했다. 코어의 글 넣기·지우기·나누기·합치기는 부호 자리를 지키고 지울 수
            // 없는 경계는 스스로 거절하며, 편집마다 스냅숏으로 되돌린다. 그래서 처음·끝 문단은 허용하고,
            // 통째로 사라지는 가운데 문단에 문서 구조 부호가 있을 때만 거부한다.
            let index = hwp4tvos_index;
            hwp4tvos_index += 1;
            if index != 0 && index != (end.paragraph - start.paragraph) as usize
                && paragraph.controls.iter().any(|control| {
                matches!(control, Control::SectionDef(_) | Control::ColumnDef(_) | Control::Header(_)
                    | Control::Footer(_) | Control::PageNumberPos(_) | Control::NewNumber(_))
            }) {
"""


PARK_OLD = """        if let Err(error) = Self::validate_selection(&session.core, &selection) {
            return Err(Box::new((session, error)));
        }
"""

PARK_NEW = """        // [HWP4tvOS 확장] 본문이 표만으로 된 서식은 글 문단이 없어 편집을 시작할 수 없었다. 문단 맨 앞 캐럿이면
        // 개체가 든 문단이라도 시작만 허용한다(parked). 본문 편집은 매번 선택을 다시 검사하므로 거기서 거부된다.
        let parked = selection.anchor == selection.focus
            && selection.anchor.cell_path.is_empty()
            && selection.anchor.scalar_offset == 0
            && session.core.validate_native_text_position(&selection.anchor).is_ok();
        if let Err(error) = Self::validate_selection(&session.core, &selection) {
            if !parked {
                return Err(Box::new((session, error)));
            }
        }
"""


def patch_begin_parked(path: pathlib.Path) -> list[str]:
    """표만 있는 문서에서도 편집을 시작하게 한다(멱등)."""
    text = path.read_text(encoding="utf-8")
    if "let parked = selection.anchor" in text:
        return ["editor.rs: 표만 있는 문서 편집 시작 이미 열림"]
    if text.count(PARK_OLD) != 1:
        raise PatchError("editor.rs 의 try_with_history_capacity 모양이 바뀌었습니다.")
    path.write_text(text.replace(PARK_OLD, PARK_NEW, 1), encoding="utf-8")
    return ["editor.rs: 표만 있는 문서 편집 시작 허용"]


def patch_body_span(path: pathlib.Path) -> list[str]:
    """조판 부호가 든 문단의 글 편집을 연다(멱등)."""
    text = path.read_text(encoding="utf-8")
    if "hwp4tvos_index" in text:
        return ["editor.rs: 조판 부호 문단 편집 이미 열림"]
    head = "        let (start, end) = Self::ordered(selection);\n        for paragraph in &core.document().sections[start.section as usize].paragraphs\n"
    if text.count(BODY_SPAN_OLD) != 1 or text.count(head) != 1:
        raise PatchError("editor.rs 의 check_body_text_span 모양이 바뀌었습니다.")
    text = text.replace(head, head.replace("        for ", "        let mut hwp4tvos_index = 0usize;\n        for ", 1), 1)
    text = text.replace(BODY_SPAN_OLD, BODY_SPAN_NEW, 1)
    path.write_text(text, encoding="utf-8")
    return ["editor.rs: 조판 부호 문단 편집 허용"]


def patch_editor_hook(path: pathlib.Path) -> list[str]:
    """NativeEditor 에 hwp4tvos_transaction 공개 창구를 더한다(멱등)."""
    text = path.read_text(encoding="utf-8")
    # 창구가 하나라도 빠졌으면(옛 패치가 남은 작업 트리) 멈춘다 — 조용히 건너뛰면 컴파일이 깨진다.
    present = [name for name in ("fn hwp4tvos_transaction", "fn hwp4tvos_core_transaction", "fn hwp4tvos_core_mut")
               if name in text]
    if len(present) == 3:
        return ["editor.rs: hwp4tvos 창구 셋 이미 있음"]
    if present:
        raise PatchError(f"editor.rs 에 옛 hwp4tvos 창구만 있습니다({present}) — 상류 원본으로 되돌린 뒤 다시 패치하십시오.")
    anchor = "impl NativeEditor {\n"
    if text.count(anchor) != 1:
        raise PatchError("editor.rs 에서 `impl NativeEditor {` 를 정확히 한 번 찾지 못했습니다.")
    for needed in ("pub(super) fn edit_transaction(", "use crate::DocumentCore;",
                   "NativeTextSelection", "fn rollback_and_discard(", "fn check_snapshot_slots(",
                   "fn check_mutation_capacity(", "fn require_no_composition(", "fn record(&mut self",
                   "struct HistoryEntry", "undo: VecDeque<HistoryEntry>"):
        if needed not in text:
            raise PatchError(f"editor.rs 전제가 바뀌었습니다: `{needed}` 가 없습니다.")
    text = text.replace(anchor, anchor + EDITOR_HOOK, 1)
    path.write_text(text, encoding="utf-8")
    return ["editor.rs: hwp4tvos_transaction 공개 창구 추가"]


def patch_session_edit_requests(path: pathlib.Path) -> list[str]:
    """Request 에 4단계 편집 요청 다섯 갈래와 디스패치 arm 을 더한다(멱등).

    JSON op: hwp4ApplyCharFormat · hwp4ApplyParaFormat · hwp4CharPropertiesAt · hwp4FindText · hwp4ReplaceAll
             · hwp4CellInfo · hwp4CellEdit · hwp4BodyCandidates.
    """
    text = path.read_text(encoding="utf-8")
    if "Hwp4ApplyCharFormat" in text:
        return ["session.rs: 4단계 편집 요청 이미 있음"]
    enum_anchor = "enum Request {\n"
    if enum_anchor not in text:
        raise PatchError("session.rs 에서 `enum Request {` 를 못 찾았습니다.")
    variants = (
        "    Hwp4ApplyCharFormat { props: String, expected_revision: u64 },\n"
        "    Hwp4ApplyParaFormat { props: String, expected_revision: u64 },\n"
        "    Hwp4CharPropertiesAt { position: NativeTextPosition },\n"
        "    Hwp4FindText { query: String, from: NativeTextPosition, forward: bool, case_sensitive: bool },\n"
        "    Hwp4ReplaceAll { query: String, text: String, case_sensitive: bool, expected_revision: u64 },\n"
        "    Hwp4CellInfo { position: NativeTextPosition },\n"
        "    Hwp4CellEdit { position: NativeTextPosition, kind: String, text: String, count: u32, merge: bool, expected_revision: u64 },\n"
        "    Hwp4BodyCandidates {},\n"
        "    Hwp4TableOp { position: NativeTextPosition, action: String, rows: u16, cols: u16, other: Option<NativeTextPosition>, expected_revision: u64 },\n"
        "    Hwp4CellRange { anchor: NativeTextPosition, focus: NativeTextPosition, action: String, props: String, expected_revision: u64 },\n"
        "    Hwp4ParaAdjust { anchor: NativeTextPosition, focus: NativeTextPosition, action: String, value: i32, props: String, expected_revision: u64 },\n"
        "    Hwp4FieldList {},\n"
        "    Hwp4FieldAt { position: NativeTextPosition },\n"
        "    Hwp4FieldSet { field_id: u32, value: String, expected_revision: u64 },\n"
        "    Hwp4FieldInsert { position: NativeTextPosition, guide: String, name: String, expected_revision: u64 },\n"
        "    Hwp4DocFonts {},\n"
        "    Hwp4PageBreak { position: NativeTextPosition, expected_revision: u64 },\n"
        "    Hwp4DocStats {},\n"
        "    Hwp4RangeText { anchor: NativeTextPosition, focus: NativeTextPosition },\n"
        "    Hwp4PlainText {},\n"
        "    Hwp4ParaPropertiesAt { position: NativeTextPosition },\n"
        "    Hwp4Navigate { position: NativeTextPosition, forward: bool },\n"
        "    Hwp4DocEdge { end: bool },\n"
        "    Hwp4PageStart { page: u32 },\n"
        "    Hwp4ParagraphText { position: NativeTextPosition },\n"
        "    Hwp4BodyInsert { position: NativeTextPosition, text: String, merge: bool, expected_revision: u64 },\n"
        "    Hwp4RangeObjects { anchor: NativeTextPosition, focus: NativeTextPosition, text_length: u32 },\n"
        "    Hwp4LineEdge { position: NativeTextPosition },\n"
        "    Hwp4Op { name: String, position: Option<NativeTextPosition>, end: Option<NativeTextPosition>, args: String, expected_revision: u64 },\n"
        "    Hwp4Query { name: String, position: Option<NativeTextPosition>, end: Option<NativeTextPosition>, args: String },\n"
        "    Hwp4View { paragraph_marks: bool, control_codes: bool, transparent_borders: bool },\n"
    )
    text = text.replace(enum_anchor, enum_anchor + variants, 1)

    arm_anchor = "                Request::SetSelection { selection, expected_revision } =>"
    if text.count(arm_anchor) != 1:
        raise PatchError("session.rs 에서 SetSelection 디스패치 arm 을 정확히 한 번 찾지 못했습니다.")
    arms = (
        "                Request::Hwp4ApplyCharFormat { props, expected_revision } => Ok(edit_result(crate::hwp4tvos_ext::apply_char_format(record.editor_mut()?, expected_revision, &props)?)),\n"
        "                Request::Hwp4ApplyParaFormat { props, expected_revision } => Ok(edit_result(crate::hwp4tvos_ext::apply_para_format(record.editor_mut()?, expected_revision, &props)?)),\n"
        "                Request::Hwp4CharPropertiesAt { position } => Ok(json!({\"ok\":true,\"props\":crate::hwp4tvos_ext::char_properties_at(session.document(), &position)?})),\n"
        "                Request::Hwp4FindText { query, from, forward, case_sensitive } => Ok(json!({\"ok\":true,\"result\":crate::hwp4tvos_ext::find_text(session.document(), &query, &from, forward, case_sensitive)?})),\n"
        "                Request::Hwp4ReplaceAll { query, text, case_sensitive, expected_revision } => {\n"
        "                    let (outcome, count) = crate::hwp4tvos_ext::replace_all(record.editor_mut()?, expected_revision, &query, &text, case_sensitive)?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"count\":count}))\n"
        "                }\n"
        "                Request::Hwp4CellInfo { position } => Ok(json!({\"ok\":true,\"info\":crate::hwp4tvos_ext::cell_info(session.document(), &position)?})),\n"
        "                Request::Hwp4CellEdit { position, kind, text, count, merge, expected_revision } => {\n"
        "                    let (outcome, after) = crate::hwp4tvos_ext::cell_edit(record.editor_mut()?, expected_revision, &position, &kind, &text, count, merge)?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"position\":after}))\n"
        "                }\n"
        "                Request::Hwp4BodyCandidates {} => Ok(json!({\"ok\":true,\"candidates\":crate::hwp4tvos_ext::body_candidates(session.document())})),\n"
        "                Request::Hwp4TableOp { position, action, rows, cols, other, expected_revision } => {\n"
        "                    let (outcome, caret) = crate::hwp4tvos_ext::table_op(record.editor_mut()?, expected_revision, &position, &action, rows, cols, other.as_ref())?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"position\":caret}))\n"
        "                }\n"
        "                Request::Hwp4CellRange { anchor, focus, action, props, expected_revision } => {\n"
        "                    let (outcome, caret, text) = crate::hwp4tvos_ext::cell_range(record.editor_mut()?, expected_revision, &anchor, &focus, &action, &props)?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"position\":caret,\"text\":text}))\n"
        "                }\n"
        "                Request::Hwp4ParaAdjust { anchor, focus, action, value, props, expected_revision } => Ok(edit_result(crate::hwp4tvos_ext::para_adjust(record.editor_mut()?, expected_revision, &anchor, &focus, &action, value, &props)?)),\n"
        "                Request::Hwp4FieldList {} => Ok(json!({\"ok\":true,\"fields\":crate::hwp4tvos_ext::field_list(session.document())?})),\n"
        "                Request::Hwp4FieldAt { position } => Ok(json!({\"ok\":true,\"field\":crate::hwp4tvos_ext::field_at(session.document(), &position)?})),\n"
        "                Request::Hwp4FieldSet { field_id, value, expected_revision } => Ok(edit_result(crate::hwp4tvos_ext::field_set(record.editor_mut()?, expected_revision, field_id, &value)?)),\n"
        "                Request::Hwp4FieldInsert { position, guide, name, expected_revision } => Ok(edit_result(crate::hwp4tvos_ext::field_insert(record.editor_mut()?, expected_revision, &position, &guide, &name)?)),\n"
        "                Request::Hwp4DocFonts {} => Ok(json!({\"ok\":true,\"fonts\":crate::hwp4tvos_ext::doc_fonts(session.document())})),\n"
        "                Request::Hwp4PageBreak { position, expected_revision } => {\n"
        "                    let (outcome, caret) = crate::hwp4tvos_ext::page_break(record.editor_mut()?, expected_revision, &position)?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"position\":caret}))\n"
        "                }\n"
        "                Request::Hwp4DocStats {} => Ok(json!({\"ok\":true,\"stats\":crate::hwp4tvos_ext::doc_stats(session.document())})),\n"
        "                Request::Hwp4RangeText { anchor, focus } => Ok(json!({\"ok\":true,\"text\":crate::hwp4tvos_ext::range_text(session.document(), &anchor, &focus)?})),\n"
        "                Request::Hwp4PlainText {} => Ok(json!({\"ok\":true,\"text\":crate::hwp4tvos_ext::plain_text(session.document())})),\n"
        "                Request::Hwp4ParaPropertiesAt { position } => Ok(json!({\"ok\":true,\"properties\":crate::hwp4tvos_ext::para_properties_at(session.document(), &position)?})),\n"
        "                Request::Hwp4Navigate { position, forward } => Ok(json!({\"ok\":true,\"place\":{\"position\":crate::hwp4tvos_ext::navigate(session.document(), &position, forward)}})),\n"
        "                Request::Hwp4DocEdge { end } => Ok(json!({\"ok\":true,\"place\":{\"position\":crate::hwp4tvos_ext::doc_edge(session.document(), end)}})),\n"
        "                Request::Hwp4PageStart { page } => Ok(json!({\"ok\":true,\"place\":{\"position\":crate::hwp4tvos_ext::page_start(session.document(), page)}})),\n"
        "                Request::Hwp4ParagraphText { position } => Ok(json!({\"ok\":true,\"info\":crate::hwp4tvos_ext::paragraph_text(session.document(), &position)?})),\n"
        "                Request::Hwp4RangeObjects { anchor, focus, text_length } => Ok(json!({\"ok\":true,\"objects\":crate::hwp4tvos_ext::range_objects(session.document(), &anchor, &focus, text_length)?})),\n"
        "                Request::Hwp4Op { name, position, end, args, expected_revision } => {\n"
        "                    let (outcome, result, caret) = crate::hwp4tvos_ext::op(record.editor_mut()?, expected_revision, &name, position.as_ref(), end.as_ref(), &args)?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"result\":result.to_string(),\"position\":caret}))\n"
        "                }\n"
        "                Request::Hwp4Query { name, position, end, args } => Ok(json!({\"ok\":true,\"result\":crate::hwp4tvos_ext::query(session.document(), &name, position.as_ref(), end.as_ref(), &args)?.to_string()})),\n"
        "                Request::Hwp4View { paragraph_marks, control_codes, transparent_borders } => {\n"
        "                    let core = match record { ManagedSession::View(s) => s.hwp4tvos_core_mut(), ManagedSession::Edit(e) => e.hwp4tvos_core_mut() };\n"
        "                    core.hwp4tvos_view(paragraph_marks, control_codes, transparent_borders);\n"
        "                    Ok(json!({\"ok\":true}))\n"
        "                }\n"
        "                Request::Hwp4LineEdge { position } => Ok(json!({\"ok\":true,\"line\":crate::hwp4tvos_ext::line_edge(session.document(), &position)?})),\n"
        "                Request::Hwp4BodyInsert { position, text, merge, expected_revision } => {\n"
        "                    let (outcome, caret) = crate::hwp4tvos_ext::body_insert(record.editor_mut()?, expected_revision, &position, &text, merge)?;\n"
        "                    Ok(json!({\"ok\":true,\"outcome\":outcome,\"position\":caret}))\n"
        "                }\n"
    )
    text = text.replace(arm_anchor, arms + arm_anchor, 1)
    path.write_text(text, encoding="utf-8")
    return ["session.rs: 4단계 편집 요청 5갈래 + arm 추가"]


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
        (root / "bindings/Native/Cargo.toml", patch_native_cargo_deps),
        (root / "bindings/Native/src/lib.rs", install_ext_module),
        (root / "bindings/Native/src/session.rs", patch_session_request),
        (root / "bindings/Native/src/session.rs", patch_session_edit_requests),
        (root / "src/native_host/editor.rs", patch_editor_hook),
        (root / "src/native_host/editor.rs", patch_body_span),
        (root / "src/native_host/editor.rs", patch_begin_parked),
        (root / "src/document_core/native_interaction.rs", patch_interaction),
        (root / "src/document_core/commands/bullet_create.rs", patch_core_numbering),
        (root / "src/document_core/mod.rs", install_core_ops),
        (root / "src/parser/mod.rs", open_object_numbers),
        (root / "src/renderer/style_resolver.rs", patch_fill_fade),
        (root / "src/document_core/commands/header_footer_ops.rs", open_header_paragraphs),
        (root / "src/native_host/editor.rs", patch_session_core),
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
