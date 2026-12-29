import UIKit

/// 화면이 마우스를 **직접** 받고 싶은 영역(문서 캔버스 등)을 알리는 약속.
/// 그 밖의 영역은 FocusDriver 가 포커스·실행으로 처리한다.
protocol PointerContentTarget: AnyObject {
    /// 창 좌표 point 가 이 화면이 직접 받는 영역인가.
    func pointerContentContains(_ windowPoint: CGPoint) -> Bool
    /// 휠을 이 화면이 직접 받는 영역인가(기본은 누르는 영역과 같다).
    func pointerWheelContains(_ windowPoint: CGPoint) -> Bool
    func pointerDown(at windowPoint: CGPoint)
    func pointerDrag(to windowPoint: CGPoint)
    func pointerUp(at windowPoint: CGPoint)
    func pointerWheel(_ notches: Int, at windowPoint: CGPoint)
    /// 오른쪽 클릭. false 면 기본 동작(취소·뒤로).
    func pointerSecondary(at windowPoint: CGPoint) -> Bool
    /// 내용 영역 **밖**(리본 등)의 오른쪽 클릭을 왼쪽 클릭과 같게 볼까. 기본 false(= 뒤로).
    var pointerSecondaryOutsideClicks: Bool { get }
    /// 리모컨 포인터로 화면 끝을 밀 때 휠 한 칸으로 칠 거리.
    var pointerPushStep: CGFloat { get }
    /// 리모컨 포인터로 왼쪽·오른쪽 끝을 밀 때(양수 = 오른쪽을 더 보기).
    func pointerPan(_ dx: CGFloat)
}

extension PointerContentTarget {
    func pointerWheelContains(_ windowPoint: CGPoint) -> Bool { pointerContentContains(windowPoint) }
    var pointerSecondaryOutsideClicks: Bool { false }
    var pointerPushStep: CGFloat { 110 }
    func pointerPan(_ dx: CGFloat) {}
}

/// 앱 전체 마우스. 커서를 그리고, 이동·버튼·휠을 화면(또는 포커스 엔진)에 나눠 준다.
///
/// 지침(Mouse4tvOS AGENT_GUIDE §7)
///  - 커서 위치는 앱이 CGFloat 로 갖는다(정수로 두면 속도 0.4 에서 1분 안에 어긋남이 보인다).
///  - 커서는 내용과 섞지 않고 창 맨 위 자기 뷰로 그린다.
///  - 클릭 지점 = 논리 위치. 그림은 위치 − 핫스팟에 그린다.
///  - 버튼은 누름·뗌을 따로 넘긴다(끌기·선택에 두 가장자리가 다 필요하다).
///  - 화면 끝 자동 스크롤 없음(마우스는 손을 떼지 않는다).
///  - 띄우는 중·닫는 중인 화면에는 입력을 보내지 않는다.
final class PointerController {
    static let shared = PointerController()

    private let cursorSize = CGSize(width: 22, height: 34)     // 55인치 3m 에서 읽히는 크기
    private let hotspot = CGPoint(x: 2, y: 2)
    private lazy var cursorView: UIImageView = {
        let v = UIImageView(image: Self.arrowImage(size: cursorSize))
        v.frame = CGRect(origin: .zero, size: cursorSize)
        v.isUserInteractionEnabled = false
        v.isHidden = true
        return v
    }()

    private(set) var position = CGPoint(x: 960, y: 540)
    private var positioned = false
    /// 마지막으로 누른 때·움직인 때. 작은 창을 누른 자리 옆에 띄우는 데 쓴다.
    private(set) var pressedAt = 0.0
    private var movedAt = 0.0
    /// 지금 포인터로 움직이는 중인가(포커스가 포인터를 따라 옮겨진 것인지 가린다).
    var isDriving: Bool { CACurrentMediaTime() - movedAt < 0.4 }
    private var buttons: X1Buttons = []
    /// 왼쪽을 누른 순간 내용 영역이었으면 그 화면. 뗄 때까지 끌기를 그 화면에 보낸다.
    private weak var dragTarget: PointerContentTarget?
    private weak var lastRequested: UIView?
    /// 마지막으로 움직였을 때 포인터 밑에 있던 것과 그 자리.
    private weak var hovered: UIView?
    private var hoveredAt = CGPoint.zero

