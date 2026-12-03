import Foundation

/// 로그 설정과 기능 스위치를 런타임에 바꾸고 환경설정에 보관한다.
/// Library/Caches 는 시스템이 비울 수 있으므로 설정을 거기 두지 않는다.
final class DiagConfig {
    static let shared = DiagConfig()

    private let d = UserDefaults.standard
    private let lock = NSLock()
    private var levels: [DiagCategory: DiagLevel] = [:]

    /// 기능 스위치. 1단계는 보관·표시만 하고, 쓰는 곳은 2단계 이후에 붙인다.
    enum Switch: String, CaseIterable {
        case liveLayer         = "diag.sw.liveLayer"      // 전경 레이어
        case incrementalLayout = "diag.sw.incLayout"      // 증분 조판
        case fontWidthFix      = "diag.sw.fontWidthFix"   // 글자 폭 보정
        case keyPathGC         = "diag.sw.keyPathGC"      // 입력 경로로 GCKeyboard 사용
        case saveModeForce     = "diag.sw.saveModeForce"  // 0 자동 / 1 mode0 강제 / 2 mode1 강제

        var defaultValue: Int {
            switch self {
            case .liveLayer, .incrementalLayout, .fontWidthFix, .keyPathGC: return 1
            case .saveModeForce: return 0
            }
        }

        var title: String {
            switch self {
            case .liveLayer:         return "전경 레이어"
            case .incrementalLayout: return "증분 조판"
            case .fontWidthFix:      return "글자 폭 보정"
            case .keyPathGC:         return "입력 경로: GCKeyboard"
            case .saveModeForce:     return "저장 경로 강제"
            }
        }
    }

    private init() {
        for c in DiagCategory.allCases {
            let raw = d.object(forKey: Self.levelKey(c)) as? Int ?? DiagLevel.info.rawValue
            levels[c] = DiagLevel(rawValue: raw) ?? .info
        }
        for s in Switch.allCases where d.object(forKey: s.rawValue) == nil {
            d.set(s.defaultValue, forKey: s.rawValue)
        }
    }

    private static func levelKey(_ c: DiagCategory) -> String { "diag.level." + c.rawValue }

    // MARK: 레벨

    func level(_ c: DiagCategory) -> DiagLevel {
        lock.lock(); defer { lock.unlock() }
        return levels[c] ?? .info
    }

    func setLevel(_ l: DiagLevel, for c: DiagCategory) {
        lock.lock(); levels[c] = l; lock.unlock()
        d.set(l.rawValue, forKey: Self.levelKey(c))
        DiagLog.info(.lifecycle, "diag level changed", detail: "cat=\(c.rawValue) level=\(l.label)")
    }

    func setLevelAll(_ l: DiagLevel) {
        lock.lock()
        for c in DiagCategory.allCases { levels[c] = l; d.set(l.rawValue, forKey: Self.levelKey(c)) }
        lock.unlock()
        DiagLog.info(.lifecycle, "diag level changed", detail: "cat=ALL level=\(l.label) n=\(DiagCategory.allCases.count)")
    }

    /// error 이상은 레벨로 끄지 않는다(DiagLog 에서 처리). 여기서는 debug/info/warn 만 판단한다.
    func enabled(_ c: DiagCategory, _ l: DiagLevel) -> Bool { l >= level(c) }

    // MARK: 기능 스위치

    func intValue(_ s: Switch) -> Int { d.integer(forKey: s.rawValue) }
    func boolValue(_ s: Switch) -> Bool { intValue(s) != 0 }

    func setInt(_ v: Int, for s: Switch) {
        d.set(v, forKey: s.rawValue)
        DiagLog.info(.lifecycle, "diag switch changed", detail: "\(s.rawValue)=\(v)")
    }

    // MARK: 수집 경로 C

    /// 예 "192.168.0.20:9999". 비어 있으면 전송하지 않는다.
    var sinkHostPort: String? {
        get { d.string(forKey: "diag.sink.udp") }
        set { d.set(newValue, forKey: "diag.sink.udp")
              DiagLog.info(.lifecycle, "diag sink changed", detail: "udp=\(newValue ?? "-")") }
    }

    /// Caches 가 비워져도 남아야 하는 값 — 마지막 실패 한 줄.
    var lastFailure: String? {
        get { d.string(forKey: "diag.lastFailure") }
        set { d.set(newValue, forKey: "diag.lastFailure") }
    }
}
