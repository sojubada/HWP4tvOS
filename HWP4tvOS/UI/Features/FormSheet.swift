import UIKit

/// 숫자 칸의 단위. 엔진 값 = 화면 값 × perUnit.
struct FormUnit {
    let suffix: String
    let perUnit: Double
    let digits: Int

    static let plain = FormUnit(suffix: "", perUnit: 1, digits: 0)
    static let percent = FormUnit(suffix: "%", perUnit: 1, digits: 0)
    static let degree = FormUnit(suffix: "°", perUnit: 1, digits: 0)
    /// HWPUNIT(1/7200 인치)을 mm 로.
    static let mm = FormUnit(suffix: "mm", perUnit: 7200 / 25.4, digits: 1)
    /// 1/100 pt.
    static let pt = FormUnit(suffix: "pt", perUnit: 100, digits: 1)
    /// 문단 여백류 — 파일은 1/200 pt 로 적는다.
    static let paraPt = FormUnit(suffix: "pt", perUnit: 200, digits: 1)

    func text(_ engine: Double) -> String {
        let v = engine / perUnit
        let s = digits == 0 || v == v.rounded() ? String(Int(v.rounded())) : String(format: "%.\(digits)f", v)
        return s + suffix
    }
}

/// 설정 창의 한 줄.
struct FormRow {
    enum Kind {
        case toggle
        case choice([(String, Any)])
        case number(FormUnit, ClosedRange<Double>, step: Double)   // 범위·걸음은 화면 단위
        case text(String)
        case color(none: Bool)
        case info
        /// 누르면 실행. closes 이면 창을 닫은 뒤 실행한다.
        case run(closes: Bool, (FormSheet) -> Void)
    }
    var key = ""
    var title: String
    var kind: Kind
    var detail = ""

    static func toggle(_ key: String, _ title: String) -> FormRow { .init(key: key, title: title, kind: .toggle) }
    static func choice(_ key: String, _ title: String, _ items: [(String, Any)]) -> FormRow {
        .init(key: key, title: title, kind: .choice(items))
    }
    static func number(_ key: String, _ title: String, _ unit: FormUnit, _ range: ClosedRange<Double>, step: Double = 1) -> FormRow {
        .init(key: key, title: title, kind: .number(unit, range, step: step))
    }
    static func text(_ key: String, _ title: String, _ hint: String = "") -> FormRow { .init(key: key, title: title, kind: .text(hint)) }
    static func color(_ key: String, _ title: String, none: Bool = false) -> FormRow { .init(key: key, title: title, kind: .color(none: none)) }
    static func info(_ title: String, _ detail: String = "") -> FormRow { .init(title: title, kind: .info, detail: detail) }
    static func run(_ title: String, _ detail: String = "", closes: Bool = true, _ body: @escaping (FormSheet) -> Void) -> FormRow {
        .init(title: title, kind: .run(closes: closes, body), detail: detail)
    }
}

struct FormSection {
    var title: String
    var rows: [FormRow]
    init(_ title: String, _ rows: [FormRow]) { self.title = title; self.rows = rows }
}

