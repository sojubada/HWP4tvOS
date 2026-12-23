import UIKit

/// 입력·검토 — IN·RV.
extension DocumentViewerViewController {

    // MARK: 메모

    /// 메모의 문서 속 범위.
    static func memoRange(_ m: JSONValue) -> RhwpTextSelection? {
        guard let s = m["sectionIndex"].int, let p = m["paraIndex"].int else { return nil }
        let path = m["path"].array.map {
            RhwpCellPathEntry(control: UInt32($0["controlIndex"].int ?? 0), cell: UInt32($0["cellIndex"].int ?? 0), paragraph: UInt32($0["cellParaIndex"].int ?? 0))
        }
        let a = RhwpTextPosition(section: UInt32(s), paragraph: UInt32(p), scalarOffset: UInt32(m["startCharIdx"].int ?? 0), cellPath: path)
        var b = a
        b.scalarOffset = UInt32(max(m["endCharIdx"].int ?? 0, m["startCharIdx"].int ?? 0))
        return RhwpTextSelection(anchor: a, focus: b)
    }

    func addMemo() {
        guard needCaret(), let editor else { return }
        present(UIAlertController.ask("메모 넣기", message: "작성자: \(FeatureStore.author)", [("메모 글", "")]) { [weak self] t in
            guard !t[0].isEmpty else { return }
            editor.op("memo", ["author": FeatureStore.author, "text": t[0]], note: "메모를 넣었습니다") { [weak self] _ in self?.reloadOverlayData() }
        }, animated: true)
    }

    func goToMemo(_ m: JSONValue) {
        guard let r = Self.memoRange(m) else { return }
        editor?.go(to: r.anchor, length: r.focus.scalarOffset - r.anchor.scalarOffset)
    }

    func presentMemoActions(_ m: JSONValue) {
        guard let id = m["id"].int, let editor else { return }
        let done: (JSONValue?) -> Void = { [weak self] _ in self?.reloadOverlayData() }
        present(UIAlertController.pick("메모 — \(m["author"].text)", message: m["text"].text, ["자리로 가기", "답글 달기", "글 고치기", "지우기"]) { [weak self] i in
            guard let self else { return }
            switch i {
            case 0: self.goToMemo(m)
            case 1: self.present(UIAlertController.ask("답글", [("글", "")]) { t in editor.op("memoReply", ["id": id, "author": FeatureStore.author, "text": t[0]], quiet: true, done: done) }, animated: true)
            case 2: self.present(UIAlertController.ask("메모 고치기", [("글", m["text"].text)]) { t in editor.op("memoText", ["id": id, "text": t[0]], quiet: true, done: done) }, animated: true)
            default: editor.op("memoDelete", ["id": id], quiet: true, note: "메모를 지웠습니다", done: done)
            }
        }, animated: true)
    }

    /// 메모 모아 보기(RV-03).
    func presentMemos(delete: Bool = false) {
        guard let editor else { return }
        editor.ask("memos") { [weak self] a in
            guard let self, let list = a?.array else { return }
            guard !list.isEmpty else { self.say("메모가 없습니다"); return }
            let authors = Dictionary(grouping: list) { $0["author"].text }
            func rows(_ l: [JSONValue]) -> [FormRow] {
                l.map { m in .run((m["parentId"].isNull ? "" : "↳ ") + String(m["text"].text.prefix(34)), "\(m["page"].int ?? 0)쪽") { [weak self] _ in
                    if delete, let id = m["id"].int {
                        editor.op("memoDelete", ["id": id], quiet: true, note: "메모를 지웠습니다") { [weak self] _ in self?.reloadOverlayData() }
                    } else { self?.presentMemoActions(m) }
                } }
            }
            var sections = authors.keys.sorted().map { FormSection("\($0.isEmpty ? "작성자 없음" : $0) — \(authors[$0]!.count)개", rows(authors[$0]!)) }
            sections.append(FormSection("설정", [.run("메모 모양…") { [weak self] _ in self?.presentMemoShape() }, .run("작성자 이름…", FeatureStore.author) { [weak self] _ in self?.presentAuthor() },
                .run(FeatureStore.showMemos ? "쪽 위 메모 표시 숨기기" : "쪽 위 메모 표시 보이기") { [weak self] _ in _ = self?.handleFeature("IN-24") }]))
            self.present(FormSheet(delete ? "지울 메모" : "메모 \(list.count)개", sections: sections), animated: true)
        }
    }

