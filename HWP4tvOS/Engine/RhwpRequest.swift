import Foundation

/// 세션 ABI 요청 한 건.
///
/// 상류 `Request` 열거형은 이렇게 적혀 있다(bindings/Native/src/session.rs):
///
/// ```rust
/// #[serde(tag = "op", rename_all = "camelCase",
///         rename_all_fields = "camelCase", deny_unknown_fields)]
/// ```
///
/// 그래서 세 가지를 반드시 지켜야 한다.
///  1. 갈래 이름 키는 **`op`** 다(`type` 이 아니다).
///  2. 갈래 이름은 **소문자로 시작하는 낱말붙임**(`hitTest`, `prepareSave`)이다. `HitTest` 는 거부된다.
///  3. **모르는 필드가 하나라도 있으면 요청 전체가 거부된다.** 그래서 임의의 `params` 를 실어
///     보내는 "확장 요청" 통로를 두지 않았다. 요청을 늘리려면 상류 포크에 갈래를 더하고
///     여기에도 더한다(설계 4.3.1 격리 원칙).
///
/// 필드 이름도 낱말붙임이다 — `expectedRevision`·`preferredX`·`compositionId`·`maxBytes`.
public enum RhwpRequest: Encodable {
    // 정보
    case info
    case fontState

    // 좌표 ↔ 문서 (설계 5.3)
    case hitTest(page: UInt32, x: Double, y: Double)
    case caret(position: RhwpTextPosition)
    case selectionRects(selection: RhwpTextSelection)
    case moveVertical(position: RhwpTextPosition,
                      direction: RhwpVerticalDirection,
                      preferredX: Double?)

    // 편집 — 모두 expectedRevision 을 동반한다
    case beginEdit(selection: RhwpTextSelection, expectedRevision: UInt64)
    case executeCommand(command: RhwpEditCommand, expectedRevision: UInt64)
    case setSelection(selection: RhwpTextSelection, expectedRevision: UInt64)
    case replaceSelection(text: String, expectedRevision: UInt64)
    case pasteText(text: String, expectedRevision: UInt64)
    case pasteHtml(html: String, expectedRevision: UInt64)
    case copySelection(expectedRevision: UInt64)
    case cutSelection(expectedRevision: UInt64)

    // 한글 조합 (설계 8.3)
    //
    // beginComposition 은 **글자를 받지 않는다.** 조합을 열고 compositionId 를 돌려줄 뿐이고,
    // 글자는 updateComposition 으로 보낸다. 그 id 를 이후 요청에 같이 보내야 한다.
    case beginComposition(expectedRevision: UInt64)
    case updateComposition(compositionId: UInt64, text: String, expectedRevision: UInt64)
    case commitComposition(compositionId: UInt64, expectedRevision: UInt64)
    case cancelComposition(compositionId: UInt64, expectedRevision: UInt64)
    case focusLost(policy: RhwpCompositionFocusLoss, expectedRevision: UInt64)

