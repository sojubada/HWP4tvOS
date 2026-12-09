# rhwp 네이티브 세션 ABI — 실제 계약

작성: 2026-12-09 · 근거: 상류 `edwardkim/rhwp` **v0.9.1** (`981ce66b`) 소스를 읽어 적음
읽은 파일: `bindings/Native/src/session.rs` · `src/document_core/native_interaction.rs` ·
`src/native_host/{mod,editor,save,commands}.rs`

> **이 문서가 요청·응답의 유일한 출처입니다.** 설계서(4절)는 무엇을 왜 쓰는지 적고,
> 여기는 **글자 그대로의 모양**을 적습니다. 코드는 여기에 맞춰 씁니다.
> 추측해서 적은 줄은 없습니다 — 있으면 "확인 안 됨"이라고 표시합니다.

---

## 0. 반드시 먼저 알아야 하는 것 다섯

| # | 사실 | 어기면 |
|---|---|---|
| 1 | **세션은 스레드에 묶인다.** 호스트가 `thread_local! { static HOST }` 이고 `capabilities` 가 `"threadAffine":true` 를 알린다 | 다른 스레드에서 쓰면 `invalidArgument` + "unknown, closed, or **wrong-thread** handle". **직렬 DispatchQueue 로는 못 막는다** — 같은 스레드를 보장하지 않는다 |
| 2 | 요청 갈래 키는 **`op`** 이고 값은 **소문자로 시작하는 낱말붙임**(`hitTest`) | `type` 이나 `HitTest` 는 거부 |
| 3 | 요청·좌표 타입에 **`deny_unknown_fields`** | 모르는 필드가 하나라도 있으면 **요청 전체 거부**. 그래서 임의 필드를 싣는 "확장 요청" 통로를 둘 수 없다 |
| 4 | 응답은 `{"ok":true, <요청마다 다른 키>}` | `{"ok":true,"data":...}` 봉투가 **아니다** |
| 5 | 실패는 `{"ok":false,"code":"...","error":"<메시지 문자열>"}` | `error` 는 **문자열**이고 객체가 아니다 |

---

## 1. C 함수 8개

```c
char *rhwp_session_open(const uint8_t *data, size_t len,
                        const uint8_t *password, size_t pw_len);
char *rhwp_session_request(uint64_t handle, const uint8_t *request, size_t request_len);
char *rhwp_session_close(uint64_t handle);
char *rhwp_session_capabilities(void);
char *rhwp_session_buffer_copy(uint64_t buffer, uint8_t *dst, size_t cap);
char *rhwp_session_buffer_release(uint64_t buffer);
char *rhwp_native_host_request(const uint8_t *req, size_t req_len,
                               const uint8_t *data, size_t data_len);
char *rhwp_string_free(char *s);
```

- **심볼이 있는 크레이트는 `rhwp` 가 아니다.** `bindings/Native`(패키지 `rhwp-native-ffi`,
  lib 이름 `rhwp_native_ffi`)에 있다. `rhwp` 만 의존해서 `pub use rhwp::*` 로는
  **심볼이 하나도 안 나온다.**
- **그 크레이트를 직접 staticlib 으로 빌드한다. 껍데기 크레이트를 두면 안 된다.**
  함수들이 사는 `mod session` 이 **비공개**라 다른 크레이트에서 Rust 경로로 닿을 수 없고,
  `extern "C"` 로만 선언하면 rustc 가 그 크레이트를 **통째로 죽은 코드로 걷어낸다.**
  2026-12-08 CI 에서 실제로 그렇게 됐다 — 컴파일은 통과했고 아카이브는 **1.9MB,
  C ABI 심볼 0개**였다. 그래서 `cargo build --manifest-path vendor/rhwp/bindings/Native/Cargo.toml`
  로 직접 빌드하고 `-lrhwp_native_ffi` 로 링크한다. CI 가 `nm` 으로 8개를 검사한다.
- 돌려받은 `char*` 는 **모두** `rhwp_string_free` 로 푼다.
- `rhwp_session_capabilities` 는 호스트를 건드리지 않으므로 스레드와 무관하다(그래도 같은 스레드에서 부른다).

## 2. 오류 코드

`invalidArgument` · `limitExceeded` · `unsupported` · `featureDisabled` ·
**`staleRevision`** · `documentError` · **`panic`**

- `staleRevision` 이 **재시도 신호**다. 리비전을 다시 읽고 같은 요청을 다시 보낸다(설계 4.4절 1항).
- `panic` 은 **세션과 버퍼가 전부 무효**가 된 것이다. 다시 열어야 한다.

## 3. 좌표·선택

