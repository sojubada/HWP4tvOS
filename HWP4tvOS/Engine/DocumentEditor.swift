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
    }

    /// 메인 큐에서 부른다.
    public var onUpdate: ((Update) -> Void)?
    public var onModeChange: (() -> Void)?

    public private(set) var koreanMode: Bool {
        didSet { UserDefaults.standard.set(koreanMode, forKey: "editor.korean") }
    }
    public var isComposing: Bool { composer.isComposing }
    public private(set) var canUndo = false
    public private(set) var canRedo = false
    public private(set) var hasBegunEditing = false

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

    /// 마우스·세로 이동으로 캐럿이 옮겨졌다. 조합 중이면 먼저 굳힌다.
    public func selectionChanged(_ selection: RhwpTextSelection) {
        finishComposition()
        enqueue(.select(selection))
    }

    public func toggleKorean() {
        finishComposition()
        koreanMode.toggle()
        DiagLog.info(.edit, "input mode", detail: "korean=\(koreanMode ? 1 : 0)")
        onModeChange?()
    }

    /// 글자 키 하나. 한글 모드이고 자모가 있는 자리면 조합하고, 아니면 그 글자를 넣는다.
    public func typeKey(latin: Character) {
        if koreanMode, let jamo = HangulComposer.jamo(forLatin: latin) {
            let settled = composer.input(jamo)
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
                enqueue(.cancelComposition)        // 조합 전으로 — 원래 선택이 돌아온다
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
        case .home:  enqueue(.command(.home(extendSelection: extend)))
        case .end:   enqueue(.command(.end(extendSelection: extend)))
        case .up:    enqueue(.vertical(up: true, extend: extend))
        case .down:  enqueue(.vertical(up: false, extend: extend))
        }
    }

    public func undo() { finishComposition(); enqueue(.undo) }
    public func redo() { finishComposition(); enqueue(.redo) }

    public func copy() { finishComposition(); enqueue(.copy(cut: false)) }
    public func cut() { finishComposition(); enqueue(.copy(cut: true)) }
    public var hasClipboard: Bool { !(clipboard ?? "").isEmpty }

    public func paste() {
        guard let text = clipboard, !text.isEmpty else { return }
        finishComposition()
        enqueue(.paste(text))
    }

    // MARK: 4단계 — 글자·문단 모양, 찾기·바꾸기

    public enum CharToggle: String { case bold, italic, underline, strikethrough }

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

    public private(set) var lastQuery: String?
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

    /// 조합 중인 글자를 굳힌다(다른 키·클릭·화면 닫기 전에).
    public func finishComposition() {
        guard composer.isComposing else { return }
        let text = composer.flush()
        enqueue(.compose(settled: text, preedit: ""))
    }

    public enum MoveDirection { case left, right, up, down, home, end }

    // MARK: - 엔진 스레드

    private enum Intent {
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
        case find(String, forward: Bool)
        case replaceNext(String, with: String)
        case replaceAll(String, with: String)

        var name: String {
            switch self {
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
            case .find: return "find"
            case .replaceNext: return "replaceNext"
            case .replaceAll: return "replaceAll"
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
    }

    private struct EngineResult {
        var outcome: RhwpEditOutcome?
        var copied: String?
        /// 찾기·바꾸기 결과를 상태줄에 보일 말.
        var note: String?
    }

    private func enqueue(_ intent: Intent) {
        let session = self.session
        let state = self.state
        let traceId = DiagLog.newTrace()
        engine.perform({ () throws -> (Update, String?) in
            let started = Date()
            var result: EngineResult
            do {
                result = try DocumentEditor.run(intent, session: session, state: state, traceId: traceId)
            } catch let error as RhwpError where error.isStaleRevision {
                // 재시도 신호(계약 2절). 리비전을 다시 읽고 한 번만 다시 보낸다.
                _ = try? session.request(.info, as: RhwpInfoResult.self, traceId: traceId)
                result = try DocumentEditor.run(intent, session: session, state: state, traceId: traceId)
            } catch {
                // 조합 중 실패면 조합을 정리해 다음 키가 막히지 않게 한다.
                if let id = state.compositionId {
                    _ = try? session.edit(.cancelComposition(compositionId: id,
                                                             expectedRevision: session.lastRevision),
                                          traceId: traceId)
                    state.compositionId = nil
                }
                throw error
            }
            let update = try DocumentEditor.describe(intent, result: result, session: session,
                                           state: state, started: started, traceId: traceId)
            var withNote = update
            withNote.note = result.note
            return (withNote, result.copied)
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (update, copied)):
                if let copied { self.clipboard = copied }
                if let info = update.info {
                    self.canUndo = info.canUndo
                    self.canRedo = info.canRedo
                }
                if update.outcome != nil { self.hasBegunEditing = true }
                self.onUpdate?(update)
            case .failure(let error):
                self.composer.reset()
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
                self.onUpdate?(Update(op: intent.name, outcome: nil, caret: nil, selectionRects: [],
                                      info: nil, error: error, ms: 0))
            }
        })
    }

    /// 엔진 스레드. 편집 요청을 순서대로 보낸다.
    private static func run(_ intent: Intent, session: RhwpSession, state: EngineState,
                            traceId: String) throws -> EngineResult {
        func rev() -> UInt64 { session.lastRevision }

        /// 조합을 굳힌다(조합 중에는 다른 편집이 거부된다).
        func commitComposition() throws -> RhwpEditOutcome? {
            guard let id = state.compositionId else { return nil }
            state.compositionId = nil
            return try session.edit(.commitComposition(compositionId: id, expectedRevision: rev()),
                                    traceId: traceId)
        }

        /// 편집 상태로 들어가고, 화면이 원하는 선택을 엔진에 맞춘다.
        func ensureEditing() throws {
            guard let desired = state.desired else {
                throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                       message: "캐럿이 없습니다 — 문서를 먼저 클릭하십시오", op: "beginEdit")
            }
            if !state.editBegun {
                let o = try session.edit(.beginEdit(selection: desired, expectedRevision: rev()),
                                         traceId: traceId)
                state.editBegun = true
                state.synced = o.selection
                state.desired = o.selection
                return
            }
            if state.synced != desired {
                _ = try commitComposition()
                let o = try session.edit(.setSelection(selection: desired, expectedRevision: rev()),
                                         traceId: traceId)
                state.synced = o.selection
                state.desired = o.selection
            }
        }

        func adopt(_ o: RhwpEditOutcome) -> EngineResult {
            state.synced = o.selection
            state.desired = o.selection
            return EngineResult(outcome: o, copied: nil)
        }

        switch intent {
        case .select(let selection):
            // 엔진에는 다음 편집 때 맞춘다(클릭마다 setSelection 을 보내지 않는다).
            state.desired = selection
            state.preferredX = nil
            return EngineResult(outcome: nil, copied: nil)

        case let .compose(settled, preedit):
            try ensureEditing()
            var last: RhwpEditOutcome?
            if !settled.isEmpty {
                if let id = state.compositionId {
                    _ = try session.edit(.updateComposition(compositionId: id, text: settled,
                                                            expectedRevision: rev()), traceId: traceId)
                    last = try commitComposition()
                } else {
                    last = try session.edit(.replaceSelection(text: settled, expectedRevision: rev()),
                                            traceId: traceId)
                }
            }
            if !preedit.isEmpty {
                if state.compositionId == nil {
                    let begun = try session.edit(.beginComposition(expectedRevision: rev()), traceId: traceId)
                    guard let id = begun.compositionId else {
                        throw RhwpError.decodingFailed(op: "beginComposition", reason: "compositionId 없음")
                    }
                    state.compositionId = id
                }
                last = try session.edit(.updateComposition(compositionId: state.compositionId!,
                                                           text: preedit, expectedRevision: rev()),
                                        traceId: traceId)
            }
            state.preferredX = nil
            return last.map(adopt) ?? EngineResult(outcome: nil, copied: nil)

        case .cancelComposition:
            guard let id = state.compositionId else { return EngineResult(outcome: nil, copied: nil) }
            state.compositionId = nil
            let o = try session.edit(.cancelComposition(compositionId: id, expectedRevision: rev()),
                                     traceId: traceId)
            return adopt(o)

        case .replace(let text):
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            return adopt(try session.edit(.replaceSelection(text: text, expectedRevision: rev()),
                                          traceId: traceId))

        case .paste(let text):
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            return adopt(try session.edit(.pasteText(text: text, expectedRevision: rev()),
                                          traceId: traceId))

        case .command(let command):
            try ensureEditing()
            _ = try commitComposition()
            let r = try session.request(.executeCommand(command: command, expectedRevision: rev()),
                                        as: RhwpCommandResult.self, traceId: traceId)
            state.preferredX = r.preferredX
            return adopt(r.outcome)

        case let .vertical(up, extend):
            try ensureEditing()
            _ = try commitComposition()
            let x = state.preferredX
            let command: RhwpEditCommand = up ? .moveUp(extendSelection: extend, preferredX: x)
                                              : .moveDown(extendSelection: extend, preferredX: x)
            let r = try session.request(.executeCommand(command: command, expectedRevision: rev()),
                                        as: RhwpCommandResult.self, traceId: traceId)
            state.preferredX = r.preferredX ?? x      // 엔진이 준 열을 그대로 보관한다
            return adopt(r.outcome)

        case .undo, .redo:
            guard state.editBegun else { return EngineResult(outcome: nil, copied: nil) }
            _ = try commitComposition()
            let o = try session.edit(intentIsUndo(intent) ? .undo(expectedRevision: rev())
                                                          : .redo(expectedRevision: rev()),
                                     traceId: traceId)
            state.preferredX = nil
            return adopt(o)

        case .copy(let cut):
            try ensureEditing()
            _ = try commitComposition()
            let r = try session.request(cut ? .cutSelection(expectedRevision: rev())
                                            : .copySelection(expectedRevision: rev()),
                                        as: RhwpClipboardResult.self, traceId: traceId)
            var result = r.outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            result.copied = r.payload.plainText
            return result

        case .toggleChar, .fontSize, .charFormat, .paraFormat, .find, .replaceNext, .replaceAll:
            // 찾기·바꾸기는 캐럿이 없어도 된다 — 문서 처음에서 시작한다.
            if state.desired == nil, state.synced == nil {
                switch intent {
                case .find, .replaceNext, .replaceAll:
                    state.desired = RhwpTextSelection(caretAt: RhwpTextPosition())
                default: break
                }
            }
            try ensureEditing()
            _ = try commitComposition()
            state.preferredX = nil
            return try runStage4(intent, session: session, state: state, traceId: traceId, adopt: adopt)
        }
    }

    /// 선택의 앞쪽 끝과 뒤쪽 끝(문단·글자 순).
    private static func ordered(_ s: RhwpTextSelection) -> (RhwpTextPosition, RhwpTextPosition) {
        (s.anchor.paragraph, s.anchor.scalarOffset) <= (s.focus.paragraph, s.focus.scalarOffset)
            ? (s.anchor, s.focus) : (s.focus, s.anchor)
    }

    private static func jsonEscape(_ text: String) -> String {
        let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// 4단계 Intent. run 에서 넘어온다(편집 상태는 이미 맞춰져 있다).
    private static func runStage4(_ intent: Intent, session: RhwpSession, state: EngineState,
                                  traceId: String,
                                  adopt: (RhwpEditOutcome) -> EngineResult) throws -> EngineResult {
        func rev() -> UInt64 { session.lastRevision }
        guard let current = state.synced ?? state.desired else {
            throw RhwpError.engine(code: RhwpErrorCode.invalidArgument.rawValue,
                                   message: "캐럿이 없습니다", op: intent.name)
        }
        let (start, end) = ordered(current)

        func selectHit(_ hit: RhwpFindResult) throws -> RhwpEditOutcome? {
            guard hit.found, let sec = hit.sec, let para = hit.para,
                  let offset = hit.charOffset, let length = hit.length else { return nil }
            let a = RhwpTextPosition(section: sec, paragraph: para, scalarOffset: offset)
            let b = RhwpTextPosition(section: sec, paragraph: para, scalarOffset: offset + length)
            return try session.edit(.setSelection(selection: RhwpTextSelection(anchor: a, focus: b),
                                                  expectedRevision: rev()), traceId: traceId)
        }

        switch intent {
        case .toggleChar(let key):
            let props = try session.request(.hwp4CharPropertiesAt(position: start),
                                            as: RhwpCharProperties.self, traceId: traceId)
            let now: Bool
            switch key {
            case .bold: now = props.bold ?? false
            case .italic: now = props.italic ?? false
            case .underline: now = props.underline ?? false
            case .strikethrough: now = props.strikethrough ?? false
            }
            return adopt(try session.edit(.hwp4ApplyCharFormat(props: #"{"\#(key.rawValue)":\#(!now)}"#,
                                                               expectedRevision: rev()), traceId: traceId))
        case .fontSize(let delta):
            let props = try session.request(.hwp4CharPropertiesAt(position: start),
                                            as: RhwpCharProperties.self, traceId: traceId)
            let size = max(100, min(409_600, (props.fontSize ?? 1000) + delta * 100))
            var r = adopt(try session.edit(.hwp4ApplyCharFormat(props: #"{"fontSize":\#(size)}"#,
                                                                expectedRevision: rev()), traceId: traceId))
            r.note = "글자 크기 \(size / 100)pt"
            return r
        case .charFormat(let props):
            return adopt(try session.edit(.hwp4ApplyCharFormat(props: props, expectedRevision: rev()),
                                          traceId: traceId))
        case .paraFormat(let props):
            return adopt(try session.edit(.hwp4ApplyParaFormat(props: props, expectedRevision: rev()),
                                          traceId: traceId))
        case let .find(query, forward):
            let from = forward ? end : start
            let hit = try session.request(.hwp4FindText(query: query, from: from, forward: forward,
                                                        caseSensitive: false),
                                          as: RhwpFindResult.self, traceId: traceId)
            guard let o = try selectHit(hit) else {
                return EngineResult(outcome: nil, copied: nil, note: "‘\(query)’ 없음")
            }
            var r = adopt(o)
            r.note = "찾음 · 모두 \(hit.totalMatchCount ?? 0)곳"
            return r
        case let .replaceNext(query, text):
            // 지금 선택이 바로 그 찾은 자리인가 — 선택 앞에서 다시 찾아 같은 자리·같은 길이면 맞다.
            let here = try session.request(.hwp4FindText(query: query, from: start, forward: true,
                                                         caseSensitive: false),
                                           as: RhwpFindResult.self, traceId: traceId)
            var replaced = false
            if here.found, here.sec == start.section, here.para == start.paragraph,
               here.charOffset == start.scalarOffset, end.paragraph == start.paragraph,
               let length = here.length, end.scalarOffset == start.scalarOffset + length {
                _ = try session.edit(.replaceSelection(text: text, expectedRevision: rev()), traceId: traceId)
                replaced = true
            }
            let afterPosition = replaced
                ? RhwpTextPosition(section: start.section, paragraph: start.paragraph,
                                   scalarOffset: start.scalarOffset + UInt32(text.unicodeScalars.count))
                : end
            let next = try session.request(.hwp4FindText(query: query, from: afterPosition, forward: true,
                                                         caseSensitive: false),
                                           as: RhwpFindResult.self, traceId: traceId)
            if let o = try selectHit(next) {
                var r = adopt(o)
                r.note = replaced ? "바꿈 · 다음 찾음" : "찾음 · 다시 누르면 바꿈"
                return r
            }
            let o = try session.edit(.setSelection(selection: RhwpTextSelection(caretAt: afterPosition),
                                                   expectedRevision: rev()), traceId: traceId)
            var r = adopt(o)
            r.note = replaced ? "바꿈 · 더 없음" : "‘\(query)’ 없음"
            return r
        case let .replaceAll(query, text):
            let result = try session.request(.hwp4ReplaceAll(query: query, text: text, caseSensitive: false,
                                                             expectedRevision: rev()),
                                             as: RhwpReplaceAllResult.self, traceId: traceId)
            var r = result.outcome.map(adopt) ?? EngineResult(outcome: nil, copied: nil)
            r.note = "모두 바꿈 \(result.count)곳"
            return r
        default:
            return EngineResult(outcome: nil, copied: nil)
        }
    }

    private static func intentIsUndo(_ intent: Intent) -> Bool {
        if case .undo = intent { return true }
        return false
    }

    /// 엔진 스레드. 결과에 캐럿·선택 사각형과(문서가 바뀌었으면) 쪽 수·되돌리기 상태를 붙인다.
    private static func describe(_ intent: Intent, result: EngineResult, session: RhwpSession,
                                 state: EngineState, started: Date, traceId: String) throws -> Update {
        var caret: RhwpCaretRect?
        var rects: [RhwpSelectionRect] = []
        var info: RhwpInfoResult?
        if let o = result.outcome {
            if o.selection.isCaret {
                caret = try? session.request(.caret(position: o.selection.focus),
                                             as: RhwpCaretRect.self, traceId: traceId)
            } else {
                rects = (try? session.request(.selectionRects(selection: o.selection),
                                              as: [RhwpSelectionRect].self, traceId: traceId)) ?? []
                // 선택 끝에도 캐럿 위치를 알아 둔다(쪽 따라가기용). 그리지는 않는다.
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
                "pages=\(info.map { String($0.pageCount) } ?? "-")", "ms=\(ms)",
            ]
            DiagLog.info(.edit, "edit", traceId: traceId, detail: parts.joined(separator: " "))
        }
        return Update(op: intent.name, outcome: result.outcome, caret: caret, selectionRects: rects,
                      info: info, error: nil, ms: ms)
    }
}
