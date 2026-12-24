# HWP4tvOS — 기능키 아이콘 규격 + 매핑표 **v2.1 (통합본)**

작성: 2026-12-04 · 개정: 2026-12-07 · 기준표: `hwpedit-feature-matrix.md` · 이전의 `hwpedit-icon-mapping.md`를 8절로 합쳤다

## 0. v1 → v2 — 손으로 그리지 않습니다

v1은 205개를 전부 손으로 그리는 설계서였습니다. 제미나이가 그린 첫 장(`ic.pa.align`)을 보고 방향을 바꿨습니다.

| | v1 | v2 |
|---|---|---|
| 방식 | 205개 전부 자작 | **세트에서 198개 + 자작 7개** |
| 격자 | 96 viewBox / 선 6 | **24 viewBox / 선 2** (세트의 격자를 그대로 씀) |
| 일관성 | 뼈대 9개로 사람이 맞춤 | 한 디자이너가 5,525개를 같은 규칙으로 그린 세트 |
| 드는 일 | 205장 작화 + 검수 | 매핑 확정 + 자작 7장 |

### v1 첫 장에서 확인한 것

받은 `ic.pa.align.svg`는 **기하는 정확했습니다** — 네 줄의 길이·위치가 설계서 값(60·44·60·38, y=24·42·60·78)과 일치했습니다. 다만 두 가지가 어긋났습니다.

1. `stroke-linecap="round" stroke-linejoin="round"` **누락** — 선 끝이 각지게 나옵니다. 함께 보내 주신 그림은 끝이 둥글었는데, 그건 **SVG를 그린 결과가 아니라 따로 만든 이미지**였습니다. 둘이 다릅니다.
2. 파일명이 `ic.pa.align` — 체크리스트에 그런 ID는 없습니다. 내용은 `ic.pa.alignl`(왼쪽 정렬)입니다.

즉 **사람이 205번 반복하면 반드시 생기는 종류의 어긋남**이고, 이것이 세트를 쓰기로 한 이유입니다.

---

## 1. 채택한 세트

**Tabler Icons 3.55.0 — MIT 라이선스**, outline 5,525개. `https://tabler.io/icons`

| 세트 | 라이선스 | 수량 | 형식 | 판정 |
|---|---|---|---|---|
| **Tabler** | **MIT** | 5,525(outline) | 24 격자·선 2·둥근 끝·`currentColor` | **채택.** 문서 편집에 필요한 표·정렬·서식·개체 아이콘이 가장 넓다 |
| Lucide | ISC | 2,502 | 같은 계열(Feather 후손) | 보조. Tabler에 없으면 여기서 찾는다(조형이 섞여도 티가 적다) |
| Material Symbols | Apache-2.0 | 많음 | 채움 위주 | 제외 — 채움과 선이 섞이면 일관성이 깨진다 |
| Phosphor | MIT | 많음 | 6가지 굵기 | 제외 — 굳이 바꿀 이유 없음 |
| Font Awesome Free | CC BY 4.0 | 보통 | — | 제외 — **표시 의무**가 붙는다 |

### 1.1 라이선스 지킬 것

- MIT는 **저작권 표시와 허가문을 함께 배포**해야 합니다. 원문을 `HWP4tvOS/Resources/icons/LICENSE-tabler.txt`에 넣었습니다. **지우지 마십시오.**
- 앱 안 `도움말 → 사용한 공개 소프트웨어`에 Tabler Icons(MIT, © 2020-2026 Paweł Kuna) 한 줄을 넣습니다.
- 아이콘을 고쳐 쓰는 것은 MIT에서 허용됩니다. 고친 파일도 같은 표시를 유지합니다.

---

## 2. 규격 (자작 7개도 이 규격으로)

```svg
<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24"
     fill="none" stroke="currentColor" stroke-width="2"
     stroke-linecap="round" stroke-linejoin="round">
  <!-- 글리프: 2 ~ 22 안쪽 -->
</svg>
```

