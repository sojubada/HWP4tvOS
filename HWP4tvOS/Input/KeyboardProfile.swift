import GameController
import UIKit

/// 이 키보드가 어떤 키를 어떻게 보내는가 — 처음 한 번 눌러 보게 해서 기억한다(Rob 2026-12-11).
///
/// 키보드마다 다르다.
///  - 단축키 수식키: 윈도우 배열은 Ctrl+C, 맥 배열은 ⌘C.
///  - 한/영 키: LANG1(144)로 오는 키보드, 오른쪽 Alt(230)로 오는 키보드, Caps Lock 을 쓰는 사람.
///  - 오른쪽 Ctrl: 진짜 Ctrl(228)인 키보드와 한자 키(LANG2 145)로 바뀐 키보드.
/// 그래서 "왼쪽 Ctrl+A · 오른쪽 Ctrl+A · 복사 단축키 · 한/영 · 한자"를 눌러 보게 하고 그 HID 번호를 쓴다.
struct KeyboardProfile: Codable, Equatable {
    enum ShortcutModifier: String, Codable { case command, control, either }

    var shortcutModifier: ShortcutModifier
    /// 한/영 전환으로 볼 키. 수식키 번호(224~231)면 "홀로 눌렀다 뗐을 때"만 전환한다.
    var hangulToggleCodes: [Int]
    var hanjaCode: Int?
    /// 왼쪽·오른쪽 Ctrl 이 실제로 보내는 번호(없으면 nil). 진단·설명용.
    var leftControlCode: Int?
    var rightControlCode: Int?
    var vendor: String
    var createdAt: Date

    var summary: String {
        let toggle = hangulToggleCodes.map(KeyboardProfile.name(of:)).joined(separator: "·")
        let shortcut: String
        switch shortcutModifier {
        case .command: shortcut = "⌘"
        case .control: shortcut = "Ctrl"
        case .either: shortcut = "⌘·Ctrl"
        }
        return "단축키 \(shortcut) · 한/영 \(toggle)"
            + " · 한자 \(hanjaCode.map(KeyboardProfile.name(of:)) ?? "없음")"
            + " · 오른쪽 Ctrl \(rightControlCode.map(KeyboardProfile.name(of:)) ?? "없음")"
    }

    static func name(of code: Int) -> String {
        switch code {
        case 224: return "왼Ctrl"
        case 225: return "왼Shift"
        case 226: return "왼Alt"
        case 227: return "왼⌘"
        case 228: return "오른Ctrl"
        case 229: return "오른Shift"
        case 230: return "오른Alt"
        case 231: return "오른⌘"
        case 57: return "CapsLock"
        case 144: return "한/영(LANG1)"
        case 145: return "한자(LANG2)"
        default: return "키\(code)"
        }
    }

    static func isModifierCode(_ code: Int) -> Bool { (224...231).contains(code) }
}

final class KeyboardProfileStore {
    static let shared = KeyboardProfileStore()
    private let key = "keyboard.profile"

    private(set) var profile: KeyboardProfile?

    private init() {
        if let data = UserDefaults.standard.data(forKey: key) {
            profile = try? JSONDecoder().decode(KeyboardProfile.self, from: data)
        }
    }

    func save(_ profile: KeyboardProfile) {
        self.profile = profile
        if let data = try? JSONEncoder().encode(profile) {
            UserDefaults.standard.set(data, forKey: key)
        }
        DiagLog.info(.input, "keyboard profile saved", detail: profile.summary)
    }

    func reset() {
        profile = nil
        UserDefaults.standard.removeObject(forKey: key)
        DiagLog.info(.input, "keyboard profile reset")
    }

    /// 단축키 수식키가 눌렸는가. 설정 전에는 ⌘·Ctrl 둘 다 받는다.
    func isShortcut(_ modifiers: UIKeyModifierFlags) -> Bool {
        switch profile?.shortcutModifier {
        case .command?: return modifiers.contains(.command)
        case .control?: return modifiers.contains(.control)
        case .either?, nil: return modifiers.contains(.command) || modifiers.contains(.control)
        }
    }

