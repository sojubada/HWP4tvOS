# HWP4tvOS — 애플TV용 한글문서(hwp/hwpx) 편집기 상세 설계 **v2**

작성: 2026-12-03 · 개정: 2026-12-04(v2.1 — Rob 결정 7건 확정) · 대상: tvOS 16.6 (A15, TrollStore)
저장소: `sojubada/HWP4tvOS`(생성 완료) · 번들 ID `com.sojubada.hwp4tvos`

| 짝 문서 | 내용 |
|---|---|
| `hwpedit-feature-matrix.md` | **기능 원장** — 412항목, 기능 ID, 단축키, 단계. 설계·코드·시험의 유일한 출처 |
| `hwpedit-icon-spec.md` | 기능키 아이콘 설계서(제미나이 작화용) |
| `hwpedit-tvos-plan.md` | 단계별 실행계획 |
| `hwpedit-stage1-guide.md` | 1단계 작업 지침(코드 포함) |

근거: 스킬 `tvos-office-viewer`·`tvos-project-playbook`, `claude/tvos-project-retrospective.md`,
`claude/rd4tvos-pointer-guide.md`, `claude/x1bridge-tool.md`, `claude/argo-next-coding-guide.md`

---

## 0. v1 → v2 변경점

v1은 "글자 고치기 + 저장"에 범위를 좁힌 설계였습니다. **한글 기능 98% 구현**이 목표로 바뀌었으므로 아래를 고쳤습니다.

| # | v1 | v2 |
|---|---|---|
| 1 | hwpx는 XML 직접 패치가 **기본 저장** | XML 패치는 **글자만 바꿘 경우의 안전 경로**로 격하. 서식·표·개체를 고치면 **문서모델 저장(serializer)** 이 유일한 길 → **저장 3경로 + 검증**으로 재설계(7절) |
| 2 | 편집 = 텍스트 1종 | **편집기 4종**(텍스트·서식·개체·표/수식)과 공통 편집 커널(6절) |
| 3 | 조판은 구역 전체 재조판 | **더티 영역 기반 증분 조판**(5절). 98% 범위에서는 구역 통째 재조판이 너무 느림 |
| 4 | 화면은 뷰어 + 편집 오버레이 | **기능키 체계(리본·퀵팔레트·작업창·대화상자 공통 틀)** 를 설계에 넣음(9절). 아이콘 설계서와 1:1 |
| 5 | C ABI 30여 개 | **커맨드 1개 창구 + 조회 다수**로 재설계(4절). 기능이 400개면 함수를 400개 만들 수 없음 |
| 6 | 범위를 문장으로 서술 | **기능 원장(412항목)으로 분리**. 커버리지를 숫자로 셈 |
| 7 | — | **문서 운영 규약 추가**(16절) — 설계서·계획서의 Google Docs 미러링과 원본 어긋남 방지 |

---

## 1. 착수 전 9문항 (플레이북 2절)

| # | 문항 | 답 |
|---|---|---|
| 1 | 대상 기기 | **Apple TV 4K 3세대(A15) / tvOS 16.6 / TrollStore** 2대. 27.0·A12 기기는 대상 아님 |
| 2 | 상위 저장소·계보·검증 이력 | **`edwardkim/rhwp`**(MIT). HWP5·HWPX·HML 파싱·조판·렌더·**저장**·편집 커맨드(`document_core/commands`), Rust 테스트 3,400여 개, 최신 태그 v0.8.7(2026-10-06), v0.9.1 배포 준비. 포크 활발(cskwork, kkyu8925, heemangstudio/Rauhwpx). **98% 목표를 자작으로 달성할 길은 없고 이 엔진이 유일한 현실적 기반** |
| 3 | tvOS SDK에 없는 API | PDFKit → `CGPDFDocument`. WebKit·QuickLook·UIPrint* → 안 씀(X-1). 시스템 한글 IME로 문서 직접 입력 경로 없음 → 자체 2벌식 조합기. 모두 **선택 기능**이고 초기화 전제조건이 아님 |
| 4 | tvos-arm64 슬라이스 | 선행 바이너리 **안 씀**. rhwp를 소스에서 `aarch64-apple-tvos`(Tier 3: nightly + `-Z build-std`)로 빌드. 순수 Rust 의존성만, `native-skia` **금지** |
| 5 | 권한으로 풀리는가 | 아님. TrollStore 권한은 서명 없는 IPA 설치에만 필요 |
| 6 | 2,097MB 상한 | 쪽 캐시·Paint IR·글자 상자를 쪽 단위 LRU + 파일 `mmap`. 11절 |
| 7 | 쓰기 가능한 경로 | **앱 컨테이너 안**만. `/var/mobile/Media/` 아래 불가. 11.3절 |
| 8 | 코드 없는 0단계 | 컨테이너에서 rhwp를 x86-64로 빌드해 **편집 커맨드 범위 조사 + 왕복 저장 전수 시험**(앱 코드 0줄) |
| 9 | 릴리즈 없이 원인을 보는가 | 1단계에 DiagLog 전부 + 수집 B·C + 런타임 스위치. 12절 |

---

## 2. 범위

- **들어가는 것**: 기능 원장 412항목 중 **395항목**(단계 1~7). 커버리지 **98.0%**.
- **원리상 불가 9건(X군)**: 인쇄, 매크로, OLE 편집, 맞춤법, 번역, 메일 머지(DB), DRM, 스캐너, 한컴 클라우드. **분모에서 뺍니다.**
- **8단계 이후 8건(Y군)**: 변경추적 한컴 호환 저장, 3자 병합, 색인, 글맵시 전 프리셋, 차트 일부, 세로쓰기 혼합, 교정부호 입력, 문단 단위 증분 조판.
- **형식 순서(확정)**: **hwpx 먼저**. hwpx 읽기·편집·저장이 4단계, **hwp 바이너리 저장은 6단계**입니다. hwp 읽기는 2단계부터 됩니다.
- **1차 편집 범위(확정)**: 글자 삽입·삭제·치환, 찾아 바꾸기, 표 칸 글자, 굵게·글자크기, **글자색**.
- **이 앱은 한글문서 전용**입니다. docx/pptx/xlsx/pdf는 Argo가 담당합니다. 여기에 넣지 않습니다(범위 확산 방지 — 회고 3절 2항).

---

## 3. 아키텍처