    private var moves = 0, contentClicks = 0, focusClicks = 0, dropped = 0

    private init() {}

    func start() {
        let x1 = X1MouseController.shared
        x1.onMove = { [weak self] d in self?.move(by: d) }
        x1.onButtons = { [weak self] b in self?.buttonsChanged(b) }
        x1.onWheel = { [weak self] n in self?.wheel(n) }
        x1.onAvailable = { [weak self] ok in
            guard let self else { return }
            self.cursorView.isHidden = !ok && !RemotePointer.shared.active
            if !ok {
                // 누른 채 끊기면 끌기가 풀리지 않고, 다음 연결의 첫 누름이 무시된다 — 여기서 정리한다.
                self.endDrag(reason: "disconnect")
                self.buttons = []
            }
            DiagLog.info(.input, "pointer", detail: "available=\(ok ? 1 : 0)")
        }
        x1.start()
    }

    // MARK: 리모컨 포인터(RemotePointer) — 마우스와 같은 문으로 넣는다

    /// 포인터가 닿아 있는 화면 끝.
    var touchingEdges: UIRectEdge {
        guard let b = FocusDriver.shared.keyWindow?.bounds else { return [] }
        var e: UIRectEdge = []
        if position.y <= 1 { e.insert(.top) }
        if position.y >= b.maxY - 3 { e.insert(.bottom) }
        if position.x <= 1 { e.insert(.left) }
        if position.x >= b.maxX - 3 { e.insert(.right) }
        return e
    }

    /// 포인터가 화면이 직접 받는 내용(문서) 위에 있는가.
    var overContent: Bool { (FocusDriver.shared.topController as? PointerContentTarget)?.pointerContentContains(position) ?? false }

    /// 눈이 가 있는 곳에서 나타난다: 단추·줄에 포커스가 있으면 그 위, 문서처럼 큰 것이면 마지막 자리.
    func remoteShow() {
        guard let window = FocusDriver.shared.keyWindow else { return }
        lastRequested = nil
        if let f = FocusDriver.shared.focusedView, f.window === window {
            let r = FocusDriver.shared.visibleFrame(of: f, in: window)
            if !r.isNull, r.width * r.height < window.bounds.width * window.bounds.height * 0.4 {
                position = CGPoint(x: r.midX, y: r.midY)
                positioned = true
            }
        }
        if !positioned { position = CGPoint(x: window.bounds.midX, y: window.bounds.midY); positioned = true }
        drawCursor(in: window)
    }

    func remoteHide() { cursorView.isHidden = !X1MouseController.shared.isConnected }
    func remoteButtons(_ b: X1Buttons) { buttonsChanged(b) }

    /// 움직이고, 화면 끝에 막혀 못 간 만큼을 돌려준다.
    func remoteMove(by d: CGPoint) -> CGPoint {
        let from = position
        move(by: d)
        return CGPoint(x: from.x + d.x - position.x, y: from.y + d.y - position.y)
    }

    /// 화면 끝을 민 만큼 넘기고, 한 칸이 안 되어 남은 것을 돌려준다.
    func remotePush(_ p: CGPoint) -> CGPoint {
        guard p != .zero, !FocusDriver.shared.isTransitioning, let controller = FocusDriver.shared.topController else { return p }
        let content = controller as? PointerContentTarget
        if p.x != 0 { content?.pointerPan(p.x) }
        let step = content?.pointerPushStep ?? 110, n = Int(p.y / step)
        guard n != 0 else { return CGPoint(x: 0, y: p.y) }
        if let content {
            // 끝에는 막대·상태줄이 있다. 안쪽으로 들어가며 처음 만나는 내용에 준다.
            let inward: CGFloat = p.y > 0 ? -20 : 20
            for k in 0..<20 {
                let at = CGPoint(x: position.x, y: position.y + inward * CGFloat(k))
                if content.pointerWheelContains(at) { content.pointerWheel(-n, at: at); break }
            }
        } else { wheel(-n) }
        return CGPoint(x: 0, y: p.y - CGFloat(n) * step)
    }

