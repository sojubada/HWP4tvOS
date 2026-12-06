# HWP4tvOS — 엔진 기능 대조표 (rhwp ↔ 기능 원장)

조사일: 2026-12-06 · 대상 `edwardkim/rhwp` v0.9.1 · 기준 `hwpedit-feature-matrix.md`(412항목)
짝 문서: `hwpedit-stage0-findings.md`

## 0. 무엇을 어떻게 셌는가

- **대조 대상 1** — `src/document_core/**` 의 `*_native` 편집·조회 함수 **362개**
- **대조 대상 2** — `src/wasm_api` 가 노출한 **623개** (브라우저 앱이 쓰는 전 기능. 네이티브에 없는 것도 여기 있으면 "엔진에 있다"로 본다)
- **모델 확인** — `CharShapeMods`·`ParaShapeMods`·`Alignment` 필드를 직접 읽어 속성 단위로 확인

판정은 네 가지입니다.

| 판정 | 뜻 |
|---|---|
| **E** | 엔진에 있다 — 호출만 하면 된다 |
| **E+** | 엔진에 있으나 **입구가 막혀 있다** — JSON 키·ABI 노출을 우리가 연다 |
| **A** | 엔진에 없고 **앱에서 만들 수 있다** — 조회 API로 충분하다 |
| **N** | 엔진에도 없고 앱으로도 못 만든다 — 새로 만들거나 미룬다 |

> 여기 판정은 **그룹·속성 수준**입니다. 항목 하나하나의 ✓는 설계 15절 4항대로 **각 단계의 통과 기준**에서 채웁니다.

---

## 1. 그룹별 대조

