import UIKit

/// 작은 입력 창의 칸 하나. 키보드로 바로 친다(한글 포함). 길면 다섯 줄까지 늘어난다.
final class AskField: UIView {
    static var hangul = true
    /// 앱의 오려 두기 판(문서와 같이 쓴다).
    static var board: (get: () -> String?, set: (String) -> Void) = ({ kept }, { kept = $0 })
    private static var kept: String?
    private static let pad = CGPoint(x: 12, y: 9)

    let hint: String, secure: Bool
    private var chars: [Character], caret = 0, anchor = 0, composer = HangulComposer()
    private let storage = NSTextStorage(), manager = NSLayoutManager(), room = NSTextContainer(size: .zero)
    private lazy var tall = heightAnchor.constraint(equalToConstant: 50)
    private let font = UIFont.systemFont(ofSize: 25, weight: .medium)
    private var shift: CGFloat = 0
    var active = false { didSet { if !active { settle() }; refresh() } }

    init(hint: String, text: String, secure: Bool) {
        self.hint = hint; self.secure = secure; chars = Array(text)
        super.init(frame: .zero)
        caret = chars.count
        backgroundColor = .white
        layer.cornerRadius = 7
        layer.borderColor = HomeStyle.accent.cgColor
        clipsToBounds = true
        contentMode = .redraw
        room.lineFragmentPadding = 0
        manager.addTextContainer(room)
        storage.addLayoutManager(manager)
        tall.isActive = true
        isAccessibilityElement = true
        accessibilityLabel = hint
    }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }
    override var canBecomeFocused: Bool { true }
    override func layoutSubviews() { super.layoutSubviews(); if abs(room.size.width - (bounds.width - Self.pad.x * 2)) > 1 { refresh() } }

    var text: String { settle(); return String(chars) }
    func replace(_ t: String) { composer.reset(); chars = Array(t); caret = chars.count; anchor = caret; refresh() }

    // MARK: 고치기

    private var picked: Range<Int> { min(caret, anchor)..<max(caret, anchor) }
    private func put(_ s: String) {
        chars.replaceSubrange(picked, with: Array(s))
        caret = picked.lowerBound + s.count
        anchor = caret
    }
    private func settle() { if composer.isComposing { put(composer.flush()) } }
    func copy(cut: Bool) {
        settle()
        guard !picked.isEmpty, !secure else { return }
        Self.board.set(String(chars[picked]))
        if cut { put(""); refresh() }
    }
    func paste() { settle(); if let t = Self.board.get() { put(t.replacingOccurrences(of: "\n", with: " ")); refresh() } }
    func pickAll() { settle(); anchor = 0; caret = chars.count; refresh() }

    func key(_ code: Int, _ m: UIKeyModifierFlags) -> Bool {
        let profile = KeyboardProfileStore.shared, extend = m.contains(.shift), short = profile.isShortcut(m)
        defer { refresh() }
        if profile.isHangulToggle(code) || (code == HIDKey.space && (m == .shift || m.contains(.control))) { settle(); Self.hangul.toggle(); return true }
        func move(_ to: Int) { settle(); caret = min(chars.count, max(0, to)); if !extend { anchor = caret } }
        switch code {
        case HIDKey.left: move(!extend && !picked.isEmpty ? picked.lowerBound : caret - 1); return true
        case HIDKey.right: move(!extend && !picked.isEmpty ? picked.upperBound : caret + 1); return true
        case HIDKey.home: move(0); return true
        case HIDKey.end: move(chars.count); return true
        case HIDKey.backspace:
            if composer.isComposing { _ = composer.deleteBackward(); if !composer.isComposing { composer.reset() }; return true }
            if picked.isEmpty, caret > 0 { anchor = caret - 1 }
            put(""); return true
        case HIDKey.deleteForward: settle(); if picked.isEmpty, caret < chars.count { anchor = caret + 1 }; put(""); return true
        default: break
        }
        guard let latin = LatinKeyMap.latin(code: code, shift: extend)?.first else { return false }
        if short || m.contains(.control) || m.contains(.command) {
            switch LatinKeyMap.latin(code: code, shift: false) {
            case "a": pickAll()
            case "c": copy(cut: false)
            case "x": copy(cut: true)
            case "v": paste()
            default: break
            }
            return true
        }
        if m.contains(.alternate) { return true }
        if Self.hangul, !secure, let k = HangulLayout.current.key(latin) {
            if !picked.isEmpty { put("") }
            let done = composer.input(k)
            if !done.isEmpty { put(done) }
        } else { settle(); put(String(latin)) }
        return true
    }

    // MARK: 그리기

    private func utf16(_ n: Int) -> Int { secure ? n : String(chars[..<n]).utf16.count }
    private func refresh() {
        layer.borderWidth = active ? 4 : 0
        var s = chars
        if composer.isComposing { s.insert(contentsOf: Array(composer.composing), at: caret) }
        room.size = CGSize(width: max(40, bounds.width - Self.pad.x * 2), height: 4000)
        storage.setAttributedString(NSAttributedString(string: secure ? String(repeating: "•", count: s.count) : String(s), attributes: [.font: font, .foregroundColor: UIColor.black]))
        manager.ensureLayout(for: room)
        let all = max(font.lineHeight, manager.usedRect(for: room).height), h = min(all, font.lineHeight * 5) + Self.pad.y * 2
        if abs(tall.constant - h) > 0.5 { tall.constant = h }
        let c = caretRect()
        if c.maxY - shift > h - Self.pad.y * 2 { shift = c.maxY - h + Self.pad.y * 2 }
        if c.minY < shift { shift = c.minY }
        accessibilityValue = secure ? "" : String(s)
        setNeedsDisplay()
    }
    private func caretRect() -> CGRect {
        let at = utf16(caret) + (composer.isComposing ? composer.composing.utf16.count : 0)
        guard storage.length > 0 else { return CGRect(x: 0, y: 0, width: 3, height: font.lineHeight) }
        if at >= storage.length {
            let r = manager.boundingRect(forGlyphRange: NSRange(location: max(0, manager.numberOfGlyphs - 1), length: 1), in: room)
            return CGRect(x: r.maxX, y: r.minY, width: 3, height: r.height)
        }
        let g = manager.glyphIndexForCharacter(at: at), line = manager.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
        return CGRect(x: line.minX + manager.location(forGlyphAt: g).x, y: line.minY, width: 3, height: line.height)
    }
    override func draw(_ rect: CGRect) {
        let o = CGPoint(x: Self.pad.x, y: Self.pad.y - shift)
        if storage.length == 0 { (hint as NSString).draw(at: o, withAttributes: [.font: font, .foregroundColor: UIColor(white: 0.6, alpha: 1)]) }
        if active, !picked.isEmpty {
            let a = utf16(picked.lowerBound), b = utf16(picked.upperBound)
            HomeStyle.accent.withAlphaComponent(0.45).setFill()
            manager.enumerateEnclosingRects(forGlyphRange: manager.glyphRange(forCharacterRange: NSRange(location: a, length: b - a), actualCharacterRange: nil),
                                            withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: room) { r, _ in UIRectFill(r.offsetBy(dx: o.x, dy: o.y)) }
        }
        manager.drawGlyphs(forGlyphRange: manager.glyphRange(for: room), at: o)
        if active { UIColor.black.setFill(); UIRectFill(caretRect().offsetBy(dx: o.x, dy: o.y)) }
    }

    // MARK: 마우스

    func press(_ p: CGPoint, extend: Bool) {
        settle()
        let q = CGPoint(x: p.x - Self.pad.x, y: p.y - Self.pad.y + shift)
        var part: CGFloat = 0
        let i = storage.length == 0 ? 0 : manager.characterIndex(for: q, in: room, fractionOfDistanceBetweenInsertionPoints: &part)
        var n = 0, u = 0
        while n < chars.count, u < i { u += secure ? 1 : String(chars[n]).utf16.count; n += 1 }
        if part > 0.5, n < chars.count { n += 1 }
        caret = n
        if !extend { anchor = n }
        refresh()
    }
    var items: [MenuItem] {
        [MenuItem("오려 두기", hint: "Ctrl+X", enabled: !picked.isEmpty && !secure) { self.copy(cut: true) },
         MenuItem("복사", hint: "Ctrl+C", enabled: !picked.isEmpty && !secure) { self.copy(cut: false) },
         MenuItem("붙이기", hint: "Ctrl+V", enabled: !(Self.board.get() ?? "").isEmpty) { self.paste() },
         .line, MenuItem("모두 고르기", hint: "Ctrl+A", enabled: !chars.isEmpty) { self.pickAll() }]
    }
}

