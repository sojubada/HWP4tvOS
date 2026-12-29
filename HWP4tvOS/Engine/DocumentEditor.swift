import Foundation
import UIKit

/// 3단계 편집 코어 — 글자 넣기·지우기·한글 조합·되돌리기·복사.
///
/// 상태를 두 군데로 나눈다.
///  - **메인 스레드**: 두벌식 조합기(HangulComposer)와 한/영 상태. 키를 받아 "무엇을 할지(Intent)"만 정한다.
///  - **엔진 스레드**: 편집 세션 상태(beginEdit 여부, compositionId, 엔진과 맞춘 선택, 세로 이동 열).
///    Intent 를 받아 요청을 순서대로 보낸다. `RhwpEngineThread.perform` 이 들어온 순서대로 돌리므로
///    키를 빨리 쳐도 순서가 뒤집히지 않는다. `expectedRevision` 은 **보내는 순간** 세션에서 읽는다.
///
/// 엔진 계약(상류 v0.9.1 `src/native_host/editor.rs` 에서 확인):
///  - 첫 편집 전에 `beginEdit` 한 번(View → Edit). 두 번 보내면 거부된다.
///  - 조합: `beginComposition`(글자 없음) → `updateComposition`(조합 중인 글 **전체**, 매번 원래 선택에서 다시 바꿔 넣음)
///    → `commitComposition`(되돌리기 기록 한 건). 조합 중에는 setSelection·replaceSelection·undo 가 거부된다.
///  - 본문 글만 된다. 표 칸(cellPath 가 있음)·조판 부호가 있는 문단·제어 문자(탭·줄바꿈)는 `unsupported`.
///    줄바꿈은 글자가 아니라 `splitParagraph` 명령이다.
public final class DocumentEditor {

    public struct Update {
        public let op: String
        public let outcome: RhwpEditOutcome?
        public let caret: RhwpCaretRect?
        public let selectionRects: [RhwpSelectionRect]
        public let info: RhwpInfoResult?
        public let error: Error?
        public let ms: Int
        public var note: String? = nil
        /// 이 결과를 낸 Intent 가 들어올 때의 편집 세대. 화면은 세대가 지난 결과로 캐럿을 되살리지 않는다.
        public var generation = 0
        /// 선택의 움직이는 끝(focus)이 있는 쪽 — 선택을 앞 쪽으로 늘릴 때 화면이 따라가게 한다.
        public var focusPage: UInt32?
        /// 표 칸 안 캐럿(칸 편집 모드일 때). 화면은 outcome.selection(본문) 대신 이것을 캐럿으로 쓴다.
        public var cellCaret: RhwpTextPosition?
        /// 칸 안 선택(같은 칸). 있으면 selectionRects 가 그 사각형이다.
        public var cellSelection: RhwpTextSelection?
        /// 칸 주소 "B3" 꼴(상태줄).
        public var cellAddress: String?
        /// 화면에 캐럿이 없을 때(개체 선택·보기) 한 편집 — 다시 그리기만 하고 캐럿을 만들지 않는다.
        public var quiet = false
        /// 공용 창구(op)의 응답.
        public var opResult: JSONValue?
    }

    /// 메인 큐에서 부른다.
    public var onUpdate: ((Update) -> Void)?
    public var onModeChange: (() -> Void)?
    /// 지우면 표·그림 등이 함께 없어진다 — (개체 설명, 그래도 지우기). 화면이 묻는다.
    public var onObjectsAtRisk: ((String, @escaping () -> Void) -> Void)?

    public private(set) var koreanMode: Bool {
        didSet { UserDefaults.standard.set(koreanMode, forKey: "editor.korean") }
    }
    public var isComposing: Bool { composer.isComposing }
    public private(set) var canUndo = false
    public private(set) var canRedo = false
    public private(set) var hasBegunEditing = false
    /// Esc 로 편집을 끝낼 때마다 오른다(메인 스레드).
    public private(set) var generation = 0

    private let session: RhwpSession
    private let engine = RhwpEngineThread.shared
    private var composer = HangulComposer()
    /// 앱 안 클립보드. tvOS 에는 UIPasteboard 가 없다.
    private var clipboard: String?
    private let state = EngineState()

    public init(session: RhwpSession) {
        self.session = session
        self.koreanMode = UserDefaults.standard.object(forKey: "editor.korean") as? Bool ?? true
    }

    // MARK: - 메인 스레드 API

    /// 클릭·끌기가 **시작될 때** 부른다 — 조합을 굳히는 요청이 적중 판정(hitTest)보다 먼저 엔진 큐에 들어가게.
    public func pointerWillPlaceCaret() {
        finishComposition()
    }

    /// 엔진 스레드에서 부른다. CaretSelectionController 가 hitTest 결과를 **같은 엔진 큐 순서대로** 넘긴다 —
    /// 메인을 거쳐 넘기면 그사이 들어온 키 편집이 옛 자리에서 돌고, 늦게 온 선택이 편집 결과를 덮는다(Gemini Q4·Q6).
    public func engineSelect(_ selection: RhwpTextSelection) {
        state.preferredX = nil
        // 표 칸을 눌렀다 — 칸 편집으로(세션 편집기는 본문만 된다). 칸 안 끌기 선택은 끝점 캐럿으로 본다.
        if !selection.focus.cellPath.isEmpty {
            state.cellCaret = selection.focus
            state.cellCompose = nil
            // 같은 칸 안 끌기 — 칸 안 선택(복사·글자 모양용).
            state.cellSelAnchor = DocumentEditor.sameCell(selection.anchor, selection.focus)
                && selection.anchor != selection.focus ? selection.anchor : nil
            // 같은 표의 다른 칸에서 끌어 왔으면 그 칸까지가 칸 범위(합치기용).
            let a = selection.anchor, f = selection.focus
            if let ae = a.cellPath.first, let fe = f.cellPath.first, a.cellPath.count == 1,
               a.section == f.section, a.paragraph == f.paragraph, ae.control == fe.control, ae.cell != fe.cell {
                state.cellAnchor = a
            } else {
                state.cellAnchor = nil
            }
            return
        }
        state.cellAnchor = nil
        state.cellSelAnchor = nil
        state.cellCaret = nil
        state.cellCompose = nil
        state.desired = selection
    }

    /// Esc — 조합을 굳히고 세대를 올린다. 그 뒤 도착하는 앞 세대 결과는 캐럿을 되살리지 않는다.
    public func endEditing() {
        finishComposition()
        generation += 1
    }

    public func toggleKorean() {
        finishComposition()
        koreanMode.toggle()
        DiagLog.info(.edit, "input mode", detail: "korean=\(koreanMode ? 1 : 0)")
        onModeChange?()
    }

    /// 글자 키 하나. 한글 모드이고 자모가 있는 자리면 조합하고, 아니면 그 글자를 넣는다.
    public func typeKey(latin: Character) {
        if koreanMode, let key = HangulLayout.current.key(latin) {
            let settled = composer.input(key)
            enqueue(.compose(settled: settled, preedit: composer.composing))
        } else {
            insert(String(latin))
        }
    }

    public func insert(_ text: String) {
        finishComposition()
        enqueue(.replace(text))
    }

    public func backspace() {
        if composer.isComposing {
            _ = composer.deleteBackward()
            if composer.isComposing {
                enqueue(.compose(settled: "", preedit: composer.composing))
            } else {
                composer.reset()
                enqueue(.cancelComposition)        // 빈 글로 굳힌다(덮어쓴 선택은 되살리지 않는다)
            }
            return
        }
        enqueue(.command(.deleteBackward))
    }

    public func deleteForward() { finishComposition(); enqueue(.command(.deleteForward)) }
    public func splitParagraph() { finishComposition(); enqueue(.command(.splitParagraph)) }
    public func selectAll() { finishComposition(); enqueue(.command(.selectAll)) }

    public func move(_ direction: MoveDirection, extend: Bool) {
        finishComposition()
        switch direction {
        case .left:  enqueue(.command(.moveLeft(extendSelection: extend)))
        case .right: enqueue(.command(.moveRight(extendSelection: extend)))
        // 세션의 home/end 는 문단 처음·끝이라 줄 처음·끝은 따로 구한다.
        case .home:  enqueue(.jump(.lineStart, extend: extend))
        case .end:   enqueue(.jump(.lineEnd, extend: extend))
        case .up:    enqueue(.vertical(up: true, extend: extend))
        case .down:  enqueue(.vertical(up: false, extend: extend))
        }
    }

    public func undo() { finishComposition(); enqueue(.undo) }
    public func redo() { finishComposition(); enqueue(.redo) }

    public func copy() { finishComposition(); enqueue(.copy(cut: false)) }
    public func cut() { finishComposition(); enqueue(.copy(cut: true)) }
    /// 오려 두기 판의 글. 입력 창과 같이 쓴다.
    public var clipboardText: String? { get { clipboard } set { clipboard = newValue } }
    public var hasClipboard: Bool { !(clipboard ?? "").isEmpty }

    public func paste() {
        guard let text = clipboard, !text.isEmpty else { return }
        finishComposition()
        enqueue(.paste(text))
    }
    /// 줄이 여럿인 글을 넣는다(글 가져오기). 줄마다 문단이 된다.
    public func pasteText(_ text: String) {
        guard !text.isEmpty else { return }
        finishComposition()
        enqueue(.paste(text))
    }

    // MARK: 4단계 — 글자·문단 모양, 찾기·바꾸기

    public enum CharToggle: String { case bold, italic, underline, strikethrough, superscript, subscriptText = "subscript" }

