import UIKit

/// 작은 메뉴의 한 줄.
struct MenuItem {
    var title = "", icon: String?, hint = "", enabled = true, on = false
    var run: () -> Void = {}
    /// 묶음 사이의 가는 줄.
    var isLine = false
    static let line: MenuItem = { var m = MenuItem(); m.isLine = true; return m }()
    init() {}
    init(_ title: String, icon: String? = nil, hint: String = "", enabled: Bool = true, on: Bool = false, _ run: @escaping () -> Void) {
        self.title = title; self.icon = icon; self.hint = hint; self.enabled = enabled; self.on = on; self.run = run
    }
}

/// 작은 창을 어디에 띄울까. 누른 자리, 누른 단추 바로 아래, 고치던 자리 순서로 정한다.
enum PopPlace {
    case point(CGPoint), below(CGRect), middle
    /// 방금 닫은 메뉴의 자리. 이어서 뜨는 창은 같은 자리에 띄운다(눈이 따라가지 않아도 되게).
    private static var last: (place: PopPlace, at: Double)?
    private static var next: (point: CGPoint, at: Double)?

    /// 오른쪽 단추를 누른 자리. 바로 이어 뜨는 메뉴가 쓴다.
    static func click(at p: CGPoint) { next = (p, CACurrentMediaTime()); last = nil }
    static func remember(_ p: PopPlace) { last = (p, CACurrentMediaTime()) }

    static func now(for vc: UIViewController) -> PopPlace {
        let t = CACurrentMediaTime()
        if let n = next, t - n.at < 1.5 { next = nil; return .point(n.point) }
        next = nil
        if let l = last, t - l.at < 1.5 { return l.place }
        let p = PointerController.shared, clicked = t - p.pressedAt < 1.5
        if let f = FocusDriver.shared.focusedView, let w = f.window {
            let r = FocusDriver.shared.visibleFrame(of: f, in: w)
            if !r.isNull, r.height > 0, r.height < 130, r.width < 800, !clicked || r.insetBy(dx: -8, dy: -8).contains(p.position) { return .below(r) }
        }
        if clicked { return .point(p.position) }
        var c: UIViewController? = vc
        while let x = c { if let r = (x as? PopAnchor)?.popAnchor, !r.isEmpty { return .below(r) }; c = x.presentingViewController ?? x.parent }
        return .middle
    }
    /// 화면 안에 다 들어가게. 아래에 자리가 없으면 위로, 오른쪽에 없으면 왼쪽으로.
    func frame(_ s: CGSize, in b: CGRect) -> CGRect {
        let m: CGFloat = 20
        var o = CGPoint(x: b.midX - s.width / 2, y: b.midY - s.height / 2)
        switch self {
        case .point(let p): o = CGPoint(x: p.x + 4 + s.width + m > b.maxX ? p.x - s.width - 4 : p.x + 4, y: p.y + 4)
        case .below(let r): o = CGPoint(x: r.minX, y: r.maxY + 10); if o.y + s.height + m > b.maxY, r.minY - 10 - s.height > m { o.y = r.minY - 10 - s.height }
        case .middle: break
        }
        o.x = min(max(m, o.x), max(m, b.maxX - s.width - m)); o.y = min(max(m, o.y), max(m, b.maxY - s.height - m))
        return CGRect(origin: o, size: s).integral
    }
}
/// 고치던 자리(커서·칸·개체)를 창 좌표로 알려 주는 화면. 키보드·리모컨으로 연 메뉴가 그 옆에 뜬다.
protocol PopAnchor: UIViewController { var popAnchor: CGRect? { get } }

