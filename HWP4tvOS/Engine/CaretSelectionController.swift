import CoreGraphics
import Foundation

public struct CaretState {
    public let page: UInt32
    public let position: RhwpTextPosition?
    public let selection: RhwpTextSelection?
    public let caret: RhwpCaretRect?
    public let selectionRects: [RhwpSelectionRect]

    public var hasTextSelection: Bool {
        guard let selection else { return false }
        return !selection.isCaret
    }
}

/// 캐럿과 선택.
///
/// **자기 큐를 만들지 않는다.** 상태는 메인 스레드에서만 읽고 쓰고, 엔진 호출만
/// `RhwpEngineThread.perform` 으로 보낸다. 세션이 스레드에 묶여 있어서 직렬 큐로도
/// 안 되고(설계 5.1절), 상태를 두 스레드에서 만지면 자물쇠가 또 필요해진다.
///
/// 마우스 이동은 **16ms 로 묶는다**(설계 5.3절). 이동마다 히트테스트를 보내면
/// 엔진 스레드가 밀리고, 밀린 결과가 늦게 와서 캐럿이 뒤처진다.
public final class CaretSelectionController {
    private let session: RhwpSession
    private let engine = RhwpEngineThread.shared

    public var onChange: ((CaretState) -> Void)?
    /// **엔진 스레드**에서 부른다 — 적중 판정으로 정해진 선택을 편집기에 엔진 큐 순서대로 넘긴다
    /// (메인을 거치면 그사이 들어온 키 편집이 옛 자리에서 돈다. Gemini Q4·Q6).
    public var onEngineSelection: ((RhwpTextSelection) -> Void)?

    /// 클릭·끌기·지우기마다 오른다. 늦게 온 적중 판정 결과가 그 뒤 상태를 덮지 않게 한다.
    private var generation = 0

    private var page: UInt32 = 1
    private var position: RhwpTextPosition?
    private var anchor: RhwpTextPosition?
    private var selection: RhwpTextSelection?
    /// 엔진이 들고 있어 주는 "원래 열". 세로 이동에 그대로 돌려준다.
    private var preferredX: Double?

    private let dragInterval: CFTimeInterval = 0.016
    private var lastDragAt: CFTimeInterval = 0
    private var pendingDrag: (page: UInt32, point: CGPoint)?
    private var dragScheduled = false
    private var dragInFlight = false

    public init(session: RhwpSession) {
        self.session = session
    }

    // MARK: - 캐럿 놓기

    public func placeCaret(page: UInt32, documentPoint: CGPoint, then: (() -> Void)? = nil) {
        assert(Thread.isMainThread)
        self.page = page
        generation += 1
        let ticket = generation
        let session = self.session
        let sink = onEngineSelection

        engine.perform({ () throws -> (RhwpHitTest, RhwpCaretRect?) in
            let hit = try session.request(.hitTest(page: page,
                                                   x: Double(documentPoint.x),
                                                   y: Double(documentPoint.y)),
                                          as: RhwpHitTest.self)
            sink?(RhwpTextSelection(caretAt: hit.position))
            // 캐럿 사각형이 히트테스트에 같이 오면 그것을 쓰고, 없으면 따로 묻는다.
            if let caret = hit.caret { return (hit, caret) }
            let caret = try? session.request(.caret(position: hit.position), as: RhwpCaretRect.self)
            return (hit, caret)
        }, completion: { [weak self] result in
            guard let self, ticket == self.generation else { return }   // 그 뒤 클릭·Esc·편집이 있었다
            switch result {
            case .success(let (hit, caret)):
                self.position = hit.position
                self.anchor = hit.position
                self.selection = RhwpTextSelection(caretAt: hit.position)
                self.preferredX = caret?.x ?? Double(documentPoint.x)
                self.emit(caret: caret, selectionRects: [])
                then?()                    // 캐럿이 선 뒤(오른쪽 클릭 메뉴는 표 칸 안인지 알아야 한다)
                self.scheduleDrag()        // 기준점이 서기 전에 들어온 끌기를 이어서 보낸다
            case .failure(let error):
                DiagLog.error(.input, "hitTest 실패", error: error,
                              detail: "p=\(page) pt=(\(Int(documentPoint.x)),\(Int(documentPoint.y)))")
                then?()
            }
        })
    }

