import UIKit

/// 리모컨(Siri Remote)만으로 쓰는 마우스 포인터. 마우스가 없어도 같은 커서로 누르고 끌고 메뉴를 연다.
///
/// 규칙
///  - 터치판을 쓸면 포인터가 나타나 움직인다. 쓸기는 포커스 엔진에 넘기지 않는다(둘이 같이 움직이면 엉뚱한 것이 눌린다).
///  - 포인터가 **보이는 동안만** 가운데 단추가 마우스다: 짧게 = 왼쪽, 누른 채 쓸기 = 끌기,
///    문서 위에서 길게 = 오른쪽(그 자리 메뉴). 목록·막대에서는 길게 눌러도 그냥 누르기다.
///  - 방향·메뉴·재생 단추를 누르거나 화면이 바뀌면 포인터가 숨고, 리모컨은 예전 그대로 동작한다.
///  - 화면 끝에 닿은 뒤 **새로** 한 번 더 밀면 그쪽으로 넘긴다(휠). 단숨에 끝까지 간 쓸기로는 넘기지 않는다.
///  - 글 입력 칸(시스템 키보드)이 떠 있으면 아무것도 가로채지 않는다.
/// 실제 이동·누름은 X1 마우스와 같은 PointerController 가 한다. 부르는 곳은 AppApplication.sendEvent 하나다.
final class RemotePointer {
    static let shared = RemotePointer()

