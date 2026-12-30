import GameController
import UIKit

/// 키보드 맞추기 — 지금 값을 한 화면에 보이고, 바꿀 것만 골라 키를 누른다.
/// (docx4tvOS·xlsx4tvOS·pptx4tvOS·HWP4tvOS 가 같은 파일을 쓴다)
///
///  - 저장을 눌러야 바뀐다. Esc·취소·리모컨 메뉴는 늘 앞 값을 지키고 나간다.
///  - 저장하기 전의 값으로 바로 눌러 볼 수 있다(store.trial — 앱의 진짜 키 길을 그대로 지난다).
///  - 한/영·한자 자리에 글자 키처럼 쓰면 안 되는 키는 까닭을 말하고 받지 않는다.
final class KeyboardSetupViewController: UIViewController, KeyCommandTarget {
    private enum Item { case shortcut, hangul, hanja }

    var onFinish: (() -> Void)?
    /// 키 하나를 기다리는 중이면 true. 이때는 AppKeyboard 가 키를 바꾸지 않고 그대로 준다.
    var isCapturing: Bool { waiting != nil }

    private let store = KeyboardProfileStore.shared
    private var draft = KeyboardProfileStore.shared.profile ?? .standard
    private var saved: KeyboardProfile { store.profile ?? .standard }
    private var waiting: Item?
    private var hangul = true
    private let state = UILabel(), box = UIView(), boxTitle = UILabel(), boxText = UILabel()
    private var rows: [(item: Item, row: SetupRow)] = [], buttons: [SetupRow] = []
    private var observers: [NSObjectProtocol] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = PopStyle.shell
        func label(_ l: UILabel, _ t: String, _ size: CGFloat, _ w: UIFont.Weight, _ c: UIColor) -> UILabel {
            l.text = t; l.font = PopStyle.font(size, w); l.textColor = c; l.numberOfLines = 0; return l
        }
        let title = label(UILabel(), "키보드 맞추기", 48, .heavy, PopStyle.text)
        _ = label(state, "", 24, .medium, PopStyle.dim)

        rows = [(.shortcut, SetupRow("ic.tl.keyboard", "단축키") { [weak self] in self?.pickShortcut() }),
                (.hangul, SetupRow("ic.tl.keyboard", "한/영 키") { [weak self] in self?.pickKey(.hangul) })]
        if PopStyle.hasHanja { rows.append((.hanja, SetupRow("ic.ed.hanja", "한자 키") { [weak self] in self?.pickKey(.hanja) })) }
        buttons = [SetupRow("ic.fl.save", "저장") { [weak self] in self?.save() },
                   SetupRow("ic.fl.close", "취소") { [weak self] in self?.leave(saved: false) },
                   SetupRow("ic.ed.undo", "모두 기본값으로") { [weak self] in self?.askReset() }]

        box.backgroundColor = PopStyle.text.withAlphaComponent(0.06)
        box.layer.cornerRadius = PopStyle.radius
        box.layer.borderWidth = 3
        _ = label(boxTitle, "", 24, .bold, PopStyle.accent)
        _ = label(boxText, "", 34, .bold, PopStyle.text)
        let inner = UIStackView(arrangedSubviews: [boxTitle, boxText])
        inner.axis = .vertical; inner.spacing = 12
        inner.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(inner)

