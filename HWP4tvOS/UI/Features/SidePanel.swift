import UIKit

/// 작업 창(VW-07) — 문서 오른쪽에 붙어 있는 목록. 포커스 엔진을 쓰지 않고 줄 표시를 스스로 옮긴다
/// (문서 모드에서는 포커스가 움직이지 않기 때문이다).
final class SidePanelView: UIView, UITableViewDataSource, UITableViewDelegate {
    struct Row { var title: String; var detail = ""; var run: (() -> Void)? }
    static let width: CGFloat = 500        // docx4tvOS 메모 창과 같은 폭
    static let tabs = ["스타일", "개요", "책갈피", "메모", "글자", "개체", "변경"]

    private let bar = UILabel()
    private let hint = UILabel()
    let table = UITableView(frame: .zero, style: .plain)
    private(set) var rows: [Row] = []
    private(set) var tab = 0
    var index = 0
    /// 키보드가 작업 창을 움직이는 중인가.
    var active = false { didSet { show() } }
    var onTab: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = RibbonColors.panelBg
        bar.font = .systemFont(ofSize: 20, weight: .semibold)
        bar.textAlignment = .center
        hint.font = .systemFont(ofSize: 16)
        hint.textColor = .lightGray
        hint.textAlignment = .center
        table.backgroundColor = .clear
        table.rowHeight = 56
        // 화면 오른쪽 끝에 붙은 창이라 안전 영역만큼 줄이 좁아지지 않게 한다.
        table.contentInsetAdjustmentBehavior = .never
        table.insetsContentViewsToSafeArea = false
        table.insetsLayoutMarginsFromSafeArea = false
        table.dataSource = self
        table.delegate = self
        for v in [bar, table, hint] { addSubview(v) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    override func layoutSubviews() {
        super.layoutSubviews()
        bar.frame = CGRect(x: 0, y: 6, width: bounds.width, height: 40)
        table.frame = CGRect(x: 0, y: 50, width: bounds.width, height: bounds.height - 82)
        hint.frame = CGRect(x: 0, y: bounds.height - 30, width: bounds.width, height: 26)
    }

    func set(tab: Int, rows: [Row]) {
        if tab != self.tab { index = 0 }
        self.tab = tab
        self.rows = rows
        index = min(index, max(0, rows.count - 1))
        show()
    }

    private func show() {
        let text = NSMutableAttributedString()
        for (i, t) in Self.tabs.enumerated() {
            text.append(NSAttributedString(string: i == 0 ? t : "  \(t)", attributes: [.foregroundColor: i == tab ? HomeStyle.accent : UIColor.lightGray]))
        }
        bar.attributedText = text
        hint.text = active ? "↑↓ 고르기 · ←→ 탭 · Enter 실행 · Esc 문서로" : "Ctrl+1 로 들어오기 · 마우스로 누르기"
        layer.borderWidth = active ? 3 : 0
        layer.borderColor = HomeStyle.accent.cgColor
        table.reloadData()
        if rows.indices.contains(index) { table.scrollToRow(at: IndexPath(row: index, section: 0), at: .none, animated: false) }
    }

    func key(_ code: Int) {
        switch code {
        case HIDKey.up: index = max(0, index - 1); show()
        case HIDKey.down: index = min(max(0, rows.count - 1), index + 1); show()
        case HIDKey.left: onTab?((tab + Self.tabs.count - 1) % Self.tabs.count)
        case HIDKey.right, HIDKey.tab: onTab?((tab + 1) % Self.tabs.count)
        case HIDKey.returnKey, HIDKey.keypadEnter, HIDKey.space: if rows.indices.contains(index) { rows[index].run?() }
        default: break
        }
    }

    /// 마우스로 누른 자리(자기 좌표).
    func tap(_ p: CGPoint) {
        if p.y < 50 {
            // 글자 폭으로 어느 탭인지 센다.
            let widths = Self.tabs.enumerated().map { ($0.offset == 0 ? $0.element : "  \($0.element)").size(withAttributes: [.font: bar.font as Any]).width }
            var x = (bounds.width - widths.reduce(0, +)) / 2
            for (i, w) in widths.enumerated() { if p.x >= x, p.x < x + w { onTab?(i); return }; x += w }
            return
        }
        guard let ip = table.indexPathForRow(at: table.convert(p, from: self)) else { return }
        index = ip.row
        show()
        rows[ip.row].run?()
    }
    func scroll(_ dy: CGFloat) {
        table.contentOffset.y = min(max(0, table.contentOffset.y + dy), max(0, table.contentSize.height - table.bounds.height))
    }

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { rows.count }
    func tableView(_ t: UITableView, canFocusRowAt ip: IndexPath) -> Bool { false }
    func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let c = t.dequeueReusableCell(withIdentifier: "r") ?? UITableViewCell(style: .value1, reuseIdentifier: "r")
        let on = ip.row == index && active
        c.textLabel?.text = rows[ip.row].title
        c.textLabel?.font = .systemFont(ofSize: 21, weight: on ? .bold : .regular)
        c.textLabel?.textColor = on ? .black : .white
        c.detailTextLabel?.text = rows[ip.row].detail
        c.detailTextLabel?.font = .systemFont(ofSize: 17)
        c.detailTextLabel?.textColor = on ? .darkGray : .lightGray
        c.backgroundColor = on ? HomeStyle.accent : .clear
        return c
    }
}