```
┌──────────────────────── Swift / UIKit (tvOS) ─────────────────────────┐
│ 화면 계층                                                             │
│   RibbonBar(기능키)  QuickPalette  TaskPanel  ModalSheet  StatusBar   │
│   PageCanvasView(배경: CGPDF/비트맵)                                  │
│   LiveEditLayer(전경: 편집 중 문단·셀·개체만 직접 그림)                │
│   ObjectHandleLayer(개체 손잡이·회전)  CursorLayer(마우스 커서)        │
├───────────────────────────────────────────────────────────────────────┤
│ 편집 커널 (Swift)                                                     │
│   EditKernel     커맨드 큐·되돌리기·더티 영역·조판 요청 조정           │
│   Selection      캐럿·범위·셀 블록·열 블록·개체 선택                   │
│   HitTester      글자/셀/개체 상자 → 논리 위치                         │
│   HangulComposer 2벌식 조합기                                         │
│   KeyRouter      GCKeyboard ↔ UIPress (하나만 활성)                   │
│   HWPMouse       CoreBluetooth(X1 중계기) 전용 직렬 큐                 │
│   DiagLog / DiagConfig / DiagSink(파일·UDP)                           │
├──────────────────────── C ABI  hwpedit_* ─────────────────────────────┤
│ rust/hwpedit (staticlib)                                              │
│   cmd.rs      커맨드 1창구(JSON 커맨드 → 문서모델 변경)                │
│   query.rs    조회(문단·상자·서식·개체·표·스타일 목록)                 │
│   layout.rs   조판 요청·더티 전파·쪽 리비전                            │
│   paint.rs    Paint IR → 쪽 SVG → PDF (usvg, svg2pdf)                 │
│   boxes.rs    Paint IR → 글자·셀·개체 상자 바이너리                    │
│   save*.rs    저장 3경로 + 라운드트립 검증                             │
│   fontreg.rs  글꼴 등록·별칭·폭 프로필                                 │
│   └ vendor/rhwp  parser·model·document_core·renderer·serializer       │
└───────────────────────────────────────────────────────────────────────┘
```

### 3.1 세 겹 그리기

| 겹 | 무엇 | 갱신 시점 | 비용 |
|---|---|---|---|
| **배경** | 조판 끝난 쪽 그림(PDF→비트맵) | 조판 확정 | 쪽당 수십~수백 ms |
| **전경** | 편집 중인 **문단 / 셀 / 글상자 / 개체 하나** | 입력마다(60fps) | 1ms 미만 |
| **장식** | 캐럿·선택 음영·개체 손잡이·마우스 커서·조판 부호 | 입력마다 | 0.1ms |

- 전경은 대상의 **경계 상자만 덮고 다시 그립니다**(배경 비트맵의 그 영역을 배경색/셀 채움색으로 지운 뒤 글자를 올림).
- 전경 글자 폭은 Rust가 준 **보정된 advance 표**를 씁니다. 조판 엔진과 같은 수를 쓰므로 확정 후 글자가 밀리지 않습니다(10절).
- 전경이 감당하지 못하는 편집(문단 수가 바뀌는 Enter·표 구조 변경·쪽이 바뀌는 서식)은 **즉시 조판**으로 넘깁니다. 판단 기준은 5.2절 표.

---

## 4. C ABI — 커맨드 1창구 + 조회

기능이 400개이므로 함수를 기능마다 만들지 않습니다. **변경은 커맨드 1개 창구**로 보내고, **조회만 전용 함수**를 둡니다.

```c
/* ── 수명 ── */
int32_t  hwpedit_open(const char* path, uint32_t flags, uint64_t* out_doc);
void     hwpedit_close(uint64_t doc);
const char* hwpedit_last_note(void);   /* "hwpx 열기: 구역 3, 문단 812, 표 14, 그림 6, 실패 0, 412ms" */
const char* hwpedit_version(void);     /* "hwpedit 0.1.0 / rhwp 0.8.7" */
int32_t  hwpedit_capabilities(char* out_json, size_t cap);  /* 지원 커맨드 목록 — 0단계 조사 결과가 여기로 */

/* ── 변경: 단일 창구 ── */
/* cmd_json 예:
   {"op":"text.insert","para":812,"at":14,"text":"가나"}
   {"op":"char.set","range":{"para":812,"at":3,"len":5},"bold":true,"size":1100}
   {"op":"para.set","para":812,"align":"center","lineSpacing":{"kind":"percent","value":160}}
   {"op":"table.mergeCells","table":7,"from":[1,1],"to":[2,3]}
   {"op":"object.transform","obj":22,"x":1200,"y":800,"w":4000,"h":3000,"rot":0}
   {"op":"eq.setScript","obj":31,"script":"x^2 over 2"}
   {"op":"find.replaceAll","needle":"구","with":"신","opts":{"regex":false}}
   결과 JSON: {"ok":true,"rev":918,"dirty":{"sections":[0],"pages":[3,4]},
               "note":"text.insert para=812 len=2 chars 14→16"} */
int32_t  hwpedit_exec(uint64_t doc, const char* cmd_json, char* out_json, size_t cap);
int32_t  hwpedit_exec_batch(uint64_t doc, const char* cmds_json_array, char* out_json, size_t cap);
int32_t  hwpedit_undo(uint64_t doc, char* out_json, size_t cap);
int32_t  hwpedit_redo(uint64_t doc, char* out_json, size_t cap);
int32_t  hwpedit_dirty(uint64_t doc);          /* 0 = 변경 없음 */
int32_t  hwpedit_undo_depth(uint64_t doc, uint32_t* undo, uint32_t* redo, uint64_t* bytes);

/* ── 조판·렌더 ── */
int32_t  hwpedit_layout(uint64_t doc, const char* scope_json, char* out_json, size_t cap);
         /* scope_json: {"sections":[0],"pages":[3,4]} 또는 {"all":true} */
int32_t  hwpedit_page_count(uint64_t doc);
int32_t  hwpedit_page_pdf(uint64_t doc, uint32_t page, const char* out_path);
int32_t  hwpedit_page_size(uint64_t doc, uint32_t page, double* w, double* h);
int32_t  hwpedit_page_rev(uint64_t doc, uint32_t page, uint64_t* rev);  /* 캐시 무효화 판단 */

/* ── 조회: 히트테스트·전경 그리기 ── */
int32_t  hwpedit_page_boxes(uint64_t doc, uint32_t page, uint8_t* out, size_t cap, size_t* used);
int32_t  hwpedit_para_advances(uint64_t doc, uint64_t para, float* out, size_t cap, size_t* used);
int32_t  hwpedit_para_text(uint64_t doc, uint64_t para, char* out, size_t cap, size_t* used);
int32_t  hwpedit_para_runs(uint64_t doc, uint64_t para, uint8_t* out, size_t cap, size_t* used);

/* ── 조회: 화면에 현재 상태 보이기(리본 토글·대화상자 초기값) ── */
int32_t  hwpedit_char_props(uint64_t doc, const char* range_json, char* out_json, size_t cap);
int32_t  hwpedit_para_props(uint64_t doc, uint64_t para, char* out_json, size_t cap);
int32_t  hwpedit_table_props(uint64_t doc, uint64_t table, char* out_json, size_t cap);
int32_t  hwpedit_object_props(uint64_t doc, uint64_t obj, char* out_json, size_t cap);
int32_t  hwpedit_styles(uint64_t doc, char* out_json, size_t cap);
int32_t  hwpedit_outline(uint64_t doc, char* out_json, size_t cap);     /* 작업창 개요 */
int32_t  hwpedit_fields(uint64_t doc, char* out_json, size_t cap);      /* 누름틀 목록 */
int32_t  hwpedit_bookmarks(uint64_t doc, char* out_json, size_t cap);
int32_t  hwpedit_memos(uint64_t doc, char* out_json, size_t cap);
int32_t  hwpedit_stats(uint64_t doc, char* out_json, size_t cap);       /* RV-05 */
int32_t  hwpedit_doc_fonts(uint64_t doc, char* out_json, size_t cap);

/* ── 글꼴 ── */
int32_t  hwpedit_register_font(const char* path);
int32_t  hwpedit_font_alias(const char* want, const char* use);
int32_t  hwpedit_font_profile(const char* family, const char* json);  /* 폭 보정 프로필 */

/* ── 저장 ── */
/* mode 0 = hwpx 바이트 보존(글자만 바꿘 경우) · 1 = 문서모델 저장(원본 형식)
   2 = hwpx로 변환 저장 · 3 = hml · 4 = PDF 내보내기 */
int32_t  hwpedit_save(uint64_t doc, const char* out_path, uint32_t mode, char* report, size_t cap);
int32_t  hwpedit_verify(uint64_t doc, const char* saved_path, char* report, size_t cap);
int32_t  hwpedit_journal_append(uint64_t doc, const char* path);  /* 복구용 커맨드 로그 */
int32_t  hwpedit_journal_replay(uint64_t doc, const char* path, char* out_json, size_t cap);
```

