#!/usr/bin/env python3
"""상류 rhwp 에 애플TV 용 패치를 적용한다 — 멱등. 두 번 돌려도 같은 결과.

0단계에서 확인한 것: tvOS 빌드를 막는 것은 `ring`(C·어셈블리) 한 건뿐이고,
그것은 `ureq`→`rustls`→`ring` 경로로 들어온다. `ureq`·`wuff` 를 쓰는 곳은
`src/renderer/native_webfonts.rs` 한 파일(웹폰트 내려받기)뿐이고 애플TV에서는
쓰지 않는 기능이므로, 선택 feature(`webfonts`)로 돌려 기본 그래프에서 끊는다.
결과: 의존성 227 → 210, `ring`·`rustls`·`webpki` 소거.

고치는 곳(단계 8개, main() 의 steps 순서):
  1. `Cargo.toml` — ureq·wuff 를 선택 feature(`webfonts`)로 돌려 `ring` 을 끊는다.
  2. `src/renderer/mod.rs` — `native_webfonts` 에 그 feature 를 건다.
  3. `bindings/Native/Cargo.toml` — crate-type 을 **staticlib 하나로** 줄인다.
     상류는 `["cdylib","staticlib"]` 인데, tvOS 에서 쓰지도 않는 cdylib 을 링크하다 깨질 수 있다.
  4. `bindings/Native/Cargo.toml` — svg2pdf(= rhwp-svg2pdf, 상류와 같은 버전·경로) 의존성.
  5. `bindings/Native/src/hwp4tvos_ext.rs` 생성 + `lib.rs` 에 `mod hwp4tvos_ext;` — 쪽 PDF 렌더 확장.
  6. `bindings/Native/src/session.rs` — `Request::RenderPagePdf` 변종과 디스패치 arm.
  7. `rust-toolchain.toml` — nightly + rust-src. tvOS 는 Tier 3 이라 `-Z build-std` 가 필요하다.
  (5·6 은 "이미 있음"이면 건너뛴다 — 그래서 vendor-rhwp.sh 가 패치 전에 트리를 되돌린다.)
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
//!   DocumentCore::render_page_svg_with_fonts(page, FontEmbedMode::None, font_paths) → 자족 SVG
//!   svg2pdf::usvg::Tree::from_str(svg, options{fontdb=번들폰트캐시, font_resolver}) → usvg 트리
//!   svg2pdf::to_pdf(tree, ..)                                                     → PDF 바이트
//! Swift 는 이 PDF 를 CGPDFDocument 로 받아 그린다(설계 §5.4 v3.2).
//!
//! 글꼴: set_font_sources 는 native-skia 전용이라 tvOS 에서 죽으므로 쓰지 않는다.
//! 요청이 번들 폰트 파일 경로를 직접 싣고, 같은 경로 목록이면 전역 fontdb 캐시를 재사용한다
//! (쪽마다 글꼴 파일을 다시 읽지 않는다). 문서 글꼴명은 select_font 에서
//! NanumMyeongjo(명조·바탕 계열) 또는 Pretendard(그 밖)로 이어 준다 — usvg 기본 규칙은
//! 못 찾은 이름을 serif 로 돌리고, fontdb 기본 serif 는 번들에 없는 Times New Roman 이다.
//! (usvg 는 SVG 안 @font-face 를 읽지 않으므로 FontEmbedMode 는 None 으로 충분하다.)

use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard, OnceLock};
use std::time::Instant;

use rhwp_core::native_host::NativeHostError;
use rhwp_core::renderer::svg::FontEmbedMode;
use rhwp_core::DocumentCore;
use svg2pdf::usvg;
use svg2pdf::usvg::fontdb;

type FontDbCache = Option<(Vec<PathBuf>, Arc<fontdb::Database>)>;

static FONT_DB: OnceLock<Mutex<FontDbCache>> = OnceLock::new();

/// 명조 계열로 볼 글꼴명 조각(공백 제거·소문자로 비교).
const MYEONGJO_KEYWORDS: &[&str] = &[
    "명조",
    "바탕",
    "궁서",
    "신명",
    "휴먼명조",
    "신문명조",
    "batang",
    "myeongjo",
    "myungjo",
    "gungsuh",
    "serif",
    "times",
];

const FAMILY_MYEONGJO: &str = "NanumMyeongjo";
const FAMILY_MYEONGJO_KO: &str = "나눔명조";
const FAMILY_SANS: &str = "Pretendard";

/// 쪽 하나의 결과와 원인을 가를 측정값.
pub(crate) struct PdfPageOut {
    pub pdf: Vec<u8>,
    pub width_pt: f64,
    pub height_pt: f64,
    pub font_db_cached: bool,
    pub font_faces: usize,
    pub font_load_failed: usize,
    pub svg_bytes: usize,
    pub ms_font: u64,
    pub ms_svg: u64,
    pub ms_pdf: u64,
}

fn lock_font_db() -> MutexGuard<'static, FontDbCache> {
    let m = FONT_DB.get_or_init(|| Mutex::new(None));
    match m.lock() {
        Ok(g) => g,
        Err(poisoned) => poisoned.into_inner(),
    }
}

fn build_font_db(
    font_paths: &[PathBuf],
) -> Result<(Arc<fontdb::Database>, usize), NativeHostError> {
    let mut db = fontdb::Database::new();
    let mut failed = 0usize;
    for p in font_paths {
        if db.load_font_file(p).is_err() {
            failed += 1;
        }
    }
    if db.len() == 0 {
        return Err(NativeHostError::InvalidArgument(format!(
            "no font faces loaded (paths={}, failed={})",
            font_paths.len(),
            failed
        )));
    }
    db.set_serif_family(FAMILY_MYEONGJO);
    db.set_sans_serif_family(FAMILY_SANS);
    Ok((Arc::new(db), failed))
}

/// 반환: (db, 캐시 적중, 글꼴 면 수, 실패 파일 수)
fn get_or_build_font_db(
    font_paths: &[PathBuf],
) -> Result<(Arc<fontdb::Database>, bool, usize, usize), NativeHostError> {
    let mut guard = lock_font_db();
    if let Some((paths, db)) = guard.as_ref() {
        if paths.as_slice() == font_paths {
            return Ok((Arc::clone(db), true, db.len(), 0));
        }
    }
    let (db, failed) = build_font_db(font_paths)?;
    let faces = db.len();
    *guard = Some((font_paths.to_vec(), Arc::clone(&db)));
    Ok((db, false, faces, failed))
}

fn norm(s: &str) -> String {
    s.chars()
        .filter(|c| !c.is_whitespace())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

fn is_bundled(name: &str) -> bool {
    name == FAMILY_SANS || name == FAMILY_MYEONGJO || name == FAMILY_MYEONGJO_KO
}

fn classify_named(name: &str) -> &'static str {
    let n = norm(name);
    if MYEONGJO_KEYWORDS.iter().any(|kw| n.contains(&norm(kw))) {
        FAMILY_MYEONGJO
    } else {
        FAMILY_SANS
    }
}

fn classify(family: &usvg::FontFamily) -> &'static str {
    match family {
        usvg::FontFamily::Named(n) => classify_named(n),
        usvg::FontFamily::Serif => FAMILY_MYEONGJO,
        usvg::FontFamily::SansSerif
        | usvg::FontFamily::Cursive
        | usvg::FontFamily::Fantasy
        | usvg::FontFamily::Monospace => FAMILY_SANS,
    }
}

fn to_style(s: usvg::FontStyle) -> fontdb::Style {
    match s {
        usvg::FontStyle::Normal => fontdb::Style::Normal,
        usvg::FontStyle::Italic => fontdb::Style::Italic,
        usvg::FontStyle::Oblique => fontdb::Style::Oblique,
    }
}

fn to_stretch(s: usvg::FontStretch) -> fontdb::Stretch {
    match s {
        usvg::FontStretch::UltraCondensed => fontdb::Stretch::UltraCondensed,
        usvg::FontStretch::ExtraCondensed => fontdb::Stretch::ExtraCondensed,
        usvg::FontStretch::Condensed => fontdb::Stretch::Condensed,
        usvg::FontStretch::SemiCondensed => fontdb::Stretch::SemiCondensed,
        usvg::FontStretch::Normal => fontdb::Stretch::Normal,
        usvg::FontStretch::SemiExpanded => fontdb::Stretch::SemiExpanded,
        usvg::FontStretch::Expanded => fontdb::Stretch::Expanded,
        usvg::FontStretch::ExtraExpanded => fontdb::Stretch::ExtraExpanded,
        usvg::FontStretch::UltraExpanded => fontdb::Stretch::UltraExpanded,
    }
}

fn query(
    db: &fontdb::Database,
    family: &str,
    weight: fontdb::Weight,
    stretch: fontdb::Stretch,
    style: fontdb::Style,
) -> Option<fontdb::ID> {
    let families = [fontdb::Family::Name(family)];
    db.query(&fontdb::Query {
        families: &families,
        weight,
        stretch,
        style,
    })
}

/// usvg FontSelectionFn. 문서가 번들 글꼴 이름을 직접 쓰면 그대로, 아니면 첫 family 를 분류해
/// 번들 글꼴로 잇는다. 그 글꼴이 없으면 다른 번들 글꼴로 한 번 더 찾는다.
fn select_bundled_font(font: &usvg::Font, db: &mut Arc<fontdb::Database>) -> Option<fontdb::ID> {
    let weight = fontdb::Weight(font.weight());
    let style = to_style(font.style());
    let stretch = to_stretch(font.stretch());
    let db: &fontdb::Database = db;

    let mut target: Option<&'static str> = None;
    for fam in font.families() {
        if let usvg::FontFamily::Named(n) = fam {
            if is_bundled(n) {
                if let Some(id) = query(db, n, weight, stretch, style) {
                    return Some(id);
                }
            }
        }
        if target.is_none() {
            target = Some(classify(fam));
        }
    }
    let target = target.unwrap_or(FAMILY_MYEONGJO);
    if let Some(id) = query(db, target, weight, stretch, style) {
        return Some(id);
    }
    if target == FAMILY_MYEONGJO {
        if let Some(id) = query(db, FAMILY_MYEONGJO_KO, weight, stretch, style) {
            return Some(id);
        }
    }
    let other = if target == FAMILY_MYEONGJO {
        FAMILY_SANS
    } else {
        FAMILY_MYEONGJO
    };
    query(db, other, weight, stretch, style)
}

/// 쪽 하나를 PDF 바이트로 만든다.
///
/// `page` 는 0-based(코어 check_page 와 같은 규약). `scale` 은 지금 쓰지 않는다 —
/// PDF 는 벡터라 해상도 독립이고 확대는 Swift 의 CGPDF 그리기에서 한다.
pub(crate) fn render_page_pdf(
    core: &DocumentCore,
    page: u32,
    _scale: f64,
    font_paths: &[PathBuf],
) -> Result<PdfPageOut, NativeHostError> {
    // ① 글꼴 DB(같은 경로 목록이면 재사용)
    let t = Instant::now();
    let (db, font_db_cached, font_faces, font_load_failed) = get_or_build_font_db(font_paths)?;
    let ms_font = t.elapsed().as_millis() as u64;

    // ② 자족 SVG
    let t = Instant::now();
    let svg = core.render_page_svg_with_fonts(page, FontEmbedMode::None, font_paths)?;
    let svg_bytes = svg.len();
    let ms_svg = t.elapsed().as_millis() as u64;

    // ③ usvg 트리 → PDF
    let t = Instant::now();
    let mut options = usvg::Options::default();
    options.fontdb = db; // fontdb_mut() 는 공유 중인 DB 를 복제하므로 쓰지 않는다
    options.font_family = FAMILY_MYEONGJO.to_string(); // font-family 가 아예 없을 때
    options.font_resolver = usvg::FontResolver {
        select_font: Box::new(select_bundled_font),
        select_fallback: usvg::FontResolver::default_fallback_selector(),
    };
    let tree = usvg::Tree::from_str(&svg, &options)
        .map_err(|e| NativeHostError::InvalidArgument(format!("usvg parse: {}", e)))?;
    let size = tree.size();
    let width_pt = size.width() as f64;
    let height_pt = size.height() as f64;
    let pdf = svg2pdf::to_pdf(
        &tree,
        svg2pdf::ConversionOptions::default(),
        svg2pdf::PageOptions::default(),
    )
    .map_err(|e| NativeHostError::InvalidArgument(format!("svg2pdf: {}", e)))?;
    let ms_pdf = t.elapsed().as_millis() as u64;

    Ok(PdfPageOut {
        pdf,
        width_pt,
        height_pt,
        font_db_cached,
        font_faces,
        font_load_failed,
        svg_bytes,
        ms_font,
        ms_svg,
        ms_pdf,
    })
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
        '                    let out =\n'
        '                        crate::hwp4tvos_ext::render_page_pdf(session.document(), page, scale, &font_paths)?;\n'
        '                    let byte_length = out.pdf.len();\n'
        '                    let buffer = retain_buffer(&mut host, out.pdf)?;\n'
        '                    Ok(json!({"ok":true,"buffer":buffer,"byteLength":byte_length,"revision":revision,"fontGeneration":font_generation,"widthPt":out.width_pt,"heightPt":out.height_pt,"page":page,"scale":scale,"fontDbCached":out.font_db_cached,"fontFaces":out.font_faces,"fontLoadFailed":out.font_load_failed,"svgBytes":out.svg_bytes,"msFont":out.ms_font,"msSvg":out.ms_svg,"msPdf":out.ms_pdf}))\n'
        '                }\n'
    )
    text = text.replace(arm_anchor, arm + arm_anchor, 1)
    notes.append("session.rs: RenderPagePdf 디스패치 arm 추가")

    path.write_text(text, encoding="utf-8")
    return notes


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
