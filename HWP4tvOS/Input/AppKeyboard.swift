import GameController
import UIKit

/// 화면이 키를 직접 받고 싶을 때 따르는 약속. 처리했으면 true(기본 탐색으로 넘기지 않는다).
/// 키는 **누름(down)만** 온다. code 는 HID 사용 번호(GCKeyCode·UIKeyboardHIDUsage 와 같은 값).
protocol KeyCommandTarget: AnyObject {
    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool
}

/// 리모컨 누름을 포커스 엔진보다 **먼저** 받고 싶은 화면.
/// UIKit 은 누름을 포커스된 뷰부터 돌린다 — 포커스된 단추가 선택 누름을 먼저 먹으므로,
/// 컨트롤러의 pressesBegan 에서는 막을 수 없다(Gemini 검증 Q6, 원문 확인).
protocol RemotePressTarget: AnyObject {
    /// 지금 이 리모컨 누름을 가로채는가(문서 보기의 문서 모드, 리본에서는 메뉴·재생만).
    func interceptsRemotePress(_ type: UIPress.PressType) -> Bool
    /// 가로챈 누름의 began. ended·cancelled 는 AppApplication 이 짝을 맞춰 삼킨다.
    func remotePressBegan(_ type: UIPress.PressType)
}

/// HID 키 번호. 글자 대신 키 자리로 판정한다(한글 입력 상태에서도 같게).
enum HIDKey {
    static let returnKey = 40, escape = 41, backspace = 42, tab = 43, space = 44
    static let home = 74, pageUp = 75, deleteForward = 76, end = 77, pageDown = 78
    static let right = 79, left = 80, down = 81, up = 82
    static let keypadEnter = 88
    static let capsLock = 57, lang1 = 144, lang2 = 145, rightAlt = 230, leftAlt = 226
    /// 한자 키로 정한 수식키를 홀로 눌렀다 뗐을 때 앱이 만들어 넘기는 번호(키보드에는 없는 번호).
    static let hanjaPressed = 0xF145
    static let s = 22, f = 9, g = 10, h = 11
    static let f1 = 58, f2 = 59, f3 = 60, f4 = 61, f5 = 62, f6 = 63, f7 = 64, f8 = 65, f9 = 66, f10 = 67, f11 = 68, insert = 73
    static let a = 4, d = 7, w = 26, zero = 39, nine = 38, eight = 37, minus = 45, equal = 46
}

/// 앱 전체 키보드.
///
/// 애플TV 는 블루투스 키보드의 방향키·Return 으로 포커스를 옮기거나 누르지 않는다(2026-12-10 실기기:
/// "키보드가 전혀 작동하지 않는다"). 그래서 모든 키를 KeyRouter 한 곳에서 받아
///  1) 맨 위 화면이 KeyCommandTarget 이면 먼저 주고,
///  2) 안 받으면 기본 탐색 — 방향키 = 포커스 이동, Return·Enter·Space = 실행, Esc = 취소·뒤로, Tab = 다음.
enum AppKeyboard {

    /// 홀로 눌러 둔 수식키. 한국어 배열 키보드의 한/영·한자 키가 오른쪽 Alt·Ctrl 로 오는 경우가 많다.
    private static var lonelyAlt: Int?
    /// 키보드 맞추기가 이 키를 받아 갔다 — 뗄 때 한/영으로 넘기지 않는다.
    static func forgetLonely() { lonelyAlt = nil }
    /// 누르고 있으면 되풀이하는 키(지우기·방향·Delete). 블루투스 키보드는 스스로 되풀이를 보내지 않는다.
    private static let repeatable: Set<Int> = [HIDKey.backspace, HIDKey.deleteForward,
                                               HIDKey.left, HIDKey.right, HIDKey.up, HIDKey.down]
    private static var repeatTimer: Timer?
    private static var repeatCode: Int?
    /// 지금 눌려 있는 수식키 — 되풀이가 Shift 를 떼고 누르는 것을 따라가게 한다(Gemini Q8).
    private static var heldModifiers: Set<Int> = []

    private static func flags(for code: Int) -> UIKeyModifierFlags {
        switch code {
        case 224, 228: return .control
        case 225, 229: return .shift
        case 226, 230: return .alternate
        case 227, 231: return .command
        default: return []
        }
    }

    static var currentModifiers: UIKeyModifierFlags {
        heldModifiers.reduce(into: UIKeyModifierFlags()) { $0.formUnion(flags(for: $1)) }
    }

