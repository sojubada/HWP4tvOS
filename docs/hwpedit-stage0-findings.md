# HWP4tvOS — 0단계 조사 결과

조사일: 2026-12-05 · 대상: `edwardkim/rhwp` v0.9.1 (MIT) · 비교: `ai-screams/HwpForge` v0.16
짝 문서: `hwpedit-tvos-design.md`(설계) · `hwpedit-tvos-plan.md`(계획) · `hwpedit-feature-matrix.md`(기능 원장)

## 0. 결론 먼저

| 관문 | 결과 |
|---|---|
| Paint IR에서 글자 위치를 꺼낼 수 있는가 | **예.** 그보다 좋다 — **히트테스트·캐럿·선택영역이 이미 C ABI로 노출**돼 있다 |
| 편집 커맨드·되돌리기 | **있다.** 리비전 기반 낙관적 동시성까지 |
| 더티 범위만 다시 그리기 | **있다.** `RenderRegion`·`RenderTiledRegion`·`IsFrameCurrent` |
| 셀 `LIST_HEADER` 스펙 외 2바이트 | **이미 처리한다.** 우리가 고칠 것 없음 |
| tvOS 최소 구성 컴파일 | **통과.** `--no-default-features` 1분 4초 |
| skia 유입 | **없다.** `native-skia`는 기본값이 아니다 |
| 막는 것 | **1건** — `ring`(C·어셈블리). **끊었다**: `ureq`·`wuff`를 선택 feature로 돌려 의존성 227→210, `ring` 소거, 컴파일 통과 |
| 편집 왕복(300건 실측) | **hwpx 불일치 0 · hwp5 불일치 0 · hwp3 15건 전멸** → HWP 3.0은 읽기 전용으로 못박는다 |

**설계를 크게 고쳐야 합니다.** 우리가 설계한 C ABI(`hwpedit_*` 30여 개)와 상자 바이너리 형식은 **쓰지 않습니다.** rhwp에 같은 목적의 세션 ABI가 이미 있습니다.

---

## 1. 가장 큰 발견 — 네이티브 편집기 세션 ABI가 이미 있다

`bindings/Native`(C ABI)와 `bindings/swift`(Swift 패키지)가 저장소에 들어 있습니다.

```c
char *rhwp_session_open(const uint8_t *data, size_t len, const uint8_t *password, size_t pw_len);
char *rhwp_session_request(uint64_t handle, const uint8_t *request, size_t request_len);
char *rhwp_session_close(uint64_t handle);
char *rhwp_session_capabilities(void);
char *rhwp_session_buffer_copy(uint64_t buffer, uint8_t *dst, size_t cap);
char *rhwp_session_buffer_release(uint64_t buffer);
char *rhwp_native_host_request(const uint8_t *req, size_t req_len, const uint8_t *data, size_t data_len);
char *rhwp_string_free(...);
```

`rhwp_session_request`가 받는 요청은 **JSON 한 창구**이고, 종류는 45가지입니다.

| 묶음 | 요청 |
|---|---|
| 편집 | `ExecuteCommand`, `BeginEdit`, `SetSelection`, `ReplaceSelection`, `PasteText`, `PasteHtml`, `CopySelection`, `CutSelection` |
| **한글 조합** | `BeginComposition`, `UpdateComposition`, `CommitComposition`, `CancelComposition`, `FocusLost`, `ImeContext`, `ImeEditContext`, `ApplyImeEdit` |
| **좌표↔문서** | `HitTest{page,x,y}`, `Caret{position}`, `SelectionRects{selection}`, `MoveVertical{position,direction,preferredX}` |
| 되돌리기 | `Undo`, `Redo`, `ClearHistory` (모두 `expectedRevision` 동반) |
| 렌더 | `Render{page,scale}`, **`RenderRegion`**, **`RenderTiledRegion`**, `PageSize`, `IsFrameCurrent{revision,fontGeneration}` |
| 캐시·메모리 | `ClearCaches`, `CacheStats`, `SetRasterCacheLimit`, `RasterCacheStats` |
| 글꼴 | `SetFonts{paths,environment}`, `FontState` |
| 저장 | **`PrepareSave`·`AcknowledgeSave`·`CancelSave`** (토큰 2단계) |
| 기타 | `Info`, `Accessibility` |