```jsonc
// NativeTextPosition — deny_unknown_fields
{ "section": 0, "paragraph": 3, "scalarOffset": 7, "cellPath": [] }
// NativeCellPathEntry
{ "control": 1, "cell": 4, "paragraph": 0 }
// NativeTextSelection
{ "anchor": <position>, "focus": <position> }
```

- 이름이 **`section`·`paragraph`·`scalarOffset`·`cellPath`** 다.
  `sectionIndex`·`paragraphIndex`·`charOffset` 이 아니다. 설계 v3 초판 5.3절의 예시가 틀렸다.
- `cellPath` 는 기본값이 없다 → **빈 배열이라도 반드시 싣는다.**
- 표·글상자 안의 지점은 `cellPath` 의 마지막 칸이 잎 문단을 가리킨다.

```jsonc
// NativeCaretRect — 너비가 없다. 캐럿 굵기는 화면이 정한다.
{ "page": 1, "x": 105.8, "y": 207.2, "height": 13.3,
  "cellBounds": { "x":0,"y":0,"width":0,"height":0 } | null,
  "cellOverflowed": false }
// NativeSelectionRect
{ "page": 1, "bounds": { "x":0,"y":0,"width":0,"height":0 } }
```

`caret` 이 `null` 인 것은 **"사각형 없음"이고 0 사각형이 아니다.** 0 으로 바꿔 읽으면 캐럿이 왼쪽 위에 붙는다.

## 4. 요청과 응답 — 전수

`expectedRevision` 이 붙은 것은 모두 변경 요청이고, 어긋나면 `staleRevision` 이다.

| `op` | 보내는 것 | 돌아오는 키 |
|---|---|---|
| `info` | — | `pageCount` · `revision` · `fontGeneration` · `canUndo` · `canRedo` · `compositionId` · `isDirty` (평평) |
| `hitTest` | `page` `x` `y` | **`hit`** = `{position, caret?}` |
| `caret` | `position` | **`caret`** = CaretRect |
| `selectionRects` | `selection` | **`rects`** = [SelectionRect] |
| `moveVertical` | `position` `direction`(`up`/`down`) `preferredX`(null 허용) | **`movement`** = `{position, caret?, preferredX}` |
| `beginEdit` | `selection` `expectedRevision` | **`outcome`** |
| `executeCommand` | `command`(아래 5절) `expectedRevision` | **`outcome`** + `preferredX` |
| `setSelection` | `selection` `expectedRevision` | `outcome` |
| `replaceSelection` | `text` `expectedRevision` | `outcome` |
| `pasteText` / `pasteHtml` | `text` / `html` + `expectedRevision` | `outcome` |
| `copySelection` | `expectedRevision` | `kind`=`"clipboard"` · `payload` · `outcome`(null) |
| `cutSelection` | `expectedRevision` | `kind` · `payload` · `outcome` |
| `beginComposition` | `expectedRevision` **(글자 없음)** | `outcome`(여기서 `compositionId` 를 받는다) |
| `updateComposition` | `compositionId` `text` `expectedRevision` | `outcome` |
| `commitComposition` / `cancelComposition` | `compositionId` `expectedRevision` | `outcome` |
| `focusLost` | `policy`(`commit`/`cancel`) `expectedRevision` | `outcome` |
| `imeContext` / `imeEditContext` | `expectedRevision` | `context` (모양 확인 안 됨) |
| `applyImeEdit` | `expectedRevision` `expected` `edit` | `outcome` (모양 확인 안 됨) |
| `undo` / `redo` / `clearHistory` | `expectedRevision` | `outcome` |
| `pageSize` | `page` | `page` · **`size`** = `{width, height}` |
| `render` | `page` `scale` | **애플TV 에서 `featureDisabled` — 9절** |
| `renderRegion` / `renderTiledRegion` | `page` `x` `y` `width` `height` `scale` | **애플TV 에서 `featureDisabled` — 9절** |
| **`renderPagePdf`**(fork 확장) | `page` | `buffer` · `byteLength` — 쪽 PDF 바이트. 9.4절 |
| `isFrameCurrent` | `revision` `fontGeneration` | `current`(bool) |
| `clearCaches` | — | (없음) |
| `setRasterCacheLimit` | `maxBytes` | **`native-skia` 전용 — 애플TV 에서는 `featureDisabled`** |
| `cacheStats` / `rasterCacheStats` | — | **〃** |
| `fontState` | — | `state` · `fontGeneration` |
| `setFonts` | `paths` `environment`(FontEnvironment 또는 null) | `changed` · `state` · `fontGeneration` |
| `prepareSave` | `format`(`hwp`/`hwpx`) | `buffer` · `byteLength` · `token` · `revision` · `report` · `caretSaved` · `caretPreservedFromSource` · `caretPolicy` |
| `acknowledgeSave` / `cancelSave` | `token`(숫자) | `isDirty` · `status` |
| `accessibility` | `request` `selection?` | `snapshot` (모양 확인 안 됨) |