    // 4단계 확장(포크 — rust/patch-rhwp.py). 글자·문단 모양은 코어 JSON(`{"bold":true}` 등)을 그대로 싣는다.
    case hwp4ApplyCharFormat(props: String, expectedRevision: UInt64)
    case hwp4ApplyParaFormat(props: String, expectedRevision: UInt64)
    case hwp4CharPropertiesAt(position: RhwpTextPosition)
    case hwp4FindText(query: String, from: RhwpTextPosition, forward: Bool, caseSensitive: Bool)
    case hwp4ReplaceAll(query: String, text: String, caseSensitive: Bool, expectedRevision: UInt64)
    /// 표 칸(cellPath 길이 1) 글 편집. kind: insert · replace · deleteBackward · deleteForward · split.
    case hwp4CellInfo(position: RhwpTextPosition)
    case hwp4CellEdit(position: RhwpTextPosition, kind: String, text: String, count: UInt32, merge: Bool,
                      expectedRevision: UInt64)
    case hwp4BodyCandidates
    /// 표 다루기. action: create(rows·cols, 본문 캐럿) · insertRowAbove · insertRowBelow · insertColLeft ·
    /// insertColRight · deleteRow · deleteCol · merge(other 칸까지) · split.
    case hwp4TableOp(position: RhwpTextPosition, action: String, rows: UInt16, cols: UInt16,
                     other: RhwpTextPosition?, expectedRevision: UInt64)
    /// 칸 안 범위(같은 칸). action: copy · cut · delete · charFormat(props) · paste(내부 클립보드).
    case hwp4CellRange(anchor: RhwpTextPosition, focus: RhwpTextPosition, action: String, props: String,
                       expectedRevision: UInt64)
    /// 문단 모양 조정(본문 또는 같은 칸). action: props · lineSpacing(%) · margin(걸음) · indent(걸음, 0 없앰) ·
    /// bullet · numbering.
    case hwp4ParaAdjust(anchor: RhwpTextPosition, focus: RhwpTextPosition, action: String, value: Int32,
                        props: String, expectedRevision: UInt64)
    /// 누름틀(4단계 5차). 목록 · 캐럿 자리 판정 · 값 넣기 · 새로 넣기(안내문·이름).
    case hwp4FieldList
    case hwp4FieldAt(position: RhwpTextPosition)
    case hwp4FieldSet(fieldId: UInt32, value: String, expectedRevision: UInt64)
    case hwp4FieldInsert(position: RhwpTextPosition, guide: String, name: String, expectedRevision: UInt64)
    /// 문서에 등록된 한글 글꼴 이름.
    case hwp4DocFonts
    /// 4단계 6차. 쪽 나누기(본문) · 문서 통계 · 범위 글 · 문서 전체 글 · 문단 모양 읽기.
    case hwp4PageBreak(position: RhwpTextPosition, expectedRevision: UInt64)
    case hwp4DocStats
    case hwp4RangeText(anchor: RhwpTextPosition, focus: RhwpTextPosition)
    case hwp4PlainText
    case hwp4ParaPropertiesAt(position: RhwpTextPosition)
    /// 키보드 편집(2026-12-22). 캐럿을 둘 수 있는 다음/앞 문단 · 문서 처음/끝 · 쪽 첫 자리 · 문단 글 · 글자 그대로 넣기.
    case hwp4Navigate(position: RhwpTextPosition, forward: Bool)
    case hwp4DocEdge(end: Bool)
    case hwp4PageStart(page: UInt32)
    case hwp4ParagraphText(position: RhwpTextPosition)
    /// merge 면 바로 앞 기록(블록 지우기)과 되돌리기 한 번으로 묶는다.
    case hwp4BodyInsert(position: RhwpTextPosition, text: String, merge: Bool, expectedRevision: UInt64)
    /// 이 범위를 지우면 함께 없어지는 개체 수(표·그림·도형·누름틀 등).
    case hwp4RangeObjects(anchor: RhwpTextPosition, focus: RhwpTextPosition, textLength: UInt32)
    /// 캐럿이 있는 줄의 처음·끝.
    case hwp4LineEdge(position: RhwpTextPosition)

    /// 5~7단계 공용 창구(rust/hwp4tvos_ops.rs). args 는 JSON 글이다. 편집은 되돌리기 기록 한 건이 된다.
    case hwp4Op(name: String, position: RhwpTextPosition?, end: RhwpTextPosition?, args: String, expectedRevision: UInt64)
    case hwp4Query(name: String, position: RhwpTextPosition?, end: RhwpTextPosition?, args: String)
    /// 조판 부호·문단 기호·투명 선 보기. 리비전이 오르지 않으므로 쪽 그림 캐시는 화면이 비운다.
    case hwp4View(paragraphMarks: Bool, controlCodes: Bool, transparentBorders: Bool)

    // 되돌리기
    case undo(expectedRevision: UInt64)
    case redo(expectedRevision: UInt64)
    case clearHistory(expectedRevision: UInt64)

    // 렌더
    case pageSize(page: UInt32)
    case render(page: UInt32, scale: Double)
    case renderPagePdf(page: UInt32, scale: Double, fontPaths: [String])
    case renderRegion(page: UInt32, x: Double, y: Double,
                      width: Double, height: Double, scale: Double)
    case renderTiledRegion(page: UInt32, x: Double, y: Double,
                           width: Double, height: Double, scale: Double)
    case isFrameCurrent(revision: UInt64, fontGeneration: UInt64)

    // 캐시 — setRasterCacheLimit·cacheStats·rasterCacheStats 는 `native-skia` 전용이다.
    // 애플TV 빌드에서는 featureDisabled 로 거부된다(설계 11.2절).
    case clearCaches
    case setRasterCacheLimit(maxBytes: Int)
    case cacheStats
    case rasterCacheStats