우리 설계의 **4절(C ABI)·5.1절(리비전·캐시)·5.3절(상자 바이너리)이 전부 이것으로 대체**됩니다.

### 1.1 실기기 아닌 컨테이너에서 실제로 동작을 확인했습니다

13.6MB짜리 hwpx(`2025 행정업무운영 편람(최종).hwpx`)에 조회 CLI로 히트테스트를 걸었습니다.

```
page=1 x=200 y=300  →  sectionIndex=0 paragraphIndex=3 charOffset=0
                        cursorRect pageIndex=1 x=105.8 y=207.2 height=13.3
```

마우스 좌표 → 문단·글자 오프셋 → 캐럿 사각형까지 한 번에 나옵니다. **세 겹 그리기의 전제가 성립합니다.**

---

## 2. 그러나 범위는 좁습니다 — 여기가 우리 일입니다

`ExecuteCommand`가 받는 `NativeEditCommand`는 **11종뿐**입니다.

```
DeleteBackward  DeleteForward  Home  End  MoveUp  MoveDown  MoveLeft  MoveRight
SelectAll  SplitParagraph  JoinPreviousParagraph
```

즉 **기본 캐럿 편집만** 세션 ABI로 열려 있습니다. 서식·표·개체·쪽은 Rust 쪽에 있지만 C ABI로 나와 있지 않습니다.

| 층 | 수 |
|---|---|
| Rust 편집 API (`document_core/**/*_native`) | **362개** |
| └ 글(text_editing) 39 · 표(table_ops) 30 · 서식(formatting) 30 · 개체(object_ops) 55 · 문단블록 33 · 머리말꼬리말 20 · 붙여넣기 23 · 각주 9 · 그 밖 | |
| `wasm_api`가 노출한 것(브라우저 앱이 쓰는 전 기능) | **623개** |
| 네이티브 세션 ABI로 노출된 편집 커맨드 | **11개** |

**결론**: 2~6단계의 실제 작업은 "새 기능을 만드는 것"이 아니라 **`wasm_api`가 이미 노출한 기능을 네이티브 세션 ABI에 올리는 것**입니다. 난이도가 크게 내려가고, 성격이 바뀝니다 — 엔진 개발이 아니라 **바인딩 확장**입니다.

---

## 3. 반드시 확인할 5가지 — 답

### 3-1. Paint IR에서 글자별 위치·advance (가장 중요)

`src/paint/paint_op.rs`의 `LayerGlyphRunPaint`:

| 항목 | 내용 |
|---|---|
| `source: TextSourceSpan` | 문서 텍스트로 되돌아가는 **utf8/utf16 범위** + 안정 키 |
| `positions: Vec<LayerPoint>` | **글리프별 위치** |
| `advances: Option<Vec<LayerVector>>` | **글리프별 진행 폭** |
| `clusters: Vec<GlyphCluster>` | 글자↔글리프 묶음 |
| `direction`·`bidi_level`·`writing_mode`·`orientation` | 방향·세로쓰기 |

`src/paint/layer_tree.rs`의 `TextSourceTable`은 쪽 전체의 텍스트 출처를 모아 주고, `TextSourceAnnotation`은 **누름틀 표식(FieldMarker)·문단 끝·줄바꿈 끝**을 표시합니다. 누름틀(IN-01) 처리에 그대로 쓸 수 있습니다.

→ **상자 바이너리(설계 5.3)를 우리가 만들 필요가 없습니다.** `HitTest`/`Caret`/`SelectionRects`로 충분하고, 더 필요하면 이 층에서 꺼냅니다.