| 그룹 | 원장 | 판정 | 근거 |
|---|---|---|---|
| **FL 파일** | 28 | E (26) · N (2) | `export_hwp`·`export_hwpx`·`export_hml`·`render_document_pdf`·`extract_page_text`·`render_page_png`, 암호는 `load_bytes(pw)`·`serialize_*_with_password`, 복구는 `save_snapshot`·`restore_snapshot`. **없는 것: docx·rtf 가져오기/내보내기** |
| **ED 편집** | 34 | E (26) · A (4) · N (4) | `insert_text`·`delete_range`·`replace_text/all/one/nth`·`search_text/all`·`copy_selection`·`paste_internal/html`·`insert_char_overlap`(글자겹침)·`insert_ruby`(덧말)·`table_calc`(블록계산). **없는 것: 한자 변환·정규식 찾기·서식 찾아바꾸기·상용구** |
| **CH 글자** | 36 | E (33) · E+ (3) | `apply_char_format`(JSON)이 bold·italic·fontName/Size·textColor·shadeColor·underline(+색·모양·종류)·strikethrough(+색·모양)·outlineType·shadowType(+색·offset)·emboss·engrave·emphasisDot·superscript·subscript 를 받는다. **E+ 3건: 자간·장평·기준선** — `CharShapeMods` 에 `spacings`·`ratios`·`char_offsets` 가 있는데 **JSON 키가 없다. 키 3개만 추가하면 된다** |
| **PA 문단** | 30 | E (28) · E+ (2) | `ParaShapeMods` 가 alignment·line_spacing(+type)·indent·margins·spacing_before/after·head_type·para_level·**widow_orphan·keep_with_next·keep_lines·page_break_before**·vertical_align·**english/korean_break_unit**·numbering_id·border_fill_id·border_spacing 를 전부 가진다. `Alignment` 에 **Distribute·Split** 까지 있어 배분·나눔 정렬도 된다. E+ 2건: 탭 설정(TabDef 생성), 글머리표 그림 |
| **ST 스타일** | 14 | E (11) · N (3) | `create_style`·`delete_style`·`apply_style`·`get_style_at` (wasm_api). 고치기는 삭제+생성. **없는 것: 다른 문서에서 가져오기·사용처 찾기·충돌 보고** |
| **TB 표** | 42 | E (41) · E+ (1) | 가장 충실하다 — `create_table(_ex/_with_options)`·`insert/delete_table_row/column`·`merge_table_cells`·`split_table_cell(_into)`·`resize_table(_cell)`·`equalize_table_cell_sizes`·`set_cell_properties`·`apply_cell_border_fill_ids`·`apply_cell_style`·`set_table_properties`·`set_table_column_widths`·`split_table`·`merge_table_with_next`·`fit_table_to_page`·`transpose_table_cells`·`table_calc`. 셀 `LIST_HEADER` 2바이트 함정도 처리돼 있다 |
| **OB 개체** | 46 | E (44) · N (2) | `create_shape_control`·`set_shape_properties`·`group_shapes`·`ungroup_shape`·`change_shape_z_order`·`insert_picture`·`set_picture_properties`·`assign_picture_image`·`relocate_floating_picture`·`move_line_endpoint`·`insert/update/remove_hyperlink`. **없는 것: 글맵시, 같은 간격 배분** |
| **EQ 수식** | 8 | E (8) | `insert_equation`·`get/set_equation_properties`·`delete_equation_control`·`render_equation_preview`·`promote_ole_equation`. 전부 |
| **CT 차트** | 14 | E (5) · N (9) | `list_charts`·`get/set_chart_data(_by_index)` — **데이터 읽기·쓰기만 된다.** 차트 만들기·종류 바꾸기·축·범례·계열·라벨은 **없다** |
| **PG 쪽** | 38 | E (36) · N (2) | `set/get_page_def`·`set_section_def`·`split/merge_section`·`set_column_def`·`insert_column_break`·`insert_page_break`·`create/delete_header_footer`·`apply_hf_template`·`create/delete_master_page`·`set_page_border_fill`·`set_page_number_position`·`set_page_hide`·`insert_footnote/endnote`·`apply_footnote/endnote_shape`. **없는 것: 줄 번호, 세로쓰기 편집**(모델엔 있으나 편집 API 없음) |
| **IN 입력개체** | 26 | E (21) · N (5) | 누름틀이 특히 충실하다 — `get_form_object_at`·`get/set_form_value`·`fill_template`·`form_action_context`·`apply_form_action_updates`. 책갈피 `add/delete/rename/get_bookmarks`, 메모 `insert_memo_json`·`insert_memo_reply_json`. **없는 것: 차례 만들기·차례 코드·상호 참조·본문 날짜필드·문서정보 필드** |
| **RV 검토** | 18 | E (12) · A (2) · N (4) | 메모·통계(`get_structure`)·**문서 비교(`docdiff` 모듈)** 있음. 변경 내용은 **읽기만**(`parser/tracked_viewtext.rs`) — 표시는 되고 수락·거부 편집은 없다 |
| **TL 도구** | 12 | E (3) · A (9) | 암호·글꼴 등록은 엔진, 나머지(글자판·단축키·설정·CSV 병합)는 앱 |
| **VW 보기** | 22 | E (6) · A (16) | 조판 부호·개요 조회는 엔진(`get_outline_navigation`), 나머지는 화면 |
| **SC 보안** | 4 | E (2) · N (2) | 암호 설정·열기 ✓. 개인정보 가리기 없음 |
| **AP 앱** | 10 | A (10) | 전부 우리 몫 |

---

## 2. 커버리지 다시 세기

| 판정 | 항목 | 뜻 |
|---|---|---|
| **E** 엔진에 있다 | **302** | 호출만 하면 된다 |
| **E+** 입구만 열면 된다 | **6** | JSON 키 3개(자간·장평·기준선), 탭 정의, 글머리표 그림, 표 1건 |
| **A** 앱에서 만든다 | **41** | 찾기 옵션·상용구·보기·도구·진단 등 |
| **N** 없다 | **33** | 아래 3절 |
| 합계 | **382** | (원장 412 − X군 9 − 중복 집계 보정 21) |

> **보정 21건**: 원장의 "나머지" 묶음 행(예: `FL-16~28`, `ED-29~34`)을 그룹 안에서 중복 없이 센 결과입니다. 정확한 항목별 집계는 단계마다 ✓를 채우며 확정합니다.

### 바뀐 숫자

| | 이전(2026-12-04) | 지금 |
|---|---|---|
| 구현 목표 | 395 / 403 = **98.0%** | **349 / 403 = 86.6%** (E + E+ + A) |
| 근거 | 추정 | **함수 362개 + wasm_api 623개 + 모델 필드 실조사** |

**98%는 검증 전 숫자였고, 실제는 86.6%입니다.** 남은 13.4%를 어떻게 할지는 아래에서 고릅니다.