    // 글꼴 — environment 는 상류 `FontEnvironment` 구조체다. 문자열이 아니다.
    // 2단계에서는 늘 nil(= null)을 보내고 엔진이 문서에서 알아내게 둔다.
    // 환경을 실어 보낼 일이 생기면 그때 구조를 읽어 타입을 만든다. 추측해 두지 않는다.
    case setFonts(paths: [String])

    // 저장 (설계 7.0)
    case prepareSave(format: RhwpSaveFormat)
    case acknowledgeSave(token: UInt64)
    case cancelSave(token: UInt64)

    /// 로그에 적는 이름. `op` 값과 같게 유지한다.
    public var op: String {
        switch self {
        case .info:                 return "info"
        case .fontState:            return "fontState"
        case .hitTest:              return "hitTest"
        case .caret:                return "caret"
        case .selectionRects:       return "selectionRects"
        case .moveVertical:         return "moveVertical"
        case .beginEdit:            return "beginEdit"
        case .executeCommand:       return "executeCommand"
        case .setSelection:         return "setSelection"
        case .replaceSelection:     return "replaceSelection"
        case .pasteText:            return "pasteText"
        case .pasteHtml:            return "pasteHtml"
        case .copySelection:        return "copySelection"
        case .cutSelection:         return "cutSelection"
        case .beginComposition:     return "beginComposition"
        case .updateComposition:    return "updateComposition"
        case .commitComposition:    return "commitComposition"
        case .cancelComposition:    return "cancelComposition"
        case .focusLost:            return "focusLost"
        case .hwp4ApplyCharFormat:  return "hwp4ApplyCharFormat"
        case .hwp4ApplyParaFormat:  return "hwp4ApplyParaFormat"
        case .hwp4CharPropertiesAt: return "hwp4CharPropertiesAt"
        case .hwp4FindText:         return "hwp4FindText"
        case .hwp4ReplaceAll:       return "hwp4ReplaceAll"
        case .hwp4CellInfo:         return "hwp4CellInfo"
        case .hwp4CellEdit:         return "hwp4CellEdit"
        case .hwp4BodyCandidates:   return "hwp4BodyCandidates"
        case .hwp4TableOp:          return "hwp4TableOp"
        case .hwp4CellRange:        return "hwp4CellRange"
        case .hwp4ParaAdjust:       return "hwp4ParaAdjust"
        case .hwp4FieldList:        return "hwp4FieldList"
        case .hwp4FieldAt:          return "hwp4FieldAt"
        case .hwp4FieldSet:         return "hwp4FieldSet"
        case .hwp4FieldInsert:      return "hwp4FieldInsert"
        case .hwp4DocFonts:         return "hwp4DocFonts"
        case .hwp4PageBreak:        return "hwp4PageBreak"
        case .hwp4DocStats:         return "hwp4DocStats"
        case .hwp4RangeText:        return "hwp4RangeText"
        case .hwp4PlainText:        return "hwp4PlainText"
        case .hwp4ParaPropertiesAt: return "hwp4ParaPropertiesAt"
        case .hwp4Navigate:         return "hwp4Navigate"
        case .hwp4DocEdge:          return "hwp4DocEdge"
        case .hwp4PageStart:        return "hwp4PageStart"
        case .hwp4ParagraphText:    return "hwp4ParagraphText"
        case .hwp4BodyInsert:       return "hwp4BodyInsert"
        case .hwp4RangeObjects:     return "hwp4RangeObjects"
        case .hwp4LineEdge:         return "hwp4LineEdge"
        case .hwp4Op:               return "hwp4Op"
        case .hwp4Query:            return "hwp4Query"
        case .hwp4View:             return "hwp4View"
        case .undo:                 return "undo"
        case .redo:                 return "redo"
        case .clearHistory:         return "clearHistory"
        case .pageSize:             return "pageSize"
        case .render:               return "render"
        case .renderPagePdf:        return "renderPagePdf"
        case .renderRegion:         return "renderRegion"
        case .renderTiledRegion:    return "renderTiledRegion"
        case .isFrameCurrent:       return "isFrameCurrent"
        case .clearCaches:          return "clearCaches"
        case .setRasterCacheLimit:  return "setRasterCacheLimit"
        case .cacheStats:           return "cacheStats"
        case .rasterCacheStats:     return "rasterCacheStats"
        case .setFonts:             return "setFonts"
        case .prepareSave:          return "prepareSave"
        case .acknowledgeSave:      return "acknowledgeSave"
        case .cancelSave:           return "cancelSave"
        }
    }