    /// 한/영 전환 키(수식키가 아닌 것). 수식키는 AppKeyboard 가 "홀로 뗌"을 LANG1 으로 바꿔 준다.
    var hangulToggleCodes: [Int] {
        profile?.hangulToggleCodes ?? [HIDKey.lang1, HIDKey.capsLock, HIDKey.rightAlt]
    }

    func isHangulToggle(_ code: Int) -> Bool {
        code == HIDKey.lang1 || hangulToggleCodes.contains(code) && !KeyboardProfile.isModifierCode(code)
    }

    /// 홀로 눌렀다 떼면 한/영으로 볼 수식키.
    func isLonelyToggleModifier(_ code: Int) -> Bool {
        KeyboardProfile.isModifierCode(code) && hangulToggleCodes.contains(code)
    }
}

/// 키보드 설정 — 단계마다 한 가지를 눌러 보게 한다. Esc = 이 단계 건너뛰기.
final class KeyboardSetupViewController: UIViewController, KeyCommandTarget {

    private enum Step: Int, CaseIterable {
        case leftControl, rightControl, shortcut, hangul, hanja, done

        var prompt: String {
            switch self {
            case .leftControl:  return "① 왼쪽 Ctrl 을 누른 채 A 를 누르십시오"
            case .rightControl: return "② 오른쪽 Ctrl 을 누른 채 A 를 누르십시오\n(오른쪽 Ctrl 이 없거나 한자 키이면 그 키를 누르거나 Esc)"
            case .shortcut:     return "③ 평소 '복사' 할 때 누르는 단축키를 누르십시오\n(윈도우 배열 Ctrl+C · 맥 배열 ⌘+C)"
            case .hangul:       return "④ 한/영 키를 누르십시오\n(Caps Lock 으로 바꿔 쓰시면 Caps Lock)"
            case .hanja:        return "⑤ 한자 키를 누르십시오 (없으면 Esc)"
            case .done:         return "다 됐습니다. Return = 저장 · Esc = 다시 · 리모컨 Menu = 저장 않고 나가기"
            }
        }
    }

    var onFinish: (() -> Void)?