| 항목 | 값 | 환산 |
|---|---|---|
| 작화 격자 | **24 × 24** | 세트와 같음 |
| 선 굵기 | **2** | 표시 크기 48pt에서 **4pt = 2.54mm** |
| 안전 여백 | 2 | 글리프는 2~22 안쪽 |
| 표시 크기 | 48pt | 55인치 4K에서 30mm |
| 포커스 판 | 72pt | 46mm |

**왜 2.54mm인가**: 55인치 4K에서 1pt ≈ 0.634mm이고, 3m 거리에서 또렷이 가르는 선의 하한이 1.5~2mm입니다. 세트의 기본 굵기를 그대로 쓰면 2.54mm가 나와 하한을 넉넉히 넘습니다. **굵기를 건드리지 마십시오** — 세트의 시각 균형이 그 값으로 맞춰져 있습니다.

### 2.1 손대지 말 것

- 색을 박지 않습니다(`currentColor`만). 색은 앱이 상태에 따라 넣습니다(3절).
- `transform`·`opacity`·`filter`·`<text>`를 쓰지 않습니다.
- 좌표를 다시 재지 않습니다. 세트 파일을 **그대로** 씁니다.
- 저장소에 넣을 때 편집기 메타(`class`, 투명 바탕 사각)만 지웁니다 — 이미 지워서 넣었습니다.

---

## 3. 색·상태 (앱이 입히는 값 — 파일에는 넣지 않음)

| 상태 | 글리프 | 배경 판 |
|---|---|---|
| 보통 | `#E6E6EB` | 없음 |
| 포커스(리모컨) | `#141418` | `#FFFFFF`, 반경 12, 72pt · 확대 1.06배 + 들림 |
| 마우스 올림 | `#FFFFFF` | `#2A2A32` |
| 켜짐(토글 on) | `#FFFFFF` | `#2F6FED` |
| 비활성 | `#E6E6EB` 36% | 없음 |
| 위험(지우기) | `#FF5B5B` | 포커스 시 `#FF5B5B` 판 + 글리프 `#141418` |
| 패널 배경 | — | `#141418` |

- 강조색은 `#2F6FED` **한 가지만** 씁니다. 군마다 다른 색을 쓰지 않습니다.
- **토글 켜짐은 모양을 바꾸지 않고 배경 판 색으로만** 나타냅니다. 모양을 바꾸면 다른 기능으로 읽힙니다.

---

## 4. 매핑 원칙

전체 **212개 = 세트 205 + 자작 7**. 전체 표는 **8절**이고, 파일은 이미 저장소에 들어 있습니다.

> **2026-12-07 추가 4개** — 원장 12절에 ID가 붙으면서 필요해진 것들입니다.
> `ic.rv.memoadd`(Tabler `message-plus`) · `ic.rv.memodel`(`message-minus`) ·
> `ic.rv.next`(`chevron-right`) · `ic.rv.prev`(`chevron-left`).
> 나머지 신규 행(작업 창 탭·앱 내부 화면)은 아이콘을 두지 않습니다.

```
HWP4tvOS/Resources/icons/<그룹>/ic.<그룹>.<이름>.svg
HWP4tvOS/Resources/icons/LICENSE-tabler.txt
```

1. **서로 다른 기능은 서로 다른 그림.** 처음 매핑에서 31건이 겹쳤고, 한 화면(같은 리본 탭)에 같이 뜨는 것은 전부 다른 그림으로 바꿨습니다. 남긴 겹침 8건은 **같은 뜻이 다른 탭에 있는 것**입니다(예: 셀 채우기와 도형 채우기).
2. **뜻이 어긋나면 쓰지 않습니다.** `cell`(벌집)을 셀 블록 선택에, `table-shortcut`을 셀 보호에 쓰려다 뺐습니다.
3. 세트에 맞는 그림이 **없으면 억지로 끼우지 않고 자작**합니다(5절 7개).

---

## 5. 자작 7개 — 한글 고유 기능

