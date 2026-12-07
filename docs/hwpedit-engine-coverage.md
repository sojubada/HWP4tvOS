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

> **2026-12-06 2차 개정.** 검토에서 "349/403과 342/395가 어긋난다"는 지적이 있었고, 맞습니다.
> 두 값이 **우연히 둘 다 86.6%로 반올림**됐을 뿐 서로 다른 집합이었고, 제가 쓴 "중복 보정 21건"은
> 근거가 없었습니다. 한쪽에 맞추지 않고 **원장에서 다시 셌습니다.**

### 2.1 먼저 분모가 틀렸습니다

원장은 스스로 "412항목"이라고 적어 왔지만, 표에서 **실제로 ID가 붙은 항목은 346개**입니다.
나머지 66건은 `FL-16~28`·`ED-29~34`·"나머지" 같은 **서술행에 묻혀 ID가 없습니다.**

**ID가 없는 항목은 추적도 검증도 체크도 할 수 없습니다.** 셀 수 없는 것을 분모에 넣은 것이
두 숫자가 어긋난 뿌리입니다. 그래서 **ID가 붙은 346개를 기준**으로 바꿉니다.

| 군 | ID 수 | E | E+ | A | N |
|---|---|---|---|---|---|
| FL | 30 | 29 | | | 1 |
| ED | 34 | 29 | | 5 | |
| CH | 36 | 33 | 3 | | |
| PA | 30 | 28 | 2 | | |
| ST | 14 | 11 | | | 3 |
| TB | 42 | 41 | 1 | | |
| OB | 46 | 44 | | | 2 |
| EQ | 8 | 8 | | | |
| CT | 14 | 5 | | | 9 |
| PG | 38 | 36 | | | 2 |
| IN | 26 | 21 | | | 5 |
| RV | 5 | 4 | | | 1 |
| TL | 7 | 3 | | 4 | |
| VW | 9 | 2 | | 7 | |
| SC | 2 | 1 | | | 1 |
| AP | 5 | | | 5 | |
| **합계** | **346** | **295** | **6** | **21** | **24** |

### 2.2 산술 (검산 포함)

```
분모   = ID 행 346 − X군 행 5  = 341
분자   = 341 − Y군 27          = 314
커버리지 = 314 / 341            = 92.1%

(X군 행 5 = ST-08 · ST-13 · ST-14 · SC-02 · OB-44(3차원 효과). X-10은 FL-07 행 안의 단서라 행이 사라지지 않는다.
 2026-12-07: 행 단위 Y군 표시로 93.9%, 이어서 범위 행 110항목을 펴면서 Y군 6건·X군 1건이 더 드러나 92.1%.)
```

### 2.3 숫자가 올라간 이유를 분명히 해 둡니다

86.6% → 93.9%는 **없던 기능이 생긴 것이 아니라, 셀 수 없는 68건을 분모에서 뺐기 때문**입니다.
그래서 **하한도 같이 적습니다.**

| 기준 | 값 | 뜻 |
|---|---|---|
| ID 붙은 341 기준 | **92.1%** | 지금 추적·검증할 수 있는 범위 안에서의 값 |
| **12절에 묶인 68건**을 전부 미구현으로 치는 하한 | **76.8%** | 가장 보수적인 값 |
| 실제 | 그 사이 | 66건 대부분이 각 군의 하위 속성이라 소속 군의 비율을 따를 것으로 본다 |

**할 일**: 66건에 단계마다 ID를 붙여 원장에 편입하고, 그때 다시 셉니다.
**지금 쓸 숫자는 `314 / 341 = 92.1% (ID 기준)`이고, 하한 76.8%를 함께 적습니다.**

### 2.4 빚이 어디 있는지 정확히 짚었습니다

절 제목이 주장하는 수와 실제 ID 수를 전수 대조했습니다.