/// 메뉴의 한 줄. 포커스를 받으면 흰 판.
final class MenuRow: UIControl {
    static let height: CGFloat = 46
    let item: MenuItem
    private let label = UILabel(), side = UILabel(), icon = UIImageView()
    init(_ i: MenuItem, icons: Bool, _ pick: @escaping () -> Void) {
        item = i; super.init(frame: .zero)
        layer.cornerRadius = min(8, PopStyle.radius)
        label.text = (i.on && !i.title.hasPrefix("✓") ? "✓ " : "") + i.title; label.font = PopStyle.font(24, .bold); label.lineBreakMode = .byTruncatingTail
        side.text = i.hint; side.font = PopStyle.font(i.hint == "▸" ? 26 : 18, .medium); side.textAlignment = .right
        icon.image = i.icon.flatMap { SvgIconLoader.shared.image(for: $0, pointSize: 28) }; icon.contentMode = .scaleAspectFit
        for v in [icon, label, side] as [UIView] { v.isUserInteractionEnabled = false; v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        side.setContentCompressionResistancePriority(.required, for: .horizontal); label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.height),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), icon.centerYAnchor.constraint(equalTo: centerYAnchor), icon.widthAnchor.constraint(equalToConstant: 28), icon.heightAnchor.constraint(equalToConstant: 28),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: icons ? 56 : 18), label.centerYAnchor.constraint(equalTo: centerYAnchor),
            side.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 18), side.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16), side.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isEnabled = i.enabled; isAccessibilityElement = true; accessibilityLabel = label.text; accessibilityTraits = i.enabled ? .button : [.button, .notEnabled]
        addAction(UIAction { _ in pick() }, for: .primaryActionTriggered)
        restyle()
    }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }
    /// 이 줄이 다 보이려면 필요한 너비.
    func need(icons: Bool) -> CGFloat { label.intrinsicContentSize.width + (item.hint.isEmpty ? 0 : side.intrinsicContentSize.width) + (icons ? 56 : 18) + 40 }
    override var canBecomeFocused: Bool { isEnabled }
    override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) { super.didUpdateFocus(in: c, with: k); restyle() }
    override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if p.contains(where: { $0.type == .select }) { sendActions(for: .primaryActionTriggered) } else { super.pressesEnded(p, with: e) } }
    private func restyle() {
        backgroundColor = isFocused ? .white : .clear
        label.textColor = isFocused ? PopStyle.ink : PopStyle.text; side.textColor = isFocused ? PopStyle.ink.withAlphaComponent(0.7) : PopStyle.dim; icon.tintColor = label.textColor
        alpha = item.enabled ? 1 : 0.38
    }
}

/// 작은 메뉴 — 누른 자리 옆에 뜬다. 문서를 가리지도 어둡게 하지도 않는다. 밖을 누르거나 Esc·메뉴 단추면 닫힌다.
final class PopMenu: UIViewController, KeyCommandTarget, PointerContentTarget {
    private let name: String, text: String, items: [MenuItem], place: PopPlace, cancelTitle: String?
    private let box = UIView(), scroll = UIScrollView(), stack = UIStackView(), more = UILabel()
    private(set) var rows: [MenuRow] = []
    var onCancel: (() -> Void)?
    /// 화면에서 차지하는 몫(시험용).
    var cover: CGFloat { box.frame.width * box.frame.height / max(1, view.bounds.width * view.bounds.height) }
    private var picked = false