### 3-2. 되돌리기

`src/native_host/editor.rs`에 `undo(expected_revision)`·`redo(expected_revision)`. 세션 ABI에 `Undo`·`Redo`·`ClearHistory`, 응답에 `canUndo`·`canRedo`·`revision`·`dirty`. **리비전 불일치면 거부**하는 낙관적 동시성이라, 우리 `EditKernel`이 큐를 관리하기 좋습니다.

### 3-3. 저장할 때 OLE·미지 레코드 통과

- `src/serializer/ole_container.rs`, `src/serializer/mini_cfb.rs` 존재.
- `src/serializer/body_text.rs`: "preserves an unmodified original; exporting never mutates the model".
- `src/serializer/control.rs`: 스펙에 없는 `unknown: u16`을 **원값 그대로 다시 씁니다**(주석에 hwplib 정합이라 적힘).

→ 구조는 갖춰져 있습니다. **다만 실측은 왕복 시험에서 해야 합니다**(아래 6절).

### 3-4. 셀 `LIST_HEADER` 스펙 외 2바이트 — **이미 처리합니다**

`src/parser/control.rs:353,371-378`

```
cell.list_header_width_ref = r.read_u16()...
// list_header_width_ref (bytes 6-7)에는 셀 확장 속성이 포함됨
// hwplib ListHeaderPropertyForCell 기준
// 현재 IR은 미해석 확장 bit를 분해하지 않고 원값으로 보존한다
```

Argo 때 우리가 손으로 고쳤던 함정입니다. **rhwp에서는 고칠 필요가 없습니다.**

### 3-5. 더티 범위만 다시 조판·렌더

`RenderRegion{page,x,y,width,height,scale}`·`RenderTiledRegion`·`IsFrameCurrent{revision,fontGeneration}`·`src/native_host/region_cache.rs`(한도·통계)·`SetRasterCacheLimit`.

→ 설계 3.1의 **전경 레이어를 우리가 직접 그릴 필요가 없을 수도 있습니다.** 키 입력마다 `RenderRegion` 왕복이 30ms 안에 되는지가 갈림길이고, **실기기 측정 전에는 두 길을 다 열어 둡니다**(진단 화면 스위치).

---

## 4. 툴체인·빌드 (0-2)

| 항목 | 결과 |
|---|---|
| rhwp `rust-toolchain.toml` | `1.93.1` stable, targets `[wasm32-unknown-unknown]` |
| 우리 쪽 | 벤더링하므로 **우리 작업공간의 toolchain 파일이 이긴다**. tvOS는 Tier 3이라 nightly + `-Z build-std` |
| `cargo tree --target aarch64-apple-tvos --no-default-features` | **해석 성공**, 의존성 227개 |
| `cargo check --no-default-features` | **통과 (1분 4초)** |
| 기본 feature | `console_error_panic_hook`, `pdf-import`, `pdf-jbig2`, `pdf-jpeg2000`, `pdf-icc`, `wasm-api` — **skia 없음** |
| `native-skia` | 선택 feature. **켜지 않는다** |
| `tiny-skia` | 순수 Rust(C 없음). `pdf-import`가 끌고 온다. 무해하지만 pdf-import도 끈다 |

### 4.1 막는 것 2건과 끊는 법

| 막는 것 | 경로 | 왜 문제인가 | 끊는 법 |
|---|---|---|---|
| **`ring`** | `rhwp` → `ureq` → `rustls` → `ring` | C + 어셈블리. **tvOS 타깃 지원이 불확실** | `ureq`·`wuff`를 선택 feature로 돌린다. 쓰는 곳은 **`src/renderer/native_webfonts.rs` 한 파일**(웹폰트 내려받기)뿐이고, tvOS에서는 **쓰지 않는 기능**이다 |
| ~~`wasm-bindgen`~~ | `rhwp` 직접 의존(284행) | **차단 요인이 아니다.** 순수 Rust라 네이티브 타깃에서도 빌드되고 링커가 죽은 코드를 걷어낸다. `src/lib.rs`가 무조건 `use` 하고 `wasm_api`를 비-CLI 코드 3곳이 참조하므로, 떼어내려면 상류 수술이 필요하다 — **하지 않는다**(상류를 패치하지 말라는 원칙) |