세트에 대응하는 그림이 없는 것들입니다. 위 규격(24 격자·선 2·둥근 끝)으로 그렸고, 저장소에 들어 있습니다.

| 아이콘 ID | 기능 | 구성 |
|---|---|---|
| `ic.ed.hanja` | 한자 변환 | 한자 `字` — 갓머리(꼭지·가로획·좌우 내림) + 子 |
| `ic.ed.ruby` | 덧말(루비) | 본문 글자 위에 작은 글줄 |
| `ic.ch.emphasis` | 강조점 | 글자 획 3개 + 그 위 점 3개 |
| `ic.ch.outline` | 글자 외곽선 | 바깥 A + 속구멍 삼각 — 윤곽만 남은 글자 |
| `ic.pa.firstline` | 첫 줄 들여쓰기 | 글줄 4개 중 첫 줄만 들여씀 + 앞에 작은 꺾쇠 |
| `ic.pg.footnote` | 각주 | 쪽 1장 + 본문 위첨자 점 + 구분선 + 그 아래 주석 줄 |
| `ic.pg.endnote` | 미주 | **쪽 2장 겹침**(마지막 쪽) + 바닥에 주석 줄 — 각주와 한눈에 구분되게 |

> 각주·미주는 처음에 둘 다 "쪽 1장 + 줄"로 그렸다가 48pt에서 구분이 안 돼 미주를 쪽 2장으로 바꿨습니다. **자작 아이콘은 반드시 48pt로 렌더해 옆에 놓고 봅니다.**

---

## 6. 앞으로 기능이 늘면

1. 기능 원장에 행을 먼저 추가합니다(기능 ID 부여).
2. `HWP4tvOS/Resources/icons/` 아래 같은 그룹에 **Tabler에서 골라** 넣습니다. 세트는 `npm pack @tabler/icons`로 받습니다.
3. **이미 쓰는 그림인지 확인**합니다. 같은 탭에 같은 그림이 두 번 나오면 안 됩니다.
4. 맞는 것이 없으면 Lucide(ISC)에서 찾고, 그래도 없으면 2절 규격으로 자작합니다.
5. 48pt 어두운 배경에서 기존 아이콘과 나란히 놓고 봅니다. **8절 표에 행을 추가합니다.**

---

## 7. 검수 규칙

| # | 기준 |
|---|---|
| 1 | `viewBox="0 0 24 24"`, `stroke-width="2"`, `stroke-linecap/linejoin="round"` |
| 2 | `stroke="currentColor"`, `fill="none"` — 색값이 하나라도 있으면 반려(점·채움은 그 도형에만 `fill="currentColor"`) |
| 3 | `transform`·`opacity`·`filter`·`<text>` 없음 |
| 4 | 글리프가 2~22 안쪽 |
| 5 | 도형 7개 이하 |
| 6 | 파일명 = 아이콘 ID + `.svg`, 폴더 = 그룹 |
| 7 | 같은 리본 탭 안에 같은 그림이 두 번 나오지 않음 |
| 8 | 48pt 미리보기에서 무엇인지 구분됨 |
| 9 | `LICENSE-tabler.txt`가 함께 있음 |

검수용 대조표는 그룹마다 한 장씩 만들어 둡니다 — 96px 아이콘 + ID 라벨을 `#141418` 배경에 늘어놓은 PNG.

---

## 8. 매핑표 (212개)

출처가 `이름` 형태면 **Tabler Icons 3.55.0(MIT)** 의 `icons/outline/<이름>.svg` 입니다.
**자작**은 한글 고유 기능이라 세트에 대응하는 그림이 없어 같은 규격으로 그린 것입니다(5절).

> 2026-12-07: `FL-16~28` 전개로 **3개 추가** — `ic.fl.new`·`ic.fl.template`·`ic.fl.newtpl`


### ap

| 아이콘 ID | 출처 |
|---|---|
| `ic.ap.diag` | `activity` |
| `ic.ap.help` | `help-circle` |
| `ic.ap.mouse` | `mouse` |
| `ic.ap.probe` | `radar` |
| `ic.ap.verify` | `file-check` |