### 4.1 규칙

1. **커맨드 이름은 기능 원장 ID와 묶어 둡니다.** `hwpedit_capabilities()`가 돌려주는 목록에 `{"op":"char.set","features":["CH-03","CH-04"]}`처럼 적어, **원장과 코드가 어긋나면 바로 드러나게** 합니다.
2. rhwp에 대응 기능이 없는 커맨드는 `capabilities`에서 빠집니다. 화면은 **없는 기능의 기능키를 비활성**으로 그립니다(숨기지 않습니다 — 사용자가 "없는 기능"임을 알 수 있게).
3. **API 이름을 추측해 코드에 박지 않습니다.** 0단계 조사표가 `capabilities` 구현의 입력입니다.
4. 모든 진입점은 `catch_unwind`. 실패 시 음수 + `last_note`에 **숫자가 든 한 줄**.
5. 버퍼는 Swift가 할당. 부족하면 `used`에 필요한 크기를 담고 음수 반환.
6. JSON은 경계에서만 씁니다. **쪽당 수천 개가 나오는 글자 상자는 바이너리**(5.3절).

---

## 5. 조판·렌더

### 5.1 리비전과 캐시

- 문서는 **리비전 번호**를 갖습니다. 커맨드 결과가 `rev`와 `dirty`(구역·쪽 목록)를 돌려줍니다.
- 쪽 캐시 항목은 `(page, rev)`로 키를 만듭니다. `hwpedit_page_rev()`가 바뀐 쪽만 다시 그립니다.
- 조판은 **백그라운드 직렬 큐** 하나에서만 돕니다. 입력 스레드는 막지 않습니다.

### 5.2 즉시 조판 / 지연 조판 판정표

| 편집 | 전경으로 충분 | 즉시 조판 | 왜 |
|---|---|---|---|
| 같은 문단 안 글자 삽입·삭제 | ○ | | 줄 수가 그 문단 안에서만 바뀜 |
| 같은 문단 안 글자 모양(굵게·색·자간) | ○ | | 폭 변화를 전경이 반영 가능 |
| 문단이 **줄 수가 바뀌어 다음 문단을 밀** 때 | | ○ | 아래 문단 위치가 바뀜 |
| Enter·문단 합치기 | | ○ | 문단 수 변화 |
| 문단 모양(정렬·간격·들여쓰기) | | ○ | 문단 전체 재배치 |
| 표 구조(셀 병합·줄 추가·크기) | | ○ | 표 전체·쪽 흐름 |
| 셀 안 글자 | ○ | | 셀이 늘어나면 즉시 조판으로 승격 |
| 개체 이동·크기(글 뒤·글 앞) | ○ | | 글 흐름 영향 없음 |
| 개체 이동·크기(어울림·자리차지) | | ○ | 글 흐름 영향 |
| 쪽·구역 설정, 다단, 각주 | | ○ | 문서 전체 흐름 |
| 수식 스크립트 | | ○ | 수식 크기 변화 |

- 지연 조판 확정 시점: Enter / 캐럿이 다른 문단으로 / **1.5초 무입력** / 저장 / 쪽 이동 / 리본에서 다른 기능 누름.
- **전경이 "이 편집은 못 맡는다"고 판단하면 스스로 즉시 조판으로 승격**하고, 그 사실을 `Layout` 로그에 숫자와 함께 남깁니다(`promote reason=linecount 3→4`).

### 5.3 상자 바이너리 (`hwpedit_page_boxes`) — v2 확장

리틀엔디언 고정폭. v1의 문단·글자에 **셀·개체**를 더했습니다.

```
헤더 (32B)
  u32 magic 'HBX2'  u32 version=2
  u32 page           u64 rev
  u32 para_count     u32 glyph_count
  u32 cell_count     u32 object_count
문단 레코드 × para_count (56B)
  u64 para_id   u64 container_id (0=본문, 셀·글상자 id)
  f32 x,y,w,h   u32 glyph_begin  u32 glyph_count
  u32 char_begin u32 line_count
  u32 flags  (b0 표안 b1 머리말 b2 꼬리말 b3 각주 b4 미주 b5 글상자 b6 다단2이상)
글자 레코드 × glyph_count (28B)
  f32 x,y,w,h   u32 char_index  u32 line_index  u32 flags(b0 조판부호 b1 필드 b2 하이퍼링크)
셀 레코드 × cell_count (40B)
  u64 cell_id   u64 table_id   f32 x,y,w,h   u16 row,col  u16 rowspan,colspan
개체 레코드 × object_count (48B)
  u64 obj_id    u32 kind (1그림 2글상자 3도형 4표 5수식 6차트 7글맵시 8OLE)
  f32 x,y,w,h   f32 rot       u32 z         u32 flags(b0 묶음 b1 잠금 b2 글뒤 b3 어울림)
```

**히트테스트 순서**: 개체(z 내림) → 셀 → 문단 → 글자. 개체 손잡이는 개체 상자에서 ±10pt 안쪽/바깥을 손잡이 영역으로 잡습니다.

### 5.4 쪽 그림 만드는 경로