    static func install() {
        // 키 뗌이 오지 않을 수 있는 때 — 되풀이를 멈춘다(키보드 끊김·앱이 뒤로 감).
        for name in [UIApplication.willResignActiveNotification, NSNotification.Name.GCKeyboardDidDisconnect] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                stopRepeat()
                heldModifiers = []
                lonelyAlt = nil
            }
        }
        KeyRouter.shared.sink = { _, code, mods, down in
            if KeyboardProfile.isModifierCode(code) {
                if down { heldModifiers.insert(code) } else { heldModifiers.remove(code) }
            }
            // 글 입력 칸(시스템 키보드 화면)이 열려 있으면 시스템에 맡긴다 — NAS 주소·비밀번호 입력.
            if UIResponder.isTextInputActive { stopRepeat(); return false }
            guard down else {
                if code == repeatCode { stopRepeat() }
                if lonelyAlt == code {
                    lonelyAlt = nil
                    // 키보드 맞추기가 키를 기다리는 동안은 그 키 자체를 받아야 하므로 바꿔 넘기지 않는다.
                    if (FocusDriver.shared.topController as? KeyboardSetupViewController)?.isCapturing != true,
                       let to = KeyboardProfileStore.shared.lonely(code) {
                        route(code: to, modifiers: [])            // 한/영 전환이나 한자로 넘긴다
                    }
                }
                return true                                       // 뗌은 삼킨다(처리는 누름에서)
            }
            // 한/영·한자로 쓰는 수식키(키보드 설정에서 기억, 기본 오른쪽 Alt)를 홀로 눌렀는지 본다.
            // 다른 수식키가 같이 눌려 있으면 홀로가 아니다.
            let others = currentModifiers.subtracting(flags(for: code))
            lonelyAlt = KeyboardProfileStore.shared.lonely(code) != nil && others.isEmpty ? code : nil
            // 수식키 누름은 되풀이를 끊지 않는다(방향 되풀이 중 Shift 를 눌러 선택으로 이어 간다).
            if !KeyboardProfile.isModifierCode(code) { stopRepeat() }
            let handled = route(code: code, modifiers: mods)
            if handled, repeatable.contains(code) { startRepeat(code: code, modifiers: mods) }
            return handled
        }
        DiagLog.info(.input, "app keyboard", detail: "installed=1")
    }

    private static func startRepeat(code: Int, modifiers: UIKeyModifierFlags) {
        stopRepeat()
        repeatCode = code
        repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.42, repeats: false) { _ in
            guard repeatCode == code else { return }
            repeatTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in
                guard repeatCode == code, !UIResponder.isTextInputActive else {
                    t.invalidate(); stopRepeat(); return
                }
                // 지금 눌린 수식키로 보낸다(Shift 를 떼면 선택 늘리기도 멈춘다).
                route(code: code, modifiers: currentModifiers)
            }
        }
    }

    private static func stopRepeat() {
        repeatTimer?.invalidate()
        repeatTimer = nil
        repeatCode = nil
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
/// 모두 KeyRouter 로 보내고 UIKit 에는 넘기지 않는다. 리모컨 누름(press.key == nil)은
/// 포인터가 보일 때(RemotePointer)와 문서 화면이 받겠다고 할 때(RemotePressTarget)만 가로챈다.
final class AppApplication: UIApplication {
    /// began 을 가로챈 리모컨 누름. ended·cancelled 도 같이 삼켜야 포커스된 단추가 뗌으로 눌리지 않는다.
    private var interceptedRemote: Set<ObjectIdentifier> = []

    override func sendEvent(_ event: UIEvent) {
        guard let pressesEvent = event as? UIPressesEvent else {
            if event.type == .touches, RemotePointer.shared.handleTouches(event) { return }
            super.sendEvent(event)
            return
        }
        let presses = pressesEvent.allPresses
        if RemotePointer.shared.handlePresses(presses) { return }
        if interceptRemote(presses) { return }
        let keyPresses = presses.filter { $0.key != nil }
        // 글 입력 칸이 열려 있으면 키보드 누름은 시스템 키보드 화면의 몫이다.
        guard !keyPresses.isEmpty, !UIResponder.isTextInputActive else {
            super.sendEvent(event)
            return
        }
        for p in keyPresses {
            switch p.phase {
            case .began: _ = KeyRouter.shared.handleUIPress(p, phase: .began)
            // 취소도 뗌으로 본다 — 뗌을 놓치면 되풀이가 멈추지 않는다.
            case .ended, .cancelled: _ = KeyRouter.shared.handleUIPress(p, phase: .ended)
            default: break
            }
        }
        // 리모컨 누름이 같이 실려 왔으면(드물다) 그것을 위해서만 UIKit 으로 넘긴다.
        if keyPresses.count < presses.count { super.sendEvent(event) }
    }

    /// 사건의 누름이 모두 리모컨 누름이고 가로챌 대상이면 처리하고 true.
    private func interceptRemote(_ presses: Set<UIPress>) -> Bool {
        guard !presses.isEmpty, presses.allSatisfy({ $0.key == nil }) else { return false }
        // 앞서 began 을 가로챈 누름의 뒤 단계 — 모드가 바뀌었어도 끝까지 삼킨다.
        // 한 사건에 새 누름과 섞여 와도 누름마다 가른다(Gemini 낮음 지적).
        let mine = presses.filter { interceptedRemote.contains(ObjectIdentifier($0)) }
        for p in mine where p.phase == .ended || p.phase == .cancelled {
            interceptedRemote.remove(ObjectIdentifier(p))
        }
        let others = presses.subtracting(mine)
        if others.isEmpty { return true }
        guard others.allSatisfy({ $0.phase == .began }),
              !FocusDriver.shared.isTransitioning,
              let target = FocusDriver.shared.topController as? RemotePressTarget,
              others.allSatisfy({ target.interceptsRemotePress($0.type) }) else { return false }
        for p in others {
            interceptedRemote.insert(ObjectIdentifier(p))
            target.remotePressBegan(p.type)
        }
        return true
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
    /// 첫 응답자가 글 입력이 아니어도, 맨 위 화면이 시스템 입력 화면(전체 화면 키보드)이면 그렇다고 본다 —
    /// 키보드 안의 완료·취소로 포커스가 옮겨 간 동안 키를 삼키지 않기 위해서다(Gemini 검증 Q3, 추측 지적을 싸게 막음).
    static var isTextInputActive: Bool {
        if currentFirst is UITextInput { return true }
        guard let top = FocusDriver.shared.topController else { return false }
        // 우리 앱의 화면(KeyboardSetupViewController 등 이름에 Keyboard 가 든 것)은 제외한다 —
        // 이름만 보면 키보드 설정 화면이 키를 하나도 못 받는다(Gemini 치명, 원문 확인).
        guard Bundle(for: type(of: top)) != Bundle.main else { return false }
        let name = NSStringFromClass(type(of: top))
        return name.contains("SystemInput") || name.contains("Keyboard")
    }

    @objc private func hwp_captureFirstResponder() { UIResponder.found = self }
}