    /// 응답에서 꺼낼 값의 키. 상류가 요청마다 다른 키로 싣는다.
    /// 값이 없는 요청(`clearCaches`)은 nil.
    var payloadKey: String? {
        switch self {
        case .info, .fontState, .isFrameCurrent, .setFonts,
             .acknowledgeSave, .cancelSave, .prepareSave:
            return nil                      // 평평하게 실려 온다 — 봉투에서 바로 읽는다
        case .hitTest:                      return "hit"
        case .caret:                        return "caret"
        case .selectionRects:               return "rects"
        case .moveVertical:                 return "movement"
        case .pageSize:                     return "size"
        case .render, .renderRegion, .renderTiledRegion, .renderPagePdf:
            return nil                      // buffer·width·stride… 가 평평하게 실린다
        case .executeCommand:
            // outcome 과 preferredX 가 나란히 실린다 → 봉투째 읽는다(RhwpCommandResult)
            return nil
        case .copySelection, .cutSelection:
            // payload 와 outcome(복사는 null)이 나란히 실린다 → 봉투째(RhwpClipboardResult)
            return nil
        case .hwp4ApplyCharFormat, .hwp4ApplyParaFormat: return "outcome"
        case .hwp4CharPropertiesAt: return "props"
        case .hwp4FindText:         return "result"
        case .hwp4ReplaceAll:       return nil   // outcome·count 가 나란히(RhwpReplaceAllResult)
        case .hwp4CellInfo:         return "info"
        case .hwp4CellEdit:         return nil   // outcome·position 이 나란히(RhwpCellEditResult)
        case .hwp4BodyCandidates:   return "candidates"
        case .hwp4TableOp:          return nil   // outcome·position(다음 캐럿 칸)이 나란히(RhwpCellEditResult 와 같은 모양)
        case .hwp4CellRange:        return nil   // outcome·position·text 가 나란히(RhwpCellRangeResult)
        case .hwp4ParaAdjust:       return "outcome"
        case .hwp4FieldList:        return "fields"
        case .hwp4FieldAt:          return "field"
        case .hwp4FieldSet, .hwp4FieldInsert: return "outcome"
        case .hwp4DocFonts:         return "fonts"
        case .hwp4PageBreak:        return nil   // outcome·position(RhwpCellEditResult 모양)
        case .hwp4DocStats:         return "stats"
        case .hwp4RangeText, .hwp4PlainText: return "text"
        case .hwp4ParaPropertiesAt: return "properties"
        case .hwp4Navigate, .hwp4DocEdge, .hwp4PageStart: return "place"
        case .hwp4ParagraphText:    return "info"
        case .hwp4RangeObjects:     return "objects"
        case .hwp4LineEdge:         return "line"
        case .hwp4Op:               return nil   // outcome·result·position(RhwpOpResult)
        case .hwp4Query:            return "result"
        case .hwp4View:             return nil
        case .hwp4BodyInsert:       return nil   // outcome·position(RhwpCellEditResult 모양)
        case .beginEdit, .setSelection, .replaceSelection,
             .pasteText, .pasteHtml,
             .beginComposition, .updateComposition, .commitComposition,
             .cancelComposition, .focusLost, .undo, .redo, .clearHistory:
            return "outcome"
        case .clearCaches:                  return nil
        case .setRasterCacheLimit:          return nil
        case .cacheStats, .rasterCacheStats: return "stats"
        }
    }

    /// 문서를 바꾸는 요청인가. 읽기 전용 문서(HWP 3.0)에서 막는 데 쓴다.
    public var isMutating: Bool {
        switch self {
        case .info, .fontState, .hitTest, .caret, .selectionRects, .moveVertical,
             .pageSize, .render, .renderPagePdf, .renderRegion, .renderTiledRegion,
             .isFrameCurrent, .clearCaches, .setRasterCacheLimit, .cacheStats, .rasterCacheStats,
             .copySelection, .prepareSave, .hwp4CharPropertiesAt, .hwp4FindText,
             .hwp4CellInfo, .hwp4BodyCandidates, .hwp4FieldList, .hwp4FieldAt, .hwp4DocFonts,
             .hwp4DocStats, .hwp4RangeText, .hwp4PlainText, .hwp4ParaPropertiesAt,
             .hwp4Navigate, .hwp4DocEdge, .hwp4PageStart, .hwp4ParagraphText,
             .hwp4RangeObjects, .hwp4LineEdge, .hwp4Query, .hwp4View:
            return false
        default:
            return true
        }
    }