| | 주장 | 실제 ID | 차이 |
|---|---|---|---|
| FL·ED·CH·PA·ST·TB·OB·EQ/CT·PG·IN (10개 군) | 318 | **318** | **0** |
| **12절 RV·TL·VW·SC·AP** | 96 | **28** | **68** |

**다른 군은 하나도 어긋나지 않습니다.** 빚은 12절 한 곳이고, 68건입니다.
`FL-16~28` 같은 묶음 행은 이미 범위로 세고 있었으므로 **개별 행으로 펴도 항목 수는 변하지 않습니다**
(2026-12-07 FL 전개로 확인). 바뀌는 것은 추적 가능성입니다.

## 3. 없는 것 24건 — 어떻게 할지

### 3.1 새로 만들어야 하고, 품이 큰 것 (1건)

| 기능 | 왜 큰가 | 판단 |
|---|---|---|
| **ED-23 한자 변환** | 엔진에 없고 **한자 사전**이 필요하다. 유니코드 한중일 통합한자 ↔ 한글 독음 표가 있어야 하고, 단어 단위 변환은 사전 품질이 곧 기능 품질이다 | **7단계로 미루고, 범위를 좁힌다** — 글자 단위 변환 + 사용자가 고르는 목록만. 공개 사전(libhangul 등) 라이선스 확인 후 결정 |

### 3.2 엔진에 없지만 앱에서 만드는 것 (A 21건에 포함)

ED-05 열 블록 · ED-15 정규식 찾기 · ED-16 서식 찾아바꾸기 · ED-25 상용구 · **ED-23 한자 변환(범위 축소)** ·
TL 4건 · VW 7건 · AP 5건.
→ `get_text_range`·`get_char_shape_runs`·`search_all_text` 로 조회하고 우리가 판단해 `replace_*` 를 부릅니다. **분자에 넣습니다.**

### 3.3 Y군(8단계 이후) — 19건

| 기능 | 이유 |
|---|---|
| CT 차트 만들기·종류·축·범례·계열·라벨 (9) | 엔진이 **데이터 읽기·쓰기만** 한다. 차트 생성기를 우리가 만드는 것은 이 앱의 본연 기능이 아니다 |
| IN-10·11 차례 만들기·차례 코드 (2) | 엔진에 없다. 개요 조회는 있으니 8단계에 재검토 |
| IN-05 상호 참조 (1) | 엔진에 없다 |
| OB-22 글맵시 (1) | 이미 Y군 |
| RV-01·02 변경 내용 수락·거부 (2) | 표시는 되나 편집이 없다. 이미 Y군 |
| PG-18 세로쓰기 편집 (1) | 모델엔 있으나 편집 API가 없다. 보기는 된다 |

### 3.4 X군(범위 밖) 추가 — 5건, 항목을 하나씩 적습니다

| 새 ID | 원장 항목 | 이유 |
|---|---|---|
| **X-10** | **FL-07** 가져오기 중 **docx·rtf** | **Argo가 docx를 담당한다**(설계 2.2절). txt 가져오기는 되므로 FL-07 전체가 아니라 이 두 형식만 범위 밖 |
| **X-11** | **ST-08** 스타일 가져오기(다른 문서) | 엔진에 없고 쓰임이 적다 |
| **X-12** | **ST-13** 스타일 사용처 찾기 | 〃 |
| **X-13** | **ST-14** 스타일 충돌 보고 | 〃 |
| **X-14** | **SC-02** 개인정보 찾아 가리기 | 엔진에 없다. 찾아 바꾸기로 대신한다 |

> **FL-08 내보내기는 X군이 아닙니다.** PDF·txt·그림은 되고 **docx만** 안 되므로, 항목은 살리고
> "docx 내보내기는 Argo" 라는 단서를 원장 비고에 답니다. 항목 하나를 통째로 빼면 되는 것까지 잃습니다.

---

## 4. 이 대조가 바꾸는 것