**실제로 고쳐서 확인했습니다.**

```toml
ureq = { version = "3.3.0", optional = true }
wuff = { version = "0.2.9", optional = true }
webfonts = ["dep:ureq", "dep:wuff"]      # [features]
```
`src/renderer/mod.rs`의 `pub mod native_webfonts;`에 `#[cfg(feature = "webfonts")]`, 호출 지점 한 곳(`src/cli/outputs/mod.rs`)의 `cfg`를 좁혔습니다.

| | 전 | 후 |
|---|---|---|
| 의존성 수 | 227 | **210** |
| `ring`·`rustls`·`webpki`·`ureq`·`wuff` | 있음 | **없음** |
| `cargo check --no-default-features` | 통과 | **통과(1분 35초)** |

→ 고친 것은 **Cargo.toml 세 줄과 `cfg` 두 개**입니다. 상류를 크게 건드리지 않습니다(성공 패턴 2항).

---

## 5. HwpForge 검토 (Rob 지시)

`ai-screams/HwpForge` — Rust, **MIT OR Apache-2.0**, 12개 크레이트, v0.16.

| 항목 | 내용 |
|---|---|
| HWPX | **읽기·쓰기 모두.** 무손실 왕복을 표방 |
| HWP5(.hwp) | **읽기 전용** |
| 편집 | `to-json` → 고치기 → `patch`로 원본에 되쓰기. 누름틀 채우기, 표 칸 편집, 문단 삽입·삭제 |
| 구조 지원 | 표·그림·글상자·머리말/꼬리말·각주·도형·수식·차트·상호참조. 양식 컨트롤·변경추적·OLE는 로드맵 |
| **조판 엔진** | **없다.** PDF 내보내기는 **문서에 저장된 레이아웃 캐시를 재생**하는 방식이고, 자기가 만든 문서는 캐시가 없어 **내보내기가 실패**한다 |
| 그 밖 | MCP 서버(19개 도구), Python 패키지, Markdown 변환 |

### 적용할 것 / 쓰지 않을 것

| 판단 | 이유 |
|---|---|
| **엔진으로 쓰지 않는다** | 조판 엔진이 없으면 **쪽 나눔·캐럿·히트테스트가 불가능**합니다. 편집기의 뼈대가 서지 않습니다. rhwp를 유지합니다 |
| **교차 검증기로 쓴다** | 우리가 저장한 hwpx를 **제3의 독립 구현으로 열어** 봅니다. 설계 7.4의 라운드트립 검증에 한 겹을 더합니다. 한 엔진이 자기가 쓴 걸 자기가 읽는 것만으로는 약합니다 |
| **설계 확인으로 쓴다** | HwpForge의 `patch`(구역 JSON을 원본에 되쓰기)는 우리 **mode 0(바이트 보존 구역 패치)과 같은 발상**입니다. 우리 설계가 외톨이 선택이 아니라는 확인이 됩니다 |
| **경고 하나를 설계에 반영한다** | "레이아웃 캐시가 없으면 못 연다"는 HwpForge의 한계는 **우리에게도 영향이 있습니다.** 우리는 고친 문단의 `<hp:linesegarray>`를 지웁니다(한글이 다시 계산하게). 그러면 **캐시 재생 방식 도구에서는 그 쪽이 비어 보일 수 있습니다.** → 저장 검증은 **한글 또는 rhwp 조판으로** 해야 하고, 캐시 재생 도구를 정답으로 삼으면 안 됩니다. 교차 검증에서 "HwpForge가 못 읽음"은 **우리 파일의 결함이 아닐 수 있다**는 뜻이므로 이 사실을 판정표에 적어 둡니다 |
| MCP·Python·Markdown 경로 | tvOS와 무관. 쓰지 않습니다 |