    private enum CodingKeys: String, CodingKey {
        case op
        case page, x, y, width, height, scale, fontPaths
        case position, selection, direction, preferredX
        case command, text, html, expectedRevision, compositionId, policy
        case revision, fontGeneration, maxBytes
        case paths, environment, format, token
        case props, query, from, forward, caseSensitive
        case kind, count, merge
        case action, rows, cols, other
        case anchor, focus, value
        case fieldId, guide, name, end, textLength
        case args, paragraphMarks, controlCodes, transparentBorders
    }

    /// 쪽 번호 규약: **Swift(화면·파이프라인·캐시)는 1부터, 엔진 요청은 0부터**(코어 check_page 가 0-based).
    /// 바꾸는 곳을 여기 한 곳으로 모은다. 응답의 page(RhwpCaretRect·RhwpSelectionRect)는 디코딩 때 +1 한다(RhwpContract).
    static func wirePage(_ page: UInt32) throws -> UInt32 {
        guard page >= 1 else {
            throw EncodingError.invalidValue(page, .init(codingPath: [],
                debugDescription: "page 는 1부터다(화면 규약). 0 은 받지 않는다"))
        }
        return page - 1
    }


    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(op, forKey: .op)

        switch self {
        case .info, .fontState, .clearCaches, .cacheStats, .rasterCacheStats:
            break

        case let .hitTest(page, x, y):
            try c.encode(Self.wirePage(page), forKey: .page)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)

        case let .caret(position):
            try c.encode(position, forKey: .position)

        case let .selectionRects(selection):
            try c.encode(selection, forKey: .selection)

        case let .moveVertical(position, direction, preferredX):
            try c.encode(position, forKey: .position)
            try c.encode(direction, forKey: .direction)
            // Option<f64> 이므로 null 도 받는다. 첫 이동에는 기억된 열이 없다.
            try c.encode(preferredX, forKey: .preferredX)

        case let .beginEdit(selection, rev):
            try c.encode(selection, forKey: .selection)
            try c.encode(rev, forKey: .expectedRevision)

        case let .executeCommand(command, rev):
            try c.encode(command, forKey: .command)
            try c.encode(rev, forKey: .expectedRevision)

        case let .setSelection(selection, rev):
            try c.encode(selection, forKey: .selection)
            try c.encode(rev, forKey: .expectedRevision)

        case let .replaceSelection(text, rev):
            try c.encode(text, forKey: .text)
            try c.encode(rev, forKey: .expectedRevision)

        case let .pasteText(text, rev):
            try c.encode(text, forKey: .text)
            try c.encode(rev, forKey: .expectedRevision)

        case let .pasteHtml(html, rev):
            try c.encode(html, forKey: .html)
            try c.encode(rev, forKey: .expectedRevision)

        case let .copySelection(rev), let .cutSelection(rev),
             let .beginComposition(rev), let .undo(rev), let .redo(rev),
             let .clearHistory(rev):
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4ApplyCharFormat(props, rev), let .hwp4ApplyParaFormat(props, rev):
            try c.encode(props, forKey: .props)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4CharPropertiesAt(position):
            try c.encode(position, forKey: .position)

        case let .hwp4FindText(query, from, forward, caseSensitive):
            try c.encode(query, forKey: .query)
            try c.encode(from, forKey: .from)
            try c.encode(forward, forKey: .forward)
            try c.encode(caseSensitive, forKey: .caseSensitive)

        case let .hwp4CellInfo(position):
            try c.encode(position, forKey: .position)

        case let .hwp4CellEdit(position, kind, text, count, merge, rev):
            try c.encode(position, forKey: .position)
            try c.encode(kind, forKey: .kind)
            try c.encode(text, forKey: .text)
            try c.encode(count, forKey: .count)
            try c.encode(merge, forKey: .merge)
            try c.encode(rev, forKey: .expectedRevision)

        case .hwp4BodyCandidates:
            break