extension DocumentViewerViewController {
    func setPanel(_ tab: Int?) {
        fx.panelTab = tab
        sidePanel.isHidden = tab == nil
        sidePanel.active = tab != nil
        canvasTrailing?.constant = tab == nil ? 0 : -SidePanelView.width
        view.layoutIfNeeded()
        toggle("VW-07", on: tab != nil)
        toggle("VW-08", on: tab == 1)
        sidePanel.onTab = { [weak self] in self?.setPanel($0) }
        if ribbonMode { setRibbonMode(false) }
        refreshPanel()
        refreshRibbon()
        drawDecorations()
    }

    /// 지금 탭의 줄을 다시 짠다.
    func refreshPanel() {
        guard let tab = fx.panelTab, let editor else { return }
        func show(_ rows: [SidePanelView.Row], _ none: String) {
            guard fx.panelTab == tab else { return }
            sidePanel.set(tab: tab, rows: rows.isEmpty ? [.init(title: none)] : rows)
        }
        func feature(_ t: String, _ id: String, _ d: String = "") -> SidePanelView.Row { .init(title: t, detail: d) { [weak self] in self?.runAction(id) } }
        switch tab {
        case 0:
            editor.ask("styles") { a in
                let now = a?["current"].int
                show((a?["styles"].array ?? []).map { s in .init(title: s["name"].text, detail: (s["id"].int == now ? "✓ " : "") + (s["type"].int == 1 ? "글자" : "문단")) { [weak self] in
                    self?.editor?.op("styleApply", ["id": s["id"].int ?? 0]) { _ in self?.refreshPanel() }
                } }, "스타일 없음")
            }
        case 1:
            editor.ask("outline") { a in
                show((a?["outline"].array ?? []).map { o in
                    let level = max(1, o["level"].int ?? 1)
                    return .init(title: String(repeating: "  ", count: level - 1) + "\(o["number"].text) \(o["title"].text)", detail: "\(o["page"].int ?? 0)쪽") {
                        editor.go(to: RhwpTextPosition(section: UInt32(o["section"].int ?? 0), paragraph: UInt32(o["paragraph"].int ?? 0)))
                    }
                }, "개요 문단이 없습니다(문단 › 개요)")
            }
        case 2:
            editor.ask("bookmarks") { [weak self] a in
                show((a?.array ?? []).map { b in .init(title: b["name"].text) { if let self { editor.go(to: self.bookmarkPosition(b)) } } }
                     + [.init(title: "+ 지금 자리에 넣기") { self?.addBookmark() }], "")
            }
        case 3:
            editor.ask("memos") { [weak self] a in
                show((a?.array ?? []).map { m in .init(title: (m["parentId"].isNull ? "" : "↳ ") + m["text"].text, detail: "\(m["author"].text) \(m["page"].int ?? 0)쪽") { self?.goToMemo(m); self?.presentMemoActions(m) } }
                     + [.init(title: "+ 메모 넣기") { self?.addMemo() }], "")
            }
        case 4:
            editor.loadCharProperties { [weak self] _, a in
                let c = a ?? JSONValue(nil)
                func on(_ k: String) -> String { c[k].bool ? "켬" : "끔" }
                show([.init(title: "글꼴", detail: c["fontFamily"].text) { self?.presentFontMenu() },
                      .init(title: "크기", detail: FormUnit.pt.text(c["fontSize"].number ?? 0)) { self?.presentFontSizeMenu() },
                      .init(title: "굵게", detail: on("bold")) { self?.editor?.toggle(.bold) }, .init(title: "기울임", detail: on("italic")) { self?.editor?.toggle(.italic) },
                      .init(title: "밑줄", detail: on("underline")) { self?.editor?.toggle(.underline) }, .init(title: "취소선", detail: on("strikethrough")) { self?.editor?.toggle(.strikethrough) },
                      .init(title: "글자 색", detail: FormColors.name(c["textColor"].text)) { self?.presentColorMenu() },
                      feature("글자 모양 모두…", "CH-28"), feature("언어별 글자 모양…", "CH-31"), feature("글자 모양 지우기", "CH-17")], "")
            }
        case 5:
            if let o = fx.selected.last {
                show([.init(title: o.name, detail: o.locked ? "잠김" : ""),
                      .init(title: "너비", detail: FormUnit.mm.text(o.rect.width * PageObject.unit)), .init(title: "높이", detail: FormUnit.mm.text(o.rect.height * PageObject.unit)),
                      feature("속성…", "OB-19"), feature("채우기…", "OB-09"), feature("회전·뒤집기…", "OB-12"), feature("순서…", "OB-14"), feature("맞춤…", "OB-16"), feature("캡션…", "OB-18"),
                      feature("그림 바꾸기…", "OB-39"), feature("그림으로 바꾸기", "EQ-08"), feature(o.locked ? "잠금 풀기" : "잠그기", "OB-26"), feature("복제", "OB-45"), feature("지우기", "OB-del")], "")
            } else {
                show(fx.objects.map { o in .init(title: o.name, detail: o.label) { [weak self] in self?.select([o]) } }, "이 쪽에는 개체가 없습니다")
            }
        default:
            show(fx.changes.enumerated().map { i, c in .init(title: c.new.isEmpty ? c.old : c.new, detail: c.kind.rawValue) { [weak self] in self?.goToChange(i) } },
                 fx.compareName.isEmpty ? "검토 › 변경 표시를 켜십시오" : "다른 곳이 없습니다")
        }
    }
}