    private var step: Step = .leftControl
    private var lastModifier: Int?
    /// 건너뛴 단계는 "둘 다 받음"(either)으로 남는다 — 안내문과 같게(Gemini 보통).
    private static func blankDraft() -> KeyboardProfile {
        KeyboardProfile(shortcutModifier: .either, hangulToggleCodes: [],
                        hanjaCode: nil, leftControlCode: nil, rightControlCode: nil,
                        vendor: GCKeyboard.coalesced?.vendorName ?? "-", createdAt: Date())
    }
    private var draft = KeyboardSetupViewController.blankDraft()
    private let promptLabel = UILabel()
    private let logLabel = UILabel()
    private var lines: [String] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "키보드 설정"
        view.backgroundColor = UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1)
        for label in [promptLabel, logLabel] {
            label.numberOfLines = 0
            label.textColor = .white
            label.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(label)
        }
        promptLabel.font = .systemFont(ofSize: 44, weight: .bold)
        logLabel.font = .monospacedSystemFont(ofSize: 28, weight: .regular)
        logLabel.textColor = UIColor(white: 0.75, alpha: 1)
        NSLayoutConstraint.activate([
            promptLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 80),
            promptLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 120),
            promptLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -120),
            logLabel.topAnchor.constraint(equalTo: promptLabel.bottomAnchor, constant: 60),
            logLabel.leadingAnchor.constraint(equalTo: promptLabel.leadingAnchor),
            logLabel.trailingAnchor.constraint(equalTo: promptLabel.trailingAnchor),
        ])
        render()
        DiagLog.info(.ui, "screen enter", detail: "screen=keyboardSetup")
    }

    private func render() {
        promptLabel.text = step.prompt
        logLabel.text = lines.joined(separator: "\n")
            + (step == .done ? "\n\n" + draftSummary() : "")
    }

    private func draftSummary() -> String {
        var p = draft
        if p.hangulToggleCodes.isEmpty { p.hangulToggleCodes = [HIDKey.lang1, HIDKey.capsLock, HIDKey.rightAlt] }
        return p.summary
    }

    private func note(_ text: String) {
        lines.append(text)
        DiagLog.info(.input, "keyboard setup", detail: "step=\(step.rawValue) \(text)")
    }

    private func advance() {
        step = Step(rawValue: step.rawValue + 1) ?? .done
        lastModifier = nil
        render()
    }

    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        // 수식키 누름 — 어느 쪽 키였는지 기억만 한다(④·⑤에서는 그 키 자체가 답일 수 있다).
        if KeyboardProfile.isModifierCode(code), step != .hangul, step != .hanja {
            lastModifier = code
            return true
        }
        switch step {
        case .leftControl:
            if code == HIDKey.escape { note("왼쪽 Ctrl: 건너뜀"); advance(); return true }
            if modifiers.contains(.control) {
                draft.leftControlCode = lastModifier
                note("왼쪽 Ctrl = \(lastModifier.map(KeyboardProfile.name(of:)) ?? "?") (+ 키\(code))")
                advance()
            }
        case .rightControl:
            if code == HIDKey.escape { note("오른쪽 Ctrl: 없음"); advance(); return true }
            if modifiers.contains(.control), let m = lastModifier {
                draft.rightControlCode = m
                // 좌우가 같은 번호를 보내는 키보드도 있다 — 멈추지 않고 그대로 적는다(Gemini 보통).
                note(m == draft.leftControlCode ? "오른쪽 Ctrl = 왼쪽과 같은 번호(\(KeyboardProfile.name(of: m)))"
                                                : "오른쪽 Ctrl = \(KeyboardProfile.name(of: m))")
                advance()
            } else if !modifiers.contains(.control) {
                // Ctrl 없이 다른 번호가 왔다 — 오른쪽 Ctrl 자리가 한자 등 다른 키다.
                draft.rightControlCode = nil
                if draft.hanjaCode == nil, code != HIDKey.a { draft.hanjaCode = code }
                note("오른쪽 Ctrl 자리 = \(KeyboardProfile.name(of: code)) (Ctrl 아님)")
                advance()
            }
        case .shortcut:
            if code == HIDKey.escape { note("단축키: 건너뜀(⌘·Ctrl 둘 다 받음)"); advance(); return true }
            if modifiers.contains(.command) {
                draft.shortcutModifier = .command; note("단축키 = ⌘"); advance()
            } else if modifiers.contains(.control) {
                draft.shortcutModifier = .control; note("단축키 = Ctrl"); advance()
            }
        case .hangul:
            if code == HIDKey.escape { note("한/영: 기본값(LANG1·CapsLock·오른Alt)"); advance(); return true }
            draft.hangulToggleCodes = Array(Set([code, HIDKey.lang1]))
            note("한/영 = \(KeyboardProfile.name(of: code))")
            advance()
        case .hanja:
            if code == HIDKey.escape { note("한자: 없음"); advance(); return true }
            draft.hanjaCode = code
            note("한자 = \(KeyboardProfile.name(of: code))")
            advance()
        case .done:
            if code == HIDKey.returnKey || code == HIDKey.keypadEnter {
                if draft.hangulToggleCodes.isEmpty {
                    draft.hangulToggleCodes = [HIDKey.lang1, HIDKey.capsLock, HIDKey.rightAlt]
                }
                draft.createdAt = Date()
                KeyboardProfileStore.shared.save(draft)
                finish()
            } else if code == HIDKey.escape {
                lines = []
                draft = KeyboardSetupViewController.blankDraft()     // 다시 할 때 앞 값을 남기지 않는다
                step = .leftControl
                lastModifier = nil
                render()
            }
        }
        return true          // 이 화면에서는 모든 키를 먹는다(포커스 이동 없음)
    }

    private func finish() {
        DiagLog.info(.ui, "screen leave", detail: "screen=keyboardSetup saved=1")
        if let nav = navigationController, nav.viewControllers.first !== self {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
        onFinish?()
    }
}