    // 시험 운전이 진짜 신호가 들어오는 문에 넣는다.
    func simulate(move p: CGPoint) { positioned = true; move(by: CGPoint(x: p.x - position.x, y: p.y - position.y)) }
    func simulate(buttons b: X1Buttons) { buttonsChanged(b) }
    func simulate(wheel n: Int) { wheel(n) }

    // MARK: 이동

    private func move(by delta: CGPoint) {
        guard let window = FocusDriver.shared.keyWindow else { return }
        if !positioned {
            // 처음에는 포커스된 것 위에서 시작한다 — 눈이 이미 있는 곳이다.
            if let f = FocusDriver.shared.focusedView, f.window === window {
                position = f.convert(CGPoint(x: f.bounds.midX, y: f.bounds.midY), to: window)
            } else {
                position = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
            }
            positioned = true
        }
        let b = window.bounds
        position = CGPoint(x: min(max(position.x + delta.x, 0), b.maxX - 2),
                           y: min(max(position.y + delta.y, 0), b.maxY - 2))
        moves += 1
        if delta != .zero { movedAt = CACurrentMediaTime() }
        drawCursor(in: window)

        if FocusDriver.shared.isTransitioning {
            endDrag(reason: "transition")              // 전환 중에는 끌기를 보내지 않고 끝낸다
            return
        }
        if let target = dragTarget {
            target.pointerDrag(to: position)
            return
        }
        guard let controller = FocusDriver.shared.topController else { return }
        if let content = controller as? PointerContentTarget, content.pointerContentContains(position) {
            return      // 내용 영역 위에서는 포커스를 건드리지 않는다
        }
        focusUnderPointer(in: controller)
    }

    /// 끌기 대상에 뗌을 보내고 놓는다. 대상이 없으면 아무 일도 없다.
    private func endDrag(reason: String) {
        guard let target = dragTarget else { return }
        dragTarget = nil
        target.pointerUp(at: position)
        DiagLog.info(.input, "pointer drag ended", detail: "reason=\(reason)")
    }

    private func drawCursor(in window: UIWindow) {
        if cursorView.superview !== window {
            cursorView.removeFromSuperview()
            window.addSubview(cursorView)
        }
        window.bringSubviewToFront(cursorView)     // 새로 띄운 화면(알림창 등)보다 위에
        cursorView.isHidden = false
        cursorView.frame.origin = CGPoint(x: position.x - hotspot.x, y: position.y - hotspot.y)
    }

    private func focusUnderPointer(in controller: UIViewController) {
        guard let target = FocusDriver.shared.focusableView(at: position, in: controller) else { return }
        let focused = FocusDriver.shared.focusedView
        hovered = target
        hoveredAt = position
        guard target !== focused, target !== lastRequested else { return }
        lastRequested = target
        FocusDriver.shared.requestFocus(on: target, in: controller)
    }

    // MARK: 버튼

    private func buttonsChanged(_ now: X1Buttons) {
        let pressed = now.subtracting(buttons)
        let released = buttons.subtracting(now)
        buttons = now
        if !pressed.isEmpty { pressedAt = CACurrentMediaTime() }

        guard let window = FocusDriver.shared.keyWindow else { return }
        drawCursor(in: window)
        if FocusDriver.shared.isTransitioning {
            dropped += 1
            DiagLog.info(.input, "pointer dropped", detail: "reason=transition n=\(dropped)")
            endDrag(reason: "transition")
            return
        }
        guard let controller = FocusDriver.shared.topController else { return }
        let content = controller as? PointerContentTarget
        let overContent = content?.pointerContentContains(position) ?? false

        if pressed.contains(.left) {
            if overContent, let content {
                contentClicks += 1
                dragTarget = content
                content.pointerDown(at: position)
            }
        }
        if released.contains(.left) {
            if let target = dragTarget {
                dragTarget = nil
                target.pointerUp(at: position)
            } else if !overContent {
                clickUnderPointer(in: controller)       // 떼는 순간 실행한다
            }
        }
        if pressed.contains(.right) {
            // 윈도우 방식(Rob 2026-12-11): 문서 위 = 화면이 처리(기능 메뉴 자리), 리본 등 = 왼쪽 클릭과 같게,
            // 그 밖의 화면 = 뒤로.
            if overContent, let content, content.pointerSecondary(at: position) {
                // 화면이 처리했다
            } else if !overContent, let content, content.pointerSecondaryOutsideClicks {
                clickUnderPointer(in: controller)
            } else {
                FocusDriver.shared.cancelOrBack()
            }
        }
        if (pressed.contains(.left) || pressed.contains(.right)) && (contentClicks + focusClicks) % 50 == 1 {
            let parts = ["moves=\(moves)", "content=\(contentClicks)", "focus=\(focusClicks)",
                         "dropped=\(dropped)", "in=\(type(of: controller))"]
            DiagLog.info(.input, "pointer stats", detail: parts.joined(separator: " "))
        }
    }