        case let .hwp4TableOp(position, action, rows, cols, other, rev):
            try c.encode(position, forKey: .position)
            try c.encode(action, forKey: .action)
            try c.encode(rows, forKey: .rows)
            try c.encode(cols, forKey: .cols)
            try c.encode(other, forKey: .other)          // null 도 싣는다(Option 필드)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4CellRange(anchor, focus, action, props, rev):
            try c.encode(anchor, forKey: .anchor)
            try c.encode(focus, forKey: .focus)
            try c.encode(action, forKey: .action)
            try c.encode(props, forKey: .props)
            try c.encode(rev, forKey: .expectedRevision)

        case .hwp4FieldList, .hwp4DocFonts, .hwp4DocStats, .hwp4PlainText:
            break

        case let .hwp4PageBreak(position, rev):
            try c.encode(position, forKey: .position)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4RangeText(anchor, focus):
            try c.encode(anchor, forKey: .anchor)
            try c.encode(focus, forKey: .focus)

        case let .hwp4Navigate(position, forward):
            try c.encode(position, forKey: .position)
            try c.encode(forward, forKey: .forward)

        case let .hwp4DocEdge(end):
            try c.encode(end, forKey: .end)

        case let .hwp4Op(name, position, end, args, rev):
            try c.encode(name, forKey: .name)
            try c.encode(position, forKey: .position)    // null 도 싣는다
            try c.encode(end, forKey: .end)
            try c.encode(args, forKey: .args)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4Query(name, position, end, args):
            try c.encode(name, forKey: .name)
            try c.encode(position, forKey: .position)
            try c.encode(end, forKey: .end)
            try c.encode(args, forKey: .args)

        case let .hwp4View(paragraphMarks, controlCodes, transparentBorders):
            try c.encode(paragraphMarks, forKey: .paragraphMarks)
            try c.encode(controlCodes, forKey: .controlCodes)
            try c.encode(transparentBorders, forKey: .transparentBorders)

        case let .hwp4PageStart(page):
            try c.encode(Self.wirePage(page), forKey: .page)

        case let .hwp4ParagraphText(position):
            try c.encode(position, forKey: .position)

        case let .hwp4RangeObjects(anchor, focus, textLength):
            try c.encode(anchor, forKey: .anchor)
            try c.encode(focus, forKey: .focus)
            try c.encode(textLength, forKey: .textLength)

        case let .hwp4LineEdge(position):
            try c.encode(position, forKey: .position)

        case let .hwp4BodyInsert(position, text, merge, rev):
            try c.encode(position, forKey: .position)
            try c.encode(text, forKey: .text)
            try c.encode(merge, forKey: .merge)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4ParaPropertiesAt(position):
            try c.encode(position, forKey: .position)

        case let .hwp4FieldAt(position):
            try c.encode(position, forKey: .position)

        case let .hwp4FieldSet(fieldId, value, rev):
            try c.encode(fieldId, forKey: .fieldId)
            try c.encode(value, forKey: .value)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4FieldInsert(position, guide, name, rev):
            try c.encode(position, forKey: .position)
            try c.encode(guide, forKey: .guide)
            try c.encode(name, forKey: .name)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4ParaAdjust(anchor, focus, action, value, props, rev):
            try c.encode(anchor, forKey: .anchor)
            try c.encode(focus, forKey: .focus)
            try c.encode(action, forKey: .action)
            try c.encode(value, forKey: .value)
            try c.encode(props, forKey: .props)
            try c.encode(rev, forKey: .expectedRevision)

        case let .hwp4ReplaceAll(query, text, caseSensitive, rev):
            try c.encode(query, forKey: .query)
            try c.encode(text, forKey: .text)
            try c.encode(caseSensitive, forKey: .caseSensitive)
            try c.encode(rev, forKey: .expectedRevision)

        case let .updateComposition(id, text, rev):
            try c.encode(id, forKey: .compositionId)
            try c.encode(text, forKey: .text)
            try c.encode(rev, forKey: .expectedRevision)

        case let .commitComposition(id, rev), let .cancelComposition(id, rev):
            try c.encode(id, forKey: .compositionId)
            try c.encode(rev, forKey: .expectedRevision)

        case let .focusLost(policy, rev):
            try c.encode(policy, forKey: .policy)
            try c.encode(rev, forKey: .expectedRevision)

        case let .pageSize(page):
            try c.encode(Self.wirePage(page), forKey: .page)