        let line = UIStackView(arrangedSubviews: buttons)
        line.spacing = 20; line.distribution = .fillEqually
        let all = UIStackView(arrangedSubviews: [title, state] + rows.map { $0.row } + [box, line])
        all.axis = .vertical; all.spacing = 16
        all.setCustomSpacing(30, after: state)
        if let last = rows.last?.row { all.setCustomSpacing(30, after: last) }
        all.setCustomSpacing(30, after: box)
        all.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(all)
        NSLayoutConstraint.activate([
            all.centerXAnchor.constraint(equalTo: view.centerXAnchor), all.widthAnchor.constraint(equalToConstant: 1280),
            all.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            box.heightAnchor.constraint(equalToConstant: 210),
            inner.topAnchor.constraint(equalTo: box.topAnchor, constant: 24), inner.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 30),
            inner.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -30), inner.bottomAnchor.constraint(lessThanOrEqualTo: box.bottomAnchor, constant: -20),
        ])
        for n in [NSNotification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            observers.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.async { self?.refresh() }
            })
        }
        refresh()
        DiagLog.info(.ui, "screen enter", detail: "screen=keyboardSetup")
    }
    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    override func viewWillAppear(_ animated: Bool) { super.viewWillAppear(animated); store.trial = draft }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); store.trial = nil; waiting = nil }
    override var preferredFocusEnvironments: [UIFocusEnvironment] { rows.first.map { [$0.row] } ?? [] }

    // MARK: 보이기

    private func refresh() {
        for (item, row) in rows {
            let same: Bool
            switch item {
            case .shortcut: row.detail = draft.shortcutText; same = draft.shortcutModifier == .either
            case .hangul: row.detail = draft.hangulText; same = draft.hangulToggleCodes.isEmpty
            case .hanja: row.detail = draft.hanjaText; same = draft.hanjaCode == nil
            }
            if same { row.detail += "  (기본값)" }
        }
        let first = KeyRouter.shared.gcAvailable ? "" : "키보드가 연결되어 있지 않습니다. "
        state.text = first + (draft == saved ? "바꿀 것을 골라 누르십시오. 기본값 그대로 쓰셔도 됩니다." : "바뀐 것이 있습니다. 아래에서 눌러 보고 저장하십시오.")
        if !isCapturing { show("시험 칸", "한/영 키나 단축키(복사 등)를 눌러 보십시오") }
    }
    private func show(_ title: String, _ text: String, alert: Bool = false) {
        boxTitle.text = title; boxText.text = text
        boxText.textColor = alert ? UIColor(red: 1, green: 0.72, blue: 0.4, alpha: 1) : PopStyle.text
        box.layer.borderColor = (isCapturing ? PopStyle.accent : PopStyle.text.withAlphaComponent(0.18)).cgColor
    }
    private func change(_ edit: (inout KeyboardProfile) -> Void, _ text: String) {
        edit(&draft); draft = draft.cleaned
        store.trial = draft
        waiting = nil
        refresh()
        show("시험 칸", text)
        DiagLog.info(.input, "keyboard setup", detail: "draft=\(draft.summary)")
    }

    // MARK: 고르기

    private func pickShortcut() {
        let now = draft.shortcutModifier
        func set(_ m: KeyboardProfile.ShortcutModifier) { change({ $0.shortcutModifier = m }, "단축키 = \(KeyboardProfile(shortcutModifier: m).shortcutText). 눌러 보십시오") }
        popMenu("단축키", nil, [
            MenuItem("키를 눌러 정하기") { self.wait(.shortcut) }, .line,
            MenuItem("Ctrl (윈도우 배열)", on: now == .control) { set(.control) },
            MenuItem("⌘ (맥 배열)", on: now == .command) { set(.command) },
            MenuItem("둘 다 (기본값)", on: now == .either) { set(.either) },
        ])
    }
    private func pickKey(_ item: Item) {
        let han = item == .hangul, name = han ? "한/영 키" : "한자 키"
        let standard = han ? KeyboardProfile.standard.hangulText : KeyboardProfile.standard.hanjaText
        popMenu(name, nil, [
            MenuItem("키를 눌러 정하기") { self.wait(item) },
            MenuItem("기본값으로", hint: standard, enabled: han ? !draft.hangulToggleCodes.isEmpty : draft.hanjaCode != nil) {
                self.change({ if han { $0.hangulToggleCodes = [] } else { $0.hanjaCode = nil } }, "\(name) = 기본값. 눌러 보십시오")
            },
        ])
    }

    // MARK: 키 받기

    private func wait(_ item: Item) { waiting = item; prompt() }
    private func prompt(_ why: String? = nil) {
        let ask: String
        switch waiting {
        case .shortcut?: ask = "평소 '복사' 할 때 누르는 단축키를 누르십시오"
        case .hangul?: ask = "한/영 키를 누르십시오"
        case .hanja?: ask = "한자 키를 누르십시오"
        case nil: return
        }
        show("\(ask)  (Esc = 그만두기)", why ?? "누르기를 기다리는 중…", alert: why != nil)
    }

    private func capture(_ item: Item, _ code: Int, _ m: UIKeyModifierFlags) {
        if code == HIDKey.escape { waiting = nil; refresh(); return }
        if item == .shortcut {
            if KeyboardProfile.isModifierCode(code) { return }          // 글자 키까지 눌러야 안다
            let c = m.contains(.control), g = m.contains(.command)
            guard c != g else { return prompt(c ? "Ctrl 과 ⌘ 가운데 하나만 눌러 주십시오." : "Ctrl 이나 ⌘ 를 누른 채 C 를 누르십시오.") }
            return change({ $0.shortcutModifier = c ? .control : .command }, "단축키 = \(c ? "Ctrl" : "⌘"). 다시 눌러 보십시오")
        }
        let n = KeyboardProfile.name(of: code)
        if let why = KeyboardProfile.refusal(code) { return prompt(why) }
        // 뗄 때 한/영으로 한 번 더 들리지 않게 한다.
        AppKeyboard.forgetLonely()
        if item == .hangul {
            if PopStyle.hasHanja, code == draft.hanjaCode { return prompt("\(n): 한자 키로 정해 둔 것입니다. 한자 키를 먼저 바꾸십시오.") }
            change({ $0.hangulToggleCodes = code == HIDKey.lang1 ? [code] : [HIDKey.lang1, code] }, "한/영 = \(n). 다시 눌러 보십시오")
        } else {
            if code == HIDKey.lang1 || draft.toggles.contains(code) { return prompt("\(n): 한/영으로 쓰고 있습니다. 한/영 키를 먼저 바꾸십시오.") }
            change({ $0.hanjaCode = code }, "한자 = \(n). 다시 눌러 보십시오")
        }
    }

    // MARK: 눌러 보기

    private func tryOut(_ code: Int, _ m: UIKeyModifierFlags) {
        if store.isHangulToggle(code) || (code == HIDKey.space && m == .shift) {
            hangul.toggle()
            return show("시험 칸", "한/영 전환 → \(hangul ? "가 한글" : "A 영문")")
        }
        if PopStyle.hasHanja, store.isHanja(code) { return show("시험 칸", "한자 키 → 한자 변환") }
        let n = KeyboardProfile.name(of: code)
        let mods = (m.contains(.control) ? "Ctrl+" : "") + (m.contains(.command) ? "⌘+" : "") + (m.contains(.alternate) ? "Alt+" : "") + (m.contains(.shift) ? "Shift+" : "")
        if store.isShortcut(m) {
            let known = m.contains(.alternate) || m.contains(.shift) ? nil : ["C": "복사", "V": "붙이기", "X": "오려 두기", "S": "저장", "Z": "되돌리기"][n]
            return show("시험 칸", "\(mods)\(n) → \(known.map { $0 + " " } ?? "")단축키입니다")
        }
        if store.isStray(m) { return show("시험 칸", "\(mods)\(n) → 단축키가 아닙니다. 지금 단축키는 \(draft.shortcutText) 입니다", alert: true) }
        show("시험 칸", "\(mods)\(n) → 보통 키입니다")
    }

    func handleKey(code: Int, modifiers m: UIKeyModifierFlags) -> Bool {
        if let item = waiting { capture(item, code, m); return true }
        if KeyboardProfile.isModifierCode(code) { return true }
        if m.intersection([.control, .command, .alternate, .shift]).isEmpty {
            switch code {
            case HIDKey.escape: leave(saved: false); return true
            case HIDKey.up, HIDKey.down, HIDKey.left, HIDKey.right: move(code); return true
            case HIDKey.returnKey, HIDKey.keypadEnter, HIDKey.space, HIDKey.tab: return false
            default: break
            }
        } else if code == HIDKey.tab { return false }
        tryOut(code, m)
        return true
    }
    /// 위아래는 줄을 차례로, 아래 단추 줄에서는 좌우로.
    private func move(_ code: Int) {
        let l = rows.map { $0.row }, all = l + buttons
        guard let i = all.firstIndex(where: { $0 === FocusDriver.shared.focusedView }) else { _ = FocusDriver.shared.requestFocus(on: l[0], in: self); return }
        var to = i
        switch code {
        case HIDKey.up: to = i < l.count ? i - 1 : l.count - 1
        case HIDKey.down: to = i < l.count ? i + 1 : i
        case HIDKey.left: to = i > l.count ? i - 1 : i
        default: to = i >= l.count ? i + 1 : i
        }
        if to != i, all.indices.contains(to) { _ = FocusDriver.shared.requestFocus(on: all[to], in: self) }
    }

    // MARK: 끝내기

    private func save() { store.save(draft); leave(saved: true) }
    private func askReset() {
        waiting = nil
        popMenu("모두 기본값으로 되돌릴까요?", "단축키와 한/영\(PopStyle.hasHanja ? "·한자" : "") 키를 처음 상태로 되돌리고 바로 저장합니다.", [
            MenuItem("되돌리기") { self.store.reset(); self.change({ $0 = .standard }, "모두 기본값으로 되돌려 저장했습니다") },
        ], cancel: "취소")
    }
    private func leave(saved: Bool) {
        store.trial = nil
        DiagLog.info(.ui, "screen leave", detail: "screen=keyboardSetup saved=\(saved ? 1 : 0)")
        if let nav = navigationController, nav.viewControllers.first !== self { nav.popViewController(animated: true) } else { dismiss(animated: true) }
        onFinish?()
    }
}