---

## 6. 왕복 시험 결과 (0-3) — **실측**

`rhwp`를 path 의존으로 쓰는 하네스를 만들어 돌렸습니다(저장소 `tools/roundtrip-harness/`).
파일마다 **열기 → 숫자 세기 → 글자 1개 넣기 → 저장 → 다시 열기 → 숫자 대조**, hwpx는 **무편집 보존**도 함께.

- 표본 **300건**(샘플 폴더 사전순 앞에서), release 빌드, x86-64 컨테이너.
- 형식 판정은 파일 이름이 아니라 **머리글**로 했습니다(`HWP Document File V3.00` 여부).

| 형식 | 건수 | 왕복 통과 | **불일치** | 열기 실패 |
|---|---|---|---|---|
| **HWPX** | 96 | 95 (99.0%) | **0건** | 1 (암호 문서) |
| **HWP 5.0** | 185 | 184 (99.5%) | **0건** | 1 (암호 문서) |
| **HWP 3.0** | 19 | 3 (15.8%) | **15건** | 1 (암호 문서) |

추가로 **무편집 보존(`roundtrip_ir_diff`) 94/95 = 98.9%**.

### 6.1 읽어야 할 것

1. **hwpx·hwp5는 왕복 불일치가 0건입니다.** 우리가 고를 두 형식이 바로 이 둘입니다. 설계의 저장 3경로가 설 자리가 확인됐습니다.
2. **한글 3.0 문서는 저장하면 글자가 사라집니다.** 15건 전부에서 글자 수가 줄었고, 심한 것은 `hwp3-curve.hwp` **176자 → 94자**(46% 손실), `hwp3-sample16.hwp` 30,353 → 30,236자입니다.
   → **HWP 3.0은 읽기 전용으로 못박습니다.** 저장·덮어쓰기를 막고, 고치려면 **hwpx로 변환 저장(mode 2)** 만 허용합니다. 기능 원장에도 반영합니다.
   (이름이 `hwp3-`로 시작하지 않는 `SO-SUEOP.hwp`도 머리글이 V3.00이었습니다. **확장자로 판정하면 안 되고 머리글을 읽어야 합니다.**)
3. **열기 실패 3건은 전부 암호 문서**입니다. 엔진 결함이 아니라 하네스가 암호를 주지 않은 것이고, `load_bytes`는 암호 인자를 받습니다(FL-05).
4. 편집을 걸 문단을 못 찾은 것이 87건 있었습니다. **하네스의 한계**입니다 — 본문 최상위 문단이 비어 있고 글이 표·글상자 안에만 있는 문서입니다. 엔진 문제가 아니며, 다음 판에서 표·글상자 안까지 찾아 들어가게 고칩니다.

### 6.2 속도 (release, x86-64 컨테이너)

| 항목 | 중앙값 | 평균 | 최대 |
|---|---|---|---|
| 열기 + 조판 | **13ms** | 471ms | 5,143ms (13.0MB 문서) |
| 저장(직렬화) | **6ms** | 21ms | 345ms |

- 파일 크기 중앙값 77KB.
- debug 빌드에서는 같은 13MB 문서가 10.1~10.7초였습니다 — **release가 약 2배**이고, 작은 문서는 455ms → 13ms로 **30배 이상** 빨라졌습니다.
- A15는 이 컨테이너보다 느리므로 1.5~2.5배를 잡으면, 설계 11.1의 **"20쪽 3초"는 여유가 있고 "200쪽 8초"는 빠듯합니다.** 실기기에서 다시 잽니다.

### 6.3 아직 안 한 것

- **전수 시험**(hwp 914 + hwpx 943)은 돌리지 않았습니다. 300건 표본입니다.
- 편집을 **서식·표·개체로 넓힌 왕복**은 아직입니다. 지금은 글자 1개 삽입만 봤습니다.
- **HwpForge 교차 검증**은 붙이지 않았습니다.