    init(_ title: String, _ text: String?, _ items: [MenuItem], cancel: String? = nil, place: PopPlace) {
        name = title; self.text = text ?? ""; self.place = place; cancelTitle = cancel
        self.items = cancel.map { items + (items.isEmpty ? [] : [.line]) + [MenuItem($0) {}] } ?? items
        super.init(nibName: nil, bundle: nil); modalPresentationStyle = .overFullScreen
    }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        box.backgroundColor = PopStyle.shell; box.layer.cornerRadius = max(10, PopStyle.radius); box.layer.borderWidth = 2; box.layer.borderColor = PopStyle.accent.withAlphaComponent(0.65).cgColor
        box.layer.shadowColor = UIColor.black.cgColor; box.layer.shadowOpacity = 0.55; box.layer.shadowRadius = 18; box.layer.shadowOffset = CGSize(width: 0, height: 6)
        stack.axis = .vertical; stack.spacing = 0
        scroll.clipsToBounds = true; scroll.showsVerticalScrollIndicator = false
        view.addSubview(box); box.addSubview(scroll); scroll.addSubview(stack); box.addSubview(more)
        let icons = items.contains { $0.icon != nil }
        var w: CGFloat = 250, head: CGFloat = 0
        for i in items {
            if i.isLine {
                let l = UIView(), r = UIView(); r.backgroundColor = UIColor(white: 1, alpha: 0.16); r.translatesAutoresizingMaskIntoConstraints = false; l.addSubview(r)
                NSLayoutConstraint.activate([l.heightAnchor.constraint(equalToConstant: 11), r.heightAnchor.constraint(equalToConstant: 1), r.centerYAnchor.constraint(equalTo: l.centerYAnchor), r.leadingAnchor.constraint(equalTo: l.leadingAnchor, constant: 10), r.trailingAnchor.constraint(equalTo: l.trailingAnchor, constant: -10)])
                stack.addArrangedSubview(l); continue
            }
            let r = MenuRow(i, icons: icons) { [weak self] in self?.pick(i) }
            w = max(w, r.need(icons: icons)); rows.append(r); stack.addArrangedSubview(r)
        }
        // 이름과 설명은 있을 때만, 작게.
        let title = UILabel(), note = UILabel()
        title.text = name; title.font = PopStyle.font(text.isEmpty ? 19 : 25, .heavy); title.textColor = text.isEmpty ? PopStyle.accent : PopStyle.text; title.numberOfLines = 2
        note.text = text; note.font = PopStyle.font(21, .medium); note.textColor = PopStyle.dim; note.numberOfLines = 12
        if !name.isEmpty { w = max(w, min(620, title.intrinsicContentSize.width + 36)) }
        if !text.isEmpty { w = max(w, min(620, note.intrinsicContentSize.width + 36)) }
        w = min(760, w)
        for l in [title, note] where !(l.text ?? "").isEmpty {
            let h = l.sizeThatFits(CGSize(width: w - 32, height: 600)).height.rounded(.up)
            l.frame = CGRect(x: 18, y: 10 + head, width: w - 32, height: h); box.addSubview(l); head += h + 6
        }
        if head > 0 { head += 8 }
        let all = items.reduce(CGFloat(0)) { $0 + ($1.isLine ? 11 : MenuRow.height) }, room = view.bounds.height * 0.8 - head - 16, h = min(all, room)
        box.frame = place.frame(CGSize(width: w + 12, height: head + h + 14), in: view.bounds)
        scroll.frame = CGRect(x: 6, y: head + 7, width: w, height: h); stack.frame = CGRect(x: 0, y: 0, width: w, height: all); scroll.contentSize = stack.frame.size
        box.layer.shadowPath = UIBezierPath(roundedRect: box.bounds, cornerRadius: box.layer.cornerRadius).cgPath
        more.text = "▼"; more.font = PopStyle.font(16, .heavy); more.textColor = PopStyle.accent; more.sizeToFit(); more.frame.origin = CGPoint(x: box.bounds.maxX - 28, y: box.bounds.maxY - 24)
        arrow()
        DiagLog.info(.ui, "menu", detail: "name=\(name) items=\(rows.count) at=\(Int(box.frame.minX)),\(Int(box.frame.minY)) size=\(Int(box.frame.width))x\(Int(box.frame.height))")
    }
    override var preferredFocusEnvironments: [UIFocusEnvironment] { rows.first { $0.isEnabled }.map { [$0] } ?? [] }
    private func arrow() { more.isHidden = scroll.contentOffset.y + scroll.bounds.height > scroll.contentSize.height - 4 }
    private func pick(_ i: MenuItem) {
        guard !picked else { return }
        picked = true; PopPlace.remember(place)
        DiagLog.info(.input, "menu pick", detail: "name=\(name) item=\(i.title) n=\(items.firstIndex { $0.title == i.title } ?? -1)")
        let own = i.title == cancelTitle
        dismiss(animated: false) { own ? self.onCancel?() : i.run() }
    }
    func cancel(then f: (() -> Void)? = nil) { guard !picked else { return }; picked = true; dismiss(animated: false) { self.onCancel?(); f?() } }

    override func didUpdateFocus(in c: UIFocusUpdateContext, with k: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: c, with: k)
        guard let v = c.nextFocusedView as? MenuRow else { return }
        scroll.scrollRectToVisible(v.frame.insetBy(dx: 0, dy: -MenuRow.height * 0.6), animated: false); arrow()
    }
    override func pressesBegan(_ p: Set<UIPress>, with e: UIPressesEvent?) { if p.contains(where: { $0.type == .menu }) { cancel() } else { super.pressesBegan(p, with: e) } }
    override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if !p.contains(where: { $0.type == .menu }) { super.pressesEnded(p, with: e) } }
    private func step(_ d: Int) {
        let on = rows.filter(\.isEnabled); guard !on.isEmpty else { return }
        let i = on.firstIndex { $0 === FocusDriver.shared.focusedView } ?? (d > 0 ? -1 : on.count)
        FocusDriver.shared.requestFocus(on: on[(i + d + on.count) % on.count], in: self)
    }
    func handleKey(code: Int, modifiers m: UIKeyModifierFlags) -> Bool {
        switch code {
        case HIDKey.escape, HIDKey.left: cancel(); return true
        // 맨 끝에서 한 번 더 누르면 반대쪽 끝으로 돈다.
        case HIDKey.down where rows.last(where: \.isEnabled) === FocusDriver.shared.focusedView: step(1); return true
        case HIDKey.up where rows.first(where: \.isEnabled) === FocusDriver.shared.focusedView: step(-1); return true
        case HIDKey.home: rows.first(where: \.isEnabled).map { _ = FocusDriver.shared.requestFocus(on: $0, in: self) }; return true
        case HIDKey.end: rows.last(where: \.isEnabled).map { _ = FocusDriver.shared.requestFocus(on: $0, in: self) }; return true
        default: return false
        }
    }
    // 밖을 누르면 닫고, 밖에서 오른쪽 단추면 그 자리에 새 메뉴(윈도우 방식).
    private func out(_ p: CGPoint) -> Bool { !box.frame.contains(view.convert(p, from: nil)) }
    func pointerContentContains(_ p: CGPoint) -> Bool { presentedViewController == nil && out(p) }
    func pointerWheelContains(_ p: CGPoint) -> Bool { true }
    func pointerDown(at p: CGPoint) { cancel() }
    func pointerDrag(to p: CGPoint) {}
    func pointerUp(at p: CGPoint) {}
    func pointerWheel(_ n: Int, at p: CGPoint) {
        let top = max(0, scroll.contentSize.height - scroll.bounds.height)
        scroll.setContentOffset(CGPoint(x: 0, y: min(top, max(0, scroll.contentOffset.y - CGFloat(n) * MenuRow.height))), animated: false); arrow()
    }
    func pointerSecondary(at p: CGPoint) -> Bool {
        let under = presentingViewController
        cancel { let c = ((under as? UINavigationController)?.topViewController ?? under) as? PointerContentTarget; if let c, c.pointerContentContains(p) { _ = c.pointerSecondary(at: p) } }
        return true
    }
    var pointerSecondaryOutsideClicks: Bool { true }
}

extension UIViewController {
    /// 작은 메뉴를 띄운다.
    @discardableResult func popMenu(_ title: String = "", _ text: String? = nil, _ items: [MenuItem], cancel: String? = nil) -> PopMenu {
        let host = FocusDriver.shared.presenter(for: self), m = PopMenu(title, text, items, cancel: cancel, place: PopPlace.now(for: self))
        host.present(m, animated: false); return m
    }
}