### ch

| 아이콘 ID | 출처 |
|---|---|
| `ic.ch.baseline` | `baseline` |
| `ic.ch.bold` | `bold` |
| `ic.ch.case` | `letter-case` |
| `ic.ch.clearfmt` | `clear-formatting` |
| `ic.ch.color` | `text-color` |
| `ic.ch.emboss` | `layers-difference` |
| `ic.ch.emphasis` | **자작** |
| `ic.ch.font` | `typography` |
| `ic.ch.fontsub` | `exchange` |
| `ic.ch.highlight` | `highlight` |
| `ic.ch.italic` | `italic` |
| `ic.ch.outline` | **자작** |
| `ic.ch.scale` | `arrows-horizontal` |
| `ic.ch.shadow` | `shadow` |
| `ic.ch.size` | `text-size` |
| `ic.ch.strike` | `strikethrough` |
| `ic.ch.sub` | `subscript` |
| `ic.ch.sup` | `superscript` |
| `ic.ch.tracking` | `letter-spacing` |
| `ic.ch.underline` | `underline` |

### ct

| 아이콘 ID | 출처 |
|---|---|
| `ic.ct.axis` | `chart-dots` |
| `ic.ct.data` | `table` |
| `ic.ct.insert` | `chart-bar` |
| `ic.ct.series` | `chart-infographic` |
| `ic.ct.type` | `chart-line` |

### ed

| 아이콘 ID | 출처 |
|---|---|
| `ic.ed.calc` | `calculator` |
| `ic.ed.colblock` | `layout-columns` |
| `ic.ed.copy` | `copy` |
| `ic.ed.cut` | `cut` |
| `ic.ed.erase` | `eraser` |
| `ic.ed.find` | `search` |
| `ic.ed.findfmt` | `zoom-replace` |
| `ic.ed.fmtcopy` | `brush` |
| `ic.ed.glossary` | `notebook` |
| `ic.ed.goto` | `target-arrow` |
| `ic.ed.hanja` | **자작** |
| `ic.ed.overlap` | `circles-relation` |
| `ic.ed.paste` | `clipboard` |
| `ic.ed.pastefmt` | `clipboard-typography` |
| `ic.ed.pastetext` | `clipboard-text` |
| `ic.ed.redo` | `arrow-forward-up` |
| `ic.ed.regex` | `regex` |
| `ic.ed.replace` | `replace` |
| `ic.ed.ruby` | **자작** |
| `ic.ed.select` | `select` |
| `ic.ed.symbol` | `math-symbols` |
| `ic.ed.undo` | `arrow-back-up` |

### eq

| 아이콘 ID | 출처 |
|---|---|
| `ic.eq.edit` | `math` |
| `ic.eq.palette` | `grid-dots` |

### fl

| 아이콘 ID | 출처 |
|---|---|
| `ic.fl.close` | `file-x` |
| `ic.fl.cloud` | `cloud-upload` |
| `ic.fl.export` | `file-download` |
| `ic.fl.import` | `file-import` |
| `ic.fl.info` | `file-info` |
| `ic.fl.lock` | `file-lock` |
| `ic.fl.lockset` | `lock-cog` |
| `ic.fl.new` | `file-plus` |
| `ic.fl.newtpl` | `layout-grid-add` |
| `ic.fl.print` | `printer` |
| `ic.fl.open` | `folder-open` |
| `ic.fl.recent` | `history` |
| `ic.fl.recover` | `restore` |
| `ic.fl.save` | `device-floppy` |
| `ic.fl.saveas` | `file-export` |
| `ic.fl.tabs` | `files` |
| `ic.fl.template` | `template` |

### in