```
Paint IR ─(renderer/svg)→ 쪽 SVG ─(usvg + svg2pdf)→ 쪽 PDF ─(CGPDFDocument)→ 비트맵
```

- v1과 같습니다. **Argo에서 검증된 유일한 경로**이므로 바꾸지 않습니다.
- 다만 **편집 응답성** 때문에 쪽 PDF는 **파일로 떨어뜨려** 캐시하고, 화면에는 비트맵을 둡니다.
- 쪽당 시간 상한 기본 10초. 넘으면 "그릴 수 없음" 자리표시자 + `Render` 로그에 숫자.

---

## 6. 편집 모델 — 편집기 4종

공통: 모든 변경은 `EditKernel`이 **커맨드로** 만들어 `hwpedit_exec`에 보냅니다. 화면이 직접 문서를 고치는 길은 없습니다.

| 편집기 | 대상 | 선택 단위 | 전경 | 주요 기능 ID |
|---|---|---|---|---|
| **TextEditor** | 본문·셀·글상자·머리말·각주 안 글 | 캐럿·범위·열 블록 | 문단 1개 | ED, CH, PA, ST |
| **TableEditor** | 표 구조 | 셀·셀 블록·줄·칸 | 셀 1개 | TB |
| **ObjectEditor** | 그림·도형·글상자·차트·글맵시 | 개체·다중 개체 | 개체 1개 | OB, CT |
| **EquationEditor** | 수식 | 스크립트 글자 | 수식 미리보기 | EQ |

### 6.1 TextEditor

- 캐럿은 `(container_id, para_id, char_index)`. 쪽 번호는 조회로 얻습니다(조판이 바뀌면 쪽은 변하므로 **캐럿에 쪽을 담지 않습니다** — v1의 약점).
- 선택은 같은 container 안에서만 연속입니다. container를 넘는 선택은 **문단 목록**으로 보관합니다.
- **열 블록(ED-05)**: 줄 좌표 기준 사각 범위 → 줄마다 `(para, at, len)`로 풀어 커맨드 배열로 보냅니다(`exec_batch`).
- 한글 조합: `HangulComposer`가 조합 중 문자열을 들고 있고, **문서에는 넣지 않습니다.** 확정 때 한 번에 `text.insert`. 되돌리기는 조합 덩어리 단위.
- 조판 부호(0x01~0x1F)·XML 금지 문자는 커맨드 경계에서 제거합니다. 넣으면 쪽 전체가 날아갑니다.

### 6.2 TableEditor

- 셀 주소는 `(table_id, row, col)`과 `cell_id` 양쪽으로 다룹니다. 병합 때문에 좌표만으로는 모자랍니다.
- 바이너리 hwp의 **셀 `LIST_HEADER` 함정**: 문단수(u16)·속성(u32) 뒤 **스펙에 없는 2바이트**(칸 확장 속성). 빠뜨리면 셀 주소·크기·테두리 번호가 전부 밀립니다. rhwp가 이미 처리하는지 0단계에서 확인하고, 안 하면 우리가 포크에 고칩니다.
- 색 `COLORREF 0x00BBGGRR` → RGB 변환. BorderFill 번호는 **1부터**. 테두리는 변마다 (종류 u8, 굵기 u8, 색 u32) 인터리브.
- 굵기 번호→mm: 0.1, 0.12, 0.15, 0.2, 0.25, 0.3, 0.4, 0.5, 0.6, 0.7, 1.0, 1.5, 2.0, 3.0, 4.0, 5.0.
- 채우기 종류는 비트 묶음(b0 단색, b1 그림, b2 그러데이션). **단색일 때만** 배경·무늬 색이 따릅니다. 그러데이션 필드는 스펙과 크기가 다릅니다(kind u8, 나머지 u32, 색 수 > 2일 때만 위치 배열).
- 표 계산(TB-21·22)은 **우리 화면에서는 즉시 계산**하고, 저장할 때 수식 문자열과 값을 함께 씁니다.

### 6.3 ObjectEditor

- 선택 → **8개 모서리 손잡이 + 회전 손잡이**(개체 위 24pt). 리모컨은 방향키로 이동, ⌃방향키로 1pt 미세 이동, ⌥방향키로 크기.
- 마우스는 손잡이를 끌어 크기·회전. 끌기 중에는 **외곽선만** 그리고(실시간 재조판 금지), 떼는 순간 커맨드 1개를 보냅니다.
- 묶음(group) 크기 조정은 **SVG scale을 쓰지 않고 좌표로 풀어** 넣습니다(scale을 쓰면 글자·선 굵기까지 커짐 — Argo pptx에서 확인).
- 그림자는 **흐림 필터를 쓰지 않고 벡터로 겹쳐** 그립니다(173장 19초 → 5초).
- EMF/WMF는 `metafile` 경로로 그림으로 바꿉니다(기기 확인 완료).
- OLE 개체(X-3)는 **미리보기 그림을 보존**하고 편집을 막습니다. 저장 시 원본 스트림을 **손대지 않고 그대로** 넘깁니다.

### 6.4 EquationEditor

- 한글 수식은 스크립트 기반입니다. 편집은 **스크립트 텍스트 편집 + 아래에 즉시 렌더 미리보기**로 합니다(한컴 수식 편집기의 GUI 조립을 흉내 내지 않습니다 — 리모컨으로 쓸 수 없음).
- 팔레트(EQ-03)는 **스크립트 조각을 끼워 넣는 단추**입니다(`over`, `sqrt`, `sum`, `int`, `matrix` 등 12군).
- 입력 중 0.3초 디바운스로 미리보기만 다시 그리고, 수식 개체 자체는 확정 때 한 번 조판합니다.

### 6.5 되돌리기

- 스택 깊이 **200**, 메모리 상한 **64MB**(98% 범위에서는 v1의 50/32MB로 부족). 넘으면 오래된 것부터 버리고 로그에 남깁니다.
- 한글 조합은 한 덩어리. 연속 글자 입력은 **1초·20자 단위로 묶습니다**(한글 동작과 같게).
- 개체 끌기는 떼는 순간 1개.
- 모두 바꾸기(ED-13)는 **1개 커맨드**로 되돌려집니다.

---

## 7. 저장 — 3경로 + 끌 수 없는 검증

rhwp 변경기록이 알려 주는 사실: **재저장 바이트는 달라질 수 있다**(의도된 동작)고 적혀 있고, v0.8.0에서 "편집 결과가 옛 바이트로 저장되는" 버그, v0.8.6에서 "저장 후 본문이 사라지는" 사례를 고쳤습니다. 그러므로 저장은 **경로를 나누고 매번 검증**합니다.

### 7.1 경로 선택 규칙 (자동)