    /// 굵게 등 켜기/끄기. 선택 첫 글자의 모양을 읽어 반대로 입힌다(한글 워드프로세서와 같은 규칙).
    public func toggle(_ key: CharToggle) { finishComposition(); enqueue(.toggleChar(key)) }
    /// 글자 크기를 pt 단위로 키우고 줄인다.
    public func stepFontSize(_ deltaPt: Int) { finishComposition(); enqueue(.fontSize(deltaPt: deltaPt)) }
    /// "#RRGGBB"
    public func setTextColor(_ hex: String) {
        finishComposition()
        enqueue(.charFormat(#"{"textColor":"\#(hex)"}"#))
    }
    /// left · center · right · justify
    public func align(_ value: String) {
        finishComposition()
        enqueue(.paraFormat(#"{"alignment":"\#(value)"}"#))
    }

    /// 줄 간격(%). 한글 기본은 160.
    public func setLineSpacing(_ percent: Int) {
        finishComposition(); enqueue(.paraAdjust(action: "lineSpacing", value: Int32(percent)))
    }
    /// 왼쪽 여백을 한 걸음(10pt)씩 늘리거나(+) 줄인다(−).
    public func stepMargin(_ steps: Int) {
        finishComposition(); enqueue(.paraAdjust(action: "margin", value: Int32(steps)))
    }
    /// 첫 줄 들여쓰기(+)·내어쓰기(−)를 한 걸음(10pt)씩. 0 이면 없앤다.
    public func stepIndent(_ steps: Int) {
        finishComposition(); enqueue(.paraAdjust(action: "indent", value: Int32(steps)))
    }
    /// 글머리표 켜기/끄기(골라 둔 문단 모두).
    public func toggleBullet() { finishComposition(); enqueue(.paraAdjust(action: "bullet", value: 0)) }
    /// 문단 번호 켜기/끄기 — 문서에 번호 형식이 있을 때만(없으면 엔진이 거부).
    public func toggleNumbering() { finishComposition(); enqueue(.paraAdjust(action: "numbering", value: 0)) }

    // MARK: 4단계 5차 — 글꼴·누름틀

    /// 고른 글의 글꼴을 바꾼다(문서에 없는 이름이면 엔진이 등록한다).
    public func setFont(_ name: String) {
        finishComposition()
        enqueue(.charFormat(#"{"fontName":\#(DocumentEditor.jsonEscape(name))}"#))
    }
    /// 누름틀 값 넣기(빈 글이면 안내문으로 돌아간다).
    public func setFieldValue(_ id: UInt32, _ value: String) {
        finishComposition(); enqueue(.fieldSet(id: id, value: value))
    }
    /// 캐럿 자리에 누름틀을 새로 넣는다.
    public func insertField(guide: String, name: String) {
        finishComposition(); enqueue(.fieldInsert(guide: guide, name: name))
    }

    /// 읽기 전용 조회 — 엔진 스레드에서 돌고 결과는 메인에서. 실패하면 빈 값.
    private func query<T>(_ what: String, _ empty: T, _ body: @escaping (RhwpSession, EngineState, String) throws -> T,
                          _ done: @escaping (T) -> Void) {
        let session = self.session, state = self.state
        let traceId = DiagLog.newTrace()
        engine.perform({ () throws -> T in try body(session, state, traceId) }, completion: { result in
            switch result {
            case .success(let value): done(value)
            case .failure(let error):
                DiagLog.error(.edit, "query failed", traceId: traceId, error: error, detail: "what=\(what) code=1")
                done(empty)
            }
        })
    }
    /// 문서의 누름틀(값 넣을 수 있는 것) 목록.
    public func loadFields(_ done: @escaping ([RhwpFieldEntry]) -> Void) {
        query("fields", [], { session, _, traceId in
            let all = try session.request(.hwp4FieldList, as: [RhwpFieldEntry].self, traceId: traceId)
            let fields = all.filter(\.isClickHere)
            DiagLog.info(.edit, "field list", traceId: traceId, detail: "all=\(all.count) clickHere=\(fields.count)")
            return fields
        }, done)
    }
    /// 캐럿이 누름틀 안이면 그 누름틀(목록 항목), 아니면 nil.
    public func fieldAtCaret(_ done: @escaping (RhwpFieldEntry?) -> Void) {
        query("fieldAt", nil, { session, state, traceId in
            guard let at = state.cellCaret ?? state.desired?.focus else { return nil }
            let info = try session.request(.hwp4FieldAt(position: at), as: RhwpFieldAt.self, traceId: traceId)
            guard info.inField, let id = info.fieldId else { return nil }
            let all = try session.request(.hwp4FieldList, as: [RhwpFieldEntry].self, traceId: traceId)
            DiagLog.debug(.edit, "field at caret", traceId: traceId, detail: "fieldId=\(id) all=\(all.count)")
            return all.first { $0.fieldId == id && $0.isClickHere }
        }, done)
    }
    /// 문서에 등록된 한글 글꼴 이름.
    public func loadFonts(_ done: @escaping ([String]) -> Void) {
        query("fonts", [], { session, _, traceId in
            let fonts = try session.request(.hwp4DocFonts, as: [String].self, traceId: traceId)
            DiagLog.info(.edit, "doc fonts", traceId: traceId, detail: "count=\(fonts.count)")
            return fonts
        }, done)
    }

    // MARK: 4단계 6차

    /// 자간을 %씩(−50~50, 모든 언어 같이).
    public func stepLetterSpacing(_ delta: Int) { finishComposition(); enqueue(.letterSpacing(delta: delta)) }
    /// 글자 음영색 "#RRGGBB"("#FFFFFF" = 없앰).
    public func setShadeColor(_ hex: String) { finishComposition(); enqueue(.charFormat(#"{"shadeColor":"\#(hex)"}"#)) }
    /// 문단 위(before)·아래 간격을 5pt씩.
    public func stepParaSpacing(before: Bool, _ steps: Int) {
        finishComposition(); enqueue(.paraAdjust(action: before ? "spaceBefore" : "spaceAfter", value: Int32(steps)))
    }
    /// 캐럿 자리에서 쪽 나누기(본문).
    public func insertPageBreak() { finishComposition(); enqueue(.pageBreak) }
    /// 표 칸 이동(Tab +1 · Shift+Tab −1). 칸 밖이면 아무 일도 없다.
    public func stepCell(_ step: Int) { finishComposition(); enqueue(.cellStep(step)) }

    /// 찾기 대소문자 구분.
    public var matchCase = false {
        didSet {
            let value = matchCase, state = self.state
            engine.async { state.matchCase = value }
        }
    }

    /// 모양 복사(글자·문단) — 캐럿(선택 앞쪽) 자리의 모양을 기억한다. 붙이기는 pasteFormat.
    public private(set) var copiedFormat: (char: String, para: String)?
    public func copyFormat(_ done: @escaping (Bool) -> Void) {
        query("copyFormat", nil, { session, state, traceId -> (String, String)? in
            guard let at = state.cellCaret ?? state.desired.map({ DocumentEditor.ordered($0).0 }) else { return nil }
            let c = try session.request(.hwp4CharPropertiesAt(position: at), as: RhwpCharProperties.self, traceId: traceId)
            let p = try session.request(.hwp4ParaPropertiesAt(position: at), as: RhwpParaProperties.self, traceId: traceId)
            return (DocumentEditor.charPaintJSON(c), DocumentEditor.paraPaintJSON(p))
        }, { [weak self] format in
            self?.copiedFormat = format.map { (char: $0.0, para: $0.1) }
            DiagLog.info(.edit, "format copied", detail: "ok=\(format == nil ? 0 : 1) chars=\(format?.0.count ?? 0)")
            done(format != nil)
        })
    }
    /// 모양 붙이기. 글자 모양은 선택이 있을 때만(없으면 문단 모양만).
    public func pasteFormat(char: Bool, para: Bool, hasSelection: Bool) {
        guard let f = copiedFormat else { return }
        finishComposition()
        if char && hasSelection { enqueue(.charFormat(f.char)) }
        if para { enqueue(.paraFormat(f.para)) }
    }
    static func charPaintJSON(_ c: RhwpCharProperties) -> String {
        var parts: [String] = []
        if let v = c.fontFamily, !v.isEmpty { parts.append(#""fontName":\#(jsonEscape(v))"#) }
        if let v = c.fontSize { parts.append(#""fontSize":\#(v)"#) }
        for (k, v) in [("bold", c.bold), ("italic", c.italic), ("underline", c.underline),
                       ("strikethrough", c.strikethrough), ("superscript", c.superscript), ("subscript", c.`subscript`)] {
            if let v { parts.append(#""\#(k)":\#(v)"#) }
        }
        if let v = c.textColor { parts.append(#""textColor":"\#(v)""#) }
        if let v = c.shadeColor { parts.append(#""shadeColor":"\#(v)""#) }
        if let v = c.spacings, v.count == 7 { parts.append(#""spacings":[\#(v.map(String.init).joined(separator: ","))]"#) }
        return "{" + parts.joined(separator: ",") + "}"
    }
    static func paraPaintJSON(_ p: RhwpParaProperties) -> String {
        var parts: [String] = []
        if let v = p.alignment { parts.append(#""alignment":"\#(v)""#) }
        if let v = p.lineSpacing { parts.append(#""lineSpacing":\#(Int(v.rounded()))"#) }
        if let v = p.lineSpacingType { parts.append(#""lineSpacingType":"\#(v)""#) }
        return "{" + parts.joined(separator: ",") + "}"
    }

    /// 문서 통계 + 고른 글 글자 수(선택이 없으면 nil).
    public func loadStats(_ done: @escaping ((RhwpDocStats, Int?)?) -> Void) {
        query("stats", nil, { session, state, traceId -> (RhwpDocStats, Int?)? in
            let stats = try session.request(.hwp4DocStats, as: RhwpDocStats.self, traceId: traceId)
            var selected: Int?
            let sel: RhwpTextSelection? = state.cellSelAnchor.flatMap { a in state.cellCaret.map { RhwpTextSelection(anchor: a, focus: $0) } }
                ?? state.desired
            if let sel, sel.anchor != sel.focus {
                let text = try session.request(.hwp4RangeText(anchor: sel.anchor, focus: sel.focus),
                                               as: String.self, traceId: traceId)
                selected = text.filter { $0 != "\n" }.count
            }
            DiagLog.info(.edit, "doc stats", traceId: traceId,
                         detail: "paragraphs=\(stats.paragraphs) chars=\(stats.chars) tables=\(stats.tables) selected=\(selected ?? -1)")
            return (stats, selected)
        }, done)
    }
    /// 문서 전체 글(txt 내보내기).
    public func loadPlainText(_ done: @escaping (String?) -> Void) {
        query("plainText", nil, { session, _, traceId -> String? in
            try session.request(.hwp4PlainText, as: String.self, traceId: traceId)
        }, done)
    }

    public private(set) var lastQuery: String?
    /// 찾기 창을 다시 열 때 넣었던 글을 살린다.
    public func setLastQuery(_ query: String) { lastQuery = query }
    public func find(_ query: String, forward: Bool = true) {
        guard !query.isEmpty else { return }
        lastQuery = query
        finishComposition()
        enqueue(.find(query, forward: forward))
    }
    /// 지금 선택이 찾은 글이면 바꾸고 다음을 찾는다. 아니면 다음을 찾기만 한다.
    public func replaceNext(_ query: String, with text: String) {
        guard !query.isEmpty else { return }
        lastQuery = query
        finishComposition()
        enqueue(.replaceNext(query, with: text))
    }
    public func replaceAll(_ query: String, with text: String) {
        guard !query.isEmpty else { return }
        lastQuery = query
        finishComposition()
        enqueue(.replaceAll(query, with: text))
    }

    /// 표 다루기. create 는 본문 캐럿에서(rows·cols), 나머지는 칸 캐럿에서. merge 는 끌어서 고른 칸 범위.
    public func table(_ action: String, rows: UInt16 = 0, cols: UInt16 = 0) {
        finishComposition()
        enqueue(.table(action: action, rows: rows, cols: cols))
    }

    /// Esc — 선택을 풀고 캐럿을 움직이던 끝에 둔다(본문·표 칸).
    public func collapseSelection() { finishComposition(); enqueue(.collapse) }

    /// 조합 중인 글자를 굳힌다(다른 키·클릭·화면 닫기 전에).
    public func finishComposition() {
        guard composer.isComposing else { return }
        let text = composer.flush()
        enqueue(.compose(settled: text, preedit: ""))
    }

    public enum MoveDirection { case left, right, up, down, home, end }

    // MARK: 키보드만으로 편집(2026-12-22)

    /// 낱말·문단·문서 단위로 움직일 곳.
    public enum JumpTarget: String { case wordLeft, wordRight, wordStart, wordEnd, lineStart, lineEnd, paraStart, paraEnd, paraUp, paraDown }
    public enum DeleteTarget: String { case wordLeft, wordRight, line, lineEnd }
    public enum CellDirection: String { case up, down, left, right }

    /// 그 쪽 첫 자리에 캐럿을 둔다(문서를 열 때·쪽을 넘길 때). 마우스 없이 바로 편집하게 한다.
    public func placeCaret(page: UInt32) { finishComposition(); enqueue(.placePage(page)) }
    /// 블록을 그 쪽 첫 자리까지 늘린다(Shift+PgUp·PgDn).
    public func extendToPage(_ page: UInt32) { finishComposition(); enqueue(.pageExtend(page)) }
    /// 문서 처음·끝.
    public func jumpToEdge(end: Bool, extend: Bool) { finishComposition(); enqueue(.edge(end: end, extend: extend)) }
    public func jump(_ target: JumpTarget, extend: Bool) { finishComposition(); enqueue(.jump(target, extend: extend)) }
    public func delete(_ target: DeleteTarget) { finishComposition(); enqueue(.deleteTo(target)) }
    /// 탭·강제 줄 나눔(\n)처럼 보통 입력이 받지 않는 글자.
    public func insertRaw(_ text: String) { finishComposition(); enqueue(.insertRaw(text)) }
    /// 표에서 이웃 칸으로. block 이면 칸 블록을 늘린다(합치기용).
    public func moveCell(_ direction: CellDirection, block: Bool) { finishComposition(); enqueue(.cellMove(direction, block: block)) }
    /// F5 — 지금 칸에서 칸 블록을 시작하거나(true) 푼다(false).
    public func setCellBlock(_ on: Bool) { finishComposition(); enqueue(.cellBlock(on)) }
    public func stepLineSpacing(_ percent: Int) {
        finishComposition(); enqueue(.paraAdjust(action: "lineSpacingStep", value: Int32(percent)))
    }
    public func stepRightMargin(_ steps: Int) {
        finishComposition(); enqueue(.paraAdjust(action: "marginRight", value: Int32(steps)))
    }

    // MARK: - 엔진 스레드

    /// 편집 요청 하나. staleRevision 이면 리비전을 다시 읽고 **그 요청만** 한 번 더 보낸다.
    static func sendEdit(_ session: RhwpSession, traceId: String,
                         _ make: (UInt64) -> RhwpRequest) throws -> RhwpEditOutcome {
        do {
            return try session.edit(make(session.lastRevision), traceId: traceId)
        } catch let error as RhwpError where error.isStaleRevision {
            _ = try? session.request(.info, as: RhwpInfoResult.self, traceId: traceId)
            DiagLog.warn(.edit, "stale retry", traceId: traceId, detail: "rev=\(session.lastRevision)")
            return try session.edit(make(session.lastRevision), traceId: traceId)
        }
    }

    static func sendRequest<T: Decodable>(_ session: RhwpSession, _ type: T.Type, traceId: String,
                                          _ make: (UInt64) -> RhwpRequest) throws -> T {
        do {
            return try session.request(make(session.lastRevision), as: type, traceId: traceId)
        } catch let error as RhwpError where error.isStaleRevision {
            _ = try? session.request(.info, as: RhwpInfoResult.self, traceId: traceId)
            DiagLog.warn(.edit, "stale retry", traceId: traceId, detail: "rev=\(session.lastRevision)")
            return try session.request(make(session.lastRevision), as: type, traceId: traceId)
        }
    }

    /// 지우면 함께 없어질 개체가 있어 멈췄다. 사용자가 그래도 지우겠다고 하면 retry 를 다시 넣는다.
    fileprivate struct ObjectsAtRisk: Error {
        let text: String
        let retry: Intent
    }

    fileprivate enum Intent {
        indirect case confirmed(Intent)
        case pageExtend(UInt32)
        case select(RhwpTextSelection)
        case compose(settled: String, preedit: String)
        case cancelComposition
        case replace(String)
        case paste(String)
        case command(RhwpEditCommand)
        case vertical(up: Bool, extend: Bool)
        case undo, redo
        case copy(cut: Bool)
        case toggleChar(CharToggle)
        case fontSize(deltaPt: Int)
        case charFormat(String)
        case paraFormat(String)
        case paraAdjust(action: String, value: Int32)
        case fieldSet(id: UInt32, value: String)
        case letterSpacing(delta: Int)
        case pageBreak
        case cellStep(Int)
        case collapse
        case placePage(UInt32)
        case edge(end: Bool, extend: Bool)
        case jump(JumpTarget, extend: Bool)
        case deleteTo(DeleteTarget)
        case insertRaw(String)
        case cellMove(CellDirection, block: Bool)
        case cellBlock(Bool)
        case fieldInsert(guide: String, name: String)
        case find(String, forward: Bool)
        case replaceNext(String, with: String)
        case replaceAll(String, with: String)
        case table(action: String, rows: UInt16, cols: UInt16)
        case op(name: String, args: String, scope: OpScope, quiet: Bool, note: String?)
        case goTo(RhwpTextSelection)
        case wholeTable

        var name: String {
            switch self {
            case .confirmed(let inner): return "confirmed.\(inner.name)"
            case .pageExtend: return "pageExtend"
            case .select: return "select"
            case .compose: return "compose"
            case .cancelComposition: return "cancelComposition"
            case .replace: return "replace"
            case .paste: return "paste"
            case .command(let c): return c.name
            case .vertical(let up, _): return up ? "moveUp" : "moveDown"
            case .undo: return "undo"
            case .redo: return "redo"
            case .copy(let cut): return cut ? "cut" : "copy"
            case .toggleChar(let k): return "toggle.\(k.rawValue)"
            case .fontSize: return "fontSize"
            case .charFormat: return "charFormat"
            case .paraFormat: return "paraFormat"
            case .paraAdjust(let action, _): return "para.\(action)"
            case .fieldSet: return "field.set"
            case .letterSpacing: return "letterSpacing"
            case .pageBreak: return "pageBreak"
            case .cellStep: return "cellStep"
            case .collapse: return "collapse"
            case .placePage: return "placePage"
            case .edge(let end, _): return end ? "docEnd" : "docStart"
            case .jump(let j, _): return "jump.\(j.rawValue)"
            case .deleteTo(let d): return "delete.\(d.rawValue)"
            case .insertRaw: return "insertRaw"
            case .cellMove(let d, let block): return "cellMove.\(d.rawValue).\(block ? 1 : 0)"
            case .cellBlock(let on): return "cellBlock.\(on ? 1 : 0)"
            case .fieldInsert: return "field.insert"
            case .find: return "find"
            case .replaceNext: return "replaceNext"
            case .replaceAll: return "replaceAll"
            case .table(let action, _, _): return "table.\(action)"
            case .op(let name, _, _, _, _): return "op.\(name)"
            case .goTo: return "goTo"
            case .wholeTable: return "wholeTable"
            }
        }
    }

    /// 엔진 스레드에서만 만진다.
    private final class EngineState {
        var editBegun = false
        var compositionId: UInt64?
        /// 화면이 원하는 선택(클릭·이동 결과).
        var desired: RhwpTextSelection?
        /// 엔진 편집기가 들고 있는 선택.
        var synced: RhwpTextSelection?
        var preferredX: Double?
        /// 표 칸 안 캐럿(cellPath 길이 1). 있으면 칸 편집 모드 — 편집 Intent 는 runCell 로 간다.
        var cellCaret: RhwpTextPosition?
        /// 칸 범위의 다른 끝(같은 표, 끌기로 정함). 합치기에 쓴다.
        var cellAnchor: RhwpTextPosition?
        /// 칸 안에서 조합 중인 글의 자리(같은 칸 문단 안, offset·길이).
        var cellCompose: (offset: UInt32, length: UInt32)?
        /// 칸 안 선택의 고정 끝(같은 칸). 움직이는 끝은 cellCaret.
        var cellSelAnchor: RhwpTextPosition?
        /// 찾기 대소문자 구분(엔진 스레드에서만 읽고 쓴다).
        var matchCase = false
        /// 칸 편집에서 본문·다른 표로 나갈 자리. runCell 이 정하고 run 이 옮긴다.
        var placeNext: RhwpTextPosition?
        /// 개체까지 지우겠다고 답한 요청을 도는 중.
        var objectsConfirmed = false
        /// 칸에서 창구 편집을 할 때 편집기 선택이 있던 본문 자리들. 되돌린 결과가 여기면 칸 편집을 되돌린 것이다.
        var cellBases: [RhwpTextSelection] = []
    }

    private struct EngineResult {
        var outcome: RhwpEditOutcome?
        var copied: String?
        /// 찾기·바꾸기 결과를 상태줄에 보일 말.
        var note: String?
        /// 칸 편집 뒤 캐럿.
        var cellCaret: RhwpTextPosition?
        /// 칸 안 선택(있을 때).
        var cellSelection: RhwpTextSelection?
        var quiet = false
        var opResult: String?
    }

    // MARK: 5~7단계 — 공용 편집·조회 창구

    /// 편집을 어디에 할 것인가. selection = 고른 글·칸 블록(없으면 캐럿), caret = 캐럿 자리, none = 자리와 상관없음.
    public enum OpScope { case selection, caret, none }

    /// 공용 편집 하나. 되돌리기 한 번으로 되돌아간다. done 은 화면 갱신 뒤 메인에서.
    public func op(_ name: String, _ args: [String: Any] = [:], scope: OpScope = .selection, quiet: Bool = false,
                   note: String? = nil, done: ((JSONValue?) -> Void)? = nil) {
        finishComposition()
        enqueue(.op(name: name, args: JSONValue.text(args), scope: scope, quiet: quiet, note: note), done: done)
    }

    /// 공용 조회 하나. 실패하면 nil(사유는 onUpdate 의 error 로 상태줄에 간다).
    public func ask(_ name: String, _ args: [String: Any] = [:], scope: OpScope = .selection,
                    _ done: @escaping (JSONValue?) -> Void) {
        let session = self.session, state = self.state, text = JSONValue.text(args)
        let traceId = DiagLog.newTrace()
        let started = Date()
        engine.perform({ () throws -> JSONValue in
            let (at, end) = DocumentEditor.opRange(scope, state)
            let answer = try session.request(.hwp4Query(name: name, position: at, end: end, args: text),
                                             as: String.self, traceId: traceId)
            return JSONValue(text: answer)
        }, completion: { [weak self] result in
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            switch result {
            case .success(let value):
                DiagLog.info(.edit, "feature query", traceId: traceId, detail: "name=\(name) ms=\(ms) ok=1")
                done(value)
            case .failure(let error):
                DiagLog.error(.edit, "feature query failed", traceId: traceId, error: error, detail: "name=\(name) ms=\(ms) ok=0")
                self?.onUpdate?(Update(op: "query.\(name)", outcome: nil, caret: nil, selectionRects: [],
                                       info: nil, error: error, ms: ms))
                done(nil)
            }
        })
    }

    /// 지금 고른 글(본문·칸 안). 고른 것이 없으면 빈 글.
    public func loadSelectedText(_ done: @escaping (String) -> Void) {
        query("selectedText", "", { session, state, traceId in
            let (from, to) = DocumentEditor.opRange(.selection, state)
            guard let from, let to else { return "" }
            return try session.request(.hwp4RangeText(anchor: from, focus: to), as: String.self, traceId: traceId)
        }, done)
    }

    /// 캐럿이 있는 문단의 글과 캐럿 자리.
    public func loadParagraph(_ done: @escaping ((text: String, position: RhwpTextPosition)?) -> Void) {
        query("paragraph", nil, { session, state, traceId -> (text: String, position: RhwpTextPosition)? in
            guard let at = state.cellCaret ?? state.desired?.focus else { return nil }
            let info = try session.request(.hwp4ParagraphText(position: at), as: RhwpParagraphText.self, traceId: traceId)
            return (info.text, at)
        }, done)
    }

    public func loadCharProperties(_ done: @escaping (RhwpCharProperties?, JSONValue?) -> Void) {
        query("charProperties", (nil, nil), { session, state, traceId -> (RhwpCharProperties?, JSONValue?) in
            guard let at = DocumentEditor.opRange(.selection, state).0 else { return (nil, nil) }
            let raw = try session.request(.hwp4CharPropertiesAt(position: at), as: JSONValue.self, traceId: traceId)
            let props = try? session.request(.hwp4CharPropertiesAt(position: at), as: RhwpCharProperties.self, traceId: traceId)
            return (props, raw)
        }, { done($0.0, $0.1) })
    }
    public func loadParaProperties(_ done: @escaping (JSONValue?) -> Void) {
        query("paraProperties", nil, { session, state, traceId -> JSONValue? in
            guard let at = DocumentEditor.opRange(.selection, state).0 else { return nil }
            return try session.request(.hwp4ParaPropertiesAt(position: at), as: JSONValue.self, traceId: traceId)
        }, done)
    }

    /// 코어 JSON 그대로 글자·문단 모양을 입힌다(본문 선택·칸 안 선택).
    public func applyChar(_ props: [String: Any]) { op("charFormat", ["props": props]) }
    public func applyPara(_ props: [String: Any]) { op("paraFormat", ["props": props]) }

    /// 캐럿·선택을 그 자리로 옮긴다(목록에서 고른 책갈피·메모·찾은 곳).
    public func go(to position: RhwpTextPosition, length: UInt32 = 0) {
        finishComposition()
        var end = position
        end.scalarOffset += length
        enqueue(.goTo(RhwpTextSelection(anchor: position, focus: end)))
    }

    /// 여러 자리의 캐럿 사각형(표식 그리기). 못 구한 자리는 뺀다.
    public func loadSpots(_ list: [RhwpTextPosition], _ done: @escaping ([RhwpCaretRect]) -> Void) {
        query("spots", [], { session, _, traceId in
            list.compactMap { try? session.request(.caret(position: $0), as: RhwpCaretRect.self, traceId: traceId) }
        }, done)
    }
    /// 여러 범위의 사각형(메모·변경 음영).
    public func loadRects(_ list: [RhwpTextSelection], _ done: @escaping ([RhwpSelectionRect]) -> Void) {
        query("rects", [], { session, _, traceId in
            list.flatMap { (try? session.request(.selectionRects(selection: $0), as: [RhwpSelectionRect].self, traceId: traceId)) ?? [] }
        }, done)
    }

    /// 표 전체를 칸 블록으로.
    public func selectWholeTable() { finishComposition(); enqueue(.wholeTable) }

    /// 보기 설정(조판 부호 등). 끝나면 화면이 쪽을 다시 그린다.
    public func setMarks(paragraph: Bool, codes: Bool, borders: Bool, _ done: @escaping () -> Void) {
        query("view", (), { session, _, traceId in
            try session.request(.hwp4View(paragraphMarks: paragraph, controlCodes: codes, transparentBorders: borders), traceId: traceId)
        }, done)
    }

    /// 창구에 보낼 자리. 칸 블록이면 두 칸, 고른 글이면 앞·뒤, 아니면 캐럿 하나.
    private static func opRange(_ scope: OpScope, _ state: EngineState) -> (RhwpTextPosition?, RhwpTextPosition?) {
        guard let caret = state.cellCaret ?? state.desired?.focus else { return (nil, nil) }
        guard scope == .selection else { return (caret, nil) }
        if let cell = state.cellCaret {
            if let other = state.cellAnchor { return (other, cell) }
            guard let a = state.cellSelAnchor, a != cell, sameCell(a, cell) else { return (cell, nil) }
            let forward = (paragraphIndex(a), a.scalarOffset) <= (paragraphIndex(cell), cell.scalarOffset)
            return forward ? (a, cell) : (cell, a)
        }
        guard let d = state.desired, !d.isCaret else { return (caret, nil) }
        let (from, to) = ordered(d)
        return (from, to)
    }

    private func enqueue(_ intent: Intent, done: ((JSONValue?) -> Void)? = nil) {
        let session = self.session
        let state = self.state
        let traceId = DiagLog.newTrace()
        let generation = self.generation
        engine.perform({ () throws -> (Update, String?) in
            let started = Date()
            let result: EngineResult
            do {
                // staleRevision 재시도는 요청 하나 단위로 한다(sendEdit) — Intent 통째로 다시 돌리면
                // 이미 들어간 앞 요청(굳힌 글자)이 두 번 들어간다(Gemini 치명 1, 원문 확인).
                result = try DocumentEditor.run(intent, session: session, state: state, traceId: traceId)
            } catch {
                // 조합 중 실패면 조합을 정리해 다음 키가 막히지 않게 한다. 취소가 **성공했을 때만**
                // 번호를 지운다 — 실패했는데 지우면 엔진에 조합이 남아 이후 편집이 모두 거부된다(Gemini 치명 2).
                if let id = state.compositionId {
                    do {
                        _ = try DocumentEditor.sendEdit(session, traceId: traceId) {
                            .cancelComposition(compositionId: id, expectedRevision: $0)
                        }
                        state.compositionId = nil
                    } catch {
                        DiagLog.error(.edit, "composition cleanup failed", traceId: traceId, error: error,
                                      detail: "compositionId=\(id)")
                    }
                }
                throw error
            }
            let update = try DocumentEditor.describe(intent, result: result, session: session,
                                           state: state, started: started, traceId: traceId)
            var withNote = update
            withNote.note = result.note
            withNote.generation = generation
            withNote.quiet = result.quiet
            withNote.opResult = result.opResult.map { JSONValue(text: $0) }
            return (withNote, result.copied)
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (update, copied)):
                // 선택 없이 복사하면 빈 글이 온다 — 있던 클립보드를 지우지 않는다(Gemini 낮음).
                if let copied, !copied.isEmpty { self.clipboard = copied }
                if let info = update.info {
                    self.canUndo = info.canUndo
                    self.canRedo = info.canRedo
                }
                if update.outcome != nil { self.hasBegunEditing = true }
                self.onUpdate?(update)
                done?(update.opResult ?? JSONValue([String: Any]()))
            case .failure(let error):
                self.composer.reset()
                defer { done?(nil) }
                if let risk = error as? ObjectsAtRisk {
                    DiagLog.info(.edit, "objects at risk", traceId: traceId, detail: "intent=\(intent.name) \(risk.text)")
                    self.onObjectsAtRisk?(risk.text) { [weak self] in self?.enqueue(.confirmed(risk.retry)) }
                    return
                }
                let unsupported = (error as? RhwpError).map { e -> Bool in
                    if case .engine(let code, _, _) = e { return code == RhwpErrorCode.unsupported.rawValue }
                    return false
                } ?? false
                if unsupported {
                    DiagLog.warn(.edit, "edit refused", traceId: traceId,
                                 detail: "intent=\(intent.name) reason=\(error.localizedDescription)")
                } else {
                    DiagLog.error(.edit, "edit failed", traceId: traceId, error: error,
                                  detail: "intent=\(intent.name)")
                }
                var failed = Update(op: intent.name, outcome: nil, caret: nil, selectionRects: [],
                                    info: nil, error: error, ms: 0)
                failed.generation = generation
                self.onUpdate?(failed)
            }
        })
    }

    /// 엔진 스레드. 편집 요청을 순서대로 보낸다.
    private static func run(_ intent: Intent, session: RhwpSession, state: EngineState,
                            traceId: String) throws -> EngineResult {
        if case .confirmed(let inner) = intent {
            state.objectsConfirmed = true
            defer { state.objectsConfirmed = false }
            return try run(inner, session: session, state: state, traceId: traceId)
        }
        // 칸 블록(F5)에 모양을 입히면 고른 칸 모두에 — 칸 하나짜리 옛 경로 대신 창구로 보낸다(TB-27).
        if state.cellAnchor != nil {
            func block(_ name: String, _ props: String) throws -> EngineResult {
                try run(.op(name: name, args: "{\"props\":\(props)}", scope: .selection, quiet: false, note: nil),
                        session: session, state: state, traceId: traceId)
            }
            switch intent {
            case .paraFormat(let props): return try block("paraFormat", props)
            case .charFormat(let props): return try block("charFormat", props)
            default: break
            }
        }
        func ed(_ make: (UInt64) -> RhwpRequest) throws -> RhwpEditOutcome {
            try DocumentEditor.sendEdit(session, traceId: traceId, make)
        }
        func rq<T: Decodable>(_ type: T.Type, _ make: (UInt64) -> RhwpRequest) throws -> T {
            try DocumentEditor.sendRequest(session, type, traceId: traceId, make)
        }

        /// 조합을 굳힌다(조합 중에는 다른 편집이 거부된다).
        func commitComposition() throws -> RhwpEditOutcome? {
            guard let id = state.compositionId else { return nil }
            let o = try ed { .commitComposition(compositionId: id, expectedRevision: $0) }
            state.compositionId = nil          // 성공한 뒤에 지운다
            return o
        }

        /// 편집 상태로 들어가고, 화면이 원하는 선택을 엔진에 맞춘다.
        func ensureEditing() throws {
            guard let desired = state.desired else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "캐럿이 없습니다 — 문서를 먼저 클릭하십시오", op: "beginEdit")
            }
            if !state.editBegun {
                let o = try ed { .beginEdit(selection: desired, expectedRevision: $0) }
                state.editBegun = true
                state.synced = o.selection
                state.desired = o.selection
                return
            }
            if state.synced != desired {
                _ = try commitComposition()
                let o: RhwpEditOutcome
                do {
                    o = try ed { .setSelection(selection: desired, expectedRevision: $0) }
                } catch {
                    // 누름틀 값이 짧아지는 등으로 화면 캐럿이 문단 길이를 넘었을 수 있다 — 그 문단 처음으로 한 번 더.
                    var fallback = desired.focus
                    fallback.scalarOffset = 0
                    DiagLog.warn(.edit, "selection fallback", traceId: traceId,
                                 detail: "para=\(fallback.paragraph) offset=\(desired.focus.scalarOffset)")
                    o = try ed { .setSelection(selection: RhwpTextSelection(caretAt: fallback), expectedRevision: $0) }
                }
                state.synced = o.selection
                state.desired = o.selection
            }
        }

        func adopt(_ o: RhwpEditOutcome) -> EngineResult {
            state.synced = o.selection
            state.desired = o.selection
            return EngineResult(outcome: o, copied: nil)
        }

        /// 편집기 선택(아무 본문 자리일 수 있다)은 엔진 쪽에만 두고, 화면 캐럿은 사용자가 둔 자리 그대로.
        func keepScreenCaret(_ o: RhwpEditOutcome) -> EngineResult {
            state.synced = o.selection
            var shown = o
            shown.selection = state.desired ?? o.selection
            return EngineResult(outcome: shown, copied: nil)
        }

        /// 캐럿을 그 자리에 둔다 — 칸이면 칸 편집으로, 본문이면 엔진 선택까지 맞춘다. anchor 를 주면 거기서부터 선택.
        func place(_ p: RhwpTextPosition, anchor: RhwpTextPosition? = nil) throws -> EngineResult {
            // 못 두는 자리였으면 있던 캐럿으로 되돌린다 — 실패한 자리가 남으면 다음 키가 모두 막힌다(Gemini 2).
            let saved = (state.cellCaret, state.cellCompose, state.cellSelAnchor, state.cellAnchor, state.desired)
            do {
                state.cellCompose = nil
                state.cellSelAnchor = nil
                state.cellAnchor = nil
                if !p.cellPath.isEmpty {
                    _ = try commitComposition()
                    state.cellCaret = p
                    return EngineResult(outcome: nil, copied: nil, note: nil, cellCaret: p)
                }
                state.cellCaret = nil
                let selection = RhwpTextSelection(anchor: anchor ?? p, focus: p)
                state.desired = selection
                try ensureEditing()
                return adopt(try ed { .setSelection(selection: selection, expectedRevision: $0) })
            } catch {
                (state.cellCaret, state.cellCompose, state.cellSelAnchor, state.cellAnchor, state.desired) = saved
                throw error
            }
        }
        /// 창구 편집 뒤 — 캐럿·선택을 있던 자리에 둔다. 그 자리가 없어졌으면 문단 처음, 그것도 없으면 문서 처음.
        func restoreCaret(_ outcome: RhwpEditOutcome?) throws -> EngineResult {
            func alive(_ p: RhwpTextPosition) -> Bool {
                (try? session.request(.hwp4ParagraphText(position: p), as: RhwpParagraphText.self, traceId: traceId))
                    .map { Int(p.scalarOffset) <= $0.text.unicodeScalars.count } ?? false
            }
            if let cell = state.cellCaret {
                var p = cell
                if !alive(p) { p.scalarOffset = 0; state.cellSelAnchor = nil }
                if alive(p) {
                    state.cellCaret = p
                    if let a = state.cellAnchor, !alive(a) { state.cellAnchor = nil }
                    var result = EngineResult(outcome: outcome, cellCaret: p)
                    if let a = state.cellSelAnchor { result.cellSelection = RhwpTextSelection(anchor: a, focus: p) }
                    return result
                }
            } else if let d = state.desired {
                if alive(d.focus), alive(d.anchor) {
                    guard var o = outcome else { return EngineResult() }
                    o.selection = d
                    return EngineResult(outcome: o)
                }
                var p = d.focus
                p.scalarOffset = 0
                if alive(p) { return merged(try place(p), outcome) }
            }
            state.cellCaret = nil
            state.cellAnchor = nil
            state.cellSelAnchor = nil
            guard let p = try session.request(.hwp4DocEdge(end: false), as: RhwpPlace.self, traceId: traceId).position else {
                return EngineResult(outcome: outcome, quiet: true)
            }
            return merged(try place(p), outcome)
        }
        /// 옮긴 결과에 '문서가 바뀌었다'를 합친다.
        func merged(_ placed: EngineResult, _ outcome: RhwpEditOutcome?) -> EngineResult {
            var result = placed
            if var o = outcome {
                o.selection = placed.outcome?.selection ?? o.selection
                result.outcome = o
            }
            return result
        }
        /// 블록을 지우거나 덮어쓰기 전에 — 함께 없어질 개체가 있으면 묻는다.
        func guardSelection(_ textLength: Int, retry: Intent) throws {
            guard let d = state.desired, !d.isCaret else { return }
            try confirmObjects(d.anchor, d.focus, textLength: textLength, retry: retry,
                               session: session, state: state, traceId: traceId)
        }
        /// 상류가 캐럿을 못 두는 자리(글자처럼 놓인 그림·표·각주가 든 문단)를 만나 이동이 거부됐는가.
        func blocked(_ error: Error) -> Bool {
            guard let e = error as? RhwpError, case .engine(let code, _, _) = e else { return false }
            return code == RhwpErrorCode.unsupported.rawValue
        }
        /// 거기를 건너뛴 다음(앞) 자리. 없으면 제자리.
        func stepOver(from p: RhwpTextPosition, forward: Bool) throws -> EngineResult {
            let next = try session.request(.hwp4Navigate(position: p, forward: forward), as: RhwpPlace.self,
                                           traceId: traceId).position
            DiagLog.info(.edit, "step over", traceId: traceId,
                         detail: "from=\(p.paragraph) to=\(next.map { Int($0.paragraph) } ?? -1) cell=\(next?.cellPath.count ?? 0)")
            return try place(next ?? p)
        }

        switch intent {
        case .placePage(let page):
            if let p = try session.request(.hwp4PageStart(page: page), as: RhwpPlace.self, traceId: traceId).position {
                return try place(p)
            }
            // 앞 쪽에서 이어진 긴 문단만 있는 쪽 — 쪽 위쪽을 누른 것으로 본다.
            for y in [200.0, 420.0, 640.0, 860.0] {
                for x in [200.0, 400.0] {
                    guard let hit = try? session.request(.hitTest(page: page, x: x, y: y), as: RhwpHitTest.self,
                                                         traceId: traceId) else { continue }
                    if let placed = try? place(hit.position) { return placed }
                }
            }
            throw RhwpError.engine(code: RhwpErrorCode.unsupported.rawValue,
                                   message: "이 쪽에는 캐럿을 둘 글이 없습니다", op: intent.name)
        case .pageExtend(let page):
            guard state.cellCaret == nil else {
                return EngineResult(outcome: nil, copied: nil, note: "표 칸 안에서는 쪽 단위로 고를 수 없습니다")
            }
            guard let anchor = state.desired?.anchor,
                  let p = try session.request(.hwp4PageStart(page: page), as: RhwpPlace.self, traceId: traceId).position,
                  p.cellPath.isEmpty, p.section == anchor.section else {
                return EngineResult(outcome: nil, copied: nil, note: "그 쪽까지는 고를 수 없습니다(표로 시작하거나 구역이 다름)")
            }
            return try place(p, anchor: anchor)
        case let .edge(end, extend):
            guard let p = try session.request(.hwp4DocEdge(end: end), as: RhwpPlace.self, traceId: traceId).position else {
                return EngineResult(outcome: nil, copied: nil)
            }
            let anchor = state.cellCaret == nil ? state.desired?.anchor : nil
            return try place(p, anchor: extend && anchor?.section == p.section ? anchor : nil)
        case let .goTo(selection):
            var result = try place(selection.focus, anchor: selection.isCaret ? nil : selection.anchor)
            if !selection.isCaret, !selection.focus.cellPath.isEmpty {
                state.cellSelAnchor = selection.anchor
                result.cellSelection = selection
            }
            return result
        case let .op(name, args, scope, quiet, note):
            _ = try commitComposition()
            state.cellCompose = nil
            state.preferredX = nil
            let (at, end) = DocumentEditor.opRange(scope, state)
            let hadPlace = at != nil
            try DocumentEditor.beginAnywhere(session: session, state: state, traceId: traceId)
            if !hadPlace { state.desired = nil }        // 편집기를 여느라 둔 자리는 화면 캐럿이 아니다
            let r = try rq(RhwpOpResult.self) {
                .hwp4Op(name: name, position: at, end: end, args: args, expectedRevision: $0)
            }
            if state.cellCaret != nil {
                let bases: [RhwpTextSelection] = [state.synced, r.outcome?.selection].compactMap { $0 }
                state.cellBases = Array((state.cellBases + bases).suffix(40))
            }
            state.synced = nil                          // 구조가 바뀌었을 수 있다 — 다음 편집 때 다시 맞춘다
            var result: EngineResult
            if quiet || !hadPlace {
                result = EngineResult(outcome: r.outcome, quiet: true)
            } else if let next = r.position {
                result = try place(next)
                if var o = r.outcome {
                    o.selection = result.outcome?.selection ?? o.selection
                    result.outcome = o
                }
            } else {
                result = try restoreCaret(r.outcome)
            }
            result.note = note
            result.opResult = r.result
            return result
        default: break
        }

        // 표 칸 편집 모드 — 칸에서 되는 것은 칸으로, 나머지는 칸을 나가 본문으로.
        if let cell = state.cellCaret {
            if let handled = try runCell(intent, cell: cell, session: session, state: state,
                                         traceId: traceId, adopt: adopt) {
                return handled
            }
            if let next = state.placeNext {
                state.placeNext = nil
                return try place(next)
            }
        }

        switch intent {
        case .select(let selection):
            // 엔진에는 다음 편집 때 맞춘다(클릭마다 setSelection 을 보내지 않는다).
            state.desired = selection
            state.preferredX = nil
            return EngineResult(outcome: nil, copied: nil)

        case let .compose(settled, preedit):
            // 조합이 열려 있으면 그 자리에서 굳힌다 — 그사이 클릭으로 desired 가 바뀌었어도
            // 선택을 먼저 옮기면 굳힐 글자가 새 자리에 들어간다.
            if state.compositionId == nil {
                try ensureEditing()
                // 조합기는 비워지므로 '지우기'만 다시 한다(글자는 다시 친다).
                try guardSelection((settled + preedit).unicodeScalars.count, retry: .command(.deleteBackward))
            }
            var last: RhwpEditOutcome?
            if !settled.isEmpty {
                if let id = state.compositionId {
                    let updated = try ed { .updateComposition(compositionId: id, text: settled,
                                                            expectedRevision: $0) }
                    // commit 은 documentChanged=false 를 준다 — 마지막 미리보기와 다른 글로 굳혔으면
                    // 다시 그려야 하므로 update 의 것을 합친다(Gemini 보통).
                    if var committed = try commitComposition() {
                        committed.documentChanged = committed.documentChanged || updated.documentChanged
                        last = committed
                    }
                } else {
                    last = try ed { .replaceSelection(text: settled, expectedRevision: $0) }
                }
            }
            if !preedit.isEmpty {
                if state.compositionId == nil {
                    let begun = try ed { .beginComposition(expectedRevision: $0) }
                    guard let id = begun.compositionId else {
                        throw RhwpError.decodingFailed(op: "beginComposition", reason: "compositionId 없음")
                    }
                    state.compositionId = id
                }
                last = try ed { .updateComposition(compositionId: state.compositionId!,
                                                           text: preedit, expectedRevision: $0) }
            }
            state.preferredX = nil
            return last.map(adopt) ?? EngineResult(outcome: nil, copied: nil)

        case .cancelComposition:
            // 조합을 백스페이스로 다 지운 경우. cancel 은 조합 전 상태(덮어쓴 선택 글까지)를 되살리므로
            // 빈 글로 굳힌다 — 선택을 덮어쓰기 시작했으면 그 글은 지워진 것으로 둔다(Gemini Q3, 한글 IME 동작).
            guard let id = state.compositionId else { return EngineResult(outcome: nil, copied: nil) }
            let updated = try ed { .updateComposition(compositionId: id, text: "", expectedRevision: $0) }
            guard var o = try commitComposition() else { return adopt(updated) }
            o.documentChanged = o.documentChanged || updated.documentChanged
            return adopt(o)

        case .replace(let text):
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            try guardSelection(text.unicodeScalars.count, retry: intent)
            return adopt(try ed { .replaceSelection(text: text, expectedRevision: $0) })

        case .paste(let text):
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            try guardSelection(text.unicodeScalars.count, retry: intent)
            return adopt(try ed { .pasteText(text: text, expectedRevision: $0) })

        case .command(let command):
            do { try ensureEditing() } catch where blocked(error) {
                // 못 두는 자리를 누른 뒤에도 화살표로는 빠져나온다.
                guard let from = state.desired?.focus else { throw error }
                switch command {
                case .moveLeft(false): return try stepOver(from: from, forward: false)
                case .moveRight(false): return try stepOver(from: from, forward: true)
                default: throw error
                }
            }
            _ = try commitComposition()
            switch command {
            case .deleteBackward, .deleteForward, .splitParagraph: try guardSelection(0, retry: intent)
            default: break
            }
            let r: RhwpCommandResult
            do {
                r = try rq(RhwpCommandResult.self) { .executeCommand(command: command, expectedRevision: $0) }
            } catch where blocked(error) {
                guard let from = state.desired?.focus else { throw error }
                switch command {
                case .moveLeft(false): return try stepOver(from: from, forward: false)
                case .moveRight(false): return try stepOver(from: from, forward: true)
                default: throw error
                }
            }
            state.preferredX = r.preferredX
            return adopt(r.outcome)

        case let .vertical(up, extend):
            do { try ensureEditing() } catch where blocked(error) && !extend {
                guard let from = state.desired?.focus else { throw error }
                return try stepOver(from: from, forward: !up)
            }
            _ = try commitComposition()
            let x = state.preferredX
            let command: RhwpEditCommand = up ? .moveUp(extendSelection: extend, preferredX: x)
                                              : .moveDown(extendSelection: extend, preferredX: x)
            let r: RhwpCommandResult
            do {
                r = try rq(RhwpCommandResult.self) { .executeCommand(command: command, expectedRevision: $0) }
            } catch where blocked(error) && !extend {
                // 표를 만났으면 그 칸으로 들어가고, 그림 등은 건너뛴다.
                guard let from = state.desired?.focus else { throw error }
                return try stepOver(from: from, forward: !up)
            }
            state.preferredX = r.preferredX ?? x      // 엔진이 준 열을 그대로 보관한다
            return adopt(r.outcome)

        case .undo, .redo:
            guard state.editBegun else { return EngineResult(outcome: nil, copied: nil) }
            _ = try commitComposition()
            let undo = intentIsUndo(intent)
            let o = try ed { undo ? .undo(expectedRevision: $0) : .redo(expectedRevision: $0) }
            state.preferredX = nil
            return adopt(o)

        case .copy(let cut):
            try ensureEditing()
            _ = try commitComposition()
            if cut { try guardSelection(0, retry: intent) }
            let r = try rq(RhwpClipboardResult.self) {
                cut ? .cutSelection(expectedRevision: $0) : .copySelection(expectedRevision: $0)
            }
            var result = r.outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            result.copied = r.payload.plainText
            return result

        case let .table(action, rows, cols):
            guard action == "create" else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "표 칸을 먼저 누르십시오", op: intent.name)
            }
            try ensureEditing()
            _ = try commitComposition()
            guard let at = state.synced?.focus else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "캐럿이 없습니다", op: intent.name)
            }
            let r = try rq(RhwpCellEditResult.self) {
                .hwp4TableOp(position: at, action: action, rows: rows, cols: cols, other: nil,
                             expectedRevision: $0)
            }
            // 새 표의 첫 칸으로 들어간다(칸 편집 모드).
            state.cellCaret = r.position
            state.cellCompose = nil
            state.cellAnchor = nil
            var result = r.outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            result.cellCaret = r.position
            result.note = "표 \(rows)×\(cols) 만듦"
            return result

        case .cellStep, .cellMove, .cellBlock:
            return EngineResult(outcome: nil, copied: nil)   // 칸 밖이면 할 일이 없다
        case .wholeTable:
            return EngineResult(note: "표 칸을 먼저 누르십시오")
        case .placePage, .edge, .pageExtend, .confirmed, .op, .goTo:
            return EngineResult(outcome: nil, copied: nil)   // 위에서 끝났다
        case let .jump(target, extend):
            guard let current = state.desired else { return EngineResult(outcome: nil, copied: nil) }
            state.preferredX = nil
            let p = try DocumentEditor.resolve(target, from: current.focus, extend: extend, session: session, traceId: traceId)
            // 선택을 늘리는 중에는 표 안으로 들어가지 않는다.
            if extend, !p.cellPath.isEmpty || p.section != current.anchor.section { return EngineResult(outcome: nil, copied: nil) }
            return try place(p, anchor: extend ? current.anchor : nil)
        case .deleteTo(let target):
            try ensureEditing()
            _ = try commitComposition()
            guard let current = state.desired else { return EngineResult(outcome: nil, copied: nil) }
            state.preferredX = nil
            var range = current
            if current.isCaret || target == .line {
                var from = current.focus, to = current.focus
                switch target {
                case .wordLeft, .wordRight:
                    let left = target == .wordLeft
                    let p = try DocumentEditor.resolve(left ? .wordLeft : .wordRight, from: current.focus,
                                                       session: session, traceId: traceId)
                    guard p.paragraph == current.focus.paragraph, p.section == current.focus.section, p.cellPath.isEmpty else {
                        // 문단 경계 — 범위 지우기 대신 문단 합치기로(문단 끝에 붙은 표·그림을 지키며 잇는다).
                        let join: RhwpEditCommand = left ? .deleteBackward : .deleteForward
                        return adopt(try rq(RhwpCommandResult.self) { .executeCommand(command: join, expectedRevision: $0) }.outcome)
                    }
                    if left { from = p } else { to = p }
                    guard from != to else { return EngineResult(outcome: nil, copied: nil) }
                case .line, .lineEnd:
                    let line = try session.request(.hwp4LineEdge(position: current.focus), as: RhwpLineEdge.self, traceId: traceId)
                    if target == .line { from.scalarOffset = line.start }
                    to.scalarOffset = max(line.end, from.scalarOffset)
                    if from == to {
                        // 빈 줄 — 줄 자체를 없앤다. "줄 끝까지"는 지울 것이 없다.
                        guard target == .line else { return EngineResult(outcome: nil, copied: nil) }
                        state.synced = try ed { .setSelection(selection: RhwpTextSelection(caretAt: from), expectedRevision: $0) }.selection
                        return adopt(try rq(RhwpCommandResult.self) { .executeCommand(command: .deleteForward, expectedRevision: $0) }.outcome)
                    }
                }
                range = RhwpTextSelection(anchor: from, focus: to)
            }
            try confirmObjects(range.anchor, range.focus, textLength: 0, retry: intent,
                               session: session, state: state, traceId: traceId)
            // 엔진 선택이 바뀐 것을 적어 둔다 — 지우기가 거부되면 다음 편집이 화면 캐럿으로 되돌려 놓는다(Gemini 3).
            state.synced = try ed { .setSelection(selection: range, expectedRevision: $0) }.selection
            return adopt(try ed { .replaceSelection(text: "", expectedRevision: $0) })
        case .insertRaw(let text):
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            try guardSelection(text.unicodeScalars.count, retry: intent)
            let cleared = state.desired?.isCaret == false
            if cleared { _ = adopt(try ed { .replaceSelection(text: "", expectedRevision: $0) }) }
            guard let at = state.desired?.focus else { return EngineResult(outcome: nil, copied: nil) }
            // 블록 지우기와 넣기를 되돌리기 한 번으로 묶는다(Gemini 1).
            let r = try rq(RhwpCellEditResult.self) { .hwp4BodyInsert(position: at, text: text, merge: cleared, expectedRevision: $0) }
            let changed = r.outcome?.documentChanged ?? false
            var result = try place(r.position)
            result.outcome?.documentChanged = changed
            return result
        case .collapse:
            guard let d = state.desired, d.anchor != d.focus else { return EngineResult(outcome: nil, copied: nil) }
            state.desired = RhwpTextSelection(caretAt: d.focus)
            try ensureEditing()                               // 엔진 선택을 캐럿으로 맞춘다
            let o = try ed { .setSelection(selection: RhwpTextSelection(caretAt: d.focus), expectedRevision: $0) }
            return adopt(o)
        case .pageBreak:
            try ensureEditing()
            _ = try commitComposition()
            guard let at = state.synced?.focus else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue, message: "캐럿이 없습니다", op: intent.name)
            }
            let r = try rq(RhwpCellEditResult.self) { .hwp4PageBreak(position: at, expectedRevision: $0) }
            var result = r.outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            // 캐럿은 새 쪽 첫 문단 처음으로(엔진 편집기 선택은 다음 편집 때 맞춘다).
            let caret = RhwpTextSelection(caretAt: r.position)
            state.desired = caret
            result.outcome?.selection = caret
            result.note = "쪽 나눔"
            return result
        case .toggleChar, .fontSize, .letterSpacing, .charFormat, .paraFormat, .paraAdjust:
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            return try runStage4(intent, session: session, state: state, traceId: traceId,
                                 ensureEditing: ensureEditing, adopt: adopt)

        case let .fieldSet(id, value):
            // 누름틀이 든 문단은 세션 편집기가 받지 않는다(조판 부호 문단) — 캐럿에 맞추지 않고 편집기만 연다.
            // 값 넣기는 코어 함수라 선택과 상관없다.
            _ = try commitComposition()
            try DocumentEditor.beginAnywhere(session: session, state: state, traceId: traceId)
            var r = keepScreenCaret(try ed { .hwp4FieldSet(fieldId: id, value: value, expectedRevision: $0) })
            r.note = value.isEmpty ? "누름틀 비움" : "누름틀 값 넣음"
            return r

        case let .fieldInsert(guide, name):
            // 화면 캐럿 자리에 넣는다. 그 문단에 조판 부호(다른 누름틀 등)가 있어도 되게 편집기만 연다.
            _ = try commitComposition()
            guard let at = state.desired?.focus ?? state.synced?.focus else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "캐럿이 없습니다", op: intent.name)
            }
            try DocumentEditor.beginAnywhere(session: session, state: state, traceId: traceId)
            var r = keepScreenCaret(try ed { .hwp4FieldInsert(position: at, guide: guide, name: name, expectedRevision: $0) })
            r.note = "누름틀 넣음"
            return r

        case .find, .replaceNext, .replaceAll:
            // 캐럿이 없어도 된다 — 찾기는 보기 상태에서도 되므로 먼저 찾고, 찾은 자리로 편집에 들어간다.
            // 문서 처음 (0,0,0)으로 beginEdit 하면 첫 문단이 표·개체인 문서에서 실패한다(Gemini 높음).
            if state.desired != nil || state.synced != nil {
                try ensureEditing()
                _ = try commitComposition()
            }
            state.preferredX = nil
            return try runStage4(intent, session: session, state: state, traceId: traceId,
                                 ensureEditing: ensureEditing, adopt: adopt)
        }
    }

    /// 선택의 앞쪽 끝과 뒤쪽 끝(문단·글자 순).
    private static func ordered(_ s: RhwpTextSelection) -> (RhwpTextPosition, RhwpTextPosition) {
        (s.anchor.paragraph, s.anchor.scalarOffset) <= (s.focus.paragraph, s.focus.scalarOffset)
            ? (s.anchor, s.focus) : (s.focus, s.anchor)
    }

    /// 편집기(Edit 상태)를 연다 — 본문 캐럿 자리를 모를 때(표만 누름, 누름틀 목록에서 바로 값 넣기),
    /// 조판 부호 없는 본문 문단 후보로 beginEdit 한다. 되돌리기 기록이 편집기에 쌓이므로 코어 편집 전에 필요하다.
    private static func beginAnywhere(session: RhwpSession, state: EngineState, traceId: String) throws {
        guard !state.editBegun else { return }
        let candidates = try session.request(.hwp4BodyCandidates, as: [RhwpBodyCandidate].self,
                                             traceId: traceId)
        var lastError: Error?
        for c in candidates {
            let at = RhwpTextSelection(caretAt: RhwpTextPosition(section: c.section, paragraph: c.paragraph))
            do {
                let o = try DocumentEditor.sendEdit(session, traceId: traceId) {
                    .beginEdit(selection: at, expectedRevision: $0)
                }
                state.editBegun = true
                state.synced = o.selection
                state.desired = state.desired ?? o.selection
                return
            } catch { lastError = error }
        }
        throw lastError ?? RhwpError.engine(code: RhwpErrorCode.unsupported.rawValue,
                                            message: "편집할 수 있는 본문 문단이 없습니다", op: "beginEdit")
    }

    static func spacingJSON(_ props: RhwpCharProperties, _ delta: Int) -> (props: String, value: Int) {
        let current = props.spacings?.first ?? 0
        let value = max(-50, min(50, current + delta))
        return (#"{"spacings":[\#(Array(repeating: String(value), count: 7).joined(separator: ","))]}"#, value)
    }

    /// 칸 주소 "B3"(칸 글자 + 줄 번호).
    static func cellAddress(row: UInt32, col: UInt32) -> String {
        var c = Int(col), letters = ""
        repeat { letters = String(UnicodeScalar(UInt8(65 + c % 26))) + letters; c = c / 26 - 1 } while c >= 0
        return "\(letters)\(row + 1)"
    }

    /// 이 범위를 지우면 표·그림 등이 함께 없어지면 멈추고 묻는다(한 번 답한 요청은 그냥 지난다).
    private static func confirmObjects(_ anchor: RhwpTextPosition, _ focus: RhwpTextPosition, textLength: Int,
                                       retry: Intent, session: RhwpSession, state: EngineState, traceId: String) throws {
        guard !state.objectsConfirmed else { return }
        let found = try session.request(.hwp4RangeObjects(anchor: anchor, focus: focus, textLength: UInt32(min(textLength, 100_000))),
                                        as: RhwpRangeObjects.self, traceId: traceId)
        guard !found.summary.isEmpty else { return }
        throw ObjectsAtRisk(text: found.summary, retry: retry)
    }

    private static func paragraphIndex(_ p: RhwpTextPosition) -> UInt32 { p.cellPath.last?.paragraph ?? p.paragraph }
    private static func moved(_ p: RhwpTextPosition, paragraph: UInt32, offset: Int) -> RhwpTextPosition {
        var q = p
        if q.cellPath.isEmpty { q.paragraph = paragraph } else { q.cellPath[q.cellPath.count - 1].paragraph = paragraph }
        q.scalarOffset = UInt32(max(0, offset))
        return q
    }
    /// 낱말·문단 이동의 도착 자리. 문단 끝을 넘으면 본문은 캐럿을 둘 수 있는 다음 문단, 칸은 같은 칸 안.
    private static func resolve(_ jump: JumpTarget, from p: RhwpTextPosition, extend: Bool = false, session: RhwpSession,
                                traceId: String) throws -> RhwpTextPosition {
        let info = try session.request(.hwp4ParagraphText(position: p), as: RhwpParagraphText.self, traceId: traceId)
        let text = Array(info.text.unicodeScalars)
        let blank = CharacterSet.whitespaces
        let here = min(Int(p.scalarOffset), text.count)
        let index = paragraphIndex(p)
        func neighbor(_ forward: Bool) throws -> RhwpTextPosition {
            if p.cellPath.isEmpty {
                return try session.request(.hwp4Navigate(position: p, forward: forward), as: RhwpPlace.self,
                                           traceId: traceId).position ?? p
            }
            if forward { return index + 1 < info.paragraphCount ? moved(p, paragraph: index + 1, offset: 0) : p }
            guard index > 0 else { return p }
            let q = moved(p, paragraph: index - 1, offset: 0)
            let previous = try session.request(.hwp4ParagraphText(position: q), as: RhwpParagraphText.self, traceId: traceId)
            return moved(p, paragraph: index - 1, offset: previous.text.unicodeScalars.count)
        }
        switch jump {
        case .wordStart, .wordLeft:
            var i = here
            if jump == .wordLeft {
                if i == 0 { return try neighbor(false) }
                while i > 0, blank.contains(text[i - 1]) { i -= 1 }
            }
            while i > 0, !blank.contains(text[i - 1]) { i -= 1 }
            return moved(p, paragraph: index, offset: i)
        case .wordEnd, .wordRight:
            var i = here
            if jump == .wordRight, i >= text.count { return try neighbor(true) }
            while i < text.count, !blank.contains(text[i]) { i += 1 }
            if jump == .wordRight { while i < text.count, blank.contains(text[i]) { i += 1 } }
            return moved(p, paragraph: index, offset: i)
        case .lineStart, .lineEnd:
            func edge(_ q: RhwpTextPosition) throws -> RhwpLineEdge {
                try session.request(.hwp4LineEdge(position: q), as: RhwpLineEdge.self, traceId: traceId)
            }
            let line = try edge(p)
            if jump == .lineStart { return moved(p, paragraph: index, offset: Int(line.start)) }
            var end = Int(line.end)
            // 자동으로 넘어간 줄의 끝은 다음 줄 처음과 같은 자리다 — 줄 끝 빈칸 앞에 둬야 캐럿이 이 줄에 남는다.
            if !extend, end > Int(line.start), end <= text.count, blank.contains(text[end - 1]),
               try edge(moved(p, paragraph: index, offset: end)).line > line.line { end -= 1 }
            return moved(p, paragraph: index, offset: end)
        case .paraStart: return moved(p, paragraph: index, offset: 0)
        case .paraEnd: return moved(p, paragraph: index, offset: text.count)
        case .paraUp:
            if here > 0 { return moved(p, paragraph: index, offset: 0) }
            var q = try neighbor(false)
            if q.cellPath.count == p.cellPath.count { q.scalarOffset = 0 }
            return q
        case .paraDown: return try neighbor(true)
        }
    }

    static func sameCell(_ a: RhwpTextPosition, _ b: RhwpTextPosition) -> Bool {
        guard a.cellPath.count == 1, b.cellPath.count == 1 else { return false }
        return a.section == b.section && a.paragraph == b.paragraph
            && a.cellPath[0].control == b.cellPath[0].control && a.cellPath[0].cell == b.cellPath[0].cell
    }

    private static func paraNote(_ action: String, _ value: Int32) -> String {
        switch action {
        case "lineSpacing": return "줄 간격 \(value)%"
        case "lineSpacingStep": return value > 0 ? "줄 간격 넓게" : "줄 간격 좁게"
        case "marginRight": return value > 0 ? "오른쪽 여백 늘림" : "오른쪽 여백 줄임"
        case "margin": return value > 0 ? "왼쪽 여백 늘림" : "왼쪽 여백 줄임"
        case "indent": return value == 0 ? "들여쓰기 없앰" : (value > 0 ? "첫 줄 들여쓰기" : "첫 줄 내어쓰기")
        case "bullet": return "글머리표 켜기/끄기"
        case "numbering": return "문단 번호 켜기/끄기"
        default: return "문단 모양"
        }
    }

    /// 켜기/끄기 글자 모양 — 첫 글자 모양의 반대.
    private static func toggledProps(_ key: CharToggle, _ props: RhwpCharProperties) -> String {
        let now: Bool
        switch key {
        case .bold: now = props.bold ?? false
        case .italic: now = props.italic ?? false
        case .underline: now = props.underline ?? false
        case .strikethrough: now = props.strikethrough ?? false
        case .superscript: now = props.superscript ?? false
        case .subscriptText: now = props.`subscript` ?? false
        }
        // 위·아래 첨자는 하나만 — 켤 때 반대쪽을 끈다.
        switch key {
        case .superscript where !now: return #"{"superscript":true,"subscript":false}"#
        case .subscriptText where !now: return #"{"subscript":true,"superscript":false}"#
        default: return #"{"\#(key.rawValue)":\#(!now)}"#
        }
    }

    private static func jsonEscape(_ text: String) -> String {
        let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// 4단계 Intent. run 에서 넘어온다(편집 상태는 이미 맞춰져 있다).
    private static func runStage4(_ intent: Intent, session: RhwpSession, state: EngineState,
                                  traceId: String,
                                  ensureEditing: () throws -> Void,
                                  adopt: (RhwpEditOutcome) -> EngineResult) throws -> EngineResult {
        func ed(_ make: (UInt64) -> RhwpRequest) throws -> RhwpEditOutcome {
            try DocumentEditor.sendEdit(session, traceId: traceId, make)
        }
        func rq<T: Decodable>(_ type: T.Type, _ make: (UInt64) -> RhwpRequest) throws -> T {
            try DocumentEditor.sendRequest(session, type, traceId: traceId, make)
        }
        let docStart = RhwpTextPosition()
        let current = state.synced ?? state.desired ?? RhwpTextSelection(caretAt: docStart)
        let hasCaret = state.synced != nil || state.desired != nil
        let (start, end) = ordered(current)

        // ── 찾기 도우미 ──
        // 상류 search_text_native 는 앞으로 찾을 때 `offset > from`(엄격)이고, 못 찾으면 첫 결과로 돌아간다
        // (search_query.rs 399-410, 원문 확인 — Gemini 치명). 그래서 "정확히 이 자리에서 시작하는 것"은
        // **뒤로** 찾기(offset < from+1)로 가린다.
        func search(_ query: String, from: RhwpTextPosition, forward: Bool) throws -> RhwpFindResult {
            try session.request(.hwp4FindText(query: query, from: from, forward: forward, caseSensitive: state.matchCase),
                                as: RhwpFindResult.self, traceId: traceId)
        }
        /// p 에서 시작하는 찾은 글이 있으면 그 길이.
        func matchLength(at p: RhwpTextPosition, _ query: String) throws -> UInt32? {
            let probe = RhwpTextPosition(section: p.section, paragraph: p.paragraph, scalarOffset: p.scalarOffset + 1)
            let r = try search(query, from: probe, forward: false)
            guard r.found, r.sec == p.section, r.para == p.paragraph, r.charOffset == p.scalarOffset else { return nil }
            return r.length
        }
        /// p 이상(같은 자리 포함)에서 처음 찾은 것.
        func findFrom(_ p: RhwpTextPosition, _ query: String) throws -> RhwpFindResult {
            if let length = try matchLength(at: p, query) {
                var r = try search(query, from: p, forward: true)     // 개수(totalMatchCount)를 얻으려고
                r.found = true; r.sec = p.section; r.para = p.paragraph
                r.charOffset = p.scalarOffset; r.length = length
                return r
            }
            return try search(query, from: p, forward: true)
        }
        /// 찾은 자리로 선택을 옮긴다. 아직 편집 전이면 그 자리로 beginEdit 한다.
        func selectHit(_ hit: RhwpFindResult) throws -> RhwpEditOutcome? {
            guard hit.found, let sec = hit.sec, let para = hit.para,
                  let offset = hit.charOffset, let length = hit.length else { return nil }
            let a = RhwpTextPosition(section: sec, paragraph: para, scalarOffset: offset)
            let b = RhwpTextPosition(section: sec, paragraph: para, scalarOffset: offset + length)
            let wanted = RhwpTextSelection(anchor: a, focus: b)
            if !state.editBegun {
                state.desired = wanted
                try ensureEditing()
                return try ed { .setSelection(selection: wanted, expectedRevision: $0) }
            }
            return try ed { .setSelection(selection: wanted, expectedRevision: $0) }
        }

        switch intent {
        case .toggleChar(let key):
            let props = try session.request(.hwp4CharPropertiesAt(position: start),
                                            as: RhwpCharProperties.self, traceId: traceId)
            let json = DocumentEditor.toggledProps(key, props)
            return adopt(try ed { .hwp4ApplyCharFormat(props: json, expectedRevision: $0) })
        case .letterSpacing(let delta):
            let props = try session.request(.hwp4CharPropertiesAt(position: start),
                                            as: RhwpCharProperties.self, traceId: traceId)
            let json = DocumentEditor.spacingJSON(props, delta)
            var r = adopt(try ed { .hwp4ApplyCharFormat(props: json.props, expectedRevision: $0) })
            r.note = "자간 \(json.value)%"
            return r
        case .fontSize(let delta):
            let props = try session.request(.hwp4CharPropertiesAt(position: start),
                                            as: RhwpCharProperties.self, traceId: traceId)
            let size = max(100, min(409_600, (props.fontSize ?? 1000) + delta * 100))
            var r = adopt(try ed { .hwp4ApplyCharFormat(props: #"{"fontSize":\#(size)}"#,
                                                                expectedRevision: $0) })
            r.note = "글자 크기 \(size / 100)pt"
            return r
        case .charFormat(let props):
            return adopt(try ed { .hwp4ApplyCharFormat(props: props, expectedRevision: $0) })
        case .paraFormat(let props):
            return adopt(try ed { .hwp4ApplyParaFormat(props: props, expectedRevision: $0) })
        case let .paraAdjust(action, value):
            var r = adopt(try ed { .hwp4ParaAdjust(anchor: start, focus: end, action: action, value: value,
                                                   props: "", expectedRevision: $0) })
            r.note = paraNote(action, value)
            return r
        case let .find(query, forward):
            // 앞으로: 선택 끝(같은 자리 포함 — "foofoo" 의 붙은 다음 것). 캐럿이 없으면 문서 처음부터.
            // 뒤로: 선택 앞보다 앞(엄격).
            let hit = forward ? try findFrom(hasCaret ? end : docStart, query)
                              : try search(query, from: start, forward: false)
            guard let o = try selectHit(hit) else {
                return EngineResult(outcome: nil, copied: nil, note: "‘\(query)’ 없음")
            }
            var r = adopt(o)
            r.note = "찾음 · 모두 \(hit.totalMatchCount ?? 0)곳"
            return r
        case let .replaceNext(query, text):
            // 지금 선택이 바로 그 찾은 자리인가 — 선택 앞에서 시작하는 찾은 글이 선택과 길이가 같으면 맞다.
            var replaced: RhwpEditOutcome?
            if hasCaret, end.paragraph == start.paragraph,
               let length = try matchLength(at: start, query),
               end.scalarOffset == start.scalarOffset + length {
                replaced = try ed { .replaceSelection(text: text, expectedRevision: $0) }
            }
            let afterPosition = replaced != nil
                ? RhwpTextPosition(section: start.section, paragraph: start.paragraph,
                                   scalarOffset: start.scalarOffset + UInt32(text.unicodeScalars.count))
                : (hasCaret ? end : docStart)
            let next = try findFrom(afterPosition, query)
            /// 바꾼 결과(documentChanged·historyChanged)를 버리지 않는다 — 버리면 같은 쪽에서 바꾼 글이
            /// 다시 그려지지 않는다(Gemini 높음).
            func merged(_ o: RhwpEditOutcome) -> RhwpEditOutcome {
                guard let replaced else { return o }
                var m = o
                m.documentChanged = m.documentChanged || replaced.documentChanged
                m.historyChanged = m.historyChanged || replaced.historyChanged
                return m
            }
            if let o = try selectHit(next) {
                var r = adopt(merged(o))
                r.note = replaced != nil ? "바꿈 · 다음 찾음" : "찾음 · 다시 누르면 바꿈"
                return r
            }
            guard let replaced else {
                return EngineResult(outcome: nil, copied: nil, note: "‘\(query)’ 없음")
            }
            let o = try ed { .setSelection(selection: RhwpTextSelection(caretAt: afterPosition),
                                                   expectedRevision: $0) }
            var r = adopt(merged(o))
            r.note = "바꿈 · 더 없음"
            return r
        case let .replaceAll(query, text):
            if !state.editBegun {
                // 편집 전이면 첫 찾은 자리로 들어간다(모두 바꾸기는 편집 상태에서만 된다).
                guard try selectHit(try findFrom(docStart, query)) != nil else {
                    return EngineResult(outcome: nil, copied: nil, note: "‘\(query)’ 없음")
                }
            }
            let result = try rq(RhwpReplaceAllResult.self) { .hwp4ReplaceAll(query: query, text: text, caseSensitive: state.matchCase,
                                                             expectedRevision: $0) }
            var r = result.outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            r.note = "모두 바꿈 \(result.count)곳"
            return r
        default:
            return EngineResult(outcome: nil, copied: nil)
        }
    }

    // MARK: 표 칸 편집

    /// 칸 편집 모드의 Intent. 처리했으면 결과, 칸을 나가 본문으로 넘길 것이면 nil.
    private static func runCell(_ intent: Intent, cell: RhwpTextPosition, session: RhwpSession,
                                state: EngineState, traceId: String,
                                adopt: (RhwpEditOutcome) -> EngineResult) throws -> EngineResult? {
        func rq<T: Decodable>(_ type: T.Type, _ make: (UInt64) -> RhwpRequest) throws -> T {
            try DocumentEditor.sendRequest(session, type, traceId: traceId, make)
        }
        /// 칸 편집에도 편집기(Edit 상태)가 필요하다 — 되돌리기 기록이 편집기에 쌓인다.
        /// 표만 누른 문서는 본문 자리를 몰라서, 조판 부호 없는 본문 문단 후보로 beginEdit 한다.
        func ensureEditor() throws {
            try DocumentEditor.beginAnywhere(session: session, state: state, traceId: traceId)
        }
        func edit(_ kind: String, at position: RhwpTextPosition, text: String = "", count: UInt32 = 0,
                  merge: Bool = false) throws -> RhwpCellEditResult {
            try ensureEditor()
            return try rq(RhwpCellEditResult.self) {
                .hwp4CellEdit(position: position, kind: kind, text: text, count: count, merge: merge,
                              expectedRevision: $0)
            }
        }
        func info(_ p: RhwpTextPosition) throws -> RhwpCellInfo {
            try session.request(.hwp4CellInfo(position: p), as: RhwpCellInfo.self, traceId: traceId)
        }
        func at(_ p: RhwpTextPosition, paragraph: UInt32, offset: UInt32) -> RhwpTextPosition {
            var q = p
            q.cellPath[0].paragraph = paragraph
            q.scalarOffset = offset
            return q
        }
        /// 칸 안 선택(같은 칸, 두 끝이 다를 때).
        func selection() -> (anchor: RhwpTextPosition, focus: RhwpTextPosition)? {
            guard let a = state.cellSelAnchor, a != cell, DocumentEditor.sameCell(a, cell) else { return nil }
            return (a, cell)
        }
        /// 편집 뒤 — 칸 선택은 없어진다.
        func finishAt(_ position: RhwpTextPosition, _ outcome: RhwpEditOutcome?) -> EngineResult {
            state.cellCaret = position
            state.cellSelAnchor = nil
            var result = outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            result.cellCaret = position
            return result
        }
        func finish(_ r: RhwpCellEditResult) -> EngineResult {
            finishAt(r.position, r.outcome)
        }
        func moved(_ p: RhwpTextPosition, extend: Bool = false) -> EngineResult {
            // 늘리기면 지금 자리를 고정 끝으로(이미 있으면 그대로), 아니면 선택을 푼다.
            if extend { state.cellSelAnchor = state.cellSelAnchor ?? cell } else { state.cellSelAnchor = nil }
            state.cellCaret = p
            state.cellCompose = nil
            var r = EngineResult(outcome: nil, copied: nil, note: nil, cellCaret: p)
            if let a = state.cellSelAnchor, a != p, DocumentEditor.sameCell(a, p) { r.cellSelection = RhwpTextSelection(anchor: a, focus: p) }
            else { state.cellSelAnchor = nil }
            return r
        }
        /// 선택을 그대로 둔 결과(복사·모양 입히기 뒤).
        func keep(_ outcome: RhwpEditOutcome?, note: String? = nil) -> EngineResult {
            var r = outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            r.cellCaret = cell
            r.cellSelection = selection().map { RhwpTextSelection(anchor: $0.anchor, focus: $0.focus) }
            r.note = note
            return r
        }
        /// 칸을 나간다 — 다음 Intent 는 본문 편집기로.
        func leaveCell() {
            state.cellCaret = nil
            state.cellCompose = nil
            state.cellSelAnchor = nil
        }
        func requireSelection() throws -> (anchor: RhwpTextPosition, focus: RhwpTextPosition) {
            guard let s = selection() else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "칸 안 글자를 먼저 고르십시오(끌기 또는 Shift+화살표)",
                                       op: intent.name)
            }
            return s
        }
        func confirm(_ a: RhwpTextPosition, _ f: RhwpTextPosition) throws {
            var retry = intent
            if case .compose = intent { retry = .command(.deleteBackward) }   // 조합기가 비워지므로 지우기만
            try DocumentEditor.confirmObjects(a, f, textLength: 0, retry: retry, session: session, state: state, traceId: traceId)
        }
        func range(_ action: String, props: String = "") throws -> RhwpCellRangeResult {
            try ensureEditor()
            let (a, f) = selection() ?? (cell, cell)
            if action == "delete" || action == "cut" { try confirm(a, f) }
            return try rq(RhwpCellRangeResult.self) {
                .hwp4CellRange(anchor: a, focus: f, action: action, props: props, expectedRevision: $0)
            }
        }
        /// 선택이 있으면 지우고 그 앞 자리를 돌려준다(글 넣기 전에). 지운 기록은 out 에.
        func clearSelection(_ out: inout RhwpEditOutcome?) throws -> RhwpTextPosition {
            guard selection() != nil else { return cell }
            let r = try range("delete")
            state.cellSelAnchor = nil
            // 뒤따르는 넣기가 실패해도 캐럿이 지워진 글 밖(범위 초과)에 남지 않게 먼저 옮긴다.
            state.cellCaret = r.position
            out = r.outcome ?? out
            return r.position
        }
        func para(_ action: String, _ value: Int32, _ props: String) throws -> EngineResult {
            state.cellCompose = nil
            try ensureEditor()
            let (a, f) = selection() ?? (cell, cell)
            let o = try DocumentEditor.sendEdit(session, traceId: traceId) {
                .hwp4ParaAdjust(anchor: a, focus: f, action: action, value: value, props: props, expectedRevision: $0)
            }
            return keep(o, note: action == "props" ? nil : DocumentEditor.paraNote(action, value))
        }
        let paragraph = cell.cellPath.first?.paragraph ?? 0

        // 칸 범위(합치기용)는 칸을 다루는 동안만 산다 — 캐럿을 옮기거나 글을 고치면 잊는다.
        switch intent {
        case .table, .cellMove, .cellBlock, .wholeTable: break
        default: state.cellAnchor = nil
        }
        switch intent {
        case .select:
            // 본문 선택 — 칸 상태를 비우고 본문으로(지금은 engineSelect 만 쓰지만 같은 규칙으로).
            leaveCell()
            return nil
        case let .compose(settled, preedit):
            let text = settled + preedit
            let r: RhwpCellEditResult
            let base: RhwpTextPosition
            if let cc = state.cellCompose {
                // 조합 중인 글을 통째로 바꿔 넣는다. 한 단어는 되돌리기 한 번(merge).
                base = at(cell, paragraph: paragraph, offset: cc.offset)
                r = try edit("replace", at: base, text: text, count: cc.length, merge: true)
            } else {
                guard !text.isEmpty else { return EngineResult(outcome: nil, copied: nil) }
                var cleared: RhwpEditOutcome?
                base = try clearSelection(&cleared)
                // 고른 글을 지운 기록에 이어 붙인다 — 되돌리기 한 번에 원래 글로.
                r = try edit("insert", at: base, text: text, merge: cleared != nil)
            }
            let settledCount = UInt32(settled.unicodeScalars.count)
            state.cellCompose = preedit.isEmpty ? nil
                : (offset: base.scalarOffset + settledCount, length: UInt32(preedit.unicodeScalars.count))
            return finish(r)
        case .cancelComposition:
            guard let cc = state.cellCompose else { return EngineResult(outcome: nil, copied: nil) }
            state.cellCompose = nil
            return finish(try edit("replace", at: at(cell, paragraph: paragraph, offset: cc.offset),
                                   count: cc.length, merge: true))
        case .replace(let text), .paste(let text):
            state.cellCompose = nil
            // 칸 안에는 줄바꿈 글자를 넣지 않는다 — 문단 나누기로 바꾼다.
            var cleared: RhwpEditOutcome?
            var position = try clearSelection(&cleared)
            var last: RhwpCellEditResult?
            for (i, line) in text.components(separatedBy: "\n").enumerated() {
                // 붙이기 한 번(여러 줄 포함)과 그 앞의 선택 지우기는 되돌리기 한 번으로 묶는다.
                if i > 0 {
                    let split = try edit("split", at: position, merge: cleared != nil || last != nil)
                    position = split.position
                    last = split
                }
                if !line.isEmpty {
                    let r = try edit("insert", at: position, text: line, merge: cleared != nil || last != nil)
                    position = r.position
                    last = r
                }
            }
            if let last { return finish(last) }
            return cleared != nil ? finishAt(position, cleared) : moved(cell)
        case .command(let command):
            state.cellCompose = nil
            switch command {
            case .deleteBackward, .deleteForward:
                if selection() != nil {
                    let r = try range("delete")
                    return finishAt(r.position, r.outcome)
                }
                if case .deleteBackward = command { return finish(try edit("deleteBackward", at: cell)) }
                return finish(try edit("deleteForward", at: cell))
            case .splitParagraph:
                var cleared: RhwpEditOutcome?
                let base = try clearSelection(&cleared)
                return finish(try edit("split", at: base, merge: cleared != nil))
            case .selectAll:
                // 칸 안 글 전체(칸 처음 ~ 마지막 문단 끝).
                let count = try info(cell).paragraphCount
                let lastParagraph = count > 0 ? count - 1 : 0
                let length = try info(at(cell, paragraph: lastParagraph, offset: 0)).paragraphLength
                state.cellSelAnchor = at(cell, paragraph: 0, offset: 0)
                return moved(at(cell, paragraph: lastParagraph, offset: length), extend: true)
            case .moveLeft(let extend):
                if cell.scalarOffset > 0 {
                    return moved(at(cell, paragraph: paragraph, offset: cell.scalarOffset - 1), extend: extend)
                }
                guard paragraph > 0 else { return moved(cell, extend: extend) }
                let previous = try info(at(cell, paragraph: paragraph - 1, offset: 0))
                return moved(at(cell, paragraph: paragraph - 1, offset: previous.paragraphLength), extend: extend)
            case .moveRight(let extend):
                let here = try info(cell)
                if cell.scalarOffset < here.paragraphLength {
                    return moved(at(cell, paragraph: paragraph, offset: cell.scalarOffset + 1), extend: extend)
                }
                guard paragraph + 1 < here.paragraphCount else { return moved(cell, extend: extend) }
                return moved(at(cell, paragraph: paragraph + 1, offset: 0), extend: extend)
            case .home(let extend):
                return moved(at(cell, paragraph: paragraph, offset: 0), extend: extend)
            case .end(let extend):
                return moved(at(cell, paragraph: paragraph, offset: try info(cell).paragraphLength), extend: extend)
            default:
                throw RhwpError.engine(code: RhwpErrorCode.unsupported.rawValue,
                                       message: "표 칸 안에서는 아직 안 되는 기능입니다", op: command.name)
            }
        case let .vertical(up, extend):
            state.cellCompose = nil
            let x = state.preferredX
            if let m = try? session.request(.moveVertical(position: cell, direction: up ? .up : .down,
                                                          preferredX: x),
                                            as: RhwpVerticalMove.self, traceId: traceId) {
                state.preferredX = m.preferredX
                // 상류는 표의 첫 줄·마지막 줄에서 표 밖으로 나가지 않고 제자리를 돌려준다.
                let stuck = m.position.cellPath == cell.cellPath && m.position.scalarOffset == cell.scalarOffset
                let inside = !m.position.cellPath.isEmpty && DocumentEditor.sameCell(m.position, cell)
                if extend {
                    if inside, !stuck { return moved(m.position, extend: true) }
                    // 늘리기는 같은 칸 안에서만(칸을 넘는 선택은 칸 범위 — 합치기용 끌기).
                    // 첫 줄·마지막 줄에서 더 누르면 칸 글의 처음·끝까지 고른다.
                    if up { return moved(at(cell, paragraph: 0, offset: 0), extend: true) }
                    let count = try info(cell).paragraphCount
                    let last = count > 0 ? count - 1 : 0
                    let length = try info(at(cell, paragraph: last, offset: 0)).paragraphLength
                    return moved(at(cell, paragraph: last, offset: length), extend: true)
                }
                if m.position.cellPath.isEmpty {
                    // 칸 밖(본문)으로 나갔다 — run 이 그 자리에 캐럿을 둔다.
                    leaveCell()
                    state.placeNext = m.position
                    return nil
                }
                if !stuck { return moved(m.position) }
            }
            // 엔진이 칸 안 세로 이동을 못 했거나 표 끝에서 멈췄으면 문단·이웃 칸·표 밖 차례로.
            let here = try info(cell)
            // 칸의 맨 위·맨 아래 문단이면 이웃 칸으로, 표의 끝이면 표 밖으로.
            if !extend, up ? paragraph == 0 : paragraph + 1 >= here.paragraphCount {
                if let neighbor = up ? here.up : here.down {
                    var q = at(cell, paragraph: 0, offset: 0)
                    q.cellPath[0].cell = neighbor
                    return moved(q)
                }
                if let out = try session.request(.hwp4Navigate(position: cell, forward: !up), as: RhwpPlace.self,
                                                 traceId: traceId).position {
                    leaveCell()
                    state.placeNext = out
                    return nil
                }
            }
            let target = up ? (paragraph > 0 ? paragraph - 1 : paragraph)
                            : (paragraph + 1 < here.paragraphCount ? paragraph + 1 : paragraph)
            let length = try info(at(cell, paragraph: target, offset: 0)).paragraphLength
            return moved(at(cell, paragraph: target, offset: min(cell.scalarOffset, length)), extend: extend)
        case .undo, .redo:
            // 되돌리기는 편집기 기록으로(칸 편집도 거기 쌓였다). 칸에서 한 편집이었으면 칸에 남는다 —
            // 나가면 표만 있는 서식에서는 캐럿 둘 곳이 없다. 본문 편집이었거나 칸이 없어졌으면 본문으로.
            state.cellCompose = nil
            guard state.editBegun else { return moved(cell) }
            let before = state.synced
            let undo: Bool
            if case .undo = intent { undo = true } else { undo = false }
            let o = try DocumentEditor.sendEdit(session, traceId: traceId) {
                undo ? .undo(expectedRevision: $0) : .redo(expectedRevision: $0)
            }
            if o.selection == before || state.cellBases.contains(o.selection), let here = try? info(at(cell, paragraph: 0, offset: 0)) {
                let last = here.paragraphCount > 0 ? here.paragraphCount - 1 : 0
                let target = min(paragraph, last)
                let length = (try? info(at(cell, paragraph: target, offset: 0)).paragraphLength) ?? 0
                return finishAt(at(cell, paragraph: target, offset: min(cell.scalarOffset, length)), o)
            }
            leaveCell()
            return adopt(o)
        case .find, .replaceNext, .replaceAll:
            leaveCell()
            return nil
        case let .table(action, rows, cols):
            state.cellCompose = nil
            try ensureEditor()
            let other = action == "merge" ? state.cellAnchor : nil
            if action == "merge", other == nil {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "합칠 칸을 끌어서 고르십시오", op: intent.name)
            }
            let r = try rq(RhwpCellEditResult.self) {
                .hwp4TableOp(position: cell, action: action, rows: rows, cols: cols, other: other,
                             expectedRevision: $0)
            }
            state.cellAnchor = nil
            var result = finish(r)
            let names = ["insertRowAbove": "위에 줄 추가", "insertRowBelow": "아래에 줄 추가",
                         "insertColLeft": "왼쪽에 칸 추가", "insertColRight": "오른쪽에 칸 추가",
                         "deleteRow": "줄 지움", "deleteCol": "칸 지움", "merge": "칸 합침", "split": "칸 나눔"]
            result.note = names[action] ?? action
            return result
        case .copy(let cut):
            state.cellCompose = nil
            _ = try requireSelection()
            let r = try range(cut ? "cut" : "copy")
            var result = cut ? finishAt(r.position, r.outcome) : keep(nil)
            result.copied = r.text
            return result
        case .pageBreak:
            throw RhwpError.engine(code: RhwpErrorCode.unsupported.rawValue,
                                   message: "표 칸 안에서는 쪽을 나눌 수 없습니다", op: intent.name)
        case .wholeTable:
            guard let count = try info(cell).cellCount, count > 0 else { return moved(cell) }
            var first = at(cell, paragraph: 0, offset: 0), last = first
            first.cellPath[0].cell = 0
            last.cellPath[0].cell = count - 1
            var result = moved(last)
            state.cellAnchor = first
            result.note = "표 전체를 골랐습니다(칸 \(count)개) — L=테두리 · C=배경 · M=합치기 · Esc=풀기"
            return result
        case .collapse:
            state.cellCompose = nil
            state.cellAnchor = nil
            return moved(cell)                                 // 늘리기 아님 → 칸 안 선택을 푼다
        case .placePage, .edge, .pageExtend, .confirmed, .op, .goTo:
            return nil                                         // run 이 먼저 처리한다
        case let .jump(target, extend):
            state.cellCompose = nil
            return moved(try DocumentEditor.resolve(target, from: cell, extend: extend, session: session, traceId: traceId), extend: extend)
        case .deleteTo(let target):
            state.cellCompose = nil
            if selection() == nil {
                var from = cell, to = cell
                switch target {
                case .wordLeft, .wordRight:
                    let left = target == .wordLeft
                    let p = try DocumentEditor.resolve(left ? .wordLeft : .wordRight, from: cell, session: session, traceId: traceId)
                    // 문단 경계는 합치기로(문단 끝에 붙은 개체를 지킨다).
                    if p.cellPath != cell.cellPath { return finish(try edit(left ? "deleteBackward" : "deleteForward", at: cell)) }
                    if left { from = p } else { to = p }
                case .line, .lineEnd:
                    let line = try session.request(.hwp4LineEdge(position: cell), as: RhwpLineEdge.self, traceId: traceId)
                    if target == .line { from.scalarOffset = line.start }
                    to.scalarOffset = max(line.end, from.scalarOffset)
                    // 빈 줄 — 본문과 같게 줄 자체를 없앤다.
                    if from == to, target == .line { return finish(try edit("deleteForward", at: cell)) }
                }
                guard from != to else { return moved(cell) }
                try confirm(from, to)
                try ensureEditor()
                let r = try rq(RhwpCellRangeResult.self) {
                    .hwp4CellRange(anchor: from, focus: to, action: "delete", props: "", expectedRevision: $0)
                }
                return finishAt(r.position, r.outcome)
            }
            let r = try range("delete")
            return finishAt(r.position, r.outcome)
        case .insertRaw(let text):
            state.cellCompose = nil
            var cleared: RhwpEditOutcome?
            let base = try clearSelection(&cleared)
            return finish(try edit("insert", at: base, text: text, merge: cleared != nil))
        case let .cellMove(direction, block):
            state.cellCompose = nil
            let here = try info(cell)
            let neighbor: UInt32?
            switch direction {
            case .up: neighbor = here.up
            case .down: neighbor = here.down
            case .left: neighbor = here.left
            case .right: neighbor = here.right
            }
            state.cellAnchor = block ? (state.cellAnchor ?? at(cell, paragraph: 0, offset: 0)) : nil
            guard let neighbor else { return moved(cell) }
            var q = at(cell, paragraph: 0, offset: 0)
            q.cellPath[0].cell = neighbor
            var r = moved(q)
            if let a = state.cellAnchor, let ai = try? info(a), let qi = try? info(q),
               let ar = ai.row, let ac = ai.col, let qr = qi.row, let qc = qi.col {
                r.note = "칸 블록 \(DocumentEditor.cellAddress(row: ar, col: ac))~\(DocumentEditor.cellAddress(row: qr, col: qc)) · M=합치기"
            }
            return r
        case .cellBlock(let on):
            state.cellCompose = nil
            state.cellAnchor = on ? at(cell, paragraph: 0, offset: 0) : nil
            var r = moved(cell)
            r.note = on ? "칸 블록 — 화살표로 늘리고 M=합치기 · S=나누기 · Esc=풀기" : nil
            return r
        case .cellStep(let step):
            state.cellCompose = nil
            let here = try info(cell)
            let count = Int(here.cellCount ?? 0)
            let target = Int(cell.cellPath[0].cell) + step
            guard count > 0, target >= 0, target < count else { return moved(cell) }
            var next = cell
            next.cellPath[0].cell = UInt32(target)
            next.cellPath[0].paragraph = 0
            next.scalarOffset = 0
            return moved(next)
        case .toggleChar, .fontSize, .letterSpacing, .charFormat:
            state.cellCompose = nil
            let (a, f) = try requireSelection()
            let first = (a.cellPath[0].paragraph, a.scalarOffset) <= (f.cellPath[0].paragraph, f.scalarOffset) ? a : f
            func propsAtStart() throws -> RhwpCharProperties {
                try session.request(.hwp4CharPropertiesAt(position: first), as: RhwpCharProperties.self,
                                    traceId: traceId)
            }
            var note: String?
            let props: String
            switch intent {
            case .toggleChar(let key):
                props = DocumentEditor.toggledProps(key, try propsAtStart())
            case .fontSize(let delta):
                let current = try propsAtStart().fontSize ?? 1000
                let size = max(100, min(409_600, current + delta * 100))
                props = #"{"fontSize":\#(size)}"#
                note = "글자 크기 \(size / 100)pt"
            case .letterSpacing(let delta):
                let json = DocumentEditor.spacingJSON(try propsAtStart(), delta)
                props = json.props
                note = "자간 \(json.value)%"
            case .charFormat(let p):
                props = p
            default:
                props = "{}"
            }
            return keep(try range("charFormat", props: props).outcome, note: note)
        case .paraFormat(let props):
            return try para("props", 0, props)
        case let .paraAdjust(action, value):
            return try para(action, value, "")
        case let .fieldSet(id, value):
            state.cellCompose = nil
            try ensureEditor()
            let o = try DocumentEditor.sendEdit(session, traceId: traceId) {
                .hwp4FieldSet(fieldId: id, value: value, expectedRevision: $0)
            }
            // 값 길이가 바뀌어 칸 안 자리가 어긋날 수 있다 — 칸 처음으로.
            return finishAt(at(cell, paragraph: 0, offset: 0), o)
        case let .fieldInsert(guide, name):
            state.cellCompose = nil
            try ensureEditor()
            let o = try DocumentEditor.sendEdit(session, traceId: traceId) {
                .hwp4FieldInsert(position: cell, guide: guide, name: name, expectedRevision: $0)
            }
            var r = finishAt(cell, o)
            r.note = "누름틀 넣음"
            return r
        }
    }

    private static func intentIsUndo(_ intent: Intent) -> Bool {
        if case .undo = intent { return true }
        return false
    }

    /// 엔진 스레드. 결과에 캐럿·선택 사각형과(문서가 바뀌었으면) 쪽 수·되돌리기 상태를 붙인다.
    /// 칸 블록이 차지하는 자리. 표가 쪽을 넘으면 두 끝 칸이 있는 쪽까지.
    static func cellBlockRects(_ anchor: RhwpTextPosition, _ focus: RhwpTextPosition, near page: UInt32?,
                                       session: RhwpSession, traceId: String) -> [RhwpSelectionRect] {
        guard let page else { return [] }
        let other = (try? session.request(.caret(position: anchor), as: RhwpCaretRect.self, traceId: traceId))?.page ?? page
        var rects: [RhwpSelectionRect] = []
        for p in min(page, other)...min(max(page, other), min(page, other) + 7) {
            guard let raw = try? session.request(.hwp4Query(name: "cellRects", position: anchor, end: focus,
                                                            args: JSONValue.text(["page": Int(p) - 1])),
                                                 as: String.self, traceId: traceId) else { continue }
            for r in JSONValue(text: raw).array {
                let n = r.array.compactMap { $0.number }
                guard n.count == 4 else { continue }
                rects.append(RhwpSelectionRect(page: p, bounds: RhwpBounds(x: n[0], y: n[1], width: n[2], height: n[3])))
            }
        }
        return rects
    }

    private static func describe(_ intent: Intent, result: EngineResult, session: RhwpSession,
                                 state: EngineState, started: Date, traceId: String) throws -> Update {
        var caret: RhwpCaretRect?
        var rects: [RhwpSelectionRect] = []
        var focusPage: UInt32?
        var info: RhwpInfoResult?
        if result.quiet {
            info = try? session.request(.info, as: RhwpInfoResult.self, traceId: traceId)
        } else if let cell = result.cellCaret {
            caret = try? session.request(.caret(position: cell), as: RhwpCaretRect.self, traceId: traceId)
            if let sel = result.cellSelection {
                rects = (try? session.request(.selectionRects(selection: sel),
                                              as: [RhwpSelectionRect].self, traceId: traceId)) ?? []
            } else if let anchor = state.cellAnchor {
                rects = DocumentEditor.cellBlockRects(anchor, cell, near: caret?.page, session: session, traceId: traceId)
            }
            if let o = result.outcome, o.documentChanged || o.historyChanged {
                info = try? session.request(.info, as: RhwpInfoResult.self, traceId: traceId)
            }
        } else if let o = result.outcome {
            if o.selection.isCaret {
                caret = try? session.request(.caret(position: o.selection.focus),
                                             as: RhwpCaretRect.self, traceId: traceId)
            } else {
                rects = (try? session.request(.selectionRects(selection: o.selection),
                                              as: [RhwpSelectionRect].self, traceId: traceId)) ?? []
                // 움직이는 끝의 쪽을 알아 둔다(쪽 따라가기용). 캐럿은 그리지 않는다.
                focusPage = (try? session.request(.caret(position: o.selection.focus),
                                                  as: RhwpCaretRect.self, traceId: traceId))?.page
            }
            if o.documentChanged || o.historyChanged {
                info = try? session.request(.info, as: RhwpInfoResult.self, traceId: traceId)
            }
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if let o = result.outcome {
            let parts: [String] = [
                "intent=\(intent.name)", "rev=\(o.revision)",
                "changed=\(o.documentChanged ? 1 : 0)", "history=\(o.historyChanged ? 1 : 0)",
                "compose=\(state.compositionId.map(String.init) ?? "-")",
                "caretPage=\(caret.map { String($0.page) } ?? "-")", "rects=\(rects.count)",
                "cell=\(result.cellCaret.map { "\($0.paragraph)/\($0.cellPath.first.map { "\($0.control).\($0.cell).\($0.paragraph)" } ?? "-"):\($0.scalarOffset)" } ?? "-")",
                "pages=\(info.map { String($0.pageCount) } ?? "-")", "ms=\(ms)",
            ]
            DiagLog.info(.edit, "edit", traceId: traceId, detail: parts.joined(separator: " "))
        }
        var update = Update(op: intent.name, outcome: result.outcome, caret: caret, selectionRects: rects,
                            info: info, error: nil, ms: ms)
        if case .op(let name, _, _, _, _) = intent {
            DiagLog.info(.edit, "feature op", traceId: traceId,
                         detail: "name=\(name) ms=\(ms) pages=\(info.map { Int($0.pageCount) } ?? 0) mb=\(Int(MachTaskMemory.currentFootprintMB()))")
        }
        update.focusPage = caret?.page ?? focusPage
        update.cellCaret = result.cellCaret
        update.cellSelection = result.cellSelection
        if let cell = result.cellCaret,
           let info = try? session.request(.hwp4CellInfo(position: cell), as: RhwpCellInfo.self, traceId: traceId),
           let row = info.row, let col = info.col {
            update.cellAddress = DocumentEditor.cellAddress(row: row, col: col)
        }
        if result.cellSelection != nil {
            DiagLog.debug(.edit, "cell selection", traceId: traceId, detail: "rects=\(rects.count) ms=\(ms)")
        }
        return update
    }
}