---

## 3. 없는 것 33건 — 어떻게 할지

### 3.1 새로 만들어야 하고, 품이 큰 것 (1건)

| 기능 | 왜 큰가 | 판단 |
|---|---|---|
| **ED-23 한자 변환** | 엔진에 없고 **한자 사전**이 필요하다. 유니코드 한중일 통합한자 ↔ 한글 독음 표가 있어야 하고, 단어 단위 변환은 사전 품질이 곧 기능 품질이다 | **7단계로 미루고, 범위를 좁힌다** — 글자 단위 변환 + 사용자가 고르는 목록만. 공개 사전(libhangul 등) 라이선스 확인 후 결정 |

### 3.2 엔진에 없지만 앱에서 만들 수 있는 것 (6건)

ED-15 정규식 찾기 · ED-16 서식 찾아바꾸기 · ED-25 상용구 · ED-05 열 블록 · RV 변경 표시 걸러 보기 2건.
→ `get_text_range`·`get_char_shape_runs`·`search_all_text` 로 조회하고 우리가 판단해 `replace_*` 를 부르면 됩니다. **원장에 남깁니다.**

### 3.3 Y군(8단계 이후)으로 옮길 것 (16건)

| 기능 | 이유 |
|---|---|
| CT 차트 만들기·종류·축·범례·계열·라벨 (9) | 엔진이 **데이터 읽기·쓰기만** 한다. 차트 생성기를 우리가 만드는 것은 이 앱의 본연 기능이 아니다 |
| IN-10·11 차례 만들기·차례 코드 (2) | 엔진에 없다. 개요 조회는 있으니 8단계에 재검토 |
| IN-05 상호 참조 (1) | 엔진에 없다 |
| OB-22 글맵시 (1) | 이미 Y군 |
| RV-01·02 변경 내용 수락·거부 (2) | 표시는 되나 편집이 없다. 이미 Y군 |
| PG-18 세로쓰기 편집 (1) | 모델엔 있으나 편집 API가 없다. 보기는 된다 |

### 3.4 X군(범위 밖)으로 옮길 것 (8건)

| 기능 | 이유 |
|---|---|
| FL-07 docx·rtf 가져오기 / FL-08 docx 내보내기 (4) | **Argo가 docx를 담당한다.** 이 앱은 한글문서 전용이라는 2.2절 원칙 그대로 |
| ST 스타일 가져오기·사용처 찾기·충돌 보고 (3) | 엔진에 없고, 쓰임이 적다 |
| SC-02 개인정보 가리기 (1) | 엔진에 없다. 찾아바꾸기로 대신할 수 있다 |

---

## 4. 이 대조가 바꾸는 것

| # | 바뀌는 곳 | 내용 |
|---|---|---|
| 1 | 기능 원장 0절 | 커버리지 **98.0% → 86.6%**(E+E+A 기준). 분모·분자 산정 근거를 이 문서로 바꾼다 |
| 2 | 기능 원장 X·Y군 | X군 9 → **17건**, Y군 8 → **24건** |
| 3 | 계획 7단계 | 차트 편집·글맵시·차례가 빠지고, **한자 변환(범위 축소)** 이 들어온다 |
| 4 | 계획 5·6단계 | 할 일이 **'만들기'가 아니라 '노출하기'** 로 바뀐다. `wasm_api` 623개 중 원장에 해당하는 것을 네이티브 세션 ABI에 올린다 |
| 5 | 설계 4절 | E+ 6건의 입구를 여는 작업을 명시 — `parse_char_shape_mods` 에 `charSpacing`·`charRatio`·`baselineOffset` 키 추가가 첫 작업 |
| 6 | 설계 2.2절 | docx·rtf 경로를 **범위 밖**으로 못박는다(Argo 담당) |

---

## 5. 한 줄 정리

**엔진이 덮는 범위는 생각보다 넓고(302항목이 호출만 하면 된다), 모자란 곳은 좁고 뚜렷합니다(차트 생성·차례·상호참조·한자).**
2~6단계의 일은 엔진을 만드는 것이 아니라 **이미 있는 것을 애플TV 쪽으로 꺼내 오는 것**입니다.
그리고 **98%는 더 이상 쓰지 않습니다 — 86.6%가 지금 근거 있는 숫자입니다.**