| 아이콘 ID | 출처 |
|---|---|
| `ic.in.bookmark` | `bookmark` |
| `ic.in.datetime` | `calendar-time` |
| `ic.in.docfield` | `braces` |
| `ic.in.field` | `forms` |
| `ic.in.fieldlist` | `list-details` |
| `ic.in.fieldnew` | `square-plus` |
| `ic.in.memo` | `message-2` |
| `ic.in.symbolgroup` | `square-asterisk` |
| `ic.in.toc` | `article` |
| `ic.in.toccode` | `code` |
| `ic.in.xref` | `external-link` |

### ob

| 아이콘 ID | 출처 |
|---|---|
| `ic.ob.align` | `layout-align-left` |
| `ic.ob.arc` | `vector-bezier-arc` |
| `ic.ob.aspect` | `aspect-ratio` |
| `ic.ob.caption` | `text-caption` |
| `ic.ob.crop` | `crop` |
| `ic.ob.curve` | `vector-spline` |
| `ic.ob.distribute` | `layout-distribute-horizontal` |
| `ic.ob.ellipse` | `circle` |
| `ic.ob.fill` | `bucket-droplet` |
| `ic.ob.flip` | `flip-horizontal` |
| `ic.ob.group` | `box-multiple` |
| `ic.ob.image` | `photo` |
| `ic.ob.imgfx` | `photo-edit` |
| `ic.ob.line` | `line` |
| `ic.ob.link` | `link` |
| `ic.ob.ole` | `package` |
| `ic.ob.order` | `stack-2` |
| `ic.ob.polygon` | `polygon` |
| `ic.ob.props` | `adjustments` |
| `ic.ob.rect` | `rectangle` |
| `ic.ob.rotate` | `rotate` |
| `ic.ob.shadowfx` | `sparkles` |
| `ic.ob.shapes` | `shape` |
| `ic.ob.stroke` | `line-dashed` |
| `ic.ob.textbox` | `square-letter-t` |
| `ic.ob.ungroup` | `unlink` |
| `ic.ob.wordart` | `text-resize` |
| `ic.ob.wrap` | `text-wrap` |

### pa

| 아이콘 ID | 출처 |
|---|---|
| `ic.pa.alignc` | `align-center` |
| `ic.pa.aligndist` | `align-center-justified` |
| `ic.pa.alignj` | `align-left-justified` |
| `ic.pa.alignl` | `align-left` |
| `ic.pa.alignr` | `align-right` |
| `ic.pa.border` | `border-all` |
| `ic.pa.bullet` | `list` |
| `ic.pa.firstline` | **자작** |
| `ic.pa.indent` | `spacing-horizontal` |
| `ic.pa.keep` | `lock-square` |
| `ic.pa.keepnext` | `link-plus` |
| `ic.pa.leveldown` | `indent-increase` |
| `ic.pa.levelup` | `indent-decrease` |
| `ic.pa.linespace` | `line-height` |
| `ic.pa.number` | `list-numbers` |
| `ic.pa.outline` | `list-tree` |
| `ic.pa.shade` | `background` |
| `ic.pa.spacing` | `spacing-vertical` |
| `ic.pa.tabs` | `arrow-bar-to-right` |
| `ic.pa.widow` | `separator-horizontal` |

### pg

| 아이콘 ID | 출처 |
|---|---|
| `ic.pg.colbreak` | `separator-vertical` |
| `ic.pg.columns` | `columns-2` |
| `ic.pg.endnote` | **자작** |
| `ic.pg.fitpage` | `arrows-minimize` |
| `ic.pg.fitwidth` | `arrow-autofit-width` |
| `ic.pg.footer` | `layout-bottombar` |
| `ic.pg.footnote` | **자작** |
| `ic.pg.header` | `layout-navbar` |
| `ic.pg.linenum` | `number-123` |
| `ic.pg.margin` | `box-margin` |
| `ic.pg.master` | `layers-linked` |
| `ic.pg.orient` | `rotate-rectangle` |
| `ic.pg.pageborder` | `frame` |
| `ic.pg.pagebreak` | `page-break` |
| `ic.pg.pagenum` | `hash` |
| `ic.pg.pagenumhide` | `eye-off` |
| `ic.pg.pagenumstart` | `number-1` |
| `ic.pg.paper` | `file-description` |
| `ic.pg.section` | `layout-board-split` |
| `ic.pg.twopage` | `book` |
| `ic.pg.vertical` | `text-direction-ltr` |