| 이번 편집에 들어간 커맨드 | 경로 | 내용 |
|---|---|---|
| `text.*`만, 원본이 hwpx | **mode 0 — 바이트 보존** | ZIP 항목을 압축된 원래 바이트째 복사, 바꾼 `sectionN.xml`만 재작성 |
| 그 밖의 모든 경우 | **mode 1 — 문서모델 저장** | rhwp serializer. 원본 형식 유지 |
| 사용자가 고름 / mode 1 검증 반복 실패 | **mode 2 — hwpx로 변환 저장** | 가장 안전한 형식으로 피난 |

> **단계 제약**: 4단계에서는 **원본이 hwpx인 문서만 저장**합니다(mode 0·1). hwp 원본은 4·5단계에서 **읽기 전용**으로 열리고, 저장은 6단계에 열립니다. 그때까지 hwp를 고치려면 **mode 2로 hwpx 사본을 만들어** 편집합니다.

- 화면 상태줄에 지금 어느 경로로 저장될지 **항상 표시**합니다("바이트 보존" / "문서모델"). 사용자가 모르고 위험한 경로를 타지 않게 합니다.

### 7.2 mode 0 — hwpx 바이트 보존 (글자만 바꿘 경우)

1. 원본 ZIP 항목을 **순서·압축 방식·압축된 바이트 그대로** 새 ZIP에 복사.
2. `mimetype`은 **첫 항목·무압축(STORED)** — 어기면 한글이 열지 못합니다.
3. 바꾼 `Contents/sectionN.xml`만 재작성. 그 안에서도 **고친 노드만** 바꾸고 나머지는 원문 보존.
4. 고친 문단의 `<hp:linesegarray>` **삭제** → 한글이 줄 배치를 다시 합니다.
5. 글자 모양 경계를 넘는 편집은 같은 `<hp:run charPrIDRef>` 안에서만. 넘으면 범위를 나눠 여러 run으로.
6. 조판 부호·XML 금지 문자 제거. 앞뒤 공백은 `xml:space="preserve"`.
7. 임시 파일에 다 쓴 뒤 `rename`(원자적).

### 7.3 mode 1 — 문서모델 저장

- hwp·hwpx·hml 모두 rhwp serializer. **빈 머리말/꼬리말**(v0.8.7에서 고친 사례)·곡선 출력(v0.8.6)·`layoutCompatibility` 같은 알려진 함정은 **버전을 올려 받습니다**(포크에 자체 수정을 쌓지 않음).
- OLE·알 수 없는 레코드는 **원본 바이트를 그대로 통과**시키는지 0단계에서 확인합니다. 통과하지 않으면 그 문서는 mode 1을 막고 mode 0·2로 보냅니다.

### 7.4 라운드트립 검증 (`hwpedit_verify`) — **끌 수 없음**

저장 직후 저장된 파일을 다시 파싱해 저장 전 메모리 문서와 대조합니다.

| 대조 항목 | 불일치 허용 |
|---|---|
| 구역·문단·표·셀·그림·개체·수식·차트 수 | 0 |
| 전체 글자 수 | 편집으로 의도한 증감과 정확히 일치 |
| 글꼴·글자크기 사용 집합 | 0 |
| 스타일 목록 | 0 |
| 누름틀·책갈피·메모 수 | 0 |
| 조판 후 쪽 수 | 0 (글자가 늘어 쪽이 늘 때는 사용자에게 알림) |
| 셀 병합 지도(행·열·span) | 0 |
| 개체 z 순서·배치 종류 | 0 |

- 하나라도 어긋나면 **저장 취소**, `.bak` 유지, 화면에 숫자로 보고: `저장 검증 실패 — 문단 812→809, 표 14→14, 개체 22→21`.
- 기본 저장 이름은 **`원본이름 (편집).<원래확장자>`**. 원본 덮어쓰기는 **검증 통과 + 사용자 확인** 둘 다 있을 때만.
- 저장 후 **같은 렌더러로 다시 그려** 확인 화면을 보여 줍니다.

### 7.5 자동 복구

- 커맨드 저널(`hwpedit_journal_append`)을 컨테이너에 append. 앱이 죽어도 다음 실행에서 "복구하시겠습니까" → `journal_replay`.
- 저널은 **평문 JSON 한 줄씩**이고, 7일 지나면 지웁니다.

---

## 8. 입력

### 8.1 raw 입력 틀

- 편집 화면은 **`GCEventViewController` 하위 클래스**. 편집 모드 진입 시 `controllerUserInteraction = false`로 키·마우스를 앱이 직접 받고, 나올 때 `true`로 되돌려 UIKit 포커스를 되살립니다.
- 리본·대화상자는 **UIKit 포커스**를 씁니다. 편집 영역과 **입력 경로를 섞지 않습니다.**
- 편집 화면은 `.sheet`가 아니라 **`present(.fullScreen)`** 으로 띄웁니다(리모컨 누름이 밖으로 새는 문제 — office-viewer 5절). 호스트는 편집 화면이 떠 있는 동안 처리되지 않은 누름을 위로 보내지 않습니다.

### 8.2 키보드 — 2경로, 하나만 활성

| 순위 | 경로 | 비고 |
|---|---|---|
| 1 | `GCKeyboard.coalesced` + `keyChangedHandler` (`GCKeyCode`) | 문서상 tvOS 14.0+. 텍스트 필드 없이 전 키·수식키를 받을 수 있는 공식 경로 |
| 2 | `UIPress.key`(`UIKey.keyCode`)를 `pressesBegan/Ended`에서 | Argo에서 실동작 확인 |

- **문서가 곧 사실이 아닙니다**(PDFKit 선례). 애플 포럼에는 "텍스트 필드 밖에서 숫자 키를 받을 수 없다"는 보고가 있습니다. **1단계 입력 탐침으로 실기기 전수 확인** 후 주 경로를 고정하고, **선택된 경로만** 활성화합니다(둘 다 켜면 글자가 두 번 들어갑니다).
- 판정은 글자가 아니라 **HID 키 자리**로 합니다.
- 단축키는 **기능 원장 14절 표에서 생성**합니다. 코드에 흩어 두지 않습니다.

### 8.3 한글 조합

- 자체 2벌식 조합기(`HangulComposer`). Argo `ArgoTextField` 조합기 이식.
- 초성·중성·종성 버퍼 + 겹받침·겹모음 결합/분해. 조합 중 글자는 **밑줄**로 전경에만.
- 확정: 스페이스·구두점·방향키·Enter·한영 전환·포커스 이탈.
- 한/영 전환은 **키 자리 기준 자체 토글**(기본 `⌘Space`, 보조로 한/영 키 자리). `Caps Lock`은 쓰지 않습니다. 현재 모드는 상태줄에 **한 / A**로 크게.
- 조합 중 Backspace는 **자모 단위**.
- 세벌식은 TL-01에서 글자판 표를 바꿔 끼우는 방식으로 지원합니다(조합 로직 공유).