`open` 의 응답은 `{"ok":true,"handle":N,"pageCount":N,"revision":0}` 이다 — `fontGeneration` 은 없다.

### 편집 결과 `outcome` (NativeEditOutcome)

```jsonc
{ "revision": 12, "selection": <selection>,
  "documentChanged": true, "historyChanged": true, "compositionId": 9 }
```

- **더티 영역이 없다.** 어디를 다시 그릴지 엔진이 알려 주지 않는다. 우리가 `selection` 과
  캐럿·선택 사각형 조회로 정한다. 설계 v3 초판 5.1절의 "응답이 더티 범위를 준다"는 사실이 아니었다.
- `canUndo`/`canRedo` 도 없다 — `info` 로 따로 읽는다.

## 5. `executeCommand` 의 명령 11종

`NativeEditCommand` 는 `tag = "command"` 로 **내부 태깅된 객체**다. 낱말 하나가 아니다.

```jsonc
{ "op": "executeCommand",
  "command": { "command": "moveUp", "extendSelection": false, "preferredX": null },
  "expectedRevision": 12 }
```

| 명령 | 필드 |
|---|---|
| `moveLeft` `moveRight` `home` `end` | `extendSelection`(기본값 있음) |
| `moveUp` `moveDown` | `extendSelection`(기본값 있음) · **`preferredX`(기본값 없음 → 반드시 싣는다)** |
| `deleteBackward` `deleteForward` `splitParagraph` `joinPreviousParagraph` `selectAll` | 없음 |

**이것이 세션 ABI 로 열려 있는 편집의 전부다.** 서식·표·개체·쪽 300여 개는
`document_core`·`wasm_api` 에만 있고, 4단계에 우리가 요청으로 잇는다(설계 3.0·4.3.1절).

## 6. 렌더 프레임 — PNG 가 아니다

```jsonc
{ "ok": true, "buffer": 7, "width": 1240, "height": 1754, "stride": 4960,
  "byteLength": 8699840, "revision": 12, "fontGeneration": 1,
  "originX": 0.0, "originY": 0.0,
  "pixelFormat": "rgba8Premultiplied", "colorSpace": "srgb" }
```

- **RGBA8 프리멀티플라이드 생픽셀**이다. 위에서 아래로 저장한다.
- 줄 간격은 `width * 4` 가 아니라 **`stride`** 다. `CGImage` 의 `bytesPerRow` 에 `stride` 를 넣는다.
  `width*4` 를 넣으면 그림이 기울어진다.
- 픽셀은 **버퍼 핸들**로 온다. `rhwp_session_buffer_copy` → `rhwp_session_buffer_release`.
  한 번 풀면 다시 못 가져온다.
- **그래서 SVG → PDF → `CGPDFDocument` 경로가 세션 ABI 에는 필요 없다**(설계 5.4절 보정).

## 7. 저장 2단계

```
prepareSave{format}  →  {buffer, byteLength, token, revision, report, caret*}
  ↓ 우리가 buffer 를 가져와 임시 파일에 쓰고 검증한다
acknowledgeSave{token}   통과 → 엔진이 "저장됨"으로 표시
cancelSave{token}        실패 → 엔진이 더티 상태를 유지한다
```

- `token` 은 `#[serde(transparent)]` 인 u64 다. **숫자 그대로** 보낸다.
- `prepareSave` 가 실패하면 버퍼를 붙잡지 않는다(상류가 실패 경로에서 `cancel_save` 를 부른다).
- `report` 는 `ContentLossReport` 의 JSON 이다. 설계 7.4절 1겹에 해당한다.

## 7.1 `beginEdit` 는 **필수**다 (2026-12-09 확인)

세션은 `ManagedSession::View` 로 열린다(`session.rs:854`). 편집 요청은 모두 `editor_mut()` 를
거치고, View 상태에서는 **`invalidArgument` + "beginEdit is required"** 로 거부된다.

```
open  →  (View)  →  beginEdit{selection, expectedRevision}  →  (Edit)  →  편집 요청들
```

- 그러므로 **첫 편집 전에 `beginEdit` 를 한 번 보내야** 한다. 선택 위치를 같이 준다.
- 읽기·렌더·조회(`hitTest`·`caret`·`render`·`pageSize`·`info`)는 View 에서도 된다.
  **2단계 뷰어는 `beginEdit` 가 필요 없다.**