### rv

| 아이콘 ID | 출처 |
|---|---|
| `ic.rv.accept` | `check` |
| `ic.rv.compare` | `versions` |
| `ic.rv.memoadd` | `message-plus` |
| `ic.rv.memodel` | `message-minus` |
| `ic.rv.memos` | `messages` |
| `ic.rv.next` | `chevron-right` |
| `ic.rv.prev` | `chevron-left` |
| `ic.rv.reject` | `x` |
| `ic.rv.stats` | `report-analytics` |
| `ic.rv.track` | `git-compare` |

### sc

| 아이콘 ID | 출처 |
|---|---|
| `ic.sc.privacy` | `shield-lock` |

### st

| 아이콘 ID | 출처 |
|---|---|
| `ic.st.apply` | `wand` |
| `ic.st.delete` | `trash` |
| `ic.st.edit` | `edit` |
| `ic.st.fromsel` | `copy-plus` |
| `ic.st.import` | `package-import` |
| `ic.st.list` | `layout-list` |
| `ic.st.new` | `square-rounded-plus` |
| `ic.st.reset` | `rotate-clockwise-2` |

### tb

| 아이콘 ID | 출처 |
|---|---|
| `ic.tb.autofill` | `arrow-autofit-down` |
| `ic.tb.border` | `border-outer` |
| `ic.tb.caption` | `text-caption` |
| `ic.tb.cellmargin` | `box-padding` |
| `ic.tb.cellsize` | `arrows-move` |
| `ic.tb.coladd` | `column-insert-right` |
| `ic.tb.coldel` | `column-remove` |
| `ic.tb.convert` | `exchange` |
| `ic.tb.diagonal` | `slash` |
| `ic.tb.equal` | `layout-distribute-vertical` |
| `ic.tb.fill` | `bucket-droplet` |
| `ic.tb.formula` | `math-function` |
| `ic.tb.insert` | `table-plus` |
| `ic.tb.merge` | `table-minus` |
| `ic.tb.protect` | `lock-square` |
| `ic.tb.repeathdr` | `freeze-row` |
| `ic.tb.rowadd` | `row-insert-bottom` |
| `ic.tb.rowdel` | `row-remove` |
| `ic.tb.selcell` | `table-dashed` |
| `ic.tb.split` | `table-row` |
| `ic.tb.style` | `palette` |
| `ic.tb.sum` | `sum` |
| `ic.tb.tablejoin` | `arrows-join-2` |
| `ic.tb.tablesplit` | `table-off` |
| `ic.tb.valign` | `box-align-top` |
| `ic.tb.wrap` | `text-wrap` |

### tl

| 아이콘 ID | 출처 |
|---|---|
| `ic.tl.autocorrect` | `text-grammar` |
| `ic.tl.fonts` | `file-typography` |
| `ic.tl.keyboard` | `keyboard` |
| `ic.tl.merge` | `arrows-join` |
| `ic.tl.settings` | `settings` |
| `ic.tl.shortcut` | `command` |

### vw

| 아이콘 ID | 출처 |
|---|---|
| `ic.vw.fullscreen` | `arrows-maximize` |
| `ic.vw.grid` | `grid-dots` |
| `ic.vw.marks` | `pilcrow` |
| `ic.vw.night` | `moon` |
| `ic.vw.outlineview` | `sitemap` |
| `ic.vw.pageoutline` | `border-corners` |
| `ic.vw.panel` | `layout-sidebar` |
| `ic.vw.para` | `line-dotted` |
| `ic.vw.ruler` | `ruler-2` |
| `ic.vw.zoomin` | `zoom-in` |
| `ic.vw.zoomout` | `zoom-out` |