    /// 포인터가 밝힌 항목이 목록이 밀리며 포인터 밑에서 빠져나갔는가. 긴 메뉴의 맨 아래에 반쯤 보이는 항목에 올리면
    /// 메뉴가 저절로 올라가, 밝은 것은 그 항목인데 포인터 밑은 비거나 다른 항목이 된다. 보이는 대로 밝은 것을 누른다.
    private func hoveredStillMeant(in controller: UIViewController) -> Bool {
        guard let v = hovered, let window = v.window, FocusDriver.shared.focusedView === v else { return false }
        if hoveredAt == position { return true }
        guard FocusDriver.shared.focusableView(at: position, in: controller) == nil else { return false }
        let f = FocusDriver.shared.visibleFrame(of: v, in: window)
        return !f.isNull && f.insetBy(dx: 0, dy: -40).contains(position)
    }

    /// 포인터 아래 것을 포커스로 확정하고 실행한다. 포커스가 거기로 **옮겨졌을 때만** 실행한다 —
    /// 옮기기가 거부됐는데 실행하면 전에 포커스돼 있던 다른 단추가 눌린다.
    private func clickUnderPointer(in controller: UIViewController) {
        focusClicks += 1
        lastRequested = nil
        let driver = FocusDriver.shared
        if hoveredStillMeant(in: controller) { driver.activateFocused(); return }
        guard let t = driver.focusableView(at: position, in: controller) else {
            DiagLog.info(.input, "pointer click", detail: "nothing under pointer in=\(type(of: controller))")
            return
        }
        let already = driver.focusedView === t || (driver.focusedView?.isDescendant(of: t) ?? false)
        guard already || driver.requestFocus(on: t, in: controller) else {
            DiagLog.warn(.input, "pointer click", detail: "focus refused target=\(type(of: t)) in=\(type(of: controller))")
            return
        }
        driver.activateFocused()
    }

    // MARK: 휠

    private func wheel(_ notches: Int) {
        guard !FocusDriver.shared.isTransitioning, let controller = FocusDriver.shared.topController else { return }
        if let content = controller as? PointerContentTarget, content.pointerContentContains(position) {
            content.pointerWheel(notches, at: position)
            return
        }
        // 목록 등: 휠로 포커스를 위아래로(양수 = 사용자에게서 먼 쪽 = 위).
        let dir: FocusDriver.Direction = notches > 0 ? .up : .down
        for _ in 0..<min(abs(notches), 5) { FocusDriver.shared.moveFocus(dir) }
        if let f = FocusDriver.shared.focusedView, let window = f.window {
            position = f.convert(CGPoint(x: f.bounds.midX, y: f.bounds.midY), to: window)
            drawCursor(in: window)
        }
    }

    // MARK: 커서 그림

    /// 흰 화살표 + 검은 테두리. 끝(핫스팟)은 (2,2).
    private static func arrowImage(size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 2, y: 2))
            p.addLine(to: CGPoint(x: 2, y: 28))
            p.addLine(to: CGPoint(x: 8.5, y: 22))
            p.addLine(to: CGPoint(x: 13, y: 32))
            p.addLine(to: CGPoint(x: 17, y: 30))
            p.addLine(to: CGPoint(x: 12.5, y: 20.5))
            p.addLine(to: CGPoint(x: 20, y: 20.5))
            p.close()
            p.lineJoinStyle = .round
            UIColor.white.setFill()
            p.fill()
            UIColor.black.setStroke()
            p.lineWidth = 2
            p.stroke()
            _ = ctx
        }
    }
}