    // MARK: - 드래그 선택 (16ms 묶음)

    public func beginDrag(page: UInt32, documentPoint: CGPoint) {
        assert(Thread.isMainThread)
        pendingDrag = nil
        anchor = nil                   // 옛 클릭의 기준점에서 끌기가 시작되지 않게(Gemini 높음)
        placeCaret(page: page, documentPoint: documentPoint)
    }

    public func updateDrag(page: UInt32, documentPoint: CGPoint) {
        assert(Thread.isMainThread)
        pendingDrag = (page, documentPoint)
        scheduleDrag()
    }

    public func endDrag() {
        assert(Thread.isMainThread)
        pendingDrag = nil
    }

    private func scheduleDrag() {
        guard !dragInFlight, !dragScheduled, pendingDrag != nil else { return }
        let waited = CFAbsoluteTimeGetCurrent() - lastDragAt
        let remaining = max(0, dragInterval - waited)
        dragScheduled = true
        if remaining <= 0 {
            dragScheduled = false
            flushDrag()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + remaining) { [weak self] in
                guard let self else { return }
                self.dragScheduled = false
                self.flushDrag()
            }
        }
    }

    private func flushDrag() {
        guard let target = pendingDrag, let anchor else { return }
        pendingDrag = nil
        dragInFlight = true
        lastDragAt = CFAbsoluteTimeGetCurrent()
        let session = self.session
        let ticket = generation
        let sink = onEngineSelection

        engine.perform({ () throws -> (RhwpTextPosition, RhwpCaretRect?, [RhwpSelectionRect]) in
            let hit = try session.request(.hitTest(page: target.page,
                                                   x: Double(target.point.x),
                                                   y: Double(target.point.y)),
                                          as: RhwpHitTest.self)
            if anchor == hit.position {
                sink?(RhwpTextSelection(caretAt: hit.position))
                let caret = hit.caret
                    ?? (try? session.request(.caret(position: hit.position), as: RhwpCaretRect.self))
                return (hit.position, caret, [])
            }
            let selection = RhwpTextSelection(anchor: anchor, focus: hit.position)
            sink?(selection)
            // 같은 표의 다른 칸까지 끌었으면 칸 블록 — 고른 칸들을 칠한다.
            if let a = anchor.cellPath.first, let f = hit.position.cellPath.first,
               anchor.cellPath.count == 1, hit.position.cellPath.count == 1, a.control == f.control, a.cell != f.cell,
               anchor.section == hit.position.section, anchor.paragraph == hit.position.paragraph {
                return (hit.position, nil, DocumentEditor.cellBlockRects(anchor, hit.position, near: target.page,
                                                                          session: session, traceId: DiagLog.newTrace()))
            }
            let rects = try session.request(.selectionRects(selection: selection),
                                            as: [RhwpSelectionRect].self)
            return (hit.position, nil, rects)
        }, completion: { [weak self] result in
            guard let self else { return }
            self.dragInFlight = false
            if ticket == self.generation, case .success(let (focus, caret, rects)) = result {
                self.position = focus
                self.selection = RhwpTextSelection(anchor: anchor, focus: focus)
                self.emit(caret: caret, selectionRects: rects)
            }
            // 묶여 있던 다음 좌표가 있으면 이어서 보낸다.
            self.scheduleDrag()
        })
    }

    // MARK: - 세로 이동

    /// 읽기 전용(View) 세션에서도 되는 **조회**다. 캐럿만 옮긴다.
    public func moveVertical(_ direction: RhwpVerticalDirection, extendSelection: Bool = false) {
        assert(Thread.isMainThread)
        guard let current = position else { return }
        let keptAnchor = anchor ?? current
        let wantedX = preferredX
        let session = self.session

        engine.perform({ () throws -> (RhwpVerticalMove, RhwpCaretRect?, [RhwpSelectionRect]) in
            let moved = try session.request(.moveVertical(position: current,
                                                          direction: direction,
                                                          preferredX: wantedX),
                                            as: RhwpVerticalMove.self)
            if extendSelection, keptAnchor != moved.position {
                let selection = RhwpTextSelection(anchor: keptAnchor, focus: moved.position)
                let rects = (try? session.request(.selectionRects(selection: selection),
                                                  as: [RhwpSelectionRect].self)) ?? []
                return (moved, nil, rects)
            }
            let caret = moved.caret
                ?? (try? session.request(.caret(position: moved.position), as: RhwpCaretRect.self))
            return (moved, caret, [])
        }, completion: { [weak self] result in
            guard let self, case .success(let (moved, caret, rects)) = result else { return }
            self.position = moved.position
            self.anchor = extendSelection ? keptAnchor : moved.position
            self.selection = RhwpTextSelection(anchor: self.anchor ?? moved.position,
                                               focus: moved.position)
            // 엔진이 돌려준 열을 그대로 보관한다. 우리가 계산하지 않는다.
            self.preferredX = moved.preferredX
            self.emit(caret: caret, selectionRects: rects)
        })
    }

    /// 편집 명령으로 캐럿을 옮긴다. **`beginEdit` 뒤에만 된다**(계약서 7.1절).
    public func execute(_ command: RhwpEditCommand) {
        assert(Thread.isMainThread)
        let session = self.session
        engine.perform({ () throws -> (RhwpCommandResult, RhwpCaretRect?) in
            let result = try session.request(
                .executeCommand(command: command, expectedRevision: session.lastRevision),
                as: RhwpCommandResult.self)
            // 선택은 결과가 알려 준다. 우리가 추정하지 않는다.
            let focus = result.outcome.selection.focus
            let caret = try? session.request(.caret(position: focus), as: RhwpCaretRect.self)
            return (result, caret)
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let (commandResult, caret)):
                let selection = commandResult.outcome.selection
                self.position = selection.focus
                self.anchor = selection.anchor
                self.selection = selection
                // 세로 이동 명령만 열을 돌려준다. 그 밖은 null 이고, 그러면 열 기억을 버린다.
                self.preferredX = commandResult.preferredX ?? caret?.x
                self.emit(caret: caret, selectionRects: [])
            case .failure(let error):
                DiagLog.error(.input, "executeCommand 실패", error: error,
                              detail: "cmd=\(command.name) stale=\(error.isStaleRevisionFlag)")
            }
        })
    }

    // MARK: - 편집기와 맞추기

    public var currentSelection: RhwpTextSelection? { selection }
    public var hasCaret: Bool { position != nil }

    /// 편집기(DocumentEditor)가 바꾼 선택을 받아 둔다. **onChange 를 부르지 않는다** —
    /// 부르면 화면이 그것을 다시 편집기로 보내 되돌이가 생긴다.
    public func adopt(selection: RhwpTextSelection, page: UInt32?) {
        assert(Thread.isMainThread)
        // 세대를 올리지 않는다. 엔진은 한 줄로 돌고 결과도 보낸 순서대로 온다 — 적중 판정을 기다리는 동안 도착한 편집 결과는
        // 언제나 그 클릭보다 **먼저** 보낸 것이다. 올리면 뒤이어 온 클릭 결과를 버려, 한글 조합 중에 누르면 캐럿이 옮겨지지 않고
        // 오른쪽 클릭 메뉴도 뜨지 않았다(시뮬레이터 2026-12-29).
        self.selection = selection
        self.position = selection.focus
        self.anchor = selection.anchor
        if let page { self.page = page }
        self.preferredX = nil
    }

    /// 편집 끝내기(Esc). 캐럿을 지운다.
    public func clear() {
        assert(Thread.isMainThread)
        generation += 1
        position = nil; anchor = nil; selection = nil; preferredX = nil
        pendingDrag = nil
        emit(caret: nil, selectionRects: [])
    }

    private func emit(caret: RhwpCaretRect?, selectionRects: [RhwpSelectionRect]) {
        onChange?(CaretState(page: page, position: position, selection: selection,
                             caret: caret, selectionRects: selectionRects))
    }
}

private extension Error {
    /// 리비전이 어긋난 것인가. 로그에 숫자처럼 남기려고 0/1 로 본다.
    var isStaleRevisionFlag: Int {
        (self as? RhwpError)?.isStaleRevision == true ? 1 : 0
    }
}