    func presentMemoShape() {
        guard let editor else { return }
        editor.ask("memoShape") { [weak self] a in
            guard let a else { return }
            self?.present(FormSheet("메모 모양", sections: [FormSection("", [
                .number("width", "너비", .mm, 20...150), .choice("lineType", "선 종류", FormLists.lines), .choice("lineWidth", "선 굵기", FormLists.widths),
                .color("lineColor", "선 색"), .color("fillColor", "배경 색"), .color("activeColor", "고른 메모 색")])], values: a.object) { c, _ in
                if !c.isEmpty { editor.op("memoShape", ["props": c], quiet: true) { [weak self] _ in self?.reloadOverlayData() } }
            }, animated: true)
        }
    }
    func presentAuthor() {
        present(UIAlertController.ask("메모 작성자", [("이름", FeatureStore.author)]) { [weak self] t in
            if !t[0].isEmpty { FeatureStore.author = t[0]; self?.say("메모 작성자: \(t[0])") }
        }, animated: true)
    }

    // MARK: 책갈피·링크

    func bookmarkPosition(_ b: JSONValue) -> RhwpTextPosition {
        RhwpTextPosition(section: UInt32(b["sec"].int ?? 0), paragraph: UInt32(b["para"].int ?? 0), scalarOffset: UInt32(b["charPos"].int ?? 0))
    }
    func presentBookmarks(sort byName: Bool = false) {
        guard let editor else { return }
        editor.ask("bookmarks") { [weak self] a in
            guard let self else { return }
            var list = a?.array ?? []
            if byName { list.sort { $0["name"].text < $1["name"].text } }
            let rows = list.map { b -> FormRow in
                .run(b["name"].text, "가기·이름·지우기") { [weak self] _ in
                    let ref: [String: Any] = ["s": b["sec"].int ?? 0, "p": b["para"].int ?? 0, "c": b["ctrlIdx"].int ?? 0]
                    self?.present(UIAlertController.pick(b["name"].text, ["가기", "이름 바꾸기", "지우기"]) { [weak self] i in
                        guard let self else { return }
                        switch i {
                        case 0: editor.go(to: self.bookmarkPosition(b))
                        case 1: self.present(UIAlertController.ask("책갈피 이름", [("이름", b["name"].text)]) { editor.op("bookmarkRename", ["obj": ref, "name": $0[0]], quiet: true) }, animated: true)
                        default: editor.op("bookmarkDelete", ["obj": ref], quiet: true, note: "책갈피를 지웠습니다")
                        }
                    }, animated: true)
                }
            }
            self.present(FormSheet("책갈피", sections: [
                FormSection("", [.run("지금 자리에 넣기…") { [weak self] _ in self?.addBookmark() }, .run(byName ? "문서 순서로 보기" : "이름 순서로 보기") { [weak self] _ in self?.presentBookmarks(sort: !byName) }]),
                FormSection("\(list.count)개", rows.isEmpty ? [.info("없음")] : rows),
            ]), animated: true)
        }
    }
    func addBookmark() {
        guard needCaret(), let editor else { return }
        editor.loadSelectedText { [weak self] s in
            self?.present(UIAlertController.ask("책갈피 넣기", [("이름", String(s.prefix(20)))]) { t in
                editor.op("bookmark", ["name": t[0]], scope: .caret, note: "책갈피 '\(t[0])'를 넣었습니다")
            }, animated: true)
        }
    }

