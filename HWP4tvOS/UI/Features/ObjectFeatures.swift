import UIKit

/// 도형 프리셋 — 0~1000 좌표의 다각형(OB-08).
enum ShapePresets {
    static let all: [(String, [[Int]])] = [
        ("삼각형", [[500, 0], [1000, 1000], [0, 1000]]), ("직각삼각형", [[0, 0], [1000, 1000], [0, 1000]]),
        ("마름모", [[500, 0], [1000, 500], [500, 1000], [0, 500]]), ("평행사변형", [[250, 0], [1000, 0], [750, 1000], [0, 1000]]),
        ("사다리꼴", [[250, 0], [750, 0], [1000, 1000], [0, 1000]]), ("오각형", regular(5)), ("육각형", regular(6)), ("팔각형", regular(8)),
        ("별 4", star(4, 0.4)), ("별 5", star(5, 0.42)), ("별 6", star(6, 0.58)), ("별 8", star(8, 0.7)), ("폭발", star(12, 0.65)),
        ("오른쪽 화살표", [[0, 250], [600, 250], [600, 0], [1000, 500], [600, 1000], [600, 750], [0, 750]]),
        ("왼쪽 화살표", [[1000, 250], [400, 250], [400, 0], [0, 500], [400, 1000], [400, 750], [1000, 750]]),
        ("위쪽 화살표", [[250, 1000], [250, 400], [0, 400], [500, 0], [1000, 400], [750, 400], [750, 1000]]),
        ("아래쪽 화살표", [[250, 0], [250, 600], [0, 600], [500, 1000], [1000, 600], [750, 600], [750, 0]]),
        ("양쪽 화살표", [[0, 500], [250, 0], [250, 250], [750, 250], [750, 0], [1000, 500], [750, 1000], [750, 750], [250, 750], [250, 1000]]),
        ("갈매기", [[0, 0], [700, 0], [1000, 500], [700, 1000], [0, 1000], [300, 500]]), ("오각 화살표", [[0, 0], [700, 0], [1000, 500], [700, 1000], [0, 1000]]),
        ("십자", [[333, 0], [667, 0], [667, 333], [1000, 333], [1000, 667], [667, 667], [667, 1000], [333, 1000], [333, 667], [0, 667], [0, 333], [333, 333]]),
        ("ㄴ 모양", [[0, 0], [350, 0], [350, 650], [1000, 650], [1000, 1000], [0, 1000]]),
        ("집", [[500, 0], [1000, 450], [1000, 1000], [0, 1000], [0, 450]]),
        ("번개", [[380, 0], [720, 330], [600, 370], [860, 660], [740, 700], [1000, 1000], [440, 740], [560, 680], [220, 430], [360, 380], [0, 160]]),
        ("말풍선", [[0, 0], [1000, 0], [1000, 700], [450, 700], [250, 1000], [270, 700], [0, 700]]),
        ("카드", [[200, 0], [1000, 0], [1000, 1000], [0, 1000], [0, 200]]), ("모래시계", [[0, 0], [1000, 0], [500, 500], [1000, 1000], [0, 1000], [500, 500]]),
        ("하트", heart()), ("물방울", drop()), ("반원", arc(180)), ("부채꼴", arc(90, center: true)), ("구름", cloud()),
    ]
    private static func point(_ a: Double, _ r: Double) -> [Int] { [Int(500 + 500 * r * sin(a)), Int(500 - 500 * r * cos(a))] }
    private static func regular(_ n: Int) -> [[Int]] { (0..<n).map { point(Double($0) * 2 * .pi / Double(n), 1) } }
    private static func star(_ n: Int, _ inner: Double) -> [[Int]] { (0..<2 * n).map { point(Double($0) * .pi / Double(n), $0 % 2 == 0 ? 1 : inner) } }
    private static func heart() -> [[Int]] {
        (0..<40).map { i -> [Int] in
            let t: Double = Double(i) * .pi / 20, s: Double = sin(t)
            let x: Double = s * s * s
            var y: Double = 13 * cos(t)
            y -= 5 * cos(2 * t)
            y -= 2 * cos(3 * t)
            y -= cos(4 * t)
            return [Int(500 + 500 * x), Int((12.5 - y) / 29.5 * 1000)]
        }
    }
    private static func drop() -> [[Int]] {
        let step: Double = (2 * .pi - 1.4) / 20
        var list: [[Int]] = [[500, 0]]
        for i in 0...20 {
            let a: Double = 0.7 + Double(i) * step
            list.append([Int(500 + 400 * sin(a)), Int(600 - 400 * cos(a))])
        }
        return list
    }
    private static func arc(_ degree: Double, center: Bool = false) -> [[Int]] {
        let n = 24
        let list = (0...n).map { i -> [Int] in
            let a: Double = (180 + degree * Double(i) / Double(n)) * .pi / 180
            let x: Double = center ? 1000 + 1000 * cos(a) : 500 + 500 * cos(a)
            let y: Double = 1000 + 1000 * sin(a)
            return [Int(x), Int(y)]
        }
        return center ? list + [[1000, 1000]] : list
    }
    private static func cloud() -> [[Int]] {
        (0..<72).map { i -> [Int] in
            let a: Double = Double(i) * .pi / 36
            return point(a, 0.82 + 0.16 * abs(sin(a * 4)))
        }
    }
}

/// 개체 — OB·EQ·CT.
extension DocumentViewerViewController {

    // MARK: 목록 읽기·고르기

    /// 지금 쪽의 개체를 다시 읽는다. 글자를 칠 때마다 읽지 않게 잠깐 모았다가 한 번만.
    func scheduleObjectRefresh() {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(refreshObjectsNow), object: nil)
        perform(#selector(refreshObjectsNow), with: nil, afterDelay: 0.35)
    }

    @objc func refreshObjectsNow() {
        guard let editor, session != nil, shownPage == page else { return }
        let wanted = page
        editor.ask("pageObjects", ["page": Int(wanted) - 1]) { [weak self] a in
            guard let self, wanted == self.page, let a else { return }
            var list: [PageObject] = a["controls"].array.compactMap { c in
                guard let s = c["secIdx"].int, let p = c["paraIdx"].int, let k = c["controlIdx"].int, c["headerFooter"].isNull, c["noteRef"].isNull else { return nil }
                let path = c["cellPath"].array.map { [$0["controlIndex"].int ?? 0, $0["cellIndex"].int ?? 0, $0["cellParaIndex"].int ?? 0] }
                return PageObject(section: s, paragraph: path.isEmpty ? p : (c["parentParaIdx"].int ?? p), control: k, path: path, kind: c["type"].text,
                                  rect: CGRect(x: c["x"].number ?? 0, y: c["y"].number ?? 0, width: c["w"].number ?? 0, height: c["h"].number ?? 0),
                                  wrap: c["wrap"].text, zOrder: c["zOrder"].int ?? 0)
            }
            guard !list.isEmpty else { self.adopt(objects: []); return }
            editor.ask("objects") { [weak self] all in
                guard let self, wanted == self.page else { return }
                for o in all?.array ?? [] {
                    let path = o["path"].array.map { $0.array.map { $0.int ?? 0 } }
                    for i in list.indices where list[i].section == o["s"].int && list[i].paragraph == o["p"].int && list[i].control == o["c"].int && list[i].path == path {
                        list[i].kind = o["kind"].text
                        list[i].locked = o["locked"].bool
                        list[i].inline = o["inline"].bool
                        list[i].label = o["label"].text
                        list[i].zOrder = o["zOrder"].int ?? list[i].zOrder
                    }
                }
                self.adopt(objects: list)
            }
        }
    }