### 8.4 마우스 — X1 중계기가 주 경로

`rd4tvos-pointer-guide.md` 1절을 **그대로** 따릅니다.

- `CBCentralManager`는 **전용 직렬 큐**. 이동은 블루투스 큐에서 **합산**, 메인에는 대기 전달이 없을 때만 넘김, 보호는 `os_unfair_lock`(`dispatch_sync` 금지).
- **버튼·휠 이벤트 전에 대기 중인 이동을 먼저 비웁니다.**
- 기본 속도 **0.4**, 가속 `gain = speed × min(3.0, 1 + 0.06 × max(0, |d| − 3))`. 설정에 속도 슬라이더(0.1~2.0, 0.1 단위).
- 백그라운드로 가면 연결을 놓고(`cancelPeripheralConnection`), 활성 복귀 시 다시 잡습니다. 끊기면 같은 장치에 `connectPeripheral`을 **걸어 둡니다**. `willResignActive`만으로는 놓지 않습니다.
- **화면 끝 자동 스크롤 금지.**
- 앱 자체 창(대화상자·찾기) 위에서는 세션으로 보내지 말고 `BrowserMouseModalNavigator` 방식으로 포커스 요청·실행·취소·휠 이동. 창이 열리거나 닫히는 중(`isBeingPresented`/`isBeingDismissed`)에는 입력을 버립니다.
- `GCMouse`는 문서상 tvOS 14+이지만 **심볼만 있고 이벤트가 오지 않을 가능성**이 큽니다. 1단계 탐침에 10줄만 넣어 사실을 기록합니다.

| 입력 | 동작 |
|---|---|
| 왼쪽 누름 | 캐럿 놓기 / 개체 선택 / 손잡이 잡기 |
| 왼쪽 끌기 | 선택 확장 / 개체 이동·크기 |
| 왼쪽 두 번 | 단어 선택 (개체 위에서는 속성 대화상자) |
| 왼쪽 세 번 | 문단 선택 |
| 오른쪽 | 상황 메뉴 |
| 휠 | 세로 스크롤 · ⌘+휠 확대·축소 · ⇧+휠 가로 스크롤 |
| 가운데 | 쓰지 않음(1679에 없음) |

- **커서 핫스팟**: 본문 위 I빔은 **그림의 가로·세로 중앙**. 왼쪽 위 모서리를 쓰면 안 됩니다(브라우저 1.4.2에서 10pt 어긋남). 여백·리본 위는 화살표(핫스팟 = 맨 위 불투명 픽셀). 개체 손잡이 위에서는 크기 조절 커서.
- 커서는 **별도 레이어**. 쪽 비트맵에 합성하면 조판이 늦을 때 커서도 같이 늦습니다.
- 좌표 변환은 **쪽이 실제로 그려진 사각형** 기준, 밖으로 나가지 않게 클램프.

### 8.5 리모컨

- 읽기와 **찾아 바꾸기·누름틀 채우기**는 리모컨만으로 끝까지 되게 합니다(실사용 빈도가 높은 둘).
- 터치패드 상하좌우 = 캐럿·포커스 이동, 선택 = 편집 진입/확정, Menu = 뒤로, 재생·멈춤 = 저장 확인창.
- 리본은 좌우로 탭 이동, 상하로 행 이동. 각 기능키에 **포커스 확대 1.06배 + 들림**(tvOS 관례).

---

## 9. 화면과 기능키 체계

### 9.1 구성

```
┌ StatusBar  문서이름 · 쪽 n/N · 한/A · 변경됨 · 저장경로(바이트보존/문서모델) · 글꼴대체 알림 ┐
├ RibbonBar  [파일][편집][글자][문단][스타일][표][개체][수식·차트][쪽][입력][검토][도구][보기] ┤
│            선택된 탭의 기능키 1~2행 (48pt 아이콘 + 아래 8pt 이름)                            │
├────────────────────────┬──────────────────────────────────────────────────────────────────┤
│ TaskPanel(⌘1, 접힘 기본)│ PageCanvas + LiveEditLayer + ObjectHandleLayer + CursorLayer      │
│  스타일/개요/책갈피/메모 │                                                                  │
└────────────────────────┴──────────────────────────────────────────────────────────────────┘
QuickPalette: 리모컨 길게 누르면 화면 가운데에 8칸 원형 팔레트(지금 선택에 맞는 기능 8개)
```

- **리본 탭 순서 = 기능 원장 그룹 순서**입니다. 원장을 고치면 화면이 따라옵니다.
- 기능키는 **상황에 따라 비활성**이 됩니다: `capabilities`에 없는 기능, 선택이 없어 쓸 수 없는 기능. **숨기지 않습니다**(어디 갔는지 찾게 만들지 않음).
- 토글 기능키는 현재 상태를 **켜짐 색**으로 보여 줍니다(아이콘 설계서 4절). 상태는 `hwpedit_char_props`·`para_props` 조회로 채웁니다.
- 3m·55인치 기준: 기능키 아이콘 **48pt**, 포커스 판 **72pt**, 기능키 이름 **20pt 굵게**, 본문은 기본 배율에서 **24pt 상당** 이상.
- 대화상자(글자 모양·문단 모양·표 속성 등)는 **공통 틀 하나**로 만듭니다: 왼쪽 탭 목록 + 오른쪽 항목 + 아래 미리보기 + [적용][취소]. 한글의 대화상자 탭 구성을 그대로 따라가면 사용자가 아는 자리에서 찾습니다.

### 9.2 QuickPalette 8칸 (선택 상황별)

| 선택 | 8칸 |
|---|---|
| 캐럿만 | 저장 · 찾기 · 쪽이동 · 붙이기 · 되돌리기 · 글자모양 · 문단모양 · 진단 |
| 글 범위 | 복사 · 오려두기 · 굵게 · 글자색 · 정렬 · 스타일 · 찾아바꾸기 · 모양복사 |
| 셀·셀블록 | 셀합치기 · 셀나누기 · 테두리 · 배경 · 줄추가 · 칸추가 · 계산 · 셀여백 |
| 개체 | 배치 · 순서 · 채우기 · 선 · 회전 · 묶기 · 속성 · 캡션 |
| 수식 | 팔레트 · 미리보기 · 크기 · 색 · 번호 · 복사 · 지우기 · 속성 |

---

## 10. 글꼴

- 사용자 글꼴 폴더 등록(`hwpedit_register_font`) → 문서 요구 글꼴 목록(`doc_fonts`) → 가장 비슷한 것에 별칭(`font_alias`). 대체 시 **"비슷한 글꼴로 그렸습니다: 함초롬바탕 → Pretendard"** 를 문서당 한 번 알립니다.
- SVG에는 `f<번호>` 내부 패밀리 이름을 쓰고 usvg FontResolver로 직접 고릅니다(시스템 글꼴 찾기에 기대지 않음).
- **글자 폭 보정을 처음부터** 넣습니다. Argo 측정값:

| 글자 종류 | PC 원본 | Pretendard 대체 | 차이 |
|---|---|---|---|
| 한글 | 1.000 | 0.865 | **-13.5%** |
| 한글(함초롬) | 0.970 | 0.865 | -11% |
| 영문 소문자 | 0.556 | 0.482~0.536 | -4~13% |
| 숫자 | 0.551~0.556 | 0.533~0.536 | -3% |
| 공백 | 0.278~0.352 | 0.263 | -5~25% |

- 적용: 배치(줄 나눔) 단계는 **목표 폭**으로 맞추고 차이를 자간으로 분배. 그리기 단계의 가로 배율은 **1.08배까지만**. 원본 글꼴이 실제로 있으면 보정하지 않습니다.
- 프로필 값은 **측정으로만** 채웁니다(`tools/measure_advances.py`). 추측값을 넣지 않습니다.
- 전경 레이어도 **같은 보정된 advance**를 씁니다.

---

## 11. 성능·메모리·저장 위치

### 11.1 성능 목표 (실측으로 판정)

| 항목 | 목표 |
|---|---|
| 20쪽 hwpx 열기 → 첫 쪽 표시 | 3초 |
| 200쪽 문서 열기 → 첫 쪽 | 8초 (뒤쪽은 백그라운드 조판) |
| 쪽 넘김(캐시) | 150ms |
| 키 입력 → 화면 반영 | **30ms** |
| 즉시 조판(문단 1개 영향, 쪽 1장) | 400ms |
| 지연 조판(구역 20쪽) | 1.5초, 백그라운드 |
| 리본 탭 전환 | 100ms |
| 저장 + 검증(20쪽) | 5초 |

### 11.2 메모리

- 2,097MB에서 종료. **파일 페이지는 세지 않습니다** → 쪽 PDF·Paint IR·상자는 **현재 쪽 ±2쪽만** 메모리, 나머지는 파일로 떨어뜨려 `mmap` 공유 매핑.
- 원본 문서도 `mmap`. 300MB 넘는 문서는 캐시를 ±1쪽으로 줄입니다.
- 30초마다 footprint 로그. **1,400MB 넘으면 캐시 즉시 비움.**
- 되돌리기 저장분 64MB 상한(6.5절).

### 11.3 파일 위치

| 쓰임 | 경로 | 비워질 수 있음 |
|---|---|---|
| 작업 사본·쪽 PDF·상자 캐시 | 컨테이너 `Library/Caches/Work/` | 예 |
| 진단 로그 | 컨테이너 `Library/Caches/Diag/<날짜>.log` | 예 |
| 커맨드 저널(복구) | 컨테이너 `Library/Caches/Recover/` | 예 |
| 설정·마지막 실패 요약·카운터·최근 문서 | 시스템 환경설정(압축 보관) | 아니오 |
| 사용자 글꼴 | 사용자가 지정한 폴더(읽기만) | — |

- `Documents` 쓰기 거부, `Application Support` 생성 불가, **`/var/mobile/Media/` 아래 저장 불가** → 쓰려고 시도하지 않습니다.
- 폴더 생성 실패는 **그 사실 자체를 `error`로** 남깁니다.
- 결과 파일을 원본 폴더에 쓸 수 없으면 컨테이너에 쓰고 **AirDrop·WebDAV 내보내기**를 안내합니다.

---

## 12. 진단 로그 (플레이북 7절 그대로)

**"로그를 더 보려고"는 릴리즈 사유가 아닙니다.** 1단계에 전부 깔고 그 뒤로 손대지 않습니다.

- subsystem = `com.sojubada.hwp4tvos`. category = `Lifecycle` · `Storage` · `Parse` · `Layout` · `Render` · `Input` · `Edit` · `Save` · `UI` · `Font` · `Object`.
- 한 줄에 네 요소: 동작·위치 / 식별자(traceId 6~8자, 대상 ID) / 상태 요약 숫자 / 원인(domain·code·msg).
- `#if DEBUG` **쓰지 않습니다.** 릴리즈 빌드가 곧 실사용 빌드이므로, 끄는 수단은 런타임 스위치입니다. 예외는 오디오 스레드급 금지 경로뿐이고 그 사실을 코드에 적습니다.

| 카테고리 | 반드시 들어가는 줄(숫자 포함) |
|---|---|
| Parse | `open` 형식, 바이트, 구역 N, 문단 N, 표 N, 개체 N, 실패 F, ms |
| Layout | `layout` scope, 쪽 N(이전 M), 더티쪽 D, 넘침 K, ms / `promote` 승격 사유 |
| Render | `page` p, rev, SVG 바이트, 그림 M, 못 그린 것 K, 대체 글꼴 G, ms |
| Edit | `exec` op, 대상 ID, 글자 수 전후, dirty 쪽 수, undo 깊이, ms |
| Object | `obj` kind, id, 전후 좌표·크기·회전, z |
| Font | 문서당 **한 줄**로 합침: 요구 글꼴 N, 대체 M, 프로필 적용 P |
| Input | `key` 경로(GC/UIPress), keyCode, 수식키, 모드(한/A), 조합 상태 / `x1 stats`(30초): xy 리포트, **merged**, 버튼, 클릭, 이동거리, 속도 / `mouse modal` |
| Save | `save` mode, 바이트 전후, 바꾼 ZIP 항목, **verify(문단 812→812, 표 14→14, 개체 22→22, 쪽 20→20)**, ms |
| Storage | 폴더 생성 성공/실패, 캐시 비움, footprint MB |

- `merged`가 0이면 메인이 여유 있고, 크면 밀리는 것입니다 — 숫자로 판정합니다.
- 토큰·개인정보는 마스킹. 큰 본문은 길이·해시·앞뒤 일부만. 보관 7일.

**수집**: A 맥 Console(애플TV가 기기 목록에 뜨는지 **0단계에서 확인**) · B 컨테이너 파일(주 경로, 진단 화면에서 AirDrop·WebDAV 내보내기) · C NAS로 UDP/HTTP POST(맥이 상시 없으므로 사실상 주 수단).

**스위치**: 진단 화면(AP-01)에서 카테고리별 레벨·전송지·내보내기·비우기·기능 스위치. 값은 환경설정에 보관.

---

## 13. 되돌릴 스위치

