import UIKit

/// 이 키보드가 어떤 키를 어떻게 보내는가. 정하지 않은 것은 기본값으로 바로 쓸 수 있다.
/// (docx4tvOS·xlsx4tvOS·pptx4tvOS·HWP4tvOS 가 같은 파일을 쓴다. 앱마다 다른 것은 PopStyle 에만 둔다)
///
/// 키보드마다 다르다.
///  - 단축키 수식키: 윈도우 배열은 Ctrl+C, 맥 배열은 ⌘C.
///  - 한/영 키: LANG1(144)로 오는 키보드, 오른쪽 Alt(230)로 오는 키보드, Caps Lock 을 쓰는 사람.
///  - 한자 키: LANG2(145)로 오는 키보드, 오른쪽 Ctrl(228)로 오는 키보드.
struct KeyboardProfile: Codable, Equatable {
    enum ShortcutModifier: String, Codable { case command, control, either }
    enum CodingKeys: String, CodingKey { case shortcutModifier, hangulToggleCodes, hanjaCode }

    var shortcutModifier: ShortcutModifier = .either
    /// 한/영 전환으로 볼 키. 비면 기본값. 수식키 번호(224~231)면 "홀로 눌렀다 뗐을 때"만 전환한다.
    var hangulToggleCodes: [Int] = []
    /// 한자 키. 없으면 기본값(LANG2).
    var hanjaCode: Int?

    static let standard = KeyboardProfile()
    static let standardToggles = [HIDKey.lang1, HIDKey.capsLock, HIDKey.rightAlt]

    /// 한/영으로 듣는 키. LANG1 은 이름 그대로 한/영 키라 늘 듣는다.
    var toggles: [Int] { hangulToggleCodes.isEmpty ? Self.standardToggles : hangulToggleCodes }
    /// 한자로 듣는 키. 한/영으로 정한 키가 먼저다.
    var hanja: Int? {
        let c = hanjaCode ?? HIDKey.lang2
        return c == HIDKey.lang1 || toggles.contains(c) ? nil : c
    }

    /// 앞 판에서는 한/영·한자 자리에 글자 키도 저장할 수 있었다. 쓸 수 없는 키는 기본값으로 돌린다.
    var cleaned: KeyboardProfile {
        var p = self
        if p.hangulToggleCodes.contains(where: { Self.refusal($0) != nil }) || Set(p.hangulToggleCodes) == Set(Self.standardToggles) { p.hangulToggleCodes = [] }
        if let h = p.hanjaCode, h == HIDKey.lang2 || h == HIDKey.lang1 || Self.refusal(h) != nil || p.toggles.contains(h) { p.hanjaCode = nil }
        return p
    }

    var shortcutText: String {
        switch shortcutModifier {
        case .command: return "⌘"
        case .control: return "Ctrl"
        case .either: return "Ctrl·⌘ 둘 다"
        }
    }
    /// 따로 정했으면 그 키만 보인다(LANG1 은 늘 같이 듣는다).
    var hangulText: String {
        let own = hangulToggleCodes.filter { $0 != HIDKey.lang1 }
        return (own.isEmpty ? toggles : own).map(Self.name(of:)).joined(separator: " · ")
    }
    var hanjaText: String { hanja.map(Self.name(of:)) ?? "없음" }
    var summary: String {
        guard self != .standard else { return "기본값" }
        return "단축키 \(shortcutText)" + (hangulToggleCodes.isEmpty ? "" : " · 한/영 \(hangulText)") + (PopStyle.hasHanja && hanjaCode != nil ? " · 한자 \(hanjaText)" : "")
    }

    /// 한/영·한자 키로 쓸 수 없는 까닭. 쓸 수 있으면 nil.
    /// 모르는 번호는 받는다 — 키보드마다 엉뚱한 번호를 보내는 일이 있어서, 막을 것만 적는다.
    static func refusal(_ code: Int) -> String? {
        let n = name(of: code)
        switch code {
        case HIDKey.escape: return "Esc 는 그만두기에 씁니다."
        case ...56: return "\(n) 키는 글을 칠 때 씁니다. 이 키로 정하면 글을 칠 수 없게 됩니다."
        case 58...69: return "\(n) 키는 앱의 기능 키입니다."
        case 73...82: return "\(n) 키는 옮기고 고칠 때 씁니다."
        case 83...99, 103: return "숫자판 키는 글을 칠 때 씁니다."
        case 224, 226, 227: return "\(n) 키는 단축키에 씁니다. 오른쪽 것은 쓸 수 있습니다."
        case 225, 229: return "Shift 키는 글을 칠 때 씁니다."
        default: return nil
        }
    }

