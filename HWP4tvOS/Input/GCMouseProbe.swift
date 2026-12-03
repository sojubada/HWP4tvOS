import GameController

/// tvOS 에서 GCMouse 는 문서상 tvOS 14+ 지원이지만, 시스템에서 마우스를 붙이는 경로가 없어
/// **심볼만 있고 이벤트가 오지 않을 가능성이 크다.** 사실만 기록한다.
/// 만약 이벤트가 온다면 중계기 없이도 되는 길이 생기므로 중요한 확인이다.
final class GCMouseProbe {
    static let shared = GCMouseProbe()

    private var moves = 0
    private var clicks = 0
    private var observers: [NSObjectProtocol] = []

    private init() {}

    func start() {
        let n = NotificationCenter.default
        observers.append(n.addObserver(forName: .GCMouseDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let m = note.object as? GCMouse else { return }
            DiagLog.info(.input, "gcmouse connect", detail: "vendor=\(m.vendorName ?? "-")")
            m.mouseInput?.mouseMovedHandler = { [weak self] _, dx, dy in
                guard let self else { return }
                self.moves += 1
                if self.moves % 100 == 1 {
                    DiagLog.info(.input, "gcmouse move", detail: "n=\(self.moves) dx=\(dx) dy=\(dy)")
                }
            }
            m.mouseInput?.leftButton.pressedChangedHandler = { [weak self] _, _, pressed in
                guard let self else { return }
                if pressed { self.clicks += 1 }
                DiagLog.info(.input, "gcmouse left", detail: "pressed=\(pressed ? 1 : 0) clicks=\(self.clicks)")
            }
            m.mouseInput?.scroll.valueChangedHandler = { _, x, y in
                DiagLog.info(.input, "gcmouse scroll", detail: "x=\(x) y=\(y)")
            }
        })
        observers.append(n.addObserver(forName: .GCMouseDidDisconnect, object: nil, queue: .main) { _ in
            DiagLog.warn(.input, "gcmouse disconnect", detail: "")
        })
        DiagLog.info(.input, "gcmouse probe start", detail: "present=\(GCMouse.mice().count)")
    }

    var summary: String { "present=\(GCMouse.mice().count) moves=\(moves) clicks=\(clicks)" }
}
