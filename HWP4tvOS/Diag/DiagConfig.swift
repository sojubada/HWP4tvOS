import Foundation
import Security

/// 로그 설정과 기능 스위치를 런타임에 바꾸고 환경설정에 보관한다.
/// Library/Caches 는 시스템이 비울 수 있으므로 설정을 거기 두지 않는다.
final class DiagConfig {
    static let shared = DiagConfig()

    private let d = UserDefaults.standard
    private let lock = NSLock()
    private var levels: [DiagCategory: DiagLevel] = [:]

    private static let kWebDAVURL      = "diag.webdav.url"
    private static let kWebDAVUser     = "diag.webdav.user"
    private static let kWebDAVInsecure = "diag.webdav.insecure"
    private static let kLegacyUDPSink  = "diag.sink.udp"
    private static let keychainService = "com.sojubada.hwp4tvos.diag"
    private static let keychainAccount = "webdav"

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
        d.removeObject(forKey: Self.kLegacyUDPSink)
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

    // MARK: WebDAV 설정

    var webdav: WebDAVServer? {
        get {
            guard let urlStr = d.string(forKey: Self.kWebDAVURL), !urlStr.isEmpty else { return nil }
            var server = WebDAVServer()
            server.urlString = urlStr
            server.username = d.string(forKey: Self.kWebDAVUser) ?? ""
            server.password = Self.readKeychainPassword() ?? ""
            server.allowInsecureTLS = d.bool(forKey: Self.kWebDAVInsecure)
            return server
        }
        set {
            if let v = newValue {
                d.set(v.urlString, forKey: Self.kWebDAVURL)
                d.set(v.username, forKey: Self.kWebDAVUser)
                d.set(v.allowInsecureTLS, forKey: Self.kWebDAVInsecure)
                Self.writeKeychainPassword(v.password)
                let host = URL(string: v.urlString)?.host ?? "-"
                let hasUser = v.username.isEmpty ? "없음" : "있음"
                let insecureFlag = v.allowInsecureTLS ? "1" : "0"
                let kc = Self.lastKeychainStatus == errSecSuccess ? "ok" : "fallback(\(Self.lastKeychainStatus))"
                let parts = ["host=\(host)", "user=\(hasUser)", "insecure=\(insecureFlag)", "keychain=\(kc)"]
                DiagLog.info(.lifecycle, "diag webdav changed", detail: parts.joined(separator: " "))
            } else {
                d.removeObject(forKey: Self.kWebDAVURL)
                d.removeObject(forKey: Self.kWebDAVUser)
                d.removeObject(forKey: Self.kWebDAVInsecure)
                Self.deleteKeychainPassword()
                let parts = ["host=-", "user=없음", "insecure=0"]
                DiagLog.info(.lifecycle, "diag webdav changed", detail: parts.joined(separator: " "))
            }
        }
    }

    /// Caches 가 비워져도 남아야 하는 값 — 마지막 실패 한 줄.
    var lastFailure: String? {
        get { d.string(forKey: "diag.lastFailure") }
        set { d.set(newValue, forKey: "diag.lastFailure") }
    }

    // MARK: Keychain

    private static func baseKeychainQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
        ]
    }

    private static let kWebDAVPassFallback = "diag.webdav.pass"

    /// 키체인 쓰기 결과(진단 화면·로그용). 0 = 성공, -34018 = 권한 없음 → 환경설정 대체 저장.
    private(set) static var lastKeychainStatus: OSStatus = 0

    private static func readKeychainPassword() -> String? {
        if let p = readKeychainOnly() { return p }
        return UserDefaults.standard.string(forKey: kWebDAVPassFallback)
    }

    private static func readKeychainOnly() -> String? {
        var query = baseKeychainQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func writeKeychainPassword(_ password: String) {
        deleteKeychainPassword()
        guard let data = password.data(using: .utf8) else { return }
        var query = baseKeychainQuery()
        query[kSecValueData as String] = data
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let st = SecItemAdd(query as CFDictionary, nil)
        lastKeychainStatus = st
        if st == errSecSuccess {
            UserDefaults.standard.removeObject(forKey: kWebDAVPassFallback)
        } else {
            UserDefaults.standard.set(password, forKey: kWebDAVPassFallback)
        }
    }

    private static func deleteKeychainPassword() {
        _ = SecItemDelete(baseKeychainQuery() as CFDictionary)
        UserDefaults.standard.removeObject(forKey: kWebDAVPassFallback)
    }
}

