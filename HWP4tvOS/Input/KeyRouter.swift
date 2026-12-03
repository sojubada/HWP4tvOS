import UIKit
import GameController

/// 키 입력의 유일한 창구.
///
/// **두 경로를 동시에 켜면 글자가 두 번 들어간다.** activePath 하나만 sink 로 넘긴다.
/// probe 는 전수 기록용이라 두 경로 모두 받는다(1단계 탐침 화면이 쓴다).
final class KeyRouter {
    static let shared = KeyRouter()

    enum Path: String { case gcKeyboard, uiPress, none }
    enum Phase { case began, ended }

    private(set) var activePath: Path = .none
    private(set) var gcAvailable = false

    /// 탐침 화면이 꽂는 관찰자: (경로, keyCode, 수식키 표시, 눌림)
    var probe: ((Path, Int, String, Bool) -> Void)?
    /// 편집기가 꽂는 처리기. 1단계에서는 nil. 반환 true = 우리가 처리함.
    var sink: ((Path, Int, UIKeyModifierFlags, Bool) -> Bool)?

    private var observers: [NSObjectProtocol] = []
    private var gcSeen = 0
    private var uiSeen = 0
    private var keyboard: GCKeyboard?

    private init() {}

    // MARK: 시작

    func start() {
        let n = NotificationCenter.default
        observers.append(n.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let kb = note.object as? GCKeyboard else { return }
            self?.attach(kb)
        })
        observers.append(n.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            self?.keyboard = nil
            self?.gcAvailable = false
            self?.activePath = .uiPress
            DiagLog.warn(.input, "gc keyboard disconnect", detail: "fallback=uiPress gcSeen=\(self?.gcSeen ?? 0)")
        })

        if let kb = GCKeyboard.coalesced {
            attach(kb)
        } else {
            activePath = .uiPress
        }

        DiagLog.info(.input, "key router start",
                     detail: "path=\(activePath.rawValue) gcAvailable=\(gcAvailable ? 1 : 0) "
                           + "swGC=\(DiagConfig.shared.boolValue(.keyPathGC) ? 1 : 0)")
    }

    private func attach(_ kb: GCKeyboard) {
        gcAvailable = true
        keyboard = kb
        guard DiagConfig.shared.boolValue(.keyPathGC) else {
            activePath = .uiPress
            DiagLog.info(.input, "gc keyboard ignored by switch", detail: "path=uiPress")
            return
        }
        activePath = .gcKeyboard
        kb.keyboardInput?.keyChangedHandler = { [weak self] _, _, keyCode, pressed in
            self?.onGC(keyCode: keyCode, pressed: pressed)
        }
        DiagLog.info(.input, "gc keyboard attach",
                     detail: "vendor=\(kb.vendorName ?? "-") path=gcKeyboard")
    }

    /// 진단 화면에서 keyPathGC 스위치를 바꾼 뒤 부른다. 재시작 없이 경로를 바꾼다.
    func reapplySwitch() {
        if DiagConfig.shared.boolValue(.keyPathGC), let kb = keyboard ?? GCKeyboard.coalesced {
            attach(kb)
        } else {
            keyboard?.keyboardInput?.keyChangedHandler = nil
            activePath = .uiPress
            DiagLog.info(.input, "key path switched", detail: "path=uiPress")
        }
    }

    // MARK: 경로 1 — GCKeyboard

    private func onGC(keyCode: GCKeyCode, pressed: Bool) {
        gcSeen += 1
        let code = Int(keyCode.rawValue)
        let mods = currentGCModifiers()
        probe?(.gcKeyboard, code, mods.diagText, pressed)
        if activePath == .gcKeyboard { _ = sink?(.gcKeyboard, code, mods, pressed) }
        if gcSeen % 200 == 0 {
            DiagLog.info(.input, "key stats", detail: "path=gc gcSeen=\(gcSeen) uiSeen=\(uiSeen)")
        }
    }

    /// GCKeyboard 는 수식키를 별도 키로 준다. 눌린 상태를 읽어 UIKeyModifierFlags 로 합성한다.
    private func currentGCModifiers() -> UIKeyModifierFlags {
        guard let input = keyboard?.keyboardInput else { return [] }
        var f: UIKeyModifierFlags = []
        func down(_ c: GCKeyCode) -> Bool { input.button(forKeyCode: c)?.isPressed ?? false }
        if down(.leftShift)   || down(.rightShift)   { f.insert(.shift) }
        if down(.leftControl) || down(.rightControl) { f.insert(.control) }
        if down(.leftAlt)     || down(.rightAlt)     { f.insert(.alternate) }
        if down(.leftGUI)     || down(.rightGUI)     { f.insert(.command) }
        if down(.keyboardCapsLock)                   { f.insert(.alphaShift) }
        return f
    }

    // MARK: 경로 2 — UIPress

    /// 반환 true = 우리가 처리했으므로 UIKit 으로 넘기지 않는다.
    func handleUIPress(_ press: UIPress, phase: Phase) -> Bool {
        guard let key = press.key else { return false }
        uiSeen += 1
        let code = key.keyCode.rawValue
        probe?(.uiPress, code, key.modifierFlags.diagText, phase == .began)
        if uiSeen % 200 == 0 {
            DiagLog.info(.input, "key stats", detail: "path=ui gcSeen=\(gcSeen) uiSeen=\(uiSeen)")
        }
        guard activePath == .uiPress else { return false }   // 중복 입력 방지
        return sink?(.uiPress, code, key.modifierFlags, phase == .began) ?? false
    }

    var counters: (gc: Int, ui: Int) { (gcSeen, uiSeen) }
}

extension UIKeyModifierFlags {
    /// 로그·화면 표시용. 없으면 "-".
    var diagText: String {
        var s = ""
        if contains(.command)    { s += "⌘" }
        if contains(.shift)      { s += "⇧" }
        if contains(.alternate)  { s += "⌥" }
        if contains(.control)    { s += "⌃" }
        if contains(.alphaShift) { s += "⇪" }
        return s.isEmpty ? "-" : s
    }
}