| 스위치 | 끄면 | 어디서 |
|---|---|---|
| cargo feature `hwpx` / `hwp` / `hml` | 해당 형식 제외 | 빌드 |
| cargo feature `editing` | **읽기 전용 뷰어로 되돌아감** | 빌드 |
| cargo feature `objects` / `equation` / `chart` | 해당 편집기 제외(보기만) | 빌드 |
| `native-skia` | 켜지 않음(금지) | — |
| 전경 레이어 | 편집마다 즉시 조판(느리지만 정확) | 진단 화면 |
| 증분 조판 | 항상 구역 전체 재조판 | 진단 화면 |
| 글자 폭 보정 | 보정 없는 조판 | 진단 화면 |
| 입력 경로 | GCKeyboard ↔ UIPress | 진단 화면 |
| 저장 경로 | 자동 ↔ mode 0 강제 ↔ mode 1 강제 | 진단 화면 |
| 라운드트립 검증 | **끌 수 없음** | — |

---

## 14. 위험과 대응

| 위험 | 근거 | 대응 |
|---|---|---|
| **rhwp 편집 커맨드가 98%를 못 덮음** | 공개 문서에 함수 서명이 없음. `document_core/commands`만 확인 | **0단계 조사표가 이 설계의 전제.** 덮지 못하는 기능은 ① 우리 포크에 커맨드 추가 ② Tier 축소 ③ Y군으로 이동 중 하나로 처리하고 **원장의 커버리지 숫자를 고쳐** 보고합니다. 98%를 말로 유지하지 않습니다 |
| Paint IR에서 글자·셀·개체 상자를 못 꺼냄 | `build_page_layer_tree`만 확인됨 | 못 꺼내면 **세 겹 그리기가 성립하지 않습니다.** 포크에 상자 출력 함수를 추가하는 것이 1안, 설계 전면 재검토가 2안 |
| hwp·hwpx 저장 손상 | v0.8.0 옛 바이트 저장, v0.8.6 본문 사라짐, 재저장 바이트 불일치 명시 | 저장 3경로 + **끌 수 없는 검증** + `.bak` + 사본 기본 |
| `GCKeyboard`가 키를 안 줄 수 있음 | 애플 포럼 보고, 문서는 tvOS 14+(PDFKit 선례) | 1단계 탐침 1회 릴리즈로 전수 확인. UIPress 폴백 동시 구현 |
| rhwp 요구 Rust 버전과 tvOS Tier 3 nightly 비양립 | rhwp 1.93.1 계열 | 0단계 확인. 안 되면 태그를 내려 맞춤 |
| 기본 feature에 skia 유입 | `renderer/skia/`, `native-skia` | `--no-default-features` 고정 + CI에서 **링크 라이브러리 목록 검사** |
| 98% 범위에서 조판이 느려 편집이 안 됨 | 쪽이 많을수록 재조판 비용 증가 | 증분 조판(5.2절) + 승격 로그로 병목을 숫자로 특정 |
| 범위 확산 | 브라우저 유튜브 사례 | **원장에 없는 기능은 만들지 않습니다.** 새 요구는 원장에 행을 추가하고 커버리지를 다시 계산한 뒤 착수 |
| 릴리즈 과다 | 회고 3절 1항 — 가장 비쌌던 실패 | DiagLog를 1단계에 전부. 릴리즈 사유 기준(플레이북 7.4) |
| 단계가 길어 중간에 쓸 수 없음 | 7단계 구성 | **2·4단계 끝에 각각 "실용 지점"**을 둡니다 — 2단계 끝에 뷰어로 쓸 수 있고, 4단계 끝에 공문 고쳐 저장까지 됩니다 |

---

## 15. 검증 순서 (매 단계 공통)

1. **컨테이너**: `cargo test`, 샘플 전수 변환·편집·저장·재파싱 성공 수 전후 비교, 대표 쪽 PNG 눈 확인.
2. **망가뜨린 입력 60개 이상**: 멈춤·시간 초과·크래시 0.
3. **PC 기준 대조**: 한컴/PC 변환 PDF와 쪽 수·쪽별 차이 비율을 **표로**. (한컴 뷰어는 정답 화면으로만 쓰고 엔진을 가져오지 않습니다.)
4. **기능 원장 대조**: 그 단계에 배정된 기능 ID를 **하나씩 켜서 확인**하고 원장에 ✓를 채웁니다.
5. **CI**: `macos-15` + Xcode 16. REST 디스패치
   `gh api -X POST repos/sojubada/HWP4tvOS/actions/workflows/build.yml/dispatches -f ref=main -f "inputs[make_release]=true" -f "inputs[release_note]=..."`.
   push로 생긴 중복 실행은 취소. 브리징 헤더에 `<stdint.h>`·`<sys/types.h>` 포함.
6. **기기**: 체크리스트 결과를 `docs/RELEASE_*.md`에 — 기능 ID별 커밋, 되돌리는 순서, 끄는 스위치, 로그에서 볼 단서.

---

## 16. 문서 운영 (검토의견 반영)

설계서·계획서를 **Google Docs로 미러링**해 웹에서 항목별 댓글·검토·이력 관리를 합니다. 거기서 얻은 것과 지킬 것:

1. **2단계 생성 절차**: 빈 문서를 먼저 만들어 식별자를 확보하고, 그 뒤에 구조화된 본문(제목 계층·표·코드블록·인용)을 한 번에 넣습니다. 한 번에 만들려 하면 레이아웃이 깨집니다.
2. **원본은 프로젝트 문서(`claude/*.md`)입니다.** Google Docs는 **검토용 사본**입니다. 어긋남을 막기 위해:
   - 사본 머리에 `원본: claude/hwpedit-tvos-design.md · 반영 기준일 YYYY-MM-DD`를 적습니다.
   - 댓글로 받은 수정은 **원본 .md를 고치고 사본을 다시 만듭니다.** 사본을 직접 고쳐 쓰지 않습니다.
   - 단계가 끝날 때마다(릴리즈마다) 사본을 갱신합니다. 중간에는 갱신하지 않습니다.
3. 표·코드블록은 Google Docs 네이티브 서식으로 변환해 댓글이 셀·줄 단위로 붙게 합니다.
4. 설계서와 계획서는 **각각 독립 문서**로 둡니다. 합치면 승인 단위가 흐려집니다.

---

## 17. 샘플 자료

| 묶음 | 용처 |
|---|---|
| rhwp 저장소 `samples/`(hwp·hwpx 수백 개, 일부 PDF 정답) | 회귀 판정 기준 |
| **Rob의 실제 문서 20개 이상** — 공문, 계약서, 계획서, 표 많은 문서, 양식(누름틀), 그림·도형 있는 문서, 각주 있는 문서, 다단 문서, 수식 있는 문서 | 편집 대상 현실성. **없으면 품질 판정 기준이 없습니다** |
| 춘천시 계획서, 월성 hwp, NDA (Argo 쪽 수 불일치 이력) | 글자 폭 보정 효과 확인 |
| 망가뜨린 파일 60개 이상 | 안정성 |

> 샘플은 **읽기만** 합니다. 남의 바이너리·스크립트는 실행하지 않습니다. 벤더링한 외부 코드는 맥에서 빌드하지 않고 컨테이너·CI에서만 빌드합니다.
