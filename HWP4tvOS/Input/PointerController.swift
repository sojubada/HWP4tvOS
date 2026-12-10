import UIKit

/// 화면이 마우스를 **직접** 받고 싶은 영역(문서 캔버스 등)을 알리는 약속.
/// 그 밖의 영역은 FocusDriver 가 포커스·실행으로 처리한다.
protocol PointerContentTarget: AnyObject {
    /// 창 좌표 point 가 이 화면이 직접 받는 영역인가.
    func pointerContentContains(_ windowPoint: CGPoint) -> Bool
    func pointerDown(at windowPoint: CGPoint)
    func pointerDrag(to windowPoint: CGPoint)
    func pointerUp(at windowPoint: CGPoint)
    func pointerWheel(_ notches: Int, at windowPoint: CGPoint)
    /// 오른쪽 클릭. false 면 기본 동작(취소·뒤로).
    func pointerSecondary(at windowPoint: CGPoint) -> Bool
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

    private var position = CGPoint(x: 960, y: 540)
    private var positioned = false
    private var buttons: X1Buttons = []
    /// 왼쪽을 누른 순간 내용 영역이었으면 그 화면. 뗄 때까지 끌기를 그 화면에 보낸다.
    private weak var dragTarget: PointerContentTarget?
    private weak var lastRequested: UIView?

    private var moves = 0, contentClicks = 0, focusClicks = 0, dropped = 0

    private init() {}

    func start() {
        let x1 = X1MouseController.shared
        x1.onMove = { [weak self] d in self?.move(by: d) }
        x1.onButtons = { [weak self] b in self?.buttonsChanged(b) }
        x1.onWheel = { [weak self] n in self?.wheel(n) }
        x1.onAvailable = { [weak self] ok in
            self?.cursorView.isHidden = !ok
            DiagLog.info(.input, "pointer", detail: "available=\(ok ? 1 : 0)")
        }
        x1.start()
    }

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
        drawCursor(in: window)

        if let target = dragTarget {
            target.pointerDrag(to: position)
            return
        }
        guard !FocusDriver.shared.isTransitioning, let controller = FocusDriver.shared.topController else { return }
        if let content = controller as? PointerContentTarget, content.pointerContentContains(position) {
            return      // 내용 영역 위에서는 포커스를 건드리지 않는다
        }
        focusUnderPointer(in: controller)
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
        guard target !== focused, target !== lastRequested else { return }
        lastRequested = target
        FocusDriver.shared.requestFocus(on: target, in: controller)
    }

    // MARK: 버튼

    private func buttonsChanged(_ now: X1Buttons) {
        let pressed = now.subtracting(buttons)
        let released = buttons.subtracting(now)
        buttons = now

        guard let window = FocusDriver.shared.keyWindow else { return }
        drawCursor(in: window)
        if FocusDriver.shared.isTransitioning {
            dropped += 1
            DiagLog.info(.input, "pointer dropped", detail: "reason=transition n=\(dropped)")
            dragTarget = nil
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
                // 떼는 순간 실행한다. 포인터 아래 것을 먼저 포커스로 확정한다.
                focusClicks += 1
                lastRequested = nil
                if let t = FocusDriver.shared.focusableView(at: position, in: controller),
                   t !== FocusDriver.shared.focusedView {
                    FocusDriver.shared.requestFocus(on: t, in: controller)
                }
                if FocusDriver.shared.focusableView(at: position, in: controller) != nil {
                    FocusDriver.shared.activateFocused()
                } else {
                    DiagLog.info(.input, "pointer click", detail: "nothing under pointer in=\(type(of: controller))")
                }
            }
        }
        if pressed.contains(.right) {
            if !(overContent && (content?.pointerSecondary(at: position) ?? false)) {
                FocusDriver.shared.cancelOrBack()
            }
        }
        if (pressed.contains(.left) || pressed.contains(.right)) && (contentClicks + focusClicks) % 50 == 1 {
            let parts = ["moves=\(moves)", "content=\(contentClicks)", "focus=\(focusClicks)",
                         "dropped=\(dropped)", "in=\(type(of: controller))"]
            DiagLog.info(.input, "pointer stats", detail: parts.joined(separator: " "))
        }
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