/// 이 화면의 한 줄. 포커스를 받으면 흰 판(첫 화면의 줄과 같은 옷).
private final class SetupRow: UIControl {
    private let name = UILabel(), side = UILabel(), icon = UIImageView()
    var detail: String { get { side.text ?? "" } set { side.text = newValue; accessibilityValue = newValue } }

    init(_ iconID: String, _ title: String, _ run: @escaping () -> Void) {
        super.init(frame: .zero)
        layer.cornerRadius = PopStyle.radius
        name.text = title; name.font = PopStyle.font(30, .bold)
        side.font = PopStyle.font(26, .medium); side.textAlignment = .right; side.lineBreakMode = .byTruncatingTail
        icon.image = SvgIconLoader.shared.image(for: iconID, pointSize: 40); icon.contentMode = .scaleAspectFit
        for v in [icon, name, side] as [UIView] { v.isUserInteractionEnabled = false; v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        side.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 78),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28), icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 38), icon.heightAnchor.constraint(equalToConstant: 38),
            name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 22), name.centerYAnchor.constraint(equalTo: centerYAnchor),
            side.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 20),
            side.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -26), side.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true; accessibilityLabel = title; accessibilityTraits = .button
        addAction(UIAction { _ in run() }, for: .primaryActionTriggered)
        restyle()
    }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }
    override var canBecomeFocused: Bool { isEnabled }
    override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: c, with: k)
        k.addCoordinatedAnimations { self.restyle() }
    }
    override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) {
        if p.contains(where: { $0.type == .select }) { sendActions(for: .primaryActionTriggered) } else { super.pressesEnded(p, with: e) }
    }
    private func restyle() {
        backgroundColor = isFocused ? .white : PopStyle.text.withAlphaComponent(0.07)
        name.textColor = isFocused ? PopStyle.ink : PopStyle.text
        side.textColor = isFocused ? PopStyle.ink.withAlphaComponent(0.7) : PopStyle.dim
        icon.tintColor = isFocused ? PopStyle.ink : PopStyle.accent
    }
}