    private func adopt(objects: [PageObject]) {
        fx.objects = objects
        fx.selected = fx.selected.compactMap { s in objects.first { $0.isSame(s) } }
        refreshOverlays()
        refreshRibbon()
    }

    func select(_ objects: [PageObject], keep: Bool = false) {
        if !objects.isEmpty, isTextEditing { endTextEditing() }
        if keep {   // 이미 고른 것은 빼고, 새것은 더한다
            let kept = fx.selected.filter { s in !objects.contains { $0.isSame(s) } }
            let added = objects.filter { o in !fx.selected.contains { $0.isSame(o) } }
            fx.selected = kept + added
        } else { fx.selected = objects }
        if let o = fx.selected.last {
            editNote = (fx.selected.count > 1 ? "개체 \(fx.selected.count)개" : "\(o.name)\(o.locked ? "(잠김)" : "")")
                + " — 방향키 이동 · Shift+방향 크기 · Alt+Enter 속성 · Enter 편집 · Del 지우기 · Esc 풀기"
        } else { editNote = nil }
        refreshOverlays()
        refreshRibbon()
        updateStatus()
    }

    func needObject() -> PageObject? {
        if let o = fx.selected.last { return o }
        say("개체를 먼저 고르십시오(마우스로 누르기 또는 F11)")
        return nil
    }
    var objectRefs: [[String: Any]] { fx.selected.map(\.ref) }

    /// 개체 편집 하나. 화면의 캐럿은 건드리지 않는다.
    func objectOp(_ name: String, _ args: [String: Any] = [:], note: String? = nil, done: ((JSONValue?) -> Void)? = nil) {
        guard let o = needObject() else { return }
        var a = args
        a["obj"] = o.ref
        a["objs"] = objectRefs
        editor?.op(name, a, quiet: true, note: note, done: done)
    }

    /// F11 — 다음 개체. 이 쪽에 없으면 다음 쪽 개체로.
    func nextObject(_ step: Int = 1) {
        let list = fx.objects.sorted { ($0.rect.minY, $0.rect.minX) < ($1.rect.minY, $1.rect.minX) }
        guard !list.isEmpty else { say("이 쪽에는 개체가 없습니다"); return }
        let i = fx.selected.last.flatMap { s in list.firstIndex { $0.isSame(s) } }
        let o = list[i.map { ($0 + step + list.count) % list.count } ?? 0]
        select([o])
        if let r = objectViewRect(o.rect) { canvas.reveal(viewRect: r) }
    }

    /// 개체 목록·검색(OB-28·46, EQ-07).
    func presentObjectList(filter: String = "", kind: String? = nil) {
        guard let editor else { return }
        editor.ask("objects") { [weak self] a in
            guard let self, let a else { return }
            let list = a.array.filter { o in
                (kind == nil || o["kind"].string == kind) && (filter.isEmpty || (o["label"].text + (PageObject.names[o["kind"].text] ?? "")).localizedCaseInsensitiveContains(filter))
            }
            let rows = list.prefix(400).map { o -> FormRow in
                let name = PageObject.names[o["kind"].text] ?? o["kind"].text
                return .run("\(name) \(o["label"].text.prefix(28))", FormUnit.mm.text(o["width"].number ?? 0) + "×" + FormUnit.mm.text(o["height"].number ?? 0) + (o["locked"].bool ? " 잠김" : "")) { [weak self] _ in
                    self?.goToObject(o)
                }
            }
            self.present(FormSheet(kind == "equation" ? "수식 목록" : "개체 목록", message: "\(list.count)개" + (filter.isEmpty ? "" : " — '\(filter)'"), sections: [
                FormSection("", [.run("찾기…") { [weak self] _ in
                    self?.present(UIAlertController.ask("개체 찾기", [("종류나 든 글", filter)]) { self?.presentObjectList(filter: $0[0], kind: kind) }, animated: true)
                }]),
                FormSection("목록", rows.isEmpty ? [.info("개체가 없습니다")] : Array(rows)),
            ]), animated: true)
        }
    }