    /// 하이퍼링크(IN-17·OB-23).
    func presentLink() {
        guard needCaret(), let editor else { return }
        editor.ask("links", scope: .caret) { [weak self] a in
            editor.ask("bookmarks") { [weak self] b in
                guard let self else { return }
                let here = a?.array ?? [], marks = (b?.array ?? []).map { $0["name"].text }
                var sections = [FormSection("새 링크", [
                    .run("인터넷 주소…") { [weak self] _ in
                        self?.present(UIAlertController.ask("링크", [("주소 (https://…)", "https://"), ("보일 글(고른 글이 있으면 비움)", "")]) { t in
                            editor.op("link", ["url": t[0], "text": t[1]], note: "링크를 넣었습니다")
                        }, animated: true)
                    }] + marks.map { m in .run("책갈피 '\(m)' 로") { _ in editor.op("link", ["bookmark": m], note: "링크를 넣었습니다") } })]
                if !here.isEmpty {
                    sections.append(FormSection("이 문단의 링크", here.map { l in
                        .run(l["text"].text, l["bookmark"].string ?? l["uri"].text) { [weak self] _ in
                            guard let self, let id = l["fieldId"].int else { return }
                            let mark = l["bookmark"].string
                            self.present(UIAlertController.pick("링크", [mark == nil ? "주소 고치기" : "가기", "링크 풀기"]) { [weak self] i in
                                guard let self else { return }
                                if i == 1 { editor.op("linkDelete", ["id": id], scope: .caret, note: "링크를 풀었습니다"); return }
                                if let mark { if let t = b?.array.first(where: { $0["name"].text == mark }) { editor.go(to: self.bookmarkPosition(t)) }; return }
                                self.present(UIAlertController.ask("주소", [("주소", l["uri"].text)]) { editor.op("link", ["id": id, "url": $0[0]], scope: .caret) }, animated: true)
                            }, animated: true)
                        }
                    }))
                }
                self.present(FormSheet("하이퍼링크", message: "애플TV 에는 웹 브라우저가 없어 인터넷 주소는 열지 않고 문서에만 남깁니다", sections: sections), animated: true)
            }
        }
    }

    // MARK: 문서 비교·변경 내용

    /// 두 문단 목록의 차이. 지운 문단과 넣은 문단이 이어지면 '고침'으로 묶는다.
    static func diff(old: [String], new: [(String, RhwpTextPosition)]) -> [DocumentChange] {
        let d = new.map(\.0).difference(from: old)
        var removed: [Int: String] = [:], added: [Int: String] = [:]
        for c in d {
            switch c {
            case let .remove(i, t, _): removed[i] = t
            case let .insert(i, t, _): added[i] = t
            }
        }
        var out: [DocumentChange] = []
        var i = 0, j = 0
        while i < old.count || j < new.count {
            var gone: [String] = [], came: [Int] = []
            while let t = removed[i] { gone.append(t); i += 1 }
            while added[j] != nil { came.append(j); j += 1 }
            for k in 0..<max(gone.count, came.count) {
                let was = k < gone.count ? gone[k] : "", now = k < came.count ? new[came[k]] : nil
                let at = now?.1 ?? (new.indices.contains(max(0, j - 1)) ? new[max(0, j - 1)].1 : nil)
                out.append(DocumentChange(kind: was.isEmpty ? .added : (now == nil ? .removed : .edited), old: was, new: now?.0 ?? "", at: at))
            }
            if gone.isEmpty, came.isEmpty { i += 1; j += 1 }
        }
        return out
    }

    /// 다른 파일(또는 연 때의 파일)과 견준다. 엔진 스레드에서 읽고, 차이는 뒤에서 센다.
    func compare(with url: URL, password: String = "", name: String, done: @escaping () -> Void) {
        guard let editor else { return }
        let started = Date()
        say("견주는 중…")
        editor.ask("otherParagraphs", ["file": url.path, "password": password]) { [weak self] a in
            guard let a else { self?.say("그 파일을 읽지 못했습니다"); return }
            editor.ask("paragraphs") { [weak self] b in
                let old = a["paragraphs"].array.map(\.text)
                let new = (b?.array ?? []).compactMap { p -> (String, RhwpTextPosition)? in
                    p["text"].text.trimmingCharacters(in: .whitespaces).isEmpty ? nil : p["at"].position.map { (p["text"].text, $0) }
                }
                DispatchQueue.global(qos: .userInitiated).async {
                    let list = Self.diff(old: old, new: new)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.fx.changes = list
                        self.fx.changeIndex = -1
                        self.fx.compareName = name
                        DiagLog.info(.edit, "compare", detail: "old=\(old.count) new=\(new.count) changes=\(list.count) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                        self.say("\(name)과 견줌: 다른 곳 \(list.count)")
                        self.loadChangeRects()
                        done()
                    }
                }
            }
        }
    }

