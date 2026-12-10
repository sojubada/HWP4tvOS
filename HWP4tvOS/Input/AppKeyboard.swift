import UIKit

/// 화면이 키를 직접 받고 싶을 때 따르는 약속. 처리했으면 true(기본 탐색으로 넘기지 않는다).
/// 키는 **누름(down)만** 온다. code 는 HID 사용 번호(GCKeyCode·UIKeyboardHIDUsage 와 같은 값).
protocol KeyCommandTarget: AnyObject {
    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool
}

/// HID 키 번호. 글자 대신 키 자리로 판정한다(한글 입력 상태에서도 같게).
enum HIDKey {
    static let returnKey = 40, escape = 41, backspace = 42, tab = 43, space = 44
    static let home = 74, pageUp = 75, deleteForward = 76, end = 77, pageDown = 78
    static let right = 79, left = 80, down = 81, up = 82
    static let keypadEnter = 88
    static let a = 4, d = 7, w = 26, zero = 39, nine = 38, minus = 45, equal = 46
}

/// 앱 전체 키보드.
///
/// 애플TV 는 블루투스 키보드의 방향키·Return 으로 포커스를 옮기거나 누르지 않는다(2026-12-10 실기기:
/// "키보드가 전혀 작동하지 않는다"). 그래서 모든 키를 KeyRouter 한 곳에서 받아
///  1) 맨 위 화면이 KeyCommandTarget 이면 먼저 주고,
///  2) 안 받으면 기본 탐색 — 방향키 = 포커스 이동, Return·Enter·Space = 실행, Esc = 취소·뒤로, Tab = 다음.
enum AppKeyboard {

    static func install() {
        KeyRouter.shared.sink = { _, code, mods, down in
            // 글 입력 칸(시스템 키보드 화면)이 열려 있으면 시스템에 맡긴다 — NAS 주소·비밀번호 입력.
            if UIResponder.isTextInputActive { return false }
            guard down else { return true }        // 뗌은 삼킨다(처리는 누름에서)
            return route(code: code, modifiers: mods)
        }
        DiagLog.info(.input, "app keyboard", detail: "installed=1")
    }

    @discardableResult
    static func route(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        let driver = FocusDriver.shared
        if driver.isTransitioning { return true }
        if let target = driver.topController as? KeyCommandTarget,
           target.handleKey(code: code, modifiers: modifiers) {
            return true
        }
        switch code {
        case HIDKey.up:    driver.moveFocus(.up)
        case HIDKey.down:  driver.moveFocus(.down)
        case HIDKey.left:  driver.moveFocus(.left)
        case HIDKey.right: driver.moveFocus(.right)
        case HIDKey.tab:   driver.moveFocusSequential(forward: !modifiers.contains(.shift))
        case HIDKey.returnKey, HIDKey.keypadEnter, HIDKey.space:
            driver.activateFocused()
        case HIDKey.escape:
            driver.cancelOrBack()
        default:
            return false
        }
        return true
    }
}

/// UIKit 으로 가는 키보드 누름을 **맨 앞에서** 거른다.
///
/// GCKeyboard 경로가 켜져 있어도 같은 키가 UIPress 로 한 번 더 온다. 그대로 두면
/// 글자가 두 번 들어가고, Return 이 select 누름으로도 와서 포커스된 단추가 한 번 더 눌린다
/// (TV-safari hardware-keyboard-input.md 4.1절에서 확인된 문제). 그래서 키보드 누름(press.key != nil)은
/// 모두 KeyRouter 로 보내고 UIKit 에는 넘기지 않는다. 리모컨 누름(press.key == nil)은 손대지 않는다.
final class AppApplication: UIApplication {
    override func sendEvent(_ event: UIEvent) {
        guard let pressesEvent = event as? UIPressesEvent else {
            super.sendEvent(event)
            return
        }
        let presses = pressesEvent.allPresses
        let keyPresses = presses.filter { $0.key != nil }
        // 글 입력 칸이 열려 있으면 키보드 누름은 시스템 키보드 화면의 몫이다.
        guard !keyPresses.isEmpty, !UIResponder.isTextInputActive else {
            super.sendEvent(event)
            return
        }
        for p in keyPresses {
            switch p.phase {
            case .began: _ = KeyRouter.shared.handleUIPress(p, phase: .began)
            case .ended: _ = KeyRouter.shared.handleUIPress(p, phase: .ended)
            default: break
            }
        }
        // 리모컨 누름이 같이 실려 왔으면(드물다) 그것을 위해서만 UIKit 으로 넘긴다.
        if keyPresses.count < presses.count { super.sendEvent(event) }
    }
}

extension UIResponder {
    private static weak var found: UIResponder?

    /// 지금 첫 응답자(글 입력 칸 등). 공개 API 가 없어 nil 대상 액션으로 찾는다.
    static var currentFirst: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(hwp_captureFirstResponder), to: nil, from: nil, for: nil)
        return found
    }

    /// 글 입력 칸이 입력을 받는 중인가.
    static var isTextInputActive: Bool { currentFirst is UITextInput }

    @objc private func hwp_captureFirstResponder() { UIResponder.found = self }
}