/// 작은 입력 창 — 문서를 가리지 않는다. 입력 칸이 있는 알림창을 SmallWindow 가 이것으로 바꾼다.
/// 키보드가 없으면 칸에서 리모컨 가운데 단추를 눌러 시스템 입력 창으로 쓴다.
final class AskBox: UIViewController, KeyCommandTarget, PointerContentTarget {
    private let alert: UIAlertController, place: PopPlace, system: () -> Void
    private let box = UIStackView(), hint = UILabel()
    private var fields: [AskField] = [], rows: [MenuRow] = [], now = 0, typing = 0, closed = false
    private var all: [UIView] { fields as [UIView] + rows }

    init(_ a: UIAlertController, place: PopPlace, system: @escaping () -> Void) {
        alert = a; self.place = place; self.system = system
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
    }
    required init?(coder: NSCoder) { fatalError("쓰지 않음") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        let w: CGFloat = 620, texts = alert.textFields ?? []
        box.axis = .vertical
        box.spacing = 10
        box.isLayoutMarginsRelativeArrangement = true
        box.layoutMargins = UIEdgeInsets(top: 16, left: 22, bottom: 16, right: 22)
        box.backgroundColor = HomeStyle.shell
        box.layer.cornerRadius = HomeStyle.radius
        box.layer.borderWidth = 2
        box.layer.borderColor = HomeStyle.accent.withAlphaComponent(0.65).cgColor
        box.layer.shadowColor = UIColor.black.cgColor
        box.layer.shadowOpacity = 0.55
        box.layer.shadowRadius = 18
        func label(_ t: String, _ s: CGFloat, _ weight: UIFont.Weight, _ c: UIColor) -> UILabel {
            let l = UILabel(); l.text = t; l.font = .systemFont(ofSize: s, weight: weight); l.textColor = c; l.numberOfLines = 0; return l
        }
        if let t = alert.title, !t.isEmpty { box.addArrangedSubview(label(t, 25, .heavy, HomeStyle.text)) }
        if let t = alert.message, !t.isEmpty { box.addArrangedSubview(label(t, 20, .medium, HomeStyle.dim)) }
        for t in texts {
            let f = AskField(hint: t.placeholder ?? "", text: t.text ?? "", secure: t.isSecureTextEntry)
            fields.append(f)
            // 칸이 둘 이상이면 이름을 옆에 둔다 — 글을 넣으면 안내 글이 사라져 무슨 칸인지 모른다.
            if texts.count > 1, !(t.placeholder ?? "").isEmpty {
                let l = label(t.placeholder ?? "", 20, .bold, HomeStyle.dim), r = UIStackView(arrangedSubviews: [l, f])
                l.widthAnchor.constraint(equalToConstant: 150).isActive = true
                r.spacing = 12
                r.alignment = .center
                box.addArrangedSubview(r)
            } else { box.addArrangedSubview(f) }
        }
        hint.font = .systemFont(ofSize: 17, weight: .semibold)
        hint.textColor = HomeStyle.dim
        box.addArrangedSubview(hint)
        // 단추는 두 줄 세로로 나란히. 첫 단추가 Enter.
        let actions = alert.actions.filter { $0.style != .cancel } + alert.actions.filter { $0.style == .cancel }
        rows = actions.map { x in MenuRow(MenuItem(x.title ?? "", enabled: x.isEnabled) {}, icons: false) { [weak self] in self?.finish(x) } }
        let grid = UIStackView()
        grid.axis = .vertical
        grid.spacing = 6
        for i in stride(from: 0, to: rows.count, by: 2) {
            let line = UIStackView(arrangedSubviews: rows[i..<min(i + 2, rows.count)].map { r in
                let back = UIView()
                back.backgroundColor = UIColor(white: 1, alpha: 0.09)
                back.layer.cornerRadius = 8
                r.translatesAutoresizingMaskIntoConstraints = false
                back.addSubview(r)
                NSLayoutConstraint.activate([r.leadingAnchor.constraint(equalTo: back.leadingAnchor), r.trailingAnchor.constraint(equalTo: back.trailingAnchor), r.topAnchor.constraint(equalTo: back.topAnchor), r.bottomAnchor.constraint(equalTo: back.bottomAnchor)])
                return back
            })
            if line.arrangedSubviews.count == 1 { line.addArrangedSubview(UIView()) }
            line.distribution = .fillEqually
            line.spacing = 6
            grid.addArrangedSubview(line)
        }
        box.addArrangedSubview(grid)
        box.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(box)
        box.widthAnchor.constraint(equalToConstant: w).isActive = true
        let h = box.systemLayoutSizeFitting(CGSize(width: w, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
        let r = place.frame(CGSize(width: w, height: h + 50), in: view.bounds)      // 칸이 늘어날 자리까지
        NSLayoutConstraint.activate([box.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: r.minX), box.topAnchor.constraint(equalTo: view.topAnchor, constant: r.minY)])
        for f in fields where !f.text.isEmpty { f.pickAll() }
        activate(0)
        DiagLog.info(.ui, "ask", detail: "name=\(alert.title ?? "-") fields=\(fields.count) actions=\(rows.count) at=\(Int(r.minX)),\(Int(r.minY)) h=\(Int(h))")
    }
    override var preferredFocusEnvironments: [UIFocusEnvironment] { [all[now]] }

    private func activate(_ i: Int) {
        now = i
        if i < fields.count { typing = i }
        for (k, f) in fields.enumerated() { f.active = k == i }
        hint.text = i < fields.count ? (AskField.hangul && !fields[i].secure ? "가 한글" : "A 영문") + (fields.count > 1 ? " · Tab 다음 칸" : "") + " · Enter \(rows.first?.item.title ?? "") · Esc 취소" : "방향키로 고르기 · Enter 누르기"
    }
    private func go(_ i: Int) {
        let i = (i + all.count) % all.count
        activate(i)
        FocusDriver.shared.settle(on: { [weak self] in self.map { $0.all[$0.now] } }, in: self)
    }
    private func finish(_ x: UIAlertAction?) {
        guard !closed, x?.isEnabled != false else { return }
        closed = true
        for (t, f) in zip(alert.textFields ?? [], fields) { t.text = f.text }
        PopPlace.remember(place)
        DiagLog.info(.input, "ask done", detail: "name=\(alert.title ?? "-") action=\(x?.title ?? "취소") chars=\(fields.reduce(0) { $0 + $1.text.count })")
        let a = alert
        dismiss(animated: false) { x.map(FocusDriver.run); _ = a }
    }
    private func cancel() { finish(alert.actions.first { $0.style == .cancel }) }
    private func openSystem() {
        guard !closed else { return }
        closed = true
        for (t, f) in zip(alert.textFields ?? [], fields) { t.text = f.text }
        let s = system
        dismiss(animated: false) { s() }
    }

    // MARK: 시험 운전

    func fill(_ i: Int, _ t: String) -> Bool { guard fields.indices.contains(i) else { return false }; fields[i].replace(t); return true }
    func value(_ i: Int) -> String? { fields.indices.contains(i) ? fields[i].text : nil }
    func point(_ i: Int) -> CGPoint? { fields.indices.contains(i) ? fields[i].convert(CGPoint(x: 30, y: fields[i].bounds.midY), to: nil) : nil }
    var cover: CGFloat { box.bounds.width * box.bounds.height / max(1, view.bounds.width * view.bounds.height) }

    // MARK: 키보드·리모컨

    func handleKey(code: Int, modifiers m: UIKeyModifierFlags) -> Bool {
        if KeyboardProfile.isModifierCode(code), !KeyboardProfileStore.shared.isHangulToggle(code) { return true }
        let n = fields.count, inField = now < n, b = now - n
        switch code {
        case HIDKey.escape: cancel(); return true
        case HIDKey.tab: go(now + (m.contains(.shift) ? -1 : 1)); return true
        case HIDKey.returnKey, HIDKey.keypadEnter: rows[inField ? 0 : b].sendActions(for: .primaryActionTriggered); return true
        case HIDKey.down: go(inField ? now + 1 : (b + 2 < rows.count ? now + 2 : 0)); return true
        case HIDKey.up: go(inField ? now - 1 : (b < 2 ? n - 1 : now - 2)); return true
        case HIDKey.left where !inField: go(max(n, now - 1)); return true
        case HIDKey.right where !inField: go(min(all.count - 1, now + 1)); return true
        case HIDKey.space where !inField: rows[b].sendActions(for: .primaryActionTriggered); return true
        default: break
        }
        if !inField { go(typing) }        // 단추에 있을 때 글자를 치면 치던 칸으로
        _ = fields[now].key(code, m)
        activate(now)
        return true
    }
    override func pressesBegan(_ p: Set<UIPress>, with e: UIPressesEvent?) {
        if p.contains(where: { $0.type == .menu }) { return cancel() }
        if p.contains(where: { $0.type == .select }), now < fields.count, fields[now].isFocused { return openSystem() }
        super.pressesBegan(p, with: e)
    }
    override func pressesEnded(_ p: Set<UIPress>, with e: UIPressesEvent?) { if !p.contains(where: { $0.type == .menu }) { super.pressesEnded(p, with: e) } }
    override func didUpdateFocus(in c: UIFocusUpdateContext, with q: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: c, with: q)
        guard let i = all.firstIndex(where: { $0 === c.nextFocusedView }), i != now else { return }
        // 마우스가 단추 위를 지나간다고 치던 칸을 놓지 않는다.
        if i >= fields.count, PointerController.shared.isDriving { return }
        activate(i)
    }

    // MARK: 마우스 — 밖을 눌러도 닫지 않는다(적던 글이 날아가지 않게)

    private func field(_ p: CGPoint) -> Int? { fields.firstIndex { $0.bounds.contains($0.convert(p, from: nil)) } }
    func pointerContentContains(_ p: CGPoint) -> Bool { presentedViewController == nil && (field(p) != nil || !box.bounds.contains(box.convert(p, from: nil))) }
    func pointerDown(at p: CGPoint) {
        guard let i = field(p) else { return }
        if i != now { go(i) }
        fields[i].press(fields[i].convert(p, from: nil), extend: false)
    }
    func pointerDrag(to p: CGPoint) { if now < fields.count { fields[now].press(fields[now].convert(p, from: nil), extend: true) } }
    func pointerUp(at p: CGPoint) {}
    func pointerWheel(_ n: Int, at p: CGPoint) {}
    func pointerSecondary(at p: CGPoint) -> Bool {
        guard let i = field(p) else { return true }
        if i != now { go(i) }
        PopPlace.click(at: p)
        popMenu("", nil, fields[i].items)
        return true
    }
    var pointerSecondaryOutsideClicks: Bool { true }
}