    func loadChangeRects() {
        let ranges = fx.changes.prefix(300).compactMap { c -> RhwpTextSelection? in
            guard let a = c.at, c.kind != .removed else { return nil }
            var b = a
            b.scalarOffset = UInt32(c.new.unicodeScalars.count)
            return RhwpTextSelection(anchor: a, focus: b)
        }
        editor?.loadRects(Array(ranges)) { [weak self] r in self?.fx.changeRects = r; self?.refreshOverlays() }
    }

    func presentCompare() {
        pickFile(["hwp", "hwpx", "hml"], "비교할 문서") { [weak self] url in
            guard let self else { return }
            self.compare(with: url, name: url.lastPathComponent) { [weak self] in
                self?.fx.showChanges = true
                self?.toggle("RV-01", on: true)
                self?.refreshRibbon()
                self?.presentChanges()
            }
        }
    }

    /// 변경 내용 보기(RV-01) — 이 앱은 연 때의 파일과 지금 문서를 견주어 보인다.
    func toggleChanges() {
        fx.showChanges.toggle()
        toggle("RV-01", on: fx.showChanges)
        guard fx.showChanges else { fx.changeRects = []; refreshOverlays(); return }
        compare(with: fileURL, password: password ?? "", name: "연 때의 문서") { [weak self] in self?.refreshPanel() }
    }

    /// 변경 목록(RV-08).
    func presentChanges() {
        let icon: [DocumentChange.Kind: String] = [.added: "+", .removed: "−", .edited: "~"]
        let kinds: [DocumentChange.Kind] = [.edited, .added, .removed]
        let sections = kinds.compactMap { k -> FormSection? in
            let list = fx.changes.enumerated().filter { $0.element.kind == k }
            return list.isEmpty ? nil : FormSection("\(k.rawValue) \(list.count)", list.prefix(200).map { i, c in
                .run("\(icon[k]!) \((c.new.isEmpty ? c.old : c.new).prefix(40))", c.kind == .edited ? "전: \(c.old.prefix(20))" : "") { [weak self] _ in self?.goToChange(i) }
            })
        }
        present(FormSheet("다른 곳 \(fx.changes.count)", message: "기준: \(fx.compareName). 문단 단위로 견줍니다. 한컴 '변경 내용 추적' 기록의 작성자는 엔진이 주지 않아 보이지 않습니다.",
                          sections: sections.isEmpty ? [FormSection("", [.info("다른 곳이 없습니다")])] : sections), animated: true)
    }
    func goToChange(_ i: Int) {
        guard fx.changes.indices.contains(i) else { return }
        fx.changeIndex = i
        let c = fx.changes[i]
        if let at = c.at { editor?.go(to: at, length: c.kind == .removed ? 0 : UInt32(c.new.unicodeScalars.count)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.say("\(i + 1)/\(self?.fx.changes.count ?? 0) \(c.kind.rawValue)" + (c.old.isEmpty ? "" : " — 전: \(c.old.prefix(40))"))
        }
    }
    func stepChange(_ step: Int) {
        guard !fx.changes.isEmpty else { say("먼저 '변경 표시'나 '문서 비교'를 하십시오"); return }
        goToChange((fx.changeIndex < 0 ? (step > 0 ? 0 : fx.changes.count - 1) : fx.changeIndex + step + fx.changes.count) % fx.changes.count)
    }

    func reviewFeature(_ id: String) -> Bool {
        switch id {
        case "IN-04", "IN-25": presentBookmarks()
        case "IN-06", "RV-09": addMemo()
        case "IN-07": presentDateTime()
        case "IN-09", "ED-22": if needCaret() { presentSymbols() }
        case "IN-16": insertNumber("table")
        case "IN-17": presentLink()
        case "IN-22", "RV-11": presentMemoShape()
        case "IN-23": presentAuthor()
        case "IN-24":
            FeatureStore.showMemos.toggle()
            say("메모 표시: " + (FeatureStore.showMemos ? "보임" : "숨김"))
            reloadOverlayData()
        case "RV-01": toggleChanges()
        case "RV-03": presentMemos()
        case "RV-04": presentCompare()
        case "RV-07.prev": stepChange(-1)
        case "RV-07.next": stepChange(1)
        case "RV-08": presentChanges()
        case "RV-10": presentMemos(delete: true)
        case "RV-12", "TL-03": presentCorrections()
        default: return false
        }
        return true
    }
}
