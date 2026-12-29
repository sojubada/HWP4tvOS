import UIKit

struct Command {
    let title: String
    var on = false
    var enabled = true
    var hint = ""
    let run: () -> Void
    init(_ title: String, on: Bool = false, enabled: Bool = true, hint: String = "", _ run: @escaping () -> Void) { self.title = title; self.on = on; self.enabled = enabled; self.hint = hint; self.run = run }
}
struct CommandGroup { let title: String, icon: String; let items: [Command] }

/// 모든 기능(F8) — 왼쪽 위에서 시작해 묶음마다 아래로 펼친 채 한꺼번에 보여 준다.
/// 잘 쓰지 않는 기능을 훑어 찾는 곳이라 문서를 가려도 된다(Rob 2026-12-29). 고치는 중에 쓰는 것은 오른쪽 클릭 메뉴(PopMenu)의 몫이다.
final class AllMenu: UIViewController, KeyCommandTarget, PointerContentTarget {
    /// 기능 한 줄.
    private final class Cell: UIControl {
        let command: Command
        private let label = UILabel(), side = UILabel()
        init(_ c: Command, size: CGFloat, _ pick: @escaping () -> Void) {
            command = c; super.init(frame: .zero)
            layer.cornerRadius = 6
            label.text = (c.on ? "✓ " : "") + c.title; label.font = PopStyle.font(size, .bold)
            label.adjustsFontSizeToFitWidth = true; label.minimumScaleFactor = 0.72; label.lineBreakMode = .byTruncatingTail
            // 단축키처럼 짧은 것만 옆에 둔다. 긴 설명은 이름을 밀어낸다.
            side.text = c.enabled && c.hint.count <= 9 ? c.hint : ""; side.font = PopStyle.font(size * 0.68, .medium); side.textAlignment = .right
            addSubview(label); addSubview(side)
            isEnabled = c.enabled; alpha = c.enabled ? 1 : 0.36
            isAccessibilityElement = true; accessibilityLabel = c.title; accessibilityTraits = c.enabled ? .button : [.button, .notEnabled]
            addAction(UIAction { _ in pick() }, for: .primaryActionTriggered)
            restyle()
        }
        required init?(coder: NSCoder) { fatalError("쓰지 않음") }
        override func layoutSubviews() {
            super.layoutSubviews()
            let full = label.intrinsicContentSize.width, room = bounds.width - 18, s = side.intrinsicContentSize.width
            // 이름이 다 보이고 남을 때만 단축키를 그린다.
            side.isHidden = (side.text ?? "").isEmpty || full + s + 12 > room
            label.frame = CGRect(x: 10, y: 0, width: side.isHidden ? room : room - s - 8, height: bounds.height)
            side.frame = CGRect(x: bounds.width - s - 8, y: 0, width: s, height: bounds.height)
        }
        override var canBecomeFocused: Bool { isEnabled }
        override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) { super.didUpdateFocus(in: c, with: k); restyle() }
        override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if p.contains(where: { $0.type == .select }) { sendActions(for: .primaryActionTriggered) } else { super.pressesEnded(p, with: e) } }
        private func restyle() {
            backgroundColor = isFocused ? .white : .clear
            label.textColor = isFocused ? PopStyle.ink : PopStyle.text; side.textColor = isFocused ? PopStyle.ink.withAlphaComponent(0.7) : PopStyle.dim
        }
    }
    private enum Row { case head(CommandGroup, again: Bool), item(Command) }

    private let groups: [CommandGroup], box = UIView()
    private var columns: [[Cell]] = [], picked = false
    private static var last = ""

    init(_ g: [CommandGroup]) { groups = g.filter { !$0.items.isEmpty }; super.init(nibName: nil, bundle: nil); modalPresentationStyle = .overFullScreen }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }

    /// 묶음을 쪼개지 않고 단에 차례로 담는다. 한 묶음이 n 줄을 넘으면 nil.
    private func whole(_ n: Int) -> [[Row]]? {
        var out: [[Row]] = [[]]
        for g in groups {
            let need = g.items.count + 1
            if need > n { return nil }
            if out[out.count - 1].count + need > n { out.append([]) }
            out[out.count - 1] += [.head(g, again: false)] + g.items.map { Row.item($0) }
        }
        return out
    }
    /// 차례대로 담아 단이 모자라면, 작은 묶음을 자리가 남은 앞 단에 끼워 넣는다.
    private func fitted(_ n: Int) -> [[Row]]? {
        var out: [[Row]] = []
        for g in groups {
            let need = g.items.count + 1
            if need > n { return nil }
            let rows = [Row.head(g, again: false)] + g.items.map { Row.item($0) }
            if let k = out.firstIndex(where: { $0.count + need <= n }) { out[k] += rows } else { out.append(rows) }
        }
        return out
    }
    /// 신문처럼 위에서 아래로, 다 차면 다음 단으로. 제목만 단 끝에 남지 않게 한다.
    private func flow(_ n: Int) -> [[Row]] {
        var out: [[Row]] = [[]]
        for g in groups {
            if !out[out.count - 1].isEmpty, n - out[out.count - 1].count < min(4, g.items.count + 1) { out.append([]) }
            out[out.count - 1].append(.head(g, again: false))
            for c in g.items {
                if out[out.count - 1].count >= n { out.append([.head(g, again: true)]) }
                out[out.count - 1].append(.item(c))
            }
        }
        return out
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        box.backgroundColor = PopStyle.shell; box.layer.borderWidth = 2; box.layer.borderColor = PopStyle.accent.withAlphaComponent(0.65).cgColor; box.layer.cornerRadius = max(10, PopStyle.radius)
        box.layer.shadowColor = UIColor.black.cgColor; box.layer.shadowOpacity = 0.55; box.layer.shadowRadius = 18
        view.addSubview(box)
        let edge: CGFloat = 12, pad: CGFloat = 14, foot: CGFloat = 30, most = 7
        let room = view.bounds.height - edge * 2 - pad * 2 - foot
        // 묶음이 한 단에 통째로 보이는 것이 먼저다(줄 높이 36 까지, 여덟 단까지). 안 되면 쪼개서 일곱 단 안에 들 때까지 줄을 낮춘다.
        var n = Int(room / 44), plan: [[Row]] = []
        for k in n...max(n, Int(room / 36)) { if let w = [whole(k), fitted(k)].compactMap({ $0 }).first(where: { $0.count <= 8 }) { n = k; plan = w; break } }
        if plan.isEmpty { plan = flow(n); while plan.count > most, n < 40 { n += 1; plan = flow(n) } }
        let h = min(44, (room / CGFloat(n)).rounded(.down)), size = min(22, h * 0.55)
        let w = min(320, (view.bounds.width - edge * 2 - pad * 2) / CGFloat(plan.count))
        for (x, col) in plan.enumerated() {
            var cells: [Cell] = []
            for (y, r) in col.enumerated() {
                let f = CGRect(x: pad + CGFloat(x) * w, y: pad + CGFloat(y) * h, width: w - 10, height: h)
                switch r {
                case .head(let g, let again):
                    let icon = UIImageView(image: SvgIconLoader.shared.image(for: g.icon, pointSize: 24)), l = UILabel(), line = UIView()
                    icon.tintColor = PopStyle.accent; icon.contentMode = .scaleAspectFit; icon.frame = CGRect(x: f.minX + 8, y: f.midY - 11, width: 22, height: 22); icon.alpha = again ? 0.5 : 1
                    l.text = g.title + (again ? " (이어서)" : ""); l.font = PopStyle.font(size * 0.92, .heavy); l.textColor = PopStyle.accent; l.alpha = again ? 0.6 : 1
                    l.frame = CGRect(x: f.minX + 38, y: f.minY, width: f.width - 40, height: h)
                    line.backgroundColor = PopStyle.accent.withAlphaComponent(0.35); line.frame = CGRect(x: f.minX + 8, y: f.maxY - 3, width: f.width - 16, height: 1)
                    for v in [icon, l, line] as [UIView] { box.addSubview(v) }
                case .item(let c):
                    let v = Cell(c, size: size) { [weak self] in self?.pick(c) }
                    v.frame = f; box.addSubview(v); cells.append(v)
                }
            }
            columns.append(cells)
        }
        let tall = CGFloat(plan.map(\.count).max() ?? 0) * h
        box.frame = CGRect(x: edge, y: edge, width: pad * 2 + w * CGFloat(plan.count) - 10, height: pad + tall + foot + 4)
        let tip = UILabel(); tip.text = "방향키 고르기 · Tab 다음 묶음 · Enter 실행 · Esc 닫기"; tip.font = PopStyle.font(17, .semibold); tip.textColor = PopStyle.dim
        tip.frame = CGRect(x: pad + 8, y: pad + tall + 4, width: box.bounds.width - 40, height: 24); box.addSubview(tip)
        box.layer.shadowPath = UIBezierPath(roundedRect: box.bounds, cornerRadius: box.layer.cornerRadius).cgPath
        DiagLog.info(.ui, "screen enter", detail: "screen=commands groups=\(groups.count) items=\(columns.reduce(0) { $0 + $1.count }) columns=\(plan.count) rows=\(n) row=\(Int(h)) font=\(Int(size))")
    }
    /// 마지막에 쓴 기능에서 시작한다. 없으면 맨 앞.
    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        let all = columns.joined().filter(\.isEnabled)
        return (all.first { $0.command.title == Self.last } ?? all.first).map { [$0] } ?? []
    }
    private func pick(_ c: Command) {
        guard !picked else { return }
        picked = true; Self.last = c.title
        DiagLog.info(.input, "command pick", detail: "name=\(c.title) groups=\(groups.count)")
        dismiss(animated: false) { c.run() }
    }

    // MARK: 키보드

    private func focus(_ v: Cell?) { if let v { FocusDriver.shared.requestFocus(on: v, in: self) } }
    func handleKey(code: Int, modifiers m: UIKeyModifierFlags) -> Bool {
        if code == HIDKey.escape || code == HIDKey.f8 { dismiss(animated: false); return true }
        guard let v = FocusDriver.shared.focusedView as? Cell, let x = columns.firstIndex(where: { $0.contains { $0 === v } }) else { return false }
        let all = columns.joined().filter(\.isEnabled), i = all.firstIndex { $0 === v } ?? 0
        switch code {
        // 단의 끝에서 더 내려가면 다음 단의 처음으로 이어진다.
        case HIDKey.down: focus(all[(i + 1) % all.count])
        case HIDKey.up: focus(all[(i - 1 + all.count) % all.count])
        case HIDKey.left, HIDKey.right:
            let step = code == HIDKey.left ? -1 : 1
            var k = x + step
            while columns.indices.contains(k) {
                if let near = columns[k].filter(\.isEnabled).min(by: { abs($0.frame.midY - v.frame.midY) < abs($1.frame.midY - v.frame.midY) }) { focus(near); break }
                k += step
            }
        case HIDKey.home: focus(all.first)
        case HIDKey.end: focus(all.last)
        case HIDKey.tab:
            // 묶음의 첫 기능으로.
            let firsts = groups.compactMap { g in columns.joined().first { c in c.isEnabled && g.items.contains { $0.title == c.command.title } } }
            let now = groups.firstIndex { g in g.items.contains { $0.title == v.command.title } } ?? 0
            if !firsts.isEmpty { focus(firsts[(min(now, firsts.count - 1) + (m.contains(.shift) ? -1 : 1) + firsts.count) % firsts.count]) }
        default: return false
        }
        return true
    }
    override func pressesBegan(_ p: Set<UIPress>, with e: UIPressesEvent?) { if p.contains(where: { $0.type == .menu }) { dismiss(animated: false) } else { super.pressesBegan(p, with: e) } }
    override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if !p.contains(where: { $0.type == .menu }) { super.pressesEnded(p, with: e) } }

    // MARK: 마우스 — 밖을 누르면 닫는다

    func pointerContentContains(_ p: CGPoint) -> Bool { presentedViewController == nil && !box.frame.contains(view.convert(p, from: nil)) }
    func pointerWheelContains(_ p: CGPoint) -> Bool { true }
    func pointerDown(at p: CGPoint) { dismiss(animated: false) }
    func pointerDrag(to p: CGPoint) {}
    func pointerUp(at p: CGPoint) {}
    func pointerWheel(_ n: Int, at p: CGPoint) {}
    func pointerSecondary(at p: CGPoint) -> Bool { dismiss(animated: false); return true }
    var pointerSecondaryOutsideClicks: Bool { false }
}