/// 자주 쓰는 색. 직접 입력(#RRGGBB)도 된다.
enum FormColors {
    static let palette: [(String, String)] = [
        ("검정", "#000000"), ("짙은 회색", "#404040"), ("회색", "#7F7F7F"), ("연한 회색", "#D9D9D9"), ("하양", "#FFFFFF"),
        ("빨강", "#C00000"), ("주황", "#ED7D31"), ("노랑", "#FFFF00"), ("연노랑", "#FFF2CC"), ("초록", "#00B050"),
        ("연두", "#C6EFCE"), ("파랑", "#0070C0"), ("남색", "#1F3864"), ("하늘", "#BDD7EE"), ("보라", "#7030A0"), ("분홍", "#F8CBAD"),
    ]
    static func name(_ hex: String) -> String {
        palette.first { $0.1.caseInsensitiveCompare(hex) == .orderedSame }.map(\.0) ?? hex
    }
    static func uiColor(_ hex: String) -> UIColor? {
        guard hex.hasPrefix("#"), hex.count == 7, let v = UInt32(hex.dropFirst(), radix: 16) else { return nil }
        return UIColor(red: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
}

/// 오른쪽에 붙는 설정 창 — 문서를 보면서 값을 고친다. 목록 창으로도 쓴다.
///
/// 한 손 조작: ↑↓ 줄 이동, ←→ 값 바꾸기, Enter 고르기·직접 입력, ⌘(Ctrl)+Enter 적용, Esc 취소.
final class FormSheet: UIViewController, UITableViewDataSource, UITableViewDelegate, KeyCommandTarget {
    /// 알림창은 작은 창으로 바꿔 띄운다(문서를 가리지 않게).
    override func present(_ vc: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let small = SmallWindow.swap(vc, from: self)
        super.present(small, animated: flag && small === vc, completion: completion)
    }

    private(set) var sections: [FormSection]
    private(set) var values: [String: Any]
    private(set) var changed: Set<String> = []
    private let heading: String
    private let message: String
    private let onApply: (([String: Any], FormSheet) -> Void)?
    /// 값이 바뀔 때마다(목록 다시 짜기 등).
    var onChange: ((FormSheet, String) -> Void)?
    /// 바꾸는 즉시 문서에 보이기(CH-35). 적용과 같은 일을 하고, 취소하면 undo 로 되돌린다.
    var livePreview: (([String: Any]) -> Void)?
    var undoPreview: (() -> Void)?
    var onClose: (() -> Void)?
    var applyTitle = "적용"
    /// 목록 위에 놓는 그림(수식 미리보기 등).
    var headerView: UIView?
    private var previewed = false
    private var previewTimer: Timer?
    private static var liveOn = UserDefaults.standard.object(forKey: "form.livePreview") as? Bool ?? true

    private let table = UITableView(frame: .zero, style: .grouped)
    private let panel = UIView()

    init(_ title: String, message: String = "", sections: [FormSection], values: [String: Any] = [:],
         apply: (([String: Any], FormSheet) -> Void)? = nil) {
        heading = title
        self.message = message
        self.sections = sections
        self.values = FormSheet.flatten(values)
        onApply = apply
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overCurrentContext
        modalTransitionStyle = .crossDissolve
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    /// `{"borderLeft":{"type":1}}` → `borderLeft.type`
    static func flatten(_ object: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in object {
            if let sub = v as? [String: Any] { for (k2, v2) in sub { out["\(k).\(k2)"] = v2 } } else { out[k] = v }
        }
        return out
    }

    /// 바뀐 값만 엔진 모양으로. 점으로 묶인 값(선 등)은 형제까지 함께 보낸다.
    var changes: [String: Any] {
        var out: [String: Any] = [:]
        for key in changed {
            if let dot = key.firstIndex(of: ".") {
                let head = String(key[..<dot])
                guard out[head] == nil else { continue }
                var sub: [String: Any] = [:]
                for (k, v) in values where k.hasPrefix(head + ".") { sub[String(k.dropFirst(head.count + 1))] = v }
                out[head] = sub
            } else { out[key] = values[key] }
        }
        return out
    }

    func set(_ key: String, _ value: Any?) {
        values[key] = value
        changed.insert(key)
        table.reloadData()
        onChange?(self, key)
        schedulePreview()
    }

    func number(_ key: String) -> Double { (values[key] as? NSNumber)?.doubleValue ?? 0 }
    func string(_ key: String) -> String { values[key] as? String ?? "" }
    func flag(_ key: String) -> Bool { (values[key] as? NSNumber)?.boolValue ?? false }

    func replace(sections: [FormSection]) {
        self.sections = sections
        guard isViewLoaded else { return }
        table.reloadData()
        table.setNeedsFocusUpdate()
    }

    // MARK: 배치

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        panel.backgroundColor = HomeStyle.rgb(0x1E1E24, 0.98)
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        let title = UILabel()
        title.text = heading
        title.font = .systemFont(ofSize: 32, weight: .bold)
        title.textColor = .white
        let sub = UILabel()
        sub.text = message.isEmpty ? (onApply == nil ? "↑↓ 이동 · Enter 고르기 · Esc 닫기"
                                                      : "↑↓ 이동 · ←→ 값 · Enter 입력 · Ctrl+Enter 적용 · Esc 취소") : message
        sub.font = .systemFont(ofSize: 19)
        sub.textColor = UIColor(white: 0.72, alpha: 1)
        sub.numberOfLines = 3
        table.dataSource = self
        table.delegate = self
        table.backgroundColor = .clear
        table.register(FormCell.self, forCellReuseIdentifier: "f")
        table.remembersLastFocusedIndexPath = true
        if let headerView {
            headerView.frame = CGRect(x: 0, y: 0, width: 720, height: 170)
            table.tableHeaderView = headerView
        }
        for v in [title, sub, table] {
            v.translatesAutoresizingMaskIntoConstraints = false
            panel.addSubview(v)
        }
        NSLayoutConstraint.activate([
            panel.topAnchor.constraint(equalTo: view.topAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.widthAnchor.constraint(equalToConstant: 760),
            title.topAnchor.constraint(equalTo: panel.topAnchor, constant: 36),
            title.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 36),
            title.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -36),
            sub.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            sub.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            sub.trailingAnchor.constraint(equalTo: title.trailingAnchor),
            table.topAnchor.constraint(equalTo: sub.bottomAnchor, constant: 8),
            table.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 20),
            table.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -20),
            table.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -10),
        ])
        DiagLog.info(.ui, "form open", detail: "title=\(heading) rows=\(sections.reduce(0) { $0 + $1.rows.count })")
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [table] }

    // MARK: 표

    /// 마지막 묶음은 단추(적용·미리 보기·취소).
    private var buttons: [FormRow] {
        guard onApply != nil else { return [.run("닫기", closes: false) { $0.close() }] }
        var rows: [FormRow] = [.run(applyTitle, "Ctrl+Enter", closes: false) { $0.apply() }]
        if livePreview != nil {
            rows.append(.run("바꾸면 바로 보기: " + (Self.liveOn ? "켬" : "끔"), closes: false) { sheet in
                Self.liveOn.toggle()
                UserDefaults.standard.set(Self.liveOn, forKey: "form.livePreview")
                sheet.table.reloadData()
            })
        }
        rows.append(.run("취소", "Esc", closes: false) { $0.close() })
        return rows
    }

    private func row(_ ip: IndexPath) -> FormRow { ip.section < sections.count ? sections[ip.section].rows[ip.row] : buttons[ip.row] }

    func numberOfSections(in tableView: UITableView) -> Int { sections.count + 1 }
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section < sections.count ? sections[section].rows.count : buttons.count
    }
    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section < sections.count && !sections[section].title.isEmpty ? sections[section].title : nil
    }

    func tableView(_ tableView: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "f", for: ip)
        let r = row(ip)
        cell.textLabel?.text = r.title
        cell.textLabel?.font = .systemFont(ofSize: 24, weight: changed.contains(r.key) ? .bold : .medium)
        cell.detailTextLabel?.font = .monospacedDigitSystemFont(ofSize: 22, weight: .regular)
        cell.detailTextLabel?.text = shown(r)
        cell.imageView?.image = nil
        if case .color = r.kind, let c = FormColors.uiColor(string(r.key)) {
            cell.imageView?.image = UIGraphicsImageRenderer(size: CGSize(width: 26, height: 26)).image { ctx in
                c.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 26, height: 26))
                UIColor.gray.setStroke(); ctx.stroke(CGRect(x: 0, y: 0, width: 26, height: 26))
            }
        }
        (cell as? FormCell)?.applyColors()
        return cell
    }

    private func shown(_ r: FormRow) -> String {
        switch r.kind {
        case .toggle: return flag(r.key) ? "켬" : "끔"
        case .choice(let items): return items.first { same($0.1, values[r.key]) }?.0 ?? "—"
        case .number(let unit, _, _): return values[r.key] == nil ? "—" : unit.text(number(r.key))
        case .text(let hint): return string(r.key).isEmpty ? hint : string(r.key)
        case .color(let none): return string(r.key).isEmpty ? (none ? "없음" : "—") : FormColors.name(string(r.key))
        case .info, .run: return r.detail
        }
    }

    private func same(_ a: Any, _ b: Any?) -> Bool {
        if let x = a as? NSNumber, let y = b as? NSNumber { return x == y }
        if let x = a as? String, let y = b as? String { return x.caseInsensitiveCompare(y) == .orderedSame }
        return false
    }

    func tableView(_ tableView: UITableView, didSelectRowAt ip: IndexPath) {
        tableView.deselectRow(at: ip, animated: false)
        let r = row(ip)
        switch r.kind {
        case .info: break
        case .toggle: set(r.key, !flag(r.key))
        case .run(let closes, let body):
            DiagLog.info(.input, "form run", detail: "form=\(heading) section=\(ip.section) row=\(ip.row) title=\(r.title)")
            if closes { close { body(self) } } else { body(self) }
        case .choice(let items):
            if items.count <= 2 { adjust(r, by: 1); return }
            chooser(r.title, items.map(\.0)) { [weak self] i in self?.set(r.key, items[i].1) }
        case .color(let none):
            let names = FormColors.palette.map(\.0) + ["직접 입력(#RRGGBB)"] + (none ? ["색 없음"] : [])
            chooser(r.title, names) { [weak self] i in
                guard let self else { return }
                if i < FormColors.palette.count { self.set(r.key, FormColors.palette[i].1) }
                else if i == FormColors.palette.count {
                    self.input(r.title, "#RRGGBB", self.string(r.key)) { [weak self] t in
                        let hex = (t.hasPrefix("#") ? t : "#" + t).uppercased()
                        if FormColors.uiColor(hex) != nil { self?.set(r.key, hex) }
                    }
                } else { self.set(r.key, "") }
            }
        case .number(let unit, let range, _):
            input("\(r.title) (\(Self.trim(range.lowerBound))~\(Self.trim(range.upperBound))\(unit.suffix))", unit.suffix,
                  Self.trim(number(r.key) / unit.perUnit)) { [weak self] t in
                let raw = t.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: CharacterSet(charactersIn: "0123456789.-").inverted)
                guard let v = Double(raw) else { return }
                self?.set(r.key, Self.engine(min(max(v, range.lowerBound), range.upperBound), unit))
            }
        case .text(let hint):
            input(r.title, hint, string(r.key)) { [weak self] t in self?.set(r.key, t) }
        }
    }

    private static func trim(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
    private static func engine(_ shown: Double, _ unit: FormUnit) -> Int { Int((shown * unit.perUnit).rounded()) }

    /// ←→ — 값 한 걸음.
    @discardableResult
    private func adjust(_ r: FormRow, by step: Int) -> Bool {
        switch r.kind {
        case .toggle: set(r.key, !flag(r.key)); return true
        case .choice(let items):
            guard !items.isEmpty else { return true }
            let i = items.firstIndex { same($0.1, values[r.key]) }
            set(r.key, items[i.map { ($0 + step + items.count) % items.count } ?? 0].1)
            return true
        case .number(let unit, let range, let by):
            let now = number(r.key) / unit.perUnit
            set(r.key, Self.engine(min(max(now + by * Double(step), range.lowerBound), range.upperBound), unit))
            return true
        case .color:
            let p = FormColors.palette
            let i = p.firstIndex { same($0.1, values[r.key]) }
            set(r.key, p[i.map { ($0 + step + p.count) % p.count } ?? 0].1)
            return true
        default: return false
        }
    }

    private var focusedRow: IndexPath? {
        guard let v = FocusDriver.shared.focusedView else { return nil }
        let cell = v as? UITableViewCell ?? v.enclosing(UITableViewCell.self)
        return cell.flatMap { table.indexPath(for: $0) }
    }

    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        let command = KeyboardProfileStore.shared.isShortcut(modifiers)
        switch code {
        case HIDKey.escape: close(); return true
        case HIDKey.returnKey where command, HIDKey.keypadEnter where command:
            if onApply != nil { apply() }
            return true
        case HIDKey.left, HIDKey.right:
            if let ip = focusedRow { adjust(row(ip), by: code == HIDKey.right ? 1 : -1) }
            return true
        case HIDKey.pageUp, HIDKey.pageDown:
            for _ in 0..<8 { FocusDriver.shared.moveFocus(code == HIDKey.pageDown ? .down : .up) }
            return true
        default: return false
        }
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        for p in presses where p.key == nil {
            switch p.type {
            case .leftArrow, .rightArrow:
                if let ip = focusedRow, adjust(row(ip), by: p.type == .rightArrow ? 1 : -1) { return }
            case .menu: close(); return
            case .playPause where onApply != nil: apply(); return
            default: break
            }
        }
        super.pressesBegan(presses, with: event)
    }

    // MARK: 적용·취소

    private func schedulePreview() {
        guard Self.liveOn, livePreview != nil else { return }
        previewTimer?.invalidate()
        previewTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in self?.previewNow() }
    }

    private func previewNow() {
        previewTimer = nil
        if previewed { undoPreview?() }
        previewed = true
        livePreview?(changes)
    }

    func apply() {
        let pending = previewTimer != nil
        previewTimer?.invalidate()
        previewTimer = nil
        let shown = previewed && !pending
        if previewed, pending { undoPreview?() }
        DiagLog.info(.input, "form apply", detail: "form=\(heading) changed=\(changed.count) preview=\(shown ? 1 : 0)")
        previewed = false
        let result = changes
        close { [self] in if !shown { onApply?(result, self) } }
    }

    func close(_ then: (() -> Void)? = nil) {
        previewTimer?.invalidate()
        if previewed { undoPreview?(); previewed = false }
        let done = onClose
        presentingViewController?.dismiss(animated: true) { done?(); then?() }
    }

    // MARK: 고르기·입력

    private func chooser(_ title: String, _ names: [String], _ pick: @escaping (Int) -> Void) {
        present(UIAlertController.pick(title, names, pick), animated: true)
    }

    private func input(_ title: String, _ hint: String, _ text: String, _ done: @escaping (String) -> Void) {
        present(UIAlertController.ask(title, [(hint, text)]) { done($0[0]) }, animated: true)
    }
}

