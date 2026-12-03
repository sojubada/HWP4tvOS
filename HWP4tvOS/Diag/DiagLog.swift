import Foundation
import OSLog

/// 기록 창구. os.Logger(경로 A) + 컨테이너 파일(경로 B) + NAS(경로 C)로 같은 줄을 흘린다.
/// 한 줄에 네 요소: 동작·위치 / traceId / 상태 요약 숫자 / 원인.
struct DiagLog {
    private static let subsystem = Bundle.main.bundleIdentifier ?? "com.sojubada.hwp4tvos"
    private static var loggers: [DiagCategory: Logger] = [:]
    private static let lock = NSLock()

    private static func logger(_ c: DiagCategory) -> Logger {
        lock.lock(); defer { lock.unlock() }
        if let e = loggers[c] { return e }
        let l = Logger(subsystem: subsystem, category: c.rawValue)
        loggers[c] = l
        return l
    }

    /// 한 사용자 동작마다 발급해 시작~실패 지점을 하나로 묶는다.
    /// 혼동하기 쉬운 글자(l, o, 0, 1)는 뺐다.
    static func newTrace() -> String {
        let s = Array("abcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<7).map { _ in s.randomElement()! })
    }

    static func debug(_ c: DiagCategory, _ action: String, traceId: String = "-", detail: String = "") {
        guard DiagConfig.shared.enabled(c, .debug) else { return }
        emit(c, .debug, "[\(traceId)] \(action) | \(detail)")
    }

    static func info(_ c: DiagCategory, _ action: String, traceId: String = "-", detail: String = "") {
        guard DiagConfig.shared.enabled(c, .info) else { return }
        emit(c, .info, "[\(traceId)] \(action) | \(detail)")
    }

    static func warn(_ c: DiagCategory, _ action: String, traceId: String = "-", detail: String = "") {
        guard DiagConfig.shared.enabled(c, .warn) else { return }
        emit(c, .warn, "[\(traceId)] WARN \(action) | \(detail)")
    }

    /// error 는 레벨 스위치로 끄지 않는다. 원인을 잃으면 안 된다.
    static func error(_ c: DiagCategory, _ action: String, traceId: String = "-",
                      error: Error? = nil, detail: String = "") {
        var cause = ""
        if let e = error as NSError? {
            cause = " | domain=\(e.domain) code=\(e.code) msg=\(e.localizedDescription)"
        }
        let line = "[\(traceId)] ERR \(action) | \(detail)\(cause)"
        emit(c, .error, line)
        DiagConfig.shared.lastFailure = "\(Self.stamp()) \(c.rawValue) \(action) \(detail)\(cause)"
    }

    private static func emit(_ c: DiagCategory, _ l: DiagLevel, _ line: String) {
        let lg = logger(c)
        switch l {
        case .debug: lg.debug("\(line, privacy: .public)")
        case .info:  lg.info("\(line, privacy: .public)")
        case .warn:  lg.warning("\(line, privacy: .public)")
        default:     lg.error("\(line, privacy: .public)")
        }
        DiagFileSink.shared.write(category: c, level: l, line: line)
        DiagNetSink.shared.send(category: c, level: l, line: line)
    }

    // MARK: 마스킹 도우미 — 개인정보·보안 규칙(설계 12절)

    /// 경로는 마지막 구성요소만 남긴다.
    static func safePath(_ p: String) -> String { (p as NSString).lastPathComponent }

    /// URL 은 scheme·host·path 만 남기고 쿼리·프래그먼트는 버린다.
    static func safeURL(_ u: URL?) -> String {
        guard let u, var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return "-" }
        c.query = nil; c.fragment = nil; c.user = nil; c.password = nil
        return c.string ?? "-"
    }

    /// 큰 본문·바이너리는 길이와 앞뒤 일부만.
    static func safeBlob(_ d: Data, head: Int = 8) -> String {
        let h = d.prefix(head).map { String(format: "%02x", $0) }.joined()
        let t = d.suffix(head).map { String(format: "%02x", $0) }.joined()
        return "bytes=\(d.count) head=\(h) tail=\(t)"
    }

    static func stamp(_ date: Date = Date()) -> String {
        Self.stampFormatter.string(from: date)
    }

    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZ"
        return f
    }()
}