    /// 목록에서 고른 개체가 있는 쪽으로 가서 고른다.
    func goToObject(_ o: JSONValue) {
        guard let at = o["at"].position, let s = o["s"].int, let p = o["p"].int, let c = o["c"].int else { return }
        let path = o["path"].array.map { $0.array.map { $0.int ?? 0 } }
        editor?.go(to: at)
        // 쪽이 그려지고 개체를 읽은 뒤에 고른다.
        func attempt(_ left: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self else { return }
                if let hit = self.fx.objects.first(where: { $0.section == s && $0.paragraph == p && $0.control == c && $0.path == path }) { self.select([hit]) }
                else if left > 0 { attempt(left - 1) }
            }
        }
        attempt(8)
    }

    // MARK: 마우스

    func objectViewRect(_ r: CGRect) -> CGRect? {
        canvas.viewRect(forSelection: RhwpSelectionRect(page: page, bounds: RhwpBounds(x: r.minX, y: r.minY, width: r.width, height: r.height)))
    }
    func handleRects(_ r: CGRect) -> [CGRect] {
        let xs = [r.minX, r.midX, r.maxX], ys = [r.minY, r.midY, r.maxY]
        return [(0, 0), (1, 0), (2, 0), (0, 1), (2, 1), (0, 2), (1, 2), (2, 2)].map { CGRect(x: xs[$0.0] - 8, y: ys[$0.1] - 8, width: 16, height: 16) }
    }

    /// 그 자리에서 눌린 개체. 글상자·묶음 안쪽은 글을 누른 것, 글 뒤 그림은 테두리만.
    func objectHit(_ p: CGPoint, shift: Bool) -> PageObject? {
        fx.objects.filter { $0.kind != "table" }.sorted { $0.zOrder > $1.zOrder }.first { o in
            guard let r = objectViewRect(o.rect), r.insetBy(dx: -6, dy: -6).contains(p) else { return false }
            let onEdge = !r.insetBy(dx: 8, dy: 8).contains(p), picked = fx.selected.contains { $0.isSame(o) }
            if o.kind == "textbox" || o.wrap == "behindText" { return onEdge || shift || picked }
            return true
        }
    }

    /// 개체를 누른 것이면 true(글 캐럿으로 넘기지 않는다).
    func objectPointerDown(_ p: CGPoint) -> Bool {
        guard editor != nil, let doc = canvas.documentPoint(from: p) else { return false }
        if fx.drawKind != nil { fx.drawPoints = [doc]; return true }
        if fx.selected.count == 1, let o = fx.selected.first, !o.locked, let r = objectViewRect(o.rect),
           let h = handleRects(r).firstIndex(where: { $0.insetBy(dx: -8, dy: -8).contains(p) }) {
            fx.drag = (h, doc, .zero)
            return true
        }
        let shift = AppKeyboard.currentModifiers.contains(.shift)
        let hit = objectHit(p, shift: shift)
        guard let o = hit else {
            if shift, !fx.selected.isEmpty { fx.marquee = (doc, doc); return true }
            if !fx.selected.isEmpty { select([]) }
            return false
        }
        let already = fx.selected.contains { $0.isSame(o) }
        if shift { select([o], keep: true) } else if !already { select([o]) }
        fx.drag = o.locked || o.inline ? nil : (nil, doc, .zero)
        return true
    }

    func objectPointerDrag(_ p: CGPoint) -> Bool {
        guard let doc = canvas.documentPoint(from: p) else { return false }
        if fx.drawKind != nil { fx.drawPoints.append(doc); refreshOverlays(); return true }
        if let m = fx.marquee { fx.marquee = (m.start, doc); refreshOverlays(); return true }
        guard var d = fx.drag else { return !fx.selected.isEmpty }
        d.delta = CGPoint(x: snap(doc.x - d.start.x), y: snap(doc.y - d.start.y))
        fx.drag = d
        refreshOverlays()
        return true
    }

    func objectPointerUp() -> Bool {
        if fx.drawKind != nil { finishDrawing(); return true }
        if let m = fx.marquee {
            fx.marquee = nil
            let box = CGRect(x: min(m.start.x, m.end.x), y: min(m.start.y, m.end.y), width: abs(m.end.x - m.start.x), height: abs(m.end.y - m.start.y))
            select(fx.objects.filter { $0.kind != "table" && box.contains(CGPoint(x: $0.rect.midX, y: $0.rect.midY)) }, keep: true)
            return true
        }
        guard let d = fx.drag else { return !fx.selected.isEmpty }
        fx.drag = nil
        if abs(d.delta.x) + abs(d.delta.y) > 1, let o = fx.selected.first {
            if let h = d.handle { resize(o, to: dragged(o.rect, h, d.delta), from: o.rect) }
            else { objectOp("objMove", ["dx": Int(d.delta.x * PageObject.unit), "dy": Int(d.delta.y * PageObject.unit)]) }
        } else { refreshOverlays() }
        return true
    }

    /// 격자에 맞추기(VW-20).
    func snap(_ v: CGFloat) -> CGFloat {
        guard FeatureStore.snap else { return v }
        let g = CGFloat(FeatureStore.gridMM * FormUnit.mm.perUnit) / PageObject.unit
        return (v / g).rounded() * g
    }

    func dragged(_ r: CGRect, _ handle: Int, _ d: CGPoint) -> CGRect {
        var (x0, y0, x1, y1) = (r.minX, r.minY, r.maxX, r.maxY)
        if [0, 3, 5].contains(handle) { x0 = min(x0 + d.x, x1 - 4) }
        if [2, 4, 7].contains(handle) { x1 = max(x1 + d.x, x0 + 4) }
        if [0, 1, 2].contains(handle) { y0 = min(y0 + d.y, y1 - 4) }
        if [5, 6, 7].contains(handle) { y1 = max(y1 + d.y, y0 + 4) }
        // 모서리는 비율을 지킨다(그림·차트).
        if [0, 2, 5, 7].contains(handle), ["picture", "chart"].contains(fx.selected.first?.kind ?? ""), r.height > 0 {
            let h = (x1 - x0) * r.height / r.width
            if handle < 3 { y0 = y1 - h } else { y1 = y0 + h }
        }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    private func resize(_ o: PageObject, to r: CGRect, from old: CGRect) {
        let size: [String: Any] = ["width": Int(r.width * PageObject.unit), "height": Int(r.height * PageObject.unit)]
        guard !o.inline, r.origin != old.origin else { objectOp("objProps", ["props": size]); return }
        editor?.ask("object", ["obj": o.ref]) { [weak self] a in
            var p = size
            p["horzOffset"] = (a?["props"]["horzOffset"].int ?? 0) + Int((r.minX - old.minX) * PageObject.unit)
            p["vertOffset"] = (a?["props"]["vertOffset"].int ?? 0) + Int((r.minY - old.minY) * PageObject.unit)
            self?.objectOp("objProps", ["props": p])
        }
    }

    // MARK: 키보드

    func handleObjectKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        let command = KeyboardProfileStore.shared.isShortcut(modifiers), shift = modifiers.contains(.shift)
        let control = modifiers.contains(.control)
        let letter = LatinKeyMap.latin(code: code, shift: false) ?? ""
        let arrows: [Int: (Double, Double)] = [HIDKey.left: (-1, 0), HIDKey.right: (1, 0), HIDKey.up: (0, -1), HIDKey.down: (0, 1)]
        if let (x, y) = arrows[code] {
            // 그냥 = 1mm(격자 켜면 격자 한 칸), Ctrl+Shift = 0.2mm, Shift = 크기.
            let step = (control && shift ? 0.2 : (FeatureStore.snap ? FeatureStore.gridMM : 1)) * FormUnit.mm.perUnit
            if shift, !control, let o = fx.selected.last {
                objectOp("objProps", ["props": ["width": max(200, Int(o.rect.width * PageObject.unit + x * step)), "height": max(200, Int(o.rect.height * PageObject.unit + y * step))]])
            } else { objectOp("objMove", ["dx": Int(x * step), "dy": Int(y * step)]) }
            return true
        }
        switch code {
        case HIDKey.escape: select([]); return true
        case HIDKey.tab, HIDKey.f11: nextObject(shift ? -1 : 1); return true
        case HIDKey.deleteForward, HIDKey.backspace: return handleFeature("OB-del")
        case HIDKey.returnKey, HIDKey.keypadEnter:
            if modifiers.contains(.alternate) { presentObjectForm() } else { editObject() }
            return true
        default: break
        }
        if control || command {
            switch (letter, shift) {
            case ("d", false): return handleFeature("OB-45")
            case ("g", false): return handleFeature("OB-15.group")
            case ("g", true): return handleFeature("OB-15.ungroup")
            case ("z", false): editor?.undo(); return true
            case ("z", true), ("y", false): editor?.redo(); return true
            case ("a", false): select(fx.objects.filter { $0.kind != "table" }); return true
            default: return false
            }
        }
        if modifiers.isEmpty, !letter.isEmpty { return true }      // 글자로 새지 않게
        return false
    }

    /// Enter — 개체 안 편집. 글상자는 글, 수식·차트는 편집 창, 양식은 값.
    func editObject() {
        guard let o = needObject(), let editor else { return }
        switch o.kind {
        case "equation": presentEquation(o)
        case "chart": presentChartData()
        case "form": presentFormValue(o)
        case "table": presentTableForm(obj: o)
        case "textbox", "rectangle", "ellipse", "polygon", "arc", "curve":
            let enter = { [weak self] in
                guard let self else { return }
                self.select([])
                var at = RhwpTextPosition(section: UInt32(o.section), paragraph: UInt32(o.paragraph))
                at.cellPath = [RhwpCellPathEntry(control: UInt32(o.control), cell: 0, paragraph: 0)]
                editor.go(to: at)
            }
            if o.kind == "textbox" { enter() } else { editor.op("objTextBox", ["obj": o.ref], quiet: true) { a in if a != nil { enter() } } }
        default: presentObjectForm()
        }
    }

    // MARK: 넣기

    func insertPicture() {
        guard needCaret(), let editor else { return }
        pickFile(["png", "jpg", "jpeg", "gif", "bmp", "tif", "tiff", "emf", "wmf", "svg", "webp", "heic"], "그림 넣기") { [weak self] url in
            guard let self, let (file, w, h) = Self.usableImage(url) else { self?.say("읽을 수 없는 그림입니다"); return }
            editor.op("picture", ["file": file.path, "name": url.deletingPathExtension().lastPathComponent, "pw": w, "ph": h], scope: .caret,
                      note: w > 0 ? "그림을 넣었습니다(\(w)×\(h))" : "그림을 넣었습니다")
        }
    }

    /// 엔진이 모르는 형식(webp·heic·tiff)은 PNG 로 바꿔 둔다. EMF·WMF·SVG 는 엔진이 읽는다.
    static func usableImage(_ url: URL) -> (URL, Int, Int)? {
        let ext = url.pathExtension.lowercased()
        if ["emf", "wmf", "svg"].contains(ext) { return (url, 0, 0) }
        guard let image = UIImage(contentsOfFile: url.path), image.size.width > 0 else { return nil }
        let w = Int(image.size.width * image.scale), h = Int(image.size.height * image.scale)
        if ["png", "jpg", "jpeg", "gif", "bmp"].contains(ext) { return (url, w, h) }
        guard let data = image.pngData(), let dir = try? DocumentSaver.cachesSubdirectory("Pictures") else { return nil }
        let out = dir.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".png")
        return (try? data.write(to: out)) == nil ? nil : (out, w, h)
    }

    func insertShape(_ type: String, _ args: [String: Any] = [:]) {
        guard needCaret(), let editor else { return }
        guard !caretInCell else { say("표 칸 안에는 도형을 넣을 수 없습니다 — 본문에 캐럿을 두십시오"); return }
        var a = args
        a["type"] = type
        editor.op("shape", a, scope: .caret, quiet: type != "textbox", note: "넣었습니다 — F11 로 고릅니다")
    }

    /// 끌어서 그리기(OB-07 자유선, 크기를 정해 넣기).
    func startDrawing(_ kind: String) {
        guard needCaret() else { return }
        fx.drawKind = kind
        fx.drawPoints = []
        say("쪽 위에서 마우스를 끌어 그리십시오(Esc=그만두기)")
    }

    private func finishDrawing() {
        guard let kind = fx.drawKind else { return }
        let pts = fx.drawPoints
        fx.drawKind = nil
        fx.drawPoints = []
        guard let first = pts.first, let last = pts.last, let editor else { return }
        let free = kind == "curve" || kind == "polygon"
        let xs = free ? pts.map(\.x) : [first.x, last.x], ys = free ? pts.map(\.y) : [first.y, last.y]
        let box = CGRect(x: xs.min()!, y: ys.min()!, width: max(xs.max()! - xs.min()!, 4), height: max(ys.max()! - ys.min()!, 4))
        guard box.width + box.height > 12 else { say("너무 작습니다 — 다시 끌어 그리십시오"); refreshOverlays(); return }
        var a: [String: Any] = ["type": kind, "width": Int(box.width * PageObject.unit), "height": Int(box.height * PageObject.unit),
                                "props": ["horzRelTo": "Paper", "vertRelTo": "Paper", "horzOffset": Int(box.minX * PageObject.unit), "vertOffset": Int(box.minY * PageObject.unit)]]
        if free {
            let step = max(1, pts.count / 80)
            a["points"] = stride(from: 0, to: pts.count, by: step).map { i -> [Int] in
                let x = (pts[i].x - box.minX) / box.width * 1000
                let y = (pts[i].y - box.minY) / box.height * 1000
                return [Int(x), Int(y)]
            }
        } else if kind == "line" || kind.hasPrefix("connector") {
            a["flipX"] = last.x < first.x
            a["flipY"] = last.y < first.y
        }
        editor.op("shape", a, scope: .caret, quiet: true, note: "그렸습니다")
    }

    func presentShapes() {
        let basic: [(String, String)] = [("글상자", "textbox"), ("사각형", "rectangle"), ("타원", "ellipse"), ("호", "arc"), ("직선", "line")]
        let links: [(String, String)] = [("직선 연결선", "connector-straight"), ("직선 화살표 연결선", "connector-straight-arrow"), ("꺾인 연결선", "connector-stroke"),
                                         ("꺾인 화살표 연결선", "connector-stroke-arrow"), ("구부러진 연결선", "connector-arc"), ("구부러진 화살표 연결선", "connector-arc-arrow")]
        present(FormSheet("도형", message: "고르면 캐럿 자리에 기본 크기로 넣습니다", sections: [
            FormSection("기본", basic.map { b in .run(b.0) { [weak self] _ in self?.insertShape(b.1) } } + [.run("세로 글상자") { [weak self] _ in self?.insertShape("textbox", ["vertical": true, "width": 6000, "height": 14000]) }]),
            FormSection("마우스로 끌어 그리기", (basic + [("자유 곡선", "curve"), ("자유 다각형", "polygon")]).map { b in .run("\(b.0) 그리기") { [weak self] _ in self?.startDrawing(b.1) } }),
            FormSection("연결선", links.map { b in .run(b.0) { [weak self] _ in self?.insertShape(b.1) } }),
            FormSection("도형 \(ShapePresets.all.count)종", ShapePresets.all.map { s in .run(s.0) { [weak self] _ in self?.insertShape("polygon", ["points": s.1, "width": 10000, "height": 10000]) } }),
        ]), animated: true)
    }

    // MARK: 속성

    /// 개체 속성(OB-19) — 종류에 맞는 탭.
    func presentObjectForm() {
        guard let o = needObject(), let editor else { return }
        if o.kind == "table" { presentTableForm(obj: o); return }
        editor.ask("object", ["obj": o.ref]) { [weak self] a in
            guard let self, let a else { return }
            var v = a["props"].object
            v["ratio"] = ["picture", "chart"].contains(o.kind)
            let ratio = (v["height"] as? NSNumber)?.doubleValue ?? 1, width = (v["width"] as? NSNumber)?.doubleValue ?? 1
            var sections = [FormSection("크기", [.number("width", "너비", .mm, 1...2000), .number("height", "높이", .mm, 1...2000), .toggle("ratio", "비율 지키기"), .toggle("sizeProtect", "크기 고정")]), Self.layoutSection]
            let margins: (String, String) -> [FormRow] = { p, n in ["Left:왼쪽", "Right:오른쪽", "Top:위", "Bottom:아래"].map { s in
                let k = s.split(separator: ":"); return .number("\(p)\(k[0])", "\(n) \(k[1])", .mm, 0...200, step: 0.5) } }
            switch o.kind {
            case "picture":
                sections.append(FormSection("그림", [.choice("effect", "효과", [("원래 색", "RealPic"), ("회색조", "GrayScale"), ("흑백", "BlackWhite")]), .number("brightness", "밝기", .percent, -100...100, step: 5),
                    .number("contrast", "명암", .percent, -100...100, step: 5), .number("transparency", "투명도", .percent, 0...100, step: 5), .number("rotationAngle", "회전", .degree, -360...360, step: 15),
                    .toggle("horzFlip", "좌우 뒤집기"), .toggle("vertFlip", "상하 뒤집기")]))
                sections.append(FormSection("자르기", margins("crop", "자르기")))
                sections.append(FormSection("선", [.color("borderColor", "선 색"), .number("borderWidth", "선 굵기", .mm, 0...20, step: 0.1)]))
                sections.append(FormSection("안 여백", margins("padding", "안 여백")))
            case "equation":
                sections.append(FormSection("수식", [.number("fontSize", "글자 크기", .pt, 1...200), .color("color", "글자 색"), .number("baseline", "기준선", .percent, -100...100)]))
            case "form", "chart", "ole": break
            default:
                sections.append(FormSection("선", [.color("borderColor", "선 색"), .number("borderWidth", "선 굵기", .mm, 0...20, step: 0.1), .choice("lineType", "선 종류", FormLists.lines),
                    .choice("arrowStart", "시작 화살촉", Self.arrows), .choice("arrowStartSize", "시작 화살촉 크기", Self.arrowSizes), .choice("arrowEnd", "끝 화살촉", Self.arrows), .choice("arrowEndSize", "끝 화살촉 크기", Self.arrowSizes),
                    .number("roundRate", "모서리 둥글기", .percent, 0...50, step: 5)]))
                sections.append(FormSection("그림자·투명도", [.choice("shadowType", "그림자", [("없음", 0), ("왼쪽 위", 1), ("오른쪽 위", 2), ("왼쪽 아래", 3), ("오른쪽 아래", 4), ("왼쪽 뒤", 5), ("오른쪽 뒤", 6), ("왼쪽 앞", 7), ("오른쪽 앞", 8), ("작게", 9), ("크게", 10)]),
                    .color("shadowColor", "그림자 색"), .number("shadowOffsetX", "그림자 가로", .mm, -50...50, step: 0.5), .number("shadowOffsetY", "그림자 세로", .mm, -50...50, step: 0.5),
                    .number("fillAlpha", "채우기 투명도", .percent, 0...100, step: 5), .number("rotationAngle", "회전", .degree, -360...360, step: 15), .toggle("horzFlip", "좌우 뒤집기"), .toggle("vertFlip", "상하 뒤집기")]))
                sections.append(FormSection("글상자", [.choice("tbVerticalAlign", "세로 정렬", [("위", "Top"), ("가운데", "Center"), ("아래", "Bottom")])] + margins("tbMargin", "안 여백")))
            }
            sections.append(FormSection("바깥 여백", margins("outerMargin", "바깥")))
            sections.append(FormSection("설명·캡션", [.text("description", "대체 글", "없음"), .run("캡션…") { [weak self] _ in self?.presentCaption(["obj": o.ref], kind: o.kind == "equation" ? "equation" : "picture") }]))
            if let raw = v["fillAlpha"] as? NSNumber { v["fillAlpha"] = Int((raw.doubleValue / 255 * 100).rounded()) }
            let send: ([String: Any]) -> Void = { [weak self] c in
                var c = c
                c["ratio"] = nil
                if let t = c["fillAlpha"] as? NSNumber { c["fillAlpha"] = Int(t.doubleValue * 255 / 100) }
                if !c.isEmpty { self?.editor?.op("objProps", ["obj": o.ref, "props": c], quiet: true) }
            }
            let form = FormSheet("\(o.name) 속성", sections: sections, values: v) { c, _ in send(c) }
            form.livePreview = send
            form.undoPreview = { [weak self] in self?.editor?.undo() }
            var busy = false
            form.onChange = { s, key in
                guard !busy, s.flag("ratio"), width > 0, key == "width" || key == "height" else { return }
                busy = true
                if key == "width" { s.set("height", Int(s.number("width") * ratio / width)) } else { s.set("width", Int(s.number("height") * width / max(ratio, 1))) }
                busy = false
            }
            self.present(form, animated: true)
        }
    }
    static let arrows: [(String, Any)] = ["없음", "화살표", "선 화살표", "오목 화살표", "빈 마름모", "빈 동그라미", "빈 네모", "마름모", "동그라미", "네모"].enumerated().map { ($0.element, $0.offset) }
    static let arrowSizes: [(String, Any)] = ["작고 짧게", "작고 보통", "작고 길게", "보통·짧게", "보통", "보통·길게", "크고 짧게", "크고 보통", "크고 길게"].enumerated().map { ($0.element, $0.offset) }

    /// 캡션(TB-20·OB-18).
    func presentCaption(_ target: [String: Any], kind: String) {
        present(FormSheet("캡션", message: "번호는 '표 1', '그림 1' 처럼 저절로 붙습니다", sections: [FormSection("", [
            .choice("side", "자리", [("아래", "bottom"), ("위", "top"), ("왼쪽", "left"), ("오른쪽", "right")]), .text("text", "설명 글", "번호만"),
            .run("캡션 없애기") { [weak self] _ in
                var a = target; a["remove"] = true; a["kind"] = kind
                self?.editor?.op("objCaption", a, quiet: target["obj"] != nil)
            },
        ])], values: ["side": kind == "table" ? "top" : "bottom", "text": ""]) { [weak self] _, s in
            var a = target
            a["side"] = s.string("side"); a["kind"] = kind
            if !s.string("text").isEmpty { a["text"] = s.string("text") }
            self?.editor?.op("objCaption", a, quiet: target["obj"] != nil)
        }, animated: true)
    }

    // MARK: 수식·차트

    static let equationTemplates: [(String, [(String, String)])] = [
        ("분수·근호", [("분수", "{a} over {b}"), ("작은 분수", "a atop b"), ("제곱근", "sqrt {x}"), ("n제곱근", "root {n} of {x}")]),
        ("첨자", [("위 첨자", "x^{2}"), ("아래 첨자", "x_{i}"), ("위·아래", "x_{i}^{2}"), ("왼쪽 첨자", "{}^{a}X")]),
        ("합·곱", [("합", "sum _{i=1} ^{n} {x_i}"), ("곱", "prod _{i=1} ^{n} {x_i}"), ("합집합", "bigcup _{i} {A_i}"), ("교집합", "bigcap _{i} {A_i}")]),
        ("적분", [("적분", "int _{a} ^{b} {f(x) dx}"), ("이중 적분", "dint _{D} {f dA}"), ("삼중 적분", "tint _{V} {f dV}"), ("선 적분", "oint _{C} {F}")]),
        ("극한·함수", [("극한", "lim _{x -> 0} {f(x)}"), ("로그", "log _{a} {x}"), ("삼각", "sin {theta}"), ("지수", "e^{x}")]),
        ("행렬", [("2×2", "matrix{a & b # c & d}"), ("괄호 행렬", "pmatrix{a & b # c & d}"), ("대괄호 행렬", "bmatrix{a & b # c & d}"), ("행렬식", "dmatrix{a & b # c & d}"), ("3×3", "pmatrix{a & b & c # d & e & f # g & h & i}")]),
        ("경우·쌓기", [("경우", "cases{x & (x>=0) # -x & (x<0)}"), ("세로 쌓기", "pile{a # b # c}"), ("줄 맞춤", "eqalign{a &= b # c &= d}")]),
        ("괄호", [("큰 소괄호", "left ( {x} right )"), ("큰 대괄호", "left [ {x} right ]"), ("큰 중괄호", "left lbrace {x} right rbrace"), ("절댓값", "left | {x} right |")]),
        ("장식", [("벡터", "vec {a}"), ("위 줄", "bar {x}"), ("모자", "hat {x}"), ("물결", "tilde {x}"), ("점", "dot {x}"), ("아래 줄", "under {x}")]),
        ("그리스", [("α β γ", "alpha beta gamma"), ("δ ε θ", "delta epsilon theta"), ("λ μ π", "lambda mu pi"), ("σ φ ω", "sigma phi omega"), ("Δ Σ Ω", "DELTA SIGMA OMEGA")]),
        ("관계", [("≤ ≥ ≠", "<= >= !="), ("≈ ≡", "approx equiv"), ("∈ ⊂", "in subset"), ("⇒ ⇔", "=> <=>")]),
        ("연산·기타", [("± × ÷", "+- times div"), ("∞ ∂ ∇", "inf partial nabla"), ("…", "cdots"), ("화살표", "-> larrow lrarrow")]),
    ]

    /// 수식(EQ-02·03·04·05) — 스크립트를 고치면 위에 바로 그린다.
    func presentEquation(_ object: PageObject? = nil) {
        guard let editor, object != nil || needCaret() else { return }
        let open: ([String: Any]) -> Void = { [weak self] v in
            guard let self else { return }
            let preview = UIImageView()
            preview.contentMode = .scaleAspectFit
            preview.backgroundColor = .white
            let draw: (FormSheet) -> Void = { s in
                guard let dir = try? DocumentSaver.cachesSubdirectory("Export") else { return }
                let file = dir.appendingPathComponent(".equation.pdf")
                editor.ask("equationPdf", ["script": s.string("script"), "fontSize": Int(s.number("fontSize")), "color": s.string("color"), "fonts": BundledFonts.paths, "file": file.path]) { a in
                    guard (a?["bytes"].int ?? 0) > 0, let doc = CGPDFDocument(file as CFURL), let page = doc.page(at: 1) else { return }
                    let box = page.getBoxRect(.mediaBox)
                    guard box.width > 0, box.height > 0 else { return }
                    let k = min(680 / box.width, 150 / box.height, 8)
                    preview.image = UIGraphicsImageRenderer(size: CGSize(width: box.width * k, height: box.height * k)).image { c in
                        UIColor.white.setFill()
                        c.fill(CGRect(x: 0, y: 0, width: box.width * k, height: box.height * k))
                        c.cgContext.translateBy(x: 0, y: box.height * k)
                        c.cgContext.scaleBy(x: k, y: -k)
                        c.cgContext.drawPDFPage(page)
                    }
                }
            }
            let palette = Self.equationTemplates.map { g in
                FormSection("틀 — \(g.0)", g.1.map { t in .run(t.0, t.1, closes: false) { s in
                    let old = s.string("script")
                    s.set("script", old.isEmpty ? t.1 : old + " " + t.1)
                } })
            }
            let form = FormSheet(object == nil ? "수식 넣기" : "수식 고치기", message: "한/글 수식 스크립트를 씁니다. 틀을 고르면 뒤에 붙습니다.", sections: [
                FormSection("", [.text("script", "수식", "예: x = {-b +- sqrt{b^2 -4ac}} over {2a}"), .number("fontSize", "글자 크기", .pt, 4...200), .color("color", "글자 색"),
                                .run("비우기", closes: false) { $0.set("script", "") }]),
            ] + palette, values: v) { _, s in
                let args: [String: Any] = ["script": s.string("script"), "fontSize": Int(s.number("fontSize")), "color": s.string("color")]
                guard !s.string("script").isEmpty else { return }
                if let object { editor.op("objProps", ["obj": object.ref, "props": args], quiet: true) } else { editor.op("equation", args, scope: .caret) }
            }
            form.headerView = preview
            form.onChange = { s, _ in draw(s) }
            self.present(form, animated: true) { draw(form) }
        }
        if let object {
            editor.ask("object", ["obj": object.ref]) { a in
                guard let p = a?["props"] else { return }
                var color = p["color"].string ?? "#000000"
                if let n = p["color"].int { color = String(format: "#%02X%02X%02X", n & 255, n >> 8 & 255, n >> 16 & 255) }
                open(["script": p["script"].text, "fontSize": p["fontSize"].int ?? 1000, "color": color])
            }
        } else { open(["script": "", "fontSize": 1000, "color": "#000000"]) }
    }

    /// 차트 데이터(CT-04).
    func presentChartData() {
        guard let editor else { return }
        let open: ([String: Any]) -> Void = { [weak self] ref in
            editor.ask("chart", ["obj": ref]) { [weak self] a in
                guard let self, let a else { return }
                let labels = a["labels"].array.map(\.text), series = a["series"].array
                guard !series.isEmpty else { self.say("고칠 수 있는 차트 데이터가 없습니다"); return }
                var v: [String: Any] = [:]
                var sections = [FormSection("항목 이름", labels.indices.map { v["l\($0)"] = labels[$0]; return .text("l\($0)", "항목 \($0 + 1)") })]
                for (i, s) in series.enumerated() {
                    v["n\(i)"] = s["name"].text
                    let values = s["values"].array.map(\.text)
                    sections.append(FormSection("계열 \(i + 1)", [.text("n\(i)", "이름")] + values.indices.map { j in
                        v["v\(i).\(j)"] = values[j]
                        return .text("v\(i).\(j)", j < labels.count ? labels[j] : "\(j + 1)")
                    }))
                }
                self.present(FormSheet("차트 데이터", sections: sections, values: v) { c, s in
                    guard !c.isEmpty else { return }
                    let list = series.indices.map { i -> [String: Any] in
                        ["name": s.string("n\(i)"), "values": series[i]["values"].array.indices.map { s.string("v\(i).\($0)").replacingOccurrences(of: ",", with: "") }]
                    }
                    let renamed = c.keys.contains { $0.hasPrefix("l") || $0.hasPrefix("n") }
                    var data: [String: Any] = ["series": list]
                    if renamed { data["labels"] = labels.indices.map { s.string("l\($0)") }; data["structure"] = true }
                    editor.op("chartData", ["obj": ref, "data": data], quiet: true, note: "차트를 고쳤습니다")
                }, animated: true)
            }
        }
        if let o = fx.selected.last, o.kind == "chart" { open(o.ref); return }
        editor.ask("objects") { [weak self] a in
            let charts = (a?.array ?? []).filter { $0["kind"].string == "chart" }
            guard let self else { return }
            func ref(_ o: JSONValue) -> [String: Any] { ["s": o["s"].int ?? 0, "p": o["p"].int ?? 0, "c": o["c"].int ?? 0] }
            if charts.isEmpty {
                let old = (a?.array ?? []).contains { $0["kind"].string == "ole" }
                self.say(old ? "데이터를 고칠 수 있는 차트가 없습니다 — 옛 방식 차트·OLE 는 그림처럼만 다룹니다" : "이 문서에는 차트가 없습니다")
            } else if charts.count == 1 { open(ref(charts[0])) }
            else { self.present(UIAlertController.pick("차트", charts.indices.map { "차트 \($0 + 1)" }) { open(ref(charts[$0])) }, animated: true) }
        }
    }

    /// 수식·차트를 그림으로(EQ-08·CT-14) — 화면과 같은 그림을 크게 그려 바꿔 넣는다.
    func objectToPicture() {
        guard let o = needObject(), let pipeline, let editor else { return }
        guard o.path.isEmpty else { say("표 칸 안의 개체는 아직 바꿀 수 없습니다"); return }
        pipeline.renderPage(page: page, scale: 3) { [weak self] r in
            guard let self, case .success(let shown) = r, let cg = shown.image.cgImage, shown.pageSizePt.width > 0 else { return }
            let k = CGFloat(cg.width) / shown.pageSizePt.width
            let box = CGRect(x: o.rect.minX * k, y: o.rect.minY * k, width: o.rect.width * k, height: o.rect.height * k).integral
            guard let cut = cg.cropping(to: box), let data = UIImage(cgImage: cut).pngData(), let dir = try? DocumentSaver.cachesSubdirectory("Pictures") else { self.say("그림을 만들지 못했습니다"); return }
            let file = dir.appendingPathComponent("\(o.kind)-\(Int(Date().timeIntervalSince1970)).png")
            guard (try? data.write(to: file)) != nil else { self.say("그림을 쓰지 못했습니다"); return }
            self.select([])
            editor.op("objDelete", ["obj": o.ref], quiet: true) { a in
                guard a != nil else { return }
                editor.go(to: RhwpTextPosition(section: UInt32(o.section), paragraph: UInt32(o.paragraph)))
                editor.op("picture", ["file": file.path, "name": o.name, "width": Int(o.rect.width * 75), "height": Int(o.rect.height * 75), "inline": o.inline], scope: .caret, note: "\(o.name)을(를) 그림으로 바꿨습니다(되돌리기 두 번)")
            }
        }
    }

    /// 그림 압축(OB-40) — 보이는 크기에 맞춰 줄이고 JPEG 로.
    func compressPictures(all: Bool) {
        guard let editor else { return }
        editor.ask("objects") { [weak self] a in
            guard let self else { return }
            var list = (a?.array ?? []).filter { $0["kind"].string == "picture" && $0["path"].array.isEmpty }
            if !all, let o = self.fx.selected.last { list = list.filter { $0["s"].int == o.section && $0["p"].int == o.paragraph && $0["c"].int == o.control } }
            guard !list.isEmpty, let dir = try? DocumentSaver.cachesSubdirectory("Pictures") else { self.say("압축할 그림이 없습니다"); return }
            self.present(UIAlertController.pick("그림 압축 \(list.count)개", message: "화면에 놓인 크기 기준 해상도", ["220dpi(인쇄용)", "150dpi(화면용)", "96dpi(가장 작게)"]) { pick in
                let dpi = [220.0, 150, 96][pick]
                var before = 0, after = 0, done = 0
                func next(_ i: Int) {
                    guard i < list.count else { self.say("그림 \(done)개 압축: \(before / 1024)KB → \(after / 1024)KB"); return }
                    let o = list[i], ref: [String: Any] = ["s": o["s"].int ?? 0, "p": o["p"].int ?? 0, "c": o["c"].int ?? 0]
                    let raw = dir.appendingPathComponent(".raw\(i)"), out = dir.appendingPathComponent(".small\(i).jpg")
                    editor.ask("imageData", ["obj": ref, "file": raw.path]) { r in
                        defer { try? FileManager.default.removeItem(at: raw) }
                        guard let size = r?["bytes"].int, let image = UIImage(contentsOfFile: raw.path) else { next(i + 1); return }
                        let want = (o["width"].number ?? 7200) / 7200 * dpi, k = min(1, want / Double(image.size.width * image.scale))
                        let target = CGSize(width: max(1, image.size.width * image.scale * k), height: max(1, image.size.height * image.scale * k))
                        let format = UIGraphicsImageRendererFormat()
                        format.scale = 1
                        format.opaque = true
                        let data = UIGraphicsImageRenderer(size: target, format: format).jpegData(withCompressionQuality: 0.82) { c in
                            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: target)); image.draw(in: CGRect(origin: .zero, size: target))
                        }
                        guard data.count < size, (try? data.write(to: out)) != nil else { next(i + 1); return }
                        editor.op("pictureReplace", ["obj": ref, "file": out.path], quiet: true) { a in
                            if a != nil { before += size; after += data.count; done += 1 }
                            try? FileManager.default.removeItem(at: out)
                            next(i + 1)
                        }
                    }
                }
                next(0)
            }, animated: true)
        }
    }

    func alignObjects(_ i: Int) {
        guard fx.selected.count > 1 else {
            let h = ["Left", "Center", "Right"], v = ["Top", "Center", "Bottom"]
            objectOp("objProps", ["props": i < 3 ? ["horzRelTo": "Page", "horzAlign": h[i], "horzOffset": 0] : ["vertRelTo": "Page", "vertAlign": v[i - 3], "vertOffset": 0]])
            return
        }
        let box = fx.selected.dropFirst().reduce(fx.selected[0].rect) { $0.union($1.rect) }
        for o in fx.selected {
            let r = o.rect
            let d: (CGFloat, CGFloat) = [(box.minX - r.minX, 0), (box.midX - r.midX, 0), (box.maxX - r.maxX, 0), (0, box.minY - r.minY), (0, box.midY - r.midY), (0, box.maxY - r.maxY)][i]
            if abs(d.0) + abs(d.1) > 0.5 { editor?.op("objMove", ["obj": o.ref, "dx": Int(d.0 * PageObject.unit), "dy": Int(d.1 * PageObject.unit)], quiet: true) }
        }
    }

    func insertNumber(_ kind: String) {
        guard needCaret() else { return }
        editor?.op("autoNumber", ["kind": kind], scope: .caret)
    }

    func presentFormValue(_ o: PageObject) {
        guard let editor else { return }
        editor.ask("object", ["obj": o.ref]) { [weak self] a in
            guard let self, let p = a?["props"] else { return }
            let type = p["formType"].text.lowercased()
            if type.contains("check") || type.contains("radio") {
                editor.op("formSet", ["obj": o.ref, "value": ["value": (p["value"].int ?? 0) == 0 ? 1 : 0]], quiet: true)
            } else {
                self.present(UIAlertController.ask("양식 값", [("글", p["text"].text)]) { editor.op("formSet", ["obj": o.ref, "value": ["text": $0[0]]], quiet: true) }, animated: true)
            }
        }
    }

    func objectFeature(_ id: String) -> Bool {
        guard let editor else { return false }
        switch id {
        case "OB-01", "OB-24": insertPicture()
        case "OB-05": insertShape("textbox")
        case "OB-36": insertShape("textbox", ["vertical": true, "width": 6000, "height": 14000])
        case "OB-06.rect": insertShape("rectangle")
        case "OB-06.ellipse": insertShape("ellipse")
        case "OB-06.arc": insertShape("arc")
        case "OB-07.line": insertShape("line")
        case "OB-07.curve": startDrawing("curve")
        case "OB-08", "OB-31": presentShapes()
        case "OB-02", "OB-03", "OB-04", "OB-10", "OB-11", "OB-13", "OB-19", "OB-32", "OB-33", "OB-34", "OB-37", "OB-41", "OB-42", "OB-43", "CT-13": presentObjectForm()
        case "OB-09": if needObject() != nil { presentFill("개체 채우기") { [weak self] f in self?.fillObject(f) } }
        case "OB-12":
            guard needObject() != nil else { break }
            let turn: [(String, [String: Any])] = [("오른쪽으로 90°", ["rotationAngle": 90]), ("180°", ["rotationAngle": 180]), ("왼쪽으로 90°", ["rotationAngle": 270]), ("회전 없애기", ["rotationAngle": 0]),
                                                   ("좌우 뒤집기", ["horzFlip": true]), ("상하 뒤집기", ["vertFlip": true]), ("뒤집기 없애기", ["horzFlip": false, "vertFlip": false])]
            present(UIAlertController.pick("회전·뒤집기", turn.map(\.0)) { [weak self] i in self?.objectOp("objProps", ["props": turn[i].1]) }, animated: true)
        case "OB-14":
            guard needObject() != nil else { break }
            present(UIAlertController.pick("순서", ["맨 앞으로", "맨 뒤로", "앞으로", "뒤로"]) { [weak self] i in self?.objectOp("objOrder", ["to": ["front", "back", "forward", "backward"][i]]) }, animated: true)
        case "OB-15.group": if fx.selected.count < 2 { say("Shift+클릭으로 개체를 둘 이상 고르십시오") } else { objectOp("objGroup", note: "묶었습니다") { [weak self] _ in self?.select([]) } }
        case "OB-15.ungroup": objectOp("objUngroup", note: "풀었습니다") { [weak self] _ in self?.select([]) }
        case "OB-16":
            guard needObject() != nil else { break }
            present(UIAlertController.pick("맞춤", message: fx.selected.count > 1 ? "고른 개체끼리" : "쪽 기준", ["왼쪽", "가운데", "오른쪽", "위", "중간", "아래"]) { [weak self] i in self?.alignObjects(i) }, animated: true)
        case "OB-18": if let o = needObject() { presentCaption(["obj": o.ref], kind: o.kind == "equation" ? "equation" : (o.kind == "table" ? "table" : "picture")) }
        case "OB-20": say("방향키 1mm · Ctrl+Shift+방향키 0.2mm · Shift+방향키 크기")
        case "OB-23": presentLink()
        case "OB-25": say("OLE 개체는 미리보기 그림으로 보이고, 원본은 저장할 때 그대로 남습니다(편집 불가)")
        case "OB-26": if let o = needObject() { objectOp("objLock", ["on": !o.locked], note: o.locked ? "잠금을 풀었습니다" : "잠갔습니다") }
        case "OB-27", "IN-15": insertNumber("picture")
        case "OB-28": presentObjectList()
        case "OB-46":
            present(UIAlertController.ask("개체 찾기", [("종류나 든 글", "")]) { [weak self] in self?.presentObjectList(filter: $0[0]) }, animated: true)
        case "OB-29": select(fx.objects.filter { $0.kind != "table" })
        case "OB-35": if needObject() != nil { editObject() }
        case "OB-38": say("tvOS 앱은 바깥 파일을 이어 둘 수 없어 그림은 늘 문서 안에 넣습니다")
        case "OB-39":
            guard let o = needObject(), o.kind == "picture" else { say("그림을 고르십시오"); break }
            pickFile(["png", "jpg", "jpeg", "gif", "bmp"], "바꿀 그림") { [weak self] url in self?.objectOp("pictureReplace", ["file": url.path], note: "그림을 바꿨습니다") }
        case "OB-40": compressPictures(all: fx.selected.isEmpty)
        case "OB-45": objectOp("objDuplicate", note: "복제했습니다")
        case "OB-del": objectOp("objDelete", note: "지웠습니다") { [weak self] _ in self?.select([]) }
        case "OB-next": nextObject()
        case "EQ-02", "EQ-03", "EQ-04", "EQ-05": presentEquation(fx.selected.last.flatMap { $0.kind == "equation" ? $0 : nil })
        case "EQ-06", "IN-14": insertNumber("equation")
        case "EQ-07": presentObjectList(kind: "equation")
        case "EQ-08", "CT-14": objectToPicture()
        case "CT-04": presentChartData()
        case "IN-18": insertForm("check")
        case "IN-19": insertForm("edit")
        default: return false
        }
        _ = editor
        return true
    }

    private func fillObject(_ f: [String: Any]) { objectOp("objFill", f) }

    private func insertForm(_ kind: String) {
        guard needCaret() else { return }
        present(UIAlertController.ask(kind == "check" ? "선택 상자" : "입력 상자", [("이름", kind == "check" ? "선택1" : "입력1"), (kind == "check" ? "옆에 보일 글" : "처음 글", "")]) { [weak self] t in
            self?.editor?.op("form", ["kind": kind, "name": t[0], "caption": kind == "check" ? t[1] : "", "text": kind == "check" ? "" : t[1]], scope: .caret)
        }, animated: true)
    }
}