final class FormCell: UITableViewCell {
    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: .value1, reuseIdentifier: reuseIdentifier)
        textLabel?.numberOfLines = 2
    }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        coordinator.addCoordinatedAnimations({ self.applyColors() })
    }
    func applyColors() {
        textLabel?.textColor = isFocused ? .black : .white
        detailTextLabel?.textColor = isFocused ? UIColor(white: 0.25, alpha: 1) : HomeStyle.accent
    }
}

extension UIAlertController {
    /// 이름을 골라 번호를 돌려준다. 알림창 동작은 이름으로 찾으므로 겹치는 이름에 번호를 붙인다.
    static func pick(_ title: String, message: String? = nil, _ names: [String], _ done: @escaping (Int) -> Void) -> UIAlertController {
        let sheet = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        var seen: [String: Int] = [:]
        for (i, name) in names.enumerated() {
            let n = (seen[name] ?? 0) + 1
            seen[name] = n
            sheet.addAction(UIAlertAction(title: n == 1 ? name : "\(name) (\(n))", style: .default) { _ in done(i) })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        return sheet
    }

    static func ask(_ title: String, message: String? = nil, _ fields: [(String, String)], ok: String = "확인",
                    secure: Bool = false, _ done: @escaping ([String]) -> Void) -> UIAlertController {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        for (hint, text) in fields {
            alert.addTextField { $0.placeholder = hint; $0.text = text; $0.isSecureTextEntry = secure }
        }
        alert.addAction(UIAlertAction(title: ok, style: .default) { [weak alert] _ in
            done(fields.indices.map { alert?.textFields?[$0].text ?? "" })
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        return alert
    }

    static func confirm(_ title: String, _ message: String, ok: String, _ done: @escaping () -> Void) -> UIAlertController {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: ok, style: .destructive) { _ in done() })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        return alert
    }
}