| # | 바뀌는 곳 | 내용 |
|---|---|---|
| 1 | 기능 원장 0절 | 분모를 **ID 342개**로. 커버리지 **321/342 = 93.9%**, 하한 **78.3%** 병기. 숫자를 원장에서 계산해 검산까지 싣는다 |
| 2 | 기능 원장 X·Y군 | X군 9 → **14건**(추가 5건을 X-10~14로 하나씩 명시), Y군 → **19건** |
| 3 | 기능 원장 12절 | **ID 없는 68건에 단계마다 ID를 붙인다.** 원장의 유일한 빚이다. 절차는 원장 0절에 넣었다 |
| 3b | 기능 원장 13절 | ~~6단계 쏠림~~ **완료(2026-12-07)** — 범위 행 10개 110항목을 펴고 6→7 45건·5→4 22건을 옮겨 **6단계 123 → 78건**. 범위 행은 이제 0개다. 다만 5·6을 한 릴리즈로 묶으면 146건이라 **분리를 권한다** |
| 4 | 계획 5·6단계 | 할 일이 **'만들기'가 아니라 '노출하기'** 로 바뀐다 |
| 5 | 설계 4절 | E+ 6건의 입구를 연다 — `parse_char_shape_mods` 에 `charSpacing`·`charRatio`·`baselineOffset` 추가가 첫 작업 |
| 6 | 설계 2.2절 | docx·rtf **가져오기**는 범위 밖(Argo). **내보내기는 PDF·txt·그림만** |
| 7 | 원장 12절 | **RV-01(변경 내용 표시)은 7단계, RV-02(수락·거부)는 Y군** — 엔진이 읽기만 되므로 둘을 갈라 적는다 |
| 8 | 원장 14절 | **단축키 충돌 셋을 푼다**(아래 4.1) |

### 4.1 단축키 충돌 — 검토에서 지적된 것

| 충돌 | 전 | 후 | 왜 |
|---|---|---|---|
| **⌘G** | ED-28 찾아가기 **와** OB-15 묶기 | **⌘G = 찾아가기 하나만.** 묶기·풀기는 **⌃G·⌃⇧G** | 문맥(개체 선택 중이냐)으로 가르는 방식은 리모컨·마우스가 섞인 환경에서 오동작의 원천이다. **문맥 분기 대신 키를 분리한다** |
| **⌘`** | FL-15 탭 전환 | **1단계 탐침 확인 대상**. 안 오면 **⌘⇧] · ⌘⇧[** | 백틱은 시스템·입력기 전환과 겹칠 여지가 있다. 추측하지 말고 전수표에서 확인한다 |
| **⌘⇧Z** | ED-11 다시 실행 | 그대로 두되 **⌘Y 도 함께** 받는다 | 키보드에 따라 ⌘⇧Z 가 안 오는 사례 대비 |

> 원칙: **같은 키에 문맥별로 다른 기능을 걸지 않습니다.** 한글 원래 단축키를 지키는 것보다
> 어긋나지 않는 것이 우선입니다. 바꾼 키는 `AP-04 단축키 설명서`에 원장에서 자동 생성됩니다.

## 5. 한 줄 정리

**엔진이 덮는 범위는 생각보다 넓고(295항목이 호출만 하면 된다), 모자란 곳은 좁고 뚜렷합니다(차트 생성·차례·상호참조·한자).**
2~6단계의 일은 엔진을 만드는 것이 아니라 **이미 있는 것을 애플TV 쪽으로 꺼내 오는 것**입니다.

숫자는 네 번 바뀌었습니다 — **98.0%(추정) → 86.6%(엔진 대조) → 94.4%(분모 교정) → 93.9%(행 단위 Y군) → 92.1%(범위 행 전개)**.
마지막 변화는 기능이 늘어서가 아니라 **셀 수 없는 66건을 분모에서 뺐기 때문**이고, 그래서
**하한 76.8%를 늘 함께 적습니다.** 12절 68건에 ID를 붙이기 전까지 이 범위가 정직한 표현입니다.
