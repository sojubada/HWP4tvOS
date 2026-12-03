import Foundation
import Network

/// 수집 경로 C — 상시 켜진 NAS로 JSON 한 줄씩 보낸다.
/// 기기에 아무것도 쓰지 않으므로 저장 경로 문제를 아예 피한다.
/// 전송 실패는 무시한다(앱이 죽지 않게). 실패는 세어 30초마다 한 줄만 남긴다.
final class DiagNetSink {
    static let shared = DiagNetSink()

    private let q = DispatchQueue(label: "diag.net", qos: .utility)
    private var conn: NWConnection?
    private var target: String?
    private var sent = 0
    private var failed = 0
    private var dropped = 0
    private var lastReport = Date.distantPast

    static let maxLineBytes = 1200

    private init() {}

    func start() {
        q.async { self.reconnectIfNeeded() }
    }

    /// 진단 화면에서 주소를 바꾸면 부른다.
    func retarget(_ hostPort: String?) {
        q.async {
            self.conn?.cancel(); self.conn = nil; self.target = nil
            DiagConfigBridge.setSink(hostPort)
            self.reconnectIfNeeded()
        }
    }

    private func reconnectIfNeeded() {
        let want = DiagConfig.shared.sinkHostPort
        guard let want, !want.isEmpty else { return }
        if target == want, conn?.state == .ready { return }
        let parts = want.split(separator: ":")
        guard parts.count == 2, let portNum = UInt16(parts[1]), let port = NWEndpoint.Port(rawValue: portNum) else {
            DiagLog.warn(.storage, "diag sink malformed", detail: "value=\(want)")
            return
        }
        let host = NWEndpoint.Host(String(parts[0]))
        let c = NWConnection(host: host, port: port, using: .udp)
        c.stateUpdateHandler = { st in
            switch st {
            case .ready:  DiagLog.info(.storage, "diag sink ready", detail: "target=\(want) sent=\(self.sent)")
            case .failed(let e): DiagLog.warn(.storage, "diag sink failed", detail: "target=\(want) err=\(e)")
            default: break
            }
        }
        c.start(queue: q)
        conn = c
        target = want
    }

    /// debug 는 파일로만 간다. 네트워크에 로그를 쏟아붓지 않는다.
    func send(category: DiagCategory, level: DiagLevel, line: String) {
        guard level >= .info else { return }
        let stamp = DiagLog.stamp()
        q.async {
            self.reconnectIfNeeded()
            guard let c = self.conn, c.state == .ready else { self.dropped += 1; self.report(); return }
            let payload: [String: String] = ["t": stamp, "c": category.rawValue, "l": level.label, "m": line]
            guard var data = try? JSONSerialization.data(withJSONObject: payload) else { return }
            if data.count > Self.maxLineBytes { data = data.prefix(Self.maxLineBytes) }
            c.send(content: data, completion: .contentProcessed { err in
                if err == nil { self.sent += 1 } else { self.failed += 1 }
                self.report()
            })
        }
    }

    private func report() {
        guard Date().timeIntervalSince(lastReport) > 30 else { return }
        lastReport = Date()
        guard failed > 0 || dropped > 0 else { return }
        DiagLog.warn(.storage, "diag sink stats",
                     detail: "sent=\(sent) failed=\(failed) dropped=\(dropped) target=\(target ?? "-")")
    }

    struct Status { var target = "-"; var sent = 0; var failed = 0; var dropped = 0; var ready = false }

    func status(_ done: @escaping (Status) -> Void) {
        q.async {
            var s = Status()
            s.target = self.target ?? (DiagConfig.shared.sinkHostPort ?? "-")
            s.sent = self.sent; s.failed = self.failed; s.dropped = self.dropped
            s.ready = (self.conn?.state == .ready)
            DispatchQueue.main.async { done(s) }
        }
    }
}

/// DiagConfig 쓰기가 DiagLog 를 다시 부르는 고리를 끊기 위한 얇은 중개.
enum DiagConfigBridge {
    static func setSink(_ v: String?) { UserDefaults.standard.set(v, forKey: "diag.sink.udp") }
}