        case let .render(page, scale):
            try c.encode(Self.wirePage(page), forKey: .page)
            try c.encode(scale, forKey: .scale)

        case let .renderPagePdf(page, scale, fontPaths):
            try c.encode(Self.wirePage(page), forKey: .page)
            try c.encode(scale, forKey: .scale)
            try c.encode(fontPaths, forKey: .fontPaths)

        case let .renderRegion(page, x, y, w, h, scale),
             let .renderTiledRegion(page, x, y, w, h, scale):
            try c.encode(Self.wirePage(page), forKey: .page)
            try c.encode(x, forKey: .x)
            try c.encode(y, forKey: .y)
            try c.encode(w, forKey: .width)
            try c.encode(h, forKey: .height)
            try c.encode(scale, forKey: .scale)

        case let .isFrameCurrent(revision, fontGeneration):
            try c.encode(revision, forKey: .revision)
            try c.encode(fontGeneration, forKey: .fontGeneration)

        case let .setRasterCacheLimit(maxBytes):
            try c.encode(maxBytes, forKey: .maxBytes)

        case let .setFonts(paths):
            try c.encode(paths, forKey: .paths)
            try c.encodeNil(forKey: .environment)

        case let .prepareSave(format):
            try c.encode(format, forKey: .format)

        case let .acknowledgeSave(token), let .cancelSave(token):
            // NativeSaveToken 은 `#[serde(transparent)]` 인 u64 다. 숫자 그대로 보낸다.
            try c.encode(token, forKey: .token)
        }
    }
}

/// `executeCommand` 가 받는 기본 캐럿 편집 11종.
///
/// 상류 `NativeEditCommand` 의 전부다. 서식·표·개체·쪽은 **여기에 없고**,
/// `document_core`·`wasm_api` 쪽에만 있어 4단계에 우리가 요청으로 잇는다(설계 3.0절).
///
/// **낱말 하나가 아니라 객체다.** 상류가 `tag = "command"` 로 내부 태깅했고 갈래마다 필드가
/// 있으므로 `{"command":"moveLeft","extendSelection":false}` 처럼 실린다. 그래서
/// `executeCommand` 요청의 JSON 은 아래 모양이 된다.
///
/// ```json
/// {"op":"executeCommand",
///  "command":{"command":"moveUp","extendSelection":false,"preferredX":null},
///  "expectedRevision":12}
/// ```
///
/// `moveUp`·`moveDown` 의 `preferredX` 는 `#[serde(default)]` 가 없어 **반드시 보내야** 한다
/// (기억된 열이 없으면 null). 나머지 갈래는 `deny_unknown_fields` 라 없는 필드를 넣으면 거부된다.
public enum RhwpEditCommand: Encodable, Equatable, Sendable {
    // Swift 열거형 갈래에는 기본값을 둘 수 없다. 늘 명시해서 부른다.
    case moveLeft(extendSelection: Bool)
    case moveRight(extendSelection: Bool)
    case home(extendSelection: Bool)
    case end(extendSelection: Bool)
    case moveUp(extendSelection: Bool, preferredX: Double?)
    case moveDown(extendSelection: Bool, preferredX: Double?)
    case deleteBackward
    case deleteForward
    case splitParagraph
    case joinPreviousParagraph
    case selectAll

    public var name: String {
        switch self {
        case .moveLeft:             return "moveLeft"
        case .moveRight:            return "moveRight"
        case .home:                 return "home"
        case .end:                  return "end"
        case .moveUp:               return "moveUp"
        case .moveDown:             return "moveDown"
        case .deleteBackward:       return "deleteBackward"
        case .deleteForward:        return "deleteForward"
        case .splitParagraph:       return "splitParagraph"
        case .joinPreviousParagraph: return "joinPreviousParagraph"
        case .selectAll:            return "selectAll"
        }
    }

    private enum CodingKeys: String, CodingKey {
        case command, extendSelection, preferredX
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .command)
        switch self {
        case let .moveLeft(extend), let .moveRight(extend),
             let .home(extend), let .end(extend):
            try c.encode(extend, forKey: .extendSelection)
        case let .moveUp(extend, preferredX), let .moveDown(extend, preferredX):
            try c.encode(extend, forKey: .extendSelection)
            try c.encode(preferredX, forKey: .preferredX)
        case .deleteBackward, .deleteForward, .splitParagraph,
             .joinPreviousParagraph, .selectAll:
            break
        }
    }
}