    // MARK: 설정

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "remote.pointer") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "remote.pointer")
            if !newValue { deactivate("off") }
            DiagLog.info(.input, "remote pointer", detail: "enabled=\(newValue ? 1 : 0)")
        }
    }
    var speed: Double {
        get { UserDefaults.standard.object(forKey: "remote.speed") as? Double ?? 1.0 }
        set {
            let v = min(3.0, max(0.4, (newValue * 10).rounded() / 10))
            UserDefaults.standard.set(v, forKey: "remote.speed")
            DiagLog.info(.input, "remote speed", detail: "speed=\(v)")
        }
    }
    var summary: String { enabled ? "켬 · 속도 \(String(format: "%.1f", speed))" : "끔" }

    // MARK: 상태

    /// 포인터가 보이고 가운데 단추가 마우스 단추인가.
    private(set) var active = false
    /// 포인터를 켠 화면. 화면이 바뀌면 숨긴다 — 새로 뜬 메뉴에서 첫 누름은 포커스된 것의 몫이다.
    private weak var screen: UIViewController?
    private var watch: Timer?

    private var inTouch = false, owned = false
    private var finger: ObjectIdentifier?
    private var last = CGPoint.zero
    /// 스치기만 해서는 나타나지 않게, 이만큼 쓸어야 켠다.
    private let wake: CGFloat = 28
    private var travelled: CGFloat = 0
    /// 이 쓸기를 시작할 때 포인터가 닿아 있던 화면 끝.
    private var edges: UIRectEdge = []
    private var push = CGPoint.zero

    private var pressID: ObjectIdentifier?
    private var dragging = false, longFired = false
    /// 누르는 순간 손가락이 밀리는 것은 끌기로 보지 않는다.
    private let slop: CGFloat = 30
    private var held = CGPoint.zero
    private var holdTimer: Timer?

    private var swipes = 0, clicks = 0, longs = 0, drags = 0

    private init() {}

    // MARK: 터치

    /// true = 우리가 받았으므로 UIKit(포커스 엔진)에 넘기지 않는다.
    func handleTouches(_ event: UIEvent) -> Bool {
        guard let all = event.allTouches, !all.isEmpty, all.allSatisfy({ $0.type == .indirect }) else { return false }
        let live = all.filter { $0.phase != .ended && $0.phase != .cancelled }
        // 끝을 못 받은 채(앱이 뒤로 감) 새로 시작해도 다시 정한다.
        if !inTouch || all.allSatisfy({ $0.phase == .began }) {
            // 쓸기 하나는 시작할 때 정한 대로 끝까지 간다. 중간에 바뀌면 UIKit 이 짝 없는 시작·끝을 받는다.
            inTouch = true
            owned = canPoint
            finger = nil
        }
        defer { if live.isEmpty { inTouch = false; finger = nil } }
        guard owned else { return false }
        guard let window = FocusDriver.shared.keyWindow else { return true }
        guard let t = live.first(where: { ObjectIdentifier($0) == finger }) ?? live.first else { return true }
        let at = t.location(in: window)
        if finger != ObjectIdentifier(t) {
            finger = ObjectIdentifier(t)
            last = at
            travelled = 0
            push = .zero
            edges = active ? PointerController.shared.touchingEdges : []
            return true
        }
        let d = CGPoint(x: at.x - last.x, y: at.y - last.y)
        last = at
        if d != .zero { moved(d) }
        return true
    }

    private var canPoint: Bool {
        guard enabled, let top = FocusDriver.shared.topController, !UIResponder.isTextInputActive else { return false }
        // 누름을 있는 그대로 보여 주는 탐침 화면과, 시스템이 띄운 화면은 건드리지 않는다.
        if top is GCEventHostViewController { return false }
        return top is UIAlertController || Bundle(for: type(of: top)) == Bundle.main
    }

    private func moved(_ d: CGPoint) {
        guard !FocusDriver.shared.isTransitioning else { return }
        if active, FocusDriver.shared.topController !== screen { deactivate("screen") }
        if !active {
            travelled += hypot(d.x, d.y)
            guard travelled >= wake, canPoint else { return }
            activate()
        }
        if pressID != nil, !dragging {
            // 누른 채다: 조금 밀린 것은 무시하고, 충분히 밀면 누른 자리에서 끌기를 시작한다.
            held.x += d.x; held.y += d.y
            guard !longFired, hypot(held.x, held.y) > slop else { return }
            holdTimer?.invalidate()
            dragging = true
            drags += 1
            PointerController.shared.remoteButtons(.left)
        }
        let m = hypot(d.x, d.y)
        // 천천히 = 정밀하게, 빠르게 = 멀리.
        let gain = CGFloat(speed) * min(1.7, 0.55 + max(0, m - 3) * 0.06)
        let left = PointerController.shared.remoteMove(by: CGPoint(x: d.x * gain, y: d.y * gain))
        guard !dragging else { return }
        if (left.y < 0 && edges.contains(.top)) || (left.y > 0 && edges.contains(.bottom)) { push.y += left.y }
        if (left.x < 0 && edges.contains(.left)) || (left.x > 0 && edges.contains(.right)) { push.x += left.x }
        push = PointerController.shared.remotePush(push)
    }

    // MARK: 누름

    /// 사건의 누름을 모두 처리했으면 true.
    func handlePresses(_ presses: Set<UIPress>) -> Bool {
        guard !presses.isEmpty, presses.allSatisfy({ $0.key == nil }) else { return false }
        var mine = 0
        for p in presses {
            let id = ObjectIdentifier(p)
            if id == pressID, p.phase != .began {
                mine += 1
                if p.phase == .ended { release(click: true) } else if p.phase == .cancelled { release(click: false) }
            } else if p.phase == .began, active {
                if p.type == .select, FocusDriver.shared.topController === screen, !UIResponder.isTextInputActive {
                    mine += 1
                    pressID = id
                    pressed()
                } else { deactivate("press \(p.type.rawValue)") }
            }
        }
        return mine == presses.count
    }

    private func pressed() {
        dragging = false; longFired = false; held = .zero
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.55, repeats: false) { [weak self] _ in
            guard let self, self.pressID != nil, !self.dragging, self.active,
                  self.screen is RemotePressTarget, PointerController.shared.overContent else { return }
            self.longFired = true
            self.longs += 1
            PointerController.shared.remoteButtons(.right)
            PointerController.shared.remoteButtons([])
        }
    }

    private func release(click: Bool) {
        holdTimer?.invalidate()
        pressID = nil
        if dragging {
            dragging = false
            PointerController.shared.remoteButtons([])
        } else if click, !longFired, active, FocusDriver.shared.topController === screen {
            clicks += 1
            PointerController.shared.remoteButtons(.left)
            PointerController.shared.remoteButtons([])
        }
        // 뗀 뒤 이어지는 쓸기가 끝에 닿은 채 넘기기로 이어지지 않게 새로 센다.
        push = .zero
    }

    // MARK: 켜고 끄기

    private func activate() {
        active = true
        swipes += 1
        screen = FocusDriver.shared.topController
        PointerController.shared.remoteShow()
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self, self.active else { return }
            if FocusDriver.shared.topController !== self.screen { self.deactivate("screen") }
        }
        DiagLog.info(.input, "remote pointer", detail: "active=1 in=\(screen.map { "\(type(of: $0))" } ?? "-") n=\(swipes)")
    }

    private func deactivate(_ reason: String) {
        guard active else { return }
        active = false
        watch?.invalidate()
        holdTimer?.invalidate()
        if dragging { dragging = false; PointerController.shared.remoteButtons([]) }
        PointerController.shared.remoteHide()
        // 문서 화면에서 포인터가 도구 단추에 남긴 포커스 표시를 제자리로 돌린다.
        if let top = FocusDriver.shared.topController, top === screen, top is RemotePressTarget {
            top.setNeedsFocusUpdate()
            top.updateFocusIfNeeded()
        }
        travelled = 0
        DiagLog.info(.input, "remote pointer", detail: "active=0 reason=\(reason) swipes=\(swipes) clicks=\(clicks) longs=\(longs) drags=\(drags)")
    }
}