- `beginEdit` 응답은 `outcome` 이다.

## 8. 아직 확인하지 않은 것

정직하게 적어 둡니다. 쓰기 전에 소스를 읽습니다.

| 모르는 것 | 언제 확인 |
|---|---|
| `imeContext`·`imeEditContext`·`applyImeEdit` 의 `context`·`edit` 모양 | 3단계 한글 조합 |
| `accessibility` 의 `snapshot` 모양 | 7단계 |
| `fontState` 의 `state` 모양, `FontEnvironment` 구조 | 3단계 글꼴 |
| `prepareSave` 의 `caretPolicy` 값 | 4단계 저장 |

| `native_host_request`(워커 4개) 가 tvOS 에서 쓸모 있는지 | 미정. 2~7단계 계획에 없다 |

---

## 9. 2026-12-09 — **렌더 경로가 막혀 있었습니다** (가장 큰 정정)

세션 ABI 로 쪽을 그린다는 2단계 설계의 전제가 **사실이 아닙니다.** 상류 `981ce66b`(v0.9.1)
소스를 읽어 확인했습니다.

### 9.1 사실

`src/native_host/mod.rs` 의 세 함수가 모두 `native-skia` 조건부입니다.

```rust
pub fn render_page(&self, page: u32, scale: f64) -> Result<NativeFrame, NativeHostError> {
    self.check_page(page)?; Self::check_scale(scale)?;
    #[cfg(feature = "native-skia")]       { /* ... 래스터 ... */ }
    #[cfg(not(feature = "native-skia"))]  Err(NativeHostError::FeatureDisabled)   // ← 우리 빌드
}
```

`render_region`·`render_tiled_region` 도 같습니다(각각 mod.rs 303·324행).

그리고 `native-skia` 는 **기본 feature 가 아닙니다.**

```toml
# 루트 Cargo.toml
default = ["console_error_panic_hook", "pdf-import", "pdf-jbig2", "pdf-jpeg2000", "pdf-icc", "wasm-api"]
native-skia = ["dep:skia-safe", "dep:icy_sixel"]        # ← default 에 없다
```

`bindings/Native/Cargo.toml` 도 `default = []` 이고 `rhwp_core` 를 기본 feature 로 가져옵니다.
즉 **우리 tvOS 빌드에서 `render`·`renderRegion`·`renderTiledRegion` 은 전부
`{"ok":false,"code":"featureDisabled"}` 입니다.** 2·3절 표의 그 세 줄은 애플TV 에서 쓸 수 없습니다.