---

## 7. 설계·계획에 반영할 것

| # | 문서 | 고칠 것 |
|---|---|---|
| 1 | 설계 4절 | `hwpedit_*` C ABI 30여 개 → **폐기.** rhwp 세션 ABI를 쓰고, 모자란 커맨드만 네이티브 쪽에 추가 |
| 2 | 설계 5.3절 | 상자 바이너리 형식 → **폐기.** `HitTest`/`Caret`/`SelectionRects`/`MoveVertical` |
| 3 | 설계 5.1절 | 우리 리비전·캐시 설계 → rhwp의 `revision`·`fontGeneration`·`IsFrameCurrent`로 대체 |
| 4 | 설계 3.1절 | 전경 레이어를 **두 길로 연다** — 우리가 직접 그리기 / `RenderRegion` 왕복. 실기기 측정으로 고른다 |
| 5 | 설계 6.2절 | 셀 `LIST_HEADER` 2바이트는 **rhwp가 처리함**을 명시(우리가 고치지 않는다) |
| 6 | 설계 7절 | 라운드트립 검증에 **HwpForge 교차 검증**을 한 겹 추가 + 캐시 재생 도구의 한계를 판정표에 명시 |
| 7 | 설계 8.3절 | 한글 조합 — 자모 조합은 우리가, 문서 반영은 `Begin/Update/Commit/CancelComposition`으로 |
| 8 | 설계 11절 | 메모리 — `SetRasterCacheLimit`·`RasterCacheStats`가 있으므로 우리 LRU 대신 이것을 쓴다 |
| 9 | 계획 2~6단계 | 성격 변경 — "엔진 개발"이 아니라 **"wasm_api가 노출한 362개 중 원장에 해당하는 것을 네이티브 ABI에 올리기"** |
| 10 | 기능 원장 | 362개 `*_native`를 원장 412항목에 대조해 커버리지를 다시 센다. **지금의 98%는 아직 검증된 숫자가 아니다** |
| 11 | 설계 2절·7절, 원장 FL | **HWP 3.0은 읽기 전용.** 저장·덮어쓰기를 막고 hwpx 변환 저장만 허용. 형식 판정은 **확장자가 아니라 파일 머리글**로 한다 |
| 12 | 설계 7.4절 | 라운드트립 검증을 우리가 처음부터 만들지 않는다 — 상류의 `roundtrip_ir_diff`·`serialize_hwp_with_verify`·`check_package`·`ContentLossReport`를 쓰고 그 위에 우리 숫자 대조를 얹는다 |

---

## 8. 다음 작업

| 한 일 | 결과 |
|---|---|
| ~~벤더 포크 패치~~ | **완료** — `ring` 소거, 의존성 227→210, 컴파일 통과 |
| ~~왕복 하네스~~ | **완료** — `tools/roundtrip-harness/`, 300건 실측 |

| 남은 일 | 비고 |
|---|---|
| **전수 왕복**(hwp 914 + hwpx 943) | 300건 표본에서 결론은 섰다. 전수는 회귀 기준선을 만드는 일 |
| **편집 범위를 넓힌 왕복** | 서식·표·개체까지. 지금은 글자 1개 삽입만 봤다 |
| **하네스 보강** | 표·글상자 안 문단까지 찾아 들어가기(87건이 편집 지점을 못 찾았다), 암호 문서에 암호 주기 |
| **기능 대조** | 362개 `*_native` ↔ 원장 412항목. **커버리지 98%는 아직 검증된 숫자가 아니다** |
| **설계·계획 개정** | 7절 10건 + HWP 3.0 읽기 전용 |
| **HwpForge 교차 검증 붙이기** | 5절 판단대로 |
| (Rob) 실제 문서 hwpx 5~10개 + PC 변환 PDF | 2단계 품질 판정 기준 |
