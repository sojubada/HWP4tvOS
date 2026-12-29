import UIKit

struct Command {
    let title: String
    var on = false
    var enabled = true
    var hint = ""
    /// 메뉴 막대에서 이 이름의 하위 메뉴(▸)로 묶는다.
    var sub = ""
    let run: () -> Void
    init(_ title: String, on: Bool = false, enabled: Bool = true, hint: String = "", _ run: @escaping () -> Void) { self.title = title; self.on = on; self.enabled = enabled; self.hint = hint; self.run = run }
    func under(_ n: String) -> Command { var c = self; c.sub = n; return c }
}
struct CommandGroup { let title: String, icon: String; let items: [Command] }

/// 모든 기능(F8) — 윈도우 메뉴 막대. 왼쪽 위에 묶음 이름만 한 줄로 나오고, 이름을 누르면 그 묶음만 아래로 내려온다(Rob 2026-12-29).
/// 하나가 내려와 있을 때 옆 이름으로 가면 그쪽 것으로 바뀐다. 고치는 중에 쓰는 것은 오른쪽 클릭 메뉴(PopMenu)의 몫이다.
final class AllMenu: UIViewController, KeyCommandTarget, PointerContentTarget, RemotePressTarget {
    /// 막대의 이름 하나.
    private final class Name: UIControl {
        private let label = UILabel()
        var opened = false { didSet { restyle() } }
        init(_ t: String, _ press: @escaping () -> Void) {
            super.init(frame: .zero)
            label.text = t; label.font = PopStyle.font(25, .bold); label.textAlignment = .center; addSubview(label)
            layer.cornerRadius = 7
            isAccessibilityElement = true; accessibilityLabel = t; accessibilityTraits = .button
            addAction(UIAction { _ in press() }, for: .primaryActionTriggered); restyle()
        }
        required init?(coder: NSCoder) { fatalError("쓰지 않음") }
        var need: CGFloat { label.intrinsicContentSize.width.rounded(.up) + 36 }
        override func layoutSubviews() { super.layoutSubviews(); label.frame = bounds }
        override var canBecomeFocused: Bool { true }
        override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) { super.didUpdateFocus(in: c, with: k); restyle() }
        override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if p.contains(where: { $0.type == .select }) { sendActions(for: .primaryActionTriggered) } else { super.pressesEnded(p, with: e) } }
        private func restyle() {
            backgroundColor = isFocused ? .white : opened ? PopStyle.accent.withAlphaComponent(0.32) : .clear
            label.textColor = isFocused ? PopStyle.ink : PopStyle.text
        }
    }
    /// 내려온 메뉴의 한 줄.
    private final class Cell: UIControl {
        let command: Command
        private let label = UILabel(), side = UILabel()
        init(_ c: Command, size: CGFloat, _ pick: @escaping () -> Void) {
            command = c; super.init(frame: .zero)
            layer.cornerRadius = 6
            label.text = (c.on ? "✓ " : "") + c.title; label.font = PopStyle.font(size, .bold); label.lineBreakMode = .byTruncatingTail
            side.text = String(c.hint.prefix(24)); side.font = PopStyle.font(size * 0.74, .medium); side.textAlignment = .right
            addSubview(label); addSubview(side)
            isEnabled = c.enabled; alpha = c.enabled ? 1 : 0.36
            isAccessibilityElement = true; accessibilityLabel = c.title; accessibilityTraits = c.enabled ? .button : [.button, .notEnabled]
            addAction(UIAction { _ in pick() }, for: .primaryActionTriggered)
            restyle()
        }
        required init?(coder: NSCoder) { fatalError("쓰지 않음") }
        var need: CGFloat { let s = side.intrinsicContentSize.width; return (label.intrinsicContentSize.width + 34 + ((side.text ?? "").isEmpty ? 0 : s + 34)).rounded(.up) }
        override func layoutSubviews() {
            super.layoutSubviews()
            let s = side.intrinsicContentSize.width
            label.frame = CGRect(x: 16, y: 0, width: bounds.width - 32 - (s > 0 ? s + 16 : 0), height: bounds.height)
            side.frame = CGRect(x: bounds.width - s - 16, y: 0, width: s, height: bounds.height)
        }
        override var canBecomeFocused: Bool { isEnabled }
        override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) { super.didUpdateFocus(in: c, with: k); restyle() }
        override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if p.contains(where: { $0.type == .select }) { sendActions(for: .primaryActionTriggered) } else { super.pressesEnded(p, with: e) } }
        private func restyle() {
            backgroundColor = isFocused ? .white : .clear
            label.textColor = isFocused ? PopStyle.ink : PopStyle.text; side.textColor = isFocused ? PopStyle.ink.withAlphaComponent(0.7) : PopStyle.dim
        }
    }

    private let groups: [CommandGroup], bar = UIView(), drop = UIView()
    private var names: [Name] = [], cells: [Cell] = [], open: Int?, pressed: Int?, picked = false
    /// 리모컨으로 내려온 메뉴에서 옆으로 쓸면 옆 묶음의 이름으로 간다.
    private let before = UIFocusGuide(), after = UIFocusGuide()
    private var sides: [NSLayoutConstraint] = []

    init(_ g: [CommandGroup]) { groups = g.filter { !$0.items.isEmpty }; super.init(nibName: nil, bundle: nil); modalPresentationStyle = .overFullScreen }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        for b in [drop, bar] {
            b.backgroundColor = PopStyle.shell; b.layer.borderWidth = 2; b.layer.borderColor = PopStyle.accent.withAlphaComponent(0.65).cgColor; b.layer.cornerRadius = max(10, PopStyle.radius)
            b.layer.shadowColor = UIColor.black.cgColor; b.layer.shadowOpacity = 0.55; b.layer.shadowRadius = 18
            view.addSubview(b)
        }
        names = groups.enumerated().map { i, g in Name(g.title) { [weak self] in self?.press(i) } }
        // 이름이 많아 한 줄을 넘으면 똑같이 좁힌다.
        let edge: CGFloat = 8, room = view.bounds.width - edge * 2 - 12, full = names.reduce(0) { $0 + $1.need }, k = min(1, room / max(1, full))
        var x: CGFloat = 6
        for n in names { let w = n.need * k; n.frame = CGRect(x: x, y: 6, width: w, height: 48); bar.addSubview(n); x += w }
        bar.frame = CGRect(x: edge, y: edge, width: x + 6, height: 60)
        drop.isHidden = true
        for g in [before, after] { view.addLayoutGuide(g); g.isEnabled = false }
        sides = [before.trailingAnchor.constraint(equalTo: view.leadingAnchor), after.leadingAnchor.constraint(equalTo: view.leadingAnchor)]
        NSLayoutConstraint.activate(sides + [before, after].flatMap { [$0.widthAnchor.constraint(equalToConstant: 60), $0.topAnchor.constraint(equalTo: view.topAnchor, constant: bar.frame.maxY + 6), $0.bottomAnchor.constraint(equalTo: view.bottomAnchor)] })
        DiagLog.info(.ui, "screen enter", detail: "screen=commands groups=\(groups.count) items=\(groups.reduce(0) { $0 + $1.items.count }) width=\(Int(bar.frame.width))")
    }
    override var preferredFocusEnvironments: [UIFocusEnvironment] { [names[open ?? 0]] }

    /// 이름을 눌렀다. 마우스면 메뉴만 내리고, 키보드·리모컨이면 첫 줄로 들어간다.
    private func press(_ i: Int) {
        let mouse = CACurrentMediaTime() - PointerController.shared.pressedAt < 0.4
        // 지나가다 바뀐 메뉴를 한 번 더 눌렀다고 닫지 않는다. 눌러서 연 것을 다시 누를 때만 닫는다.
        if open == i, pressed == i, mouse { pressed = nil; return show(nil) }
        pressed = i
        if open != i { show(i) }
        if !mouse { enter() }
    }
    private func show(_ i: Int?) {
        open = i
        for (k, n) in names.enumerated() { n.opened = k == i }
        cells.forEach { $0.removeFromSuperview() }; cells = []
        drop.isHidden = i == nil; before.isEnabled = i != nil; after.isEnabled = i != nil
        guard let i else { return }
        let g = groups[i], rows = folded(g, i), top = bar.frame.maxY + 4, h = min(46, ((view.bounds.height - top - 8 - 14) / CGFloat(rows.count)).rounded(.down))
        cells = rows.map { c in Cell(c, size: min(24, h * 0.56)) { [weak self] in self?.pick(c) } }
        let w = min(760, max(260, cells.map(\.need).max() ?? 0)), at = bar.convert(names[i].frame, to: view).minX
        drop.frame = CGRect(x: min(at, view.bounds.width - w - 20), y: top, width: w + 12, height: h * CGFloat(cells.count) + 14)
        for (k, c) in cells.enumerated() { c.frame = CGRect(x: 6, y: 7 + h * CGFloat(k), width: w, height: h); drop.addSubview(c) }
        drop.layer.shadowPath = UIBezierPath(roundedRect: drop.bounds, cornerRadius: drop.layer.cornerRadius).cgPath
        sides[0].constant = drop.frame.minX - 4; sides[1].constant = drop.frame.maxX + 4
        before.preferredFocusEnvironments = [names[(i - 1 + names.count) % names.count]]; after.preferredFocusEnvironments = [names[(i + 1) % names.count]]
        DiagLog.info(.ui, "menu", detail: "name=\(g.title) items=\(cells.count) row=\(Int(h)) at=\(Int(drop.frame.minX)),\(Int(drop.frame.minY)) size=\(Int(drop.frame.width))x\(Int(drop.frame.height))")
    }
    /// 같은 이름의 하위 메뉴에 드는 것들을 ▸ 한 줄로 접는다. 고르면 막대 이름 아래, 같은 자리에 작은 메뉴로 뜬다.
    private func folded(_ g: CommandGroup, _ i: Int) -> [Command] {
        var out: [Command] = [], seen: Set<String> = []
        for c in g.items {
            if c.sub.isEmpty { out.append(c); continue }
            guard seen.insert(c.sub).inserted else { continue }
            let inside = g.items.filter { $0.sub == c.sub }, under = bar.convert(names[i].frame, to: nil)
            weak var host = presentingViewController
            out.append(Command(c.sub, enabled: inside.contains(where: \.enabled), hint: "▸") {
                PopPlace.remember(.below(under))
                host?.popMenu(c.sub, nil, inside.map { x in MenuItem(x.title, hint: String(x.hint.prefix(24)), enabled: x.enabled, on: x.on, x.run) })
            })
        }
        return out
    }
    private func enter() { if let c = cells.first(where: \.isEnabled) { FocusDriver.shared.settle(on: { [weak c] in c }, in: self) } }
    private func pick(_ c: Command) {
        guard !picked else { return }
        picked = true
        DiagLog.info(.input, "command pick", detail: "group=\(open.map { groups[$0].title } ?? "-") name=\(c.title) n=\(cells.firstIndex { $0.command.title == c.title } ?? -1)")
        dismiss(animated: false) { c.run() }
    }
    /// 내려온 메뉴가 있으면 그것만 닫고, 없으면 막대를 닫는다.
    private func back() {
        guard let i = open else { return dismiss(animated: false) }
        show(nil); FocusDriver.shared.settle(on: { [weak self] in self?.names[i] }, in: self)
    }
    override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: c, with: k)
        // 하나가 내려와 있으면 이름만 지나가도 그쪽 메뉴로 바뀐다.
        if let o = open, let i = names.firstIndex(where: { $0 === c.nextFocusedView }), i != o { show(i) }
    }

    // MARK: 키보드

    func handleKey(code: Int, modifiers m: UIKeyModifierFlags) -> Bool {
        if code == HIDKey.f8 { dismiss(animated: false); return true }
        if code == HIDKey.escape { back(); return true }
        let v = FocusDriver.shared.focusedView, on = cells.filter(\.isEnabled)
        func go(_ v: UIView?) { if let v { FocusDriver.shared.requestFocus(on: v, in: self) } }
        if let i = names.firstIndex(where: { $0 === v }) {
            switch code {
            case HIDKey.left, HIDKey.right, HIDKey.tab: go(names[(i + (code == HIDKey.left || (code == HIDKey.tab && m.contains(.shift)) ? -1 : 1) + names.count) % names.count])
            case HIDKey.home: go(names.first)
            case HIDKey.end: go(names.last)
            case HIDKey.down: if open != i { show(i) }; enter()
            default: return false
            }
            return true
        }
        guard let o = open, let i = on.firstIndex(where: { $0 === v }) else { return false }
        switch code {
        case HIDKey.down: go(on[(i + 1) % on.count])
        case HIDKey.up: go(on[(i - 1 + on.count) % on.count])
        case HIDKey.home: go(on.first)
        case HIDKey.end: go(on.last)
        case HIDKey.left, HIDKey.right, HIDKey.tab:
            // 옆 묶음의 메뉴로. 포커스가 있던 줄이 사라지므로 이름을 거쳐 들어간다.
            let n = (o + (code == HIDKey.left || (code == HIDKey.tab && m.contains(.shift)) ? -1 : 1) + names.count) % names.count
            go(names[n]); if open != n { show(n) }; enter()
        default: return false
        }
        return true
    }
    // 리모컨 메뉴 단추는 앱 입구에서 가로챈다. pressesBegan 에서 받으면 시스템도 같은 누름으로 이 화면을 닫아,
    // 내려온 메뉴만 닫으려다 막대까지 닫히고 다음 누름에 문서가 닫힌다(시뮬레이터 2026-12-29).
    // 이름이 둘인 것은 이 파일을 함께 쓰는 HWP4tvOS 의 약속이 다른 이름을 쓰기 때문이다.
    func intercepts(_ t: UIPress.PressType) -> Bool { t == .menu && presentedViewController == nil }
    func interceptsRemotePress(_ t: UIPress.PressType) -> Bool { intercepts(t) }
    func remotePressBegan(_ t: UIPress.PressType) { back() }

    // MARK: 마우스 — 밖을 누르면 닫는다

    private func inside(_ p: CGPoint) -> Bool { let q = view.convert(p, from: nil); return bar.frame.contains(q) || (!drop.isHidden && drop.frame.contains(q)) }
    func pointerContentContains(_ p: CGPoint) -> Bool { presentedViewController == nil && !inside(p) }
    func pointerWheelContains(_ p: CGPoint) -> Bool { true }
    func pointerDown(at p: CGPoint) { dismiss(animated: false) }
    func pointerDrag(to p: CGPoint) {}
    func pointerUp(at p: CGPoint) {}
    func pointerWheel(_ n: Int, at p: CGPoint) {}
    func pointerSecondary(at p: CGPoint) -> Bool { dismiss(animated: false); return true }
    var pointerSecondaryOutsideClicks: Bool { true }
}