skia 를 켜는 길은 없습니다 — Skia 는 C++ 이고 tvOS 슬라이스가 없습니다(스킬 5절 "Skia에 묶인
라이브러리"는 이미 막다른 길로 적혀 있습니다).

### 9.2 C ABI 에도 대체 경로가 없습니다

`bindings/Native/src/lib.rs` 가 내보내는 것은 export/read 계열과 세션·presentation 계열입니다.
그중 PDF 를 만드는 `rhwp_export_pdf_direct` 는 **주석이 직접 못박고 있습니다**:

> The symbol is available in every build. With valid arguments but without `native-skia`, it
> returns `{"ok":false,"code":"featureDisabled",...}`. Native rendering uses the print profile
> and **never selects the SVG backend.**

그래서 "C 심볼이 있으니 되겠지"가 통하지 않습니다. 심볼은 있고 기능이 없습니다.

### 9.3 그러면 skia 없이 되는 것은 무엇인가

**조판·텍스트 모델·편집·적중 판정·저장은 전부 됩니다.** 막힌 것은 **래스터화 하나**입니다.

| 되는 것 | 근거 |
|---|---|
| `open`·`info`·`pageSize` | 조건부 없음 |
| `caretRect`·`hitTest`·`selectionRects`·`moveVertical` | 조건부 없음 |
| 편집 명령 11개·undo/redo·IME | 조건부 없음 |
| `prepareSave`·`acknowledgeSave` | 조건부 없음 |
| `fontState`·`setFonts` | 조건부 없음 |
| **`render`·`renderRegion`·`renderTiledRegion`** | **`featureDisabled`** |
| `cacheStats`·`rasterCacheStats`·`setRasterCacheLimit` | `featureDisabled`(이미 알고 있었음) |

그리고 **라이브러리 쪽에는 skia 없는 렌더러가 있습니다.**

```
// src/document_core/queries/rendering.rs:1795 — impl DocumentCore
pub fn render_page_svg_native(&self, page_num: u32) -> Result<String, HwpError>
```

`src/renderer/svg.rs` 에 `native-skia` 조건부가 **0개**입니다. PDF 변환도 있습니다 —
`src/renderer/pdf.rs` 의 `svg_to_pdf` / `svgs_to_pdf` 는 `#[cfg(not(target_arch = "wasm32"))]`
하나만 걸려 있어 `aarch64-apple-tvos` 에서 살아 있습니다(`pdf-import` 는 기본 feature 라
`tiny-skia` 가 함께 들어옵니다 — 이름만 비슷하고 Skia C++ 와 무관한 순수 Rust 입니다).

이것이 **Argo 에서 이미 증명된 경로**입니다: 문서 → 쪽별 SVG → PDF → `CGPDFDocument`.

### 9.4 그래서 fork 확장이 필요합니다 (설계 4.3.1절이 예상한 그대로)

세션이 쥔 `DocumentCore` 는 호스트 안에 있고(`thread_local! HOST`), 밖에서 꺼낼 수 없습니다.
다만 접근자가 공개입니다.

```rust
// src/native_host/mod.rs:201
pub fn document(&self) -> &DocumentCore { &self.core }
```

따라서 벤더링한 `bindings/Native/src/session.rs` 에 요청 하나를 더합니다.

```rust
// Request enum 에 한 줄
RenderPagePdf { page: u32 },

// dispatch 에 세 줄 — SVG 를 거쳐 PDF 바이트로 돌려준다
Request::RenderPagePdf { page } => {
    let svg = session.document().render_page_svg_native(page)?;
    let pdf = rhwp_core::renderer::pdf::svg_to_pdf(&svg).map_err(/* documentError */)?;
    buffer_result(&mut host, pdf)      // 기존 buffer 전달 방식을 그대로 쓴다
}
```

- **왜 PDF 이고 SVG 가 아닌가** — tvOS 에는 `CGPDFDocument` 가 있고 Argo 가 이미 그것으로
  글꼴·벡터를 제대로 그렸습니다. SVG 문자열을 받아 우리가 그리려면 문서급 SVG 파서를 새로
  써야 합니다(아이콘용 `SvgIconLoader` 는 `path`·`circle`·`rect` 만 다룹니다 — 문서에는 못 씁니다).
- 전달은 `rhwp_session_buffer_copy` 를 그대로 씁니다. 새 전달 방식을 만들지 않습니다.
- 격리는 유지합니다 — 확장 본체는 `hwp4tvos_ext.rs` 에 두고 `session.rs` 에는 한 줄만 위임합니다.
  `rust/patch-rhwp.py` 가 그 패치를 멱등으로 적용하고, 앵커가 없으면 큰 소리로 실패합니다.

### 9.5 이미 쓴 코드에 미치는 영향

| 파일 | 어떻게 되나 |
|---|---|
| `RenderBufferDecoder.swift` | 쪽 렌더에는 **쓰이지 않습니다.** 엔진이 RGBA 를 주지 않습니다. 나중에 래스터가 열릴 때를 위해 남기되 파이프라인에서 떼어냅니다 |
| `PageRenderPipeline.swift` | **고쳐야 합니다** — `render` 요청 → `renderPagePdf` 요청 + `CGPDFDocument` 그리기 |
| `PageBitmapLRUCache.swift` | 그대로 씁니다. 캐시하는 것이 "엔진이 준 비트맵"에서 "우리가 PDF 에서 뜬 비트맵"으로 바뀔 뿐입니다 |
| `ForegroundBenchmarkHarness.swift` | 세 모드(`engineRender`·`engineRenderRegion`·우리 것)가 전제부터 틀렸습니다. **PDF 경로 기준으로 다시 정해야 합니다** |
| `RhwpFrame`·`RhwpRequest.render*` | 계약 타입은 남기되 "애플TV 에서 `featureDisabled`"를 주석에 박습니다 |
| 캐럿·선택·적중·편집·저장 전부 | **영향 없습니다.** 조건부가 걸려 있지 않습니다 |

### 9.6 왜 CI 가 이것을 잡지 못했나

CI 는 **컴파일과 심볼만** 봤습니다. `featureDisabled` 는 컴파일 오류가 아니라 실행 시
응답입니다. 그리고 2026-12-09 빌드에서 심볼 검사 자체가 틀린 이유로 실패했습니다 —
`nm | grep -q` 에서 `grep -q` 가 첫 일치에 끝내 `nm` 이 SIGPIPE(141)로 죽고 `pipefail` 이
그것을 집어 **심볼이 다 있는데 8개 전부 없다고** 보고했습니다. `nm` 을 파일로 받아 고쳤고,
확장 요청이 패치되었는지도 같은 단계에서 확인합니다.