    static func name(of code: Int) -> String {
        switch code {
        case 224: return "왼쪽 Ctrl"
        case 225: return "왼쪽 Shift"
        case 226: return "왼쪽 Alt"
        case 227: return "왼쪽 ⌘"
        case 228: return "오른쪽 Ctrl"
        case 229: return "오른쪽 Shift"
        case 230: return "오른쪽 Alt"
        case 231: return "오른쪽 ⌘"
        case HIDKey.capsLock: return "Caps Lock"
        case HIDKey.lang1: return "한/영 키"
        case HIDKey.lang2: return "한자 키"
        case HIDKey.returnKey: return "Return"
        case HIDKey.escape: return "Esc"
        case HIDKey.backspace: return "Backspace"
        case HIDKey.tab: return "Tab"
        case HIDKey.space: return "Space"
        case 58...69: return "F\(code - 57)"
        case HIDKey.left: return "←"
        case HIDKey.right: return "→"
        case HIDKey.up: return "↑"
        case HIDKey.down: return "↓"
        default: return LatinKeyMap.latin(code: code, shift: false)?.uppercased() ?? "\(code)번"
        }
    }

    static func isModifierCode(_ code: Int) -> Bool { (224...231).contains(code) }
}

extension KeyboardProfile {
    /// 앞 판이 저장한 것도 읽는다(없어진 칸은 넘어간다).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shortcutModifier = try c.decodeIfPresent(ShortcutModifier.self, forKey: .shortcutModifier) ?? .either
        hangulToggleCodes = try c.decodeIfPresent([Int].self, forKey: .hangulToggleCodes) ?? []
        hanjaCode = try c.decodeIfPresent(Int.self, forKey: .hanjaCode)
    }
}

final class KeyboardProfileStore {
    static let shared = KeyboardProfileStore()
    private let key = "keyboard.profile"

    /// 저장해 둔 것. 기본값 그대로면 nil.
    private(set) var profile: KeyboardProfile?
    /// 설정 화면에서 저장하기 전에 눌러 보는 동안만 쓰는 것.
    var trial: KeyboardProfile?
    /// 지금 듣는 것.
    var current: KeyboardProfile { trial ?? profile ?? .standard }

    private init() {
        if let data = UserDefaults.standard.data(forKey: key), let p = try? JSONDecoder().decode(KeyboardProfile.self, from: data).cleaned {
            profile = p == .standard ? nil : p
        }
    }

    func save(_ p: KeyboardProfile) {
        let p = p.cleaned
        guard p != .standard else { return reset() }
        profile = p
        if let data = try? JSONEncoder().encode(p) { UserDefaults.standard.set(data, forKey: key) }
        DiagLog.info(.input, "keyboard profile saved", detail: p.summary)
    }

    func reset() {
        profile = nil
        UserDefaults.standard.removeObject(forKey: key)
        DiagLog.info(.input, "keyboard profile reset")
    }

    /// 단축키 수식키가 눌렸는가. 정하지 않았으면 ⌘·Ctrl 둘 다 받는다.
    func isShortcut(_ modifiers: UIKeyModifierFlags) -> Bool {
        switch current.shortcutModifier {
        case .command: return modifiers.contains(.command)
        case .control: return modifiers.contains(.control)
        case .either: return modifiers.contains(.command) || modifiers.contains(.control)
        }
    }

    /// ⌘·Ctrl 이 눌렸지만 단축키로 정한 것이 아니다. 같이 누른 글자 키를 글로 넣으면 안 된다.
    func isStray(_ modifiers: UIKeyModifierFlags) -> Bool {
        (modifiers.contains(.command) || modifiers.contains(.control)) && !isShortcut(modifiers)
    }

    /// 맥 배열(⌘)로 정해 두었는가. ⌘←/→ 는 줄 끝, Ctrl+←/→ 는 낱말이다.
    var macLike: Bool { current.shortcutModifier == .command }

    /// 한/영 전환 키(수식키가 아닌 것). 수식키는 AppKeyboard 가 "홀로 뗌"을 LANG1 으로 바꿔 준다.
    func isHangulToggle(_ code: Int) -> Bool {
        code == HIDKey.lang1 || current.toggles.contains(code) && !KeyboardProfile.isModifierCode(code)
    }

    /// 한자 키(수식키가 아닌 것). 수식키는 AppKeyboard 가 "홀로 뗌"을 hanjaPressed 로 바꿔 준다.
    func isHanja(_ code: Int) -> Bool {
        code == HIDKey.hanjaPressed || code == current.hanja && !KeyboardProfile.isModifierCode(code)
    }

    /// 홀로 눌렀다 떼면 다른 키로 볼 수식키 — 그 키 번호. 아니면 nil.
    func lonely(_ code: Int) -> Int? {
        guard KeyboardProfile.isModifierCode(code) else { return nil }
        if current.toggles.contains(code) { return HIDKey.lang1 }
        return PopStyle.hasHanja && code == current.hanja ? HIDKey.hanjaPressed : nil
    }
}
