import UIKit

/// 쪽 — PG.
extension DocumentViewerViewController {
    static let papers: [(String, Double, Double)] = [
        ("A4", 210, 297), ("A3", 297, 420), ("A5", 148, 210), ("A6", 105, 148), ("B4 (JIS)", 257, 364), ("B5 (JIS)", 182, 257),
        ("레터", 215.9, 279.4), ("리걸", 215.9, 355.6), ("16절", 188, 258), ("8절", 258, 376), ("엽서", 100, 148),
    ]
    static let numberFormats: [(String, Any)] = ["1, 2, 3", "①, ②, ③", "I, II, III", "i, ii, iii", "A, B, C", "a, b, c", "Ⓐ, Ⓑ, Ⓒ", "ⓐ, ⓑ, ⓒ", "가, 나, 다", "㉮, ㉯, ㉰", "ㄱ, ㄴ, ㄷ", "㉠, ㉡, ㉢", "일, 이, 삼", "一, 二, 三"].enumerated().map { ($0.element, $0.offset) }
    static let applies: [(String, Any)] = [("양쪽 모두", 0), ("짝수 쪽", 1), ("홀수 쪽", 2)]

    /// 구역 정보를 읽어 창을 연다.
    func withPage(_ body: @escaping (JSONValue) -> Void) {
        guard needCaret(), let editor else { return }
        editor.ask("page", scope: .caret) { if let a = $0 { body(a) } }
    }
    func pageOp(_ name: String, _ args: [String: Any], note: String? = nil) { editor?.op(name, args, scope: .caret, note: note) }

    /// 용지·여백·제본·홀짝(PG-01·02·03·20·21·30·32) — 바꾸는 즉시 문서에 보인다.
    func presentPaper(section first: Int = 0) {
        withPage { [weak self] a in
            guard let self else { return }
            var v = a["page"].object
            v["all"] = a["sections"].int == 1
            let w = a["page"]["width"].number ?? 0, h = a["page"]["height"].number ?? 0
            let mm = FormUnit.mm.perUnit
            v["paper"] = Self.papers.firstIndex { abs($0.1 * mm - min(w, h)) < 200 && abs($0.2 * mm - max(w, h)) < 200 } ?? -1
            func m(_ k: String, _ t: String) -> FormRow { .number("margin\(k)", t, .mm, 0...200, step: 1) }
            var sections = [
                FormSection("용지", [.choice("paper", "종류", Self.papers.enumerated().map { ("\($0.element.0) \(FormUnit.mm.text($0.element.1 * mm))×\(FormUnit.mm.text($0.element.2 * mm))", $0.offset) } + [("사용자 정의", -1)]),
                                    .number("width", "너비", .mm, 30...1200), .number("height", "높이", .mm, 30...1200), .choice("landscape", "방향", [("세로", false), ("가로", true)])]),
                FormSection("여백", [m("Top", "위"), m("Bottom", "아래"), m("Left", "왼쪽"), m("Right", "오른쪽"), m("Header", "머리말"), m("Footer", "꼬리말"), m("Gutter", "제본")]),
                FormSection("제본·적용", [.choice("binding", "제본 모양", [("한쪽", 0), ("맞쪽(홀짝 여백 바꿈)", 1), ("위로 넘기기", 2)]),
                                     .choice("all", "적용 범위", [("이 구역만", false), ("문서 전체", true)]), .info("여백 안내선", "보기 → 눈금자 창에서 켭니다")]),
            ]
            if first > 0 { sections.insert(sections.remove(at: first), at: 0) }
            let send: ([String: Any]) -> Void = { [weak self] c in
                var c = c
                c["paper"] = nil
                let all = c.removeValue(forKey: "all") as? Bool ?? (v["all"] as? Bool ?? false)
                if !c.isEmpty { self?.pageOp("pageDef", ["props": c, "all": all]) }
            }
            let form = FormSheet("용지·여백", message: "구역 \(a["sections"].int ?? 1)개", sections: sections, values: v) { c, _ in send(c) }
            form.livePreview = send
            form.undoPreview = { [weak self] in self?.editor?.undo() }
            form.onChange = { s, key in
                guard key == "paper" else { return }
                let i = Int(s.number("paper"))
                if Self.papers.indices.contains(i) { s.set("width", Int(Self.papers[i].1 * mm)); s.set("height", Int(Self.papers[i].2 * mm)) }
            }
            self.present(form, animated: true)
        }
    }

    /// 구역 설정(PG-13·24·37).
    func presentSection() {
        withPage { [weak self] a in
            guard let self else { return }
            self.present(FormSheet("구역", message: "이 문서는 구역 \(a["sections"].int ?? 1)개", sections: [
                FormSection("나누기", [.run("여기서 구역 나누기") { [weak self] _ in self?.pageOp("sectionSplit", [:], note: "구역을 나눴습니다") },
                                    .run("앞 구역과 합치기") { [weak self] _ in self?.pageOp("sectionMerge", [:], note: "앞 구역과 합쳤습니다") }]),
                FormSection("시작 번호(0 = 이어서)", [.number("pageNum", "쪽", .plain, 0...9999), .choice("pageNumType", "쪽 번호 시작", [("이어서", 0), ("홀수 쪽부터", 1), ("짝수 쪽부터", 2)]),
                                     .number("pictureNum", "그림", .plain, 0...9999), .number("tableNum", "표", .plain, 0...9999), .number("equationNum", "수식", .plain, 0...9999)]),
                FormSection("첫 쪽에서 감추기", [.toggle("hideHeader", "머리말"), .toggle("hideFooter", "꼬리말"), .toggle("hideMasterPage", "바탕쪽"), .toggle("hideBorder", "쪽 테두리"), .toggle("hideFill", "쪽 배경"), .toggle("hideEmptyLine", "빈 줄 감추기")]),
                FormSection("기타", [.number("defaultTabSpacing", "기본 탭 간격", .mm, 1...100), .choice("all", "적용 범위", [("이 구역만", false), ("문서 전체", true)])]),
            ], values: a["section"].object.merging(["all": false]) { x, _ in x }) { [weak self] c, s in
                var c = c
                c["all"] = nil
                if !c.isEmpty { self?.pageOp("sectionDef", ["props": c, "all": s.flag("all")]) }
            }, animated: true)
        }
    }

    /// 다단(PG-10·27·28).
    func presentColumns() {
        withPage { [weak self] a in
            guard let self else { return }
            let c = a["columns"]
            var v = c.object
            for i in 0..<5 { v["w\(i)"] = 10000 }
            func sections(_ s: (Int, Bool)) -> [FormSection] {
                var out = [FormSection("단", [.number("count", "단 수", .plain, 1...10), .number("spacing", "간격", .mm, 0...100, step: 0.5), .choice("type", "종류", [("일반", 0), ("배분", 1), ("평행", 2)]), .toggle("same", "너비를 같게")]),
                           FormSection("구분선", [.choice("lineType", "종류", FormLists.lines), .choice("lineWidth", "굵기", FormLists.widths), .color("lineColor", "색")])]
                if !s.1 { out.insert(FormSection("단 너비", (0..<min(5, max(1, s.0))).map { .number("w\($0)", "\($0 + 1)단", .mm, 5...300) }), at: 1) }
                return out
            }
            v["lineColor"] = "#000000"
            let form = FormSheet("다단", sections: sections((c["count"].int ?? 1, c["same"].bool)), values: v) { [weak self] _, s in
                let n = Int(s.number("count"))
                var args: [String: Any] = ["count": n, "type": Int(s.number("type")), "spacing": Int(s.number("spacing")),
                                           "line": ["type": Int(s.number("lineType")), "width": Int(s.number("lineWidth")), "color": s.string("lineColor")]]
                if !s.flag("same") { args["widths"] = (0..<min(n, 5)).map { Int(s.number("w\($0)")) } }
                self?.pageOp("columns", args)
            }
            form.onChange = { s, key in if key == "same" || key == "count" { s.replace(sections: sections((Int(s.number("count")), s.flag("same")))) } }
            self.present(form, animated: true)
        }
    }

    /// 머리말·꼬리말(PG-04·22). {쪽}·{총쪽}·{파일} 은 저절로 바뀌는 글.
    func presentHeader(_ header: Bool, apply: Int = 0) {
        guard needCaret(), let editor else { return }
        editor.ask("headerText", ["header": header, "apply": apply], scope: .caret) { [weak self] a in
            guard let self, let a else { return }
            let name = header ? "머리말" : "꼬리말"
            let form = FormSheet(name, message: a["exists"].bool ? "지금 글을 고칩니다" : "아직 없습니다 — 글을 넣고 적용하십시오", sections: [
                FormSection("", [.choice("apply", "넣을 쪽", Self.applies), .text("text", "글", "예: 보고서 {쪽}/{총쪽}"),
                                 .choice("alignment", "정렬", [("왼쪽", "left"), ("가운데", "center"), ("오른쪽", "right"), ("양쪽", "justify")]),
                                 .toggle("line", header ? "아래에 줄 긋기" : "위에 줄 긋기")]),
                FormSection("끼워 넣기", [("쪽 번호", "{쪽}"), ("전체 쪽 수", "{총쪽}"), ("파일 이름", "{파일}")].map { t in .run(t.0, t.1, closes: false) { $0.set("text", $0.string("text") + t.1) } }),
                FormSection("양식", ["쪽 번호 왼쪽", "쪽 번호 가운데", "쪽 번호 오른쪽", "쪽 번호·파일 이름", "파일 이름·쪽 번호", "왼쪽(굵게·밑줄)", "가운데(굵게·밑줄)", "오른쪽(굵게·밑줄)"].enumerated().map { t in
                    .run(t.element) { [weak self] s in self?.pageOp("hfTemplate", ["header": header, "apply": Int(s.number("apply")), "template": t.offset + 1]) }
                }),
                FormSection("감추기·지우기", [.run("이 쪽에서만 감추기") { [weak self] _ in self?.pageOp("pageHide", [header ? "header" : "footer": true]) },
                                       .run("\(name) 지우기") { [weak self] s in self?.pageOp("hfDelete", ["header": header, "apply": Int(s.number("apply"))]) }]),
            ], values: ["apply": apply, "text": a["text"].text, "alignment": header ? "right" : "center", "line": false]) { [weak self] c, s in
                var para: [String: Any] = ["alignment": s.string("alignment")]
                if s.flag("line") {
                    let none: [String: Any] = ["type": 0, "width": 0, "color": "#000000"], solid: [String: Any] = ["type": 1, "width": 3, "color": "#000000"]
                    para.merge(["borderLeft": none, "borderRight": none, "borderTop": header ? none : solid, "borderBottom": header ? solid : none]) { $1 }
                }
                let at = Int(s.number("apply"))
                if c["text"] != nil || !a["exists"].bool || at != apply {
                    self?.pageOp("hfText", ["header": header, "apply": at, "text": s.string("text"), "para": para], note: "\(name)을 넣었습니다")
                } else { self?.pageOp("hfPara", ["header": header, "apply": at, "props": para]) }
            }
            form.onChange = { [weak self] s, key in
                guard key == "apply" else { return }
                self?.editor?.ask("headerText", ["header": header, "apply": Int(s.number("apply"))], scope: .caret) { b in if let b { s.set("text", b["text"].text) } }
            }
            self.present(form, animated: true)
        }
    }

    /// 쪽 번호(PG-05·06·07·29).
    func presentPageNumber() {
        withPage { [weak self] a in
            guard let self else { return }
            let n = a["number"]
            self.present(FormSheet("쪽 번호", sections: [
                FormSection("", [.choice("position", "위치", [("없음", 0), ("왼쪽 위", 1), ("가운데 위", 2), ("오른쪽 위", 3), ("왼쪽 아래", 4), ("가운데 아래", 5), ("오른쪽 아래", 6), ("바깥쪽 위", 7), ("바깥쪽 아래", 8), ("안쪽 위", 9), ("안쪽 아래", 10)]),
                                 .choice("format", "모양", Self.numberFormats), .toggle("dash", "줄표 넣기 (- 1 -)"), .choice("all", "적용 범위", [("이 구역만", false), ("문서 전체", true)])]),
                FormSection("번호 바꾸기", [.run("새 번호로 시작…") { [weak self] _ in self?.presentNewNumber() }, .run("이 쪽에서 감추기…") { [weak self] _ in self?.presentPageHide() }]),
            ], values: ["position": n["position"].int ?? 5, "format": n["format"].int ?? 0, "dash": n["dash"].isNull ? true : n["dash"].bool, "all": true]) { [weak self] _, s in
                self?.pageOp("pageNumber", ["position": Int(s.number("position")), "format": Int(s.number("format")), "dash": s.flag("dash"), "all": s.flag("all")])
            }, animated: true)
        }
    }
    func presentNewNumber() {
        guard needCaret() else { return }
        present(UIAlertController.ask("새 번호로 시작", message: "이 쪽부터 쓸 번호", [("번호", "1")]) { [weak self] t in
            self?.pageOp("newNumber", ["start": Int(t[0]) ?? 1], note: "이 쪽부터 \(Int(t[0]) ?? 1)쪽입니다")
        }, animated: true)
    }
    func presentPageHide() {
        guard needCaret() else { return }
        let keys = [("number", "쪽 번호"), ("header", "머리말"), ("footer", "꼬리말"), ("master", "바탕쪽"), ("border", "쪽 테두리"), ("fill", "쪽 배경")]
        present(FormSheet("이 쪽에서 감추기", sections: [FormSection("", keys.map { .toggle($0.0, $0.1) })], values: ["number": true]) { [weak self] _, s in
            self?.pageOp("pageHide", Dictionary(uniqueKeysWithValues: keys.map { ($0.0, s.flag($0.0)) }))
        }, animated: true)
    }

    /// 쪽 테두리·배경(PG-08·23·35·36).
    func presentPageBorder() {
        withPage { [weak self] a in
            guard let self else { return }
            func gap(_ k: String, _ t: String) -> FormRow { .number("spacing\(k)", t, .mm, 0...100, step: 0.5) }
            var v = a["border"].object
            v["all"] = false
            self.present(FormSheet("쪽 테두리·배경", sections: FormLists.borders() + [
                FormSection("간격", [.choice("basis", "기준", [("종이", "paper"), ("쪽(본문)", "page")]), gap("Left", "왼쪽"), gap("Right", "오른쪽"), gap("Top", "위"), gap("Bottom", "아래"), .toggle("headerInside", "머리말 포함"), .toggle("footerInside", "꼬리말 포함")]),
                FormSection("적용", [.choice("applyPage", "쪽", [("모든 쪽", "all"), ("첫 쪽 빼고", "exceptFirst")]), .choice("all", "범위", [("이 구역만", false), ("문서 전체", true)])]),
                FormSection("배경", [.run("배경 색·무늬·그림·투명도…") { [weak self] _ in self?.presentFill("쪽 배경") { [weak self] f in self?.pageOp("pageBorder", f.merging(["props": [String: Any]()]) { x, _ in x }) } }]),
            ], values: v) { [weak self] c, s in
                var c = c
                c["all"] = nil
                if !c.isEmpty { self?.pageOp("pageBorder", ["props": c, "all": s.flag("all")]) }
            }, animated: true)
        }
    }

    /// 바탕쪽(PG-09·24·37).
    func presentMasters() {
        withPage { [weak self] a in
            guard let self else { return }
            func name(_ m: JSONValue) -> String {
                let n = m["applyTo"].int ?? 0
                return m["pageNumber"].int.map { "\($0)쪽" } ?? (m["isExtension"].bool ? "마지막 쪽" : ["양쪽", "짝수 쪽", "홀수 쪽"][min(2, max(0, n % 16))])
            }
            let list = a["masters"]["masterPages"].array
            let rows = list.enumerated().map { i, m -> FormRow in
                .run("\(name(m)) 바탕쪽", "고치기·지우기") { [weak self] _ in
                    guard let self else { return }
                    let raw = m["applyTo"].int ?? i, apply = raw < 16 ? raw + 16 : raw
                    self.present(UIAlertController.pick("바탕쪽", ["글 고치기", "지우기(물려받지 않게)"]) { [weak self] k in
                        if k == 1 { self?.pageOp("masterDelete", ["apply": apply]); return }
                        self?.present(UIAlertController.ask("바탕쪽 글", [("글", "")]) { [weak self] t in self?.pageOp("masterText", ["apply": apply, "text": t[0], "para": ["alignment": "center"]]) }, animated: true)
                    }, animated: true)
                }
            }
            self.present(FormSheet("바탕쪽", message: "본문 뒤에 되풀이해 나오는 쪽입니다", sections: [
                FormSection("지금 있는 것", rows.isEmpty ? [.info("없음")] : rows),
                FormSection("새로 만들기", [.choice("kind", "쓰일 쪽", [("양쪽", 0), ("짝수 쪽", 1), ("홀수 쪽", 2), ("마지막 쪽", 3), ("정한 쪽", 4)]), .number("page", "쪽 번호(정한 쪽일 때)", .plain, 1...9999), .text("text", "글", "예: 대외비"), .toggle("overlap", "기본 바탕쪽과 겹치기")]),
                FormSection("이 쪽만 빼기", [.run("이 쪽에는 바탕쪽을 쓰지 않기") { [weak self] _ in self?.pageOp("pageHide", ["master": true]) }]),
            ], values: ["kind": 0, "page": 1, "text": "", "overlap": true]) { [weak self] _, s in
                let k = Int(s.number("kind"))
                let options: [String: Any] = k < 3 ? ["applyTo": k] : (k == 3 ? ["kind": "last", "overlap": s.flag("overlap")] : ["kind": "page", "pageNumber": Int(s.number("page")), "overlap": s.flag("overlap")])
                self?.pageOp("masterCreate", ["options": options, "text": s.string("text"), "para": ["alignment": "center"]], note: "바탕쪽을 만들었습니다")
            }, animated: true)
        }
    }

    // MARK: 각주·미주

    func insertNote(end: Bool) {
        guard needCaret() else { return }
        let name = end ? "미주" : "각주"
        present(UIAlertController.ask("\(name) 넣기", [("\(name) 글", "")]) { [weak self] t in
            self?.editor?.op("note", ["end": end, "text": t[0]], scope: .caret, note: "\(name)를 넣었습니다")
        }, animated: true)
    }

    /// 각주·미주 목록·참조(IN-12).
    func presentNotes(reference: Bool = false) {
        editor?.ask("notes") { [weak self] a in
            guard let self, let list = a?.array else { return }
            guard !list.isEmpty else { self.say("각주·미주가 없습니다"); return }
            var counts = [false: 0, true: 0]
            let rows = list.map { n -> FormRow in
                let end = n["end"].bool
                counts[end, default: 0] += 1
                let title = "\(end ? "미주" : "각주") \(counts[end]!)"
                return .run(title, String(n["text"].text.prefix(30))) { [weak self] _ in
                    guard let self else { return }
                    if reference { self.editor?.insert("\(title)"); return }
                    let ref: [String: Any] = ["s": n["s"].int ?? 0, "p": n["p"].int ?? 0, "c": n["c"].int ?? 0]
                    self.present(UIAlertController.pick(title, ["글 고치기", "본문 자리로 가기", "지우기"]) { [weak self] k in
                        guard let self else { return }
                        switch k {
                        case 0: self.present(UIAlertController.ask(title, [("글", n["text"].text)]) { [weak self] t in self?.editor?.op("noteText", ["obj": ref, "text": t[0]], quiet: true) }, animated: true)
                        case 1: if let at = n["at"].position { self.editor?.go(to: at) }
                        default: self.editor?.op("noteDelete", ["obj": ref], quiet: true, note: "지웠습니다")
                        }
                    }, animated: true)
                }
            }
            self.present(FormSheet(reference ? "각주 참조 넣기" : "각주·미주", message: reference ? "고른 번호를 캐럿 자리에 넣습니다. 번호가 바뀌면 다시 넣으십시오" : "", sections: [FormSection("\(list.count)개", rows)]), animated: true)
        }
    }

    /// 각주·미주 모양(PG-16·25·26).
    func presentNoteShape(end: Bool) {
        withPage { [weak self] a in
            guard let self else { return }
            let formats: [(String, Any)] = [("1, 2, 3", "digit"), ("①, ②, ③", "circledDigit"), ("I, II, III", "upperRoman"), ("i, ii, iii", "lowerRoman"), ("A, B, C", "upperAlpha"), ("a, b, c", "lowerAlpha"), ("가, 나, 다", "hangulSyllable"), ("기호 직접 정하기", "userChar")]
            var v = a[end ? "endnote" : "footnote"].object
            v["all"] = true
            self.present(FormSheet(end ? "미주 모양" : "각주 모양", sections: [
                FormSection("번호", [.choice("numberFormat", "모양", formats), .text("userChar", "기호", "*"), .text("prefixChar", "앞 글자"), .text("suffixChar", "뒤 글자", ")"), .number("startNumber", "시작 번호", .plain, 1...9999),
                                   .choice("numbering", "번호 매기기", end ? [("이어서", "continue"), ("구역마다 새로", "restartSection")] : [("이어서", "continue"), ("구역마다 새로", "restartSection"), ("쪽마다 새로", "restartPage")])]),
                FormSection("자리", [.choice("placement", "위치", end ? [("문서 끝", "documentEnd"), ("구역 끝", "sectionEnd")] : [("단마다 따로", "eachColumn"), ("통단으로", "mergedColumn"), ("가장 오른쪽 단", "rightColumn")])]),
                FormSection("구분선", [.toggle("separatorEnabled", "구분선 넣기"), .number("separatorLength", "길이", .mm, 0...300), .choice("separatorLineType", "종류", FormLists.lines), .choice("separatorLineWidth", "굵기", FormLists.widths), .color("separatorColor", "색"),
                                    .number("separatorMarginTop", "위 간격", .mm, 0...50, step: 0.5), .number("separatorMarginBottom", "아래 간격", .mm, 0...50, step: 0.5), .number("noteSpacing", "주석 사이", .mm, 0...50, step: 0.5)]),
                FormSection("적용", [.choice("all", "범위", [("이 구역만", false), ("문서 전체", true)])]),
            ], values: v) { [weak self] c, s in
                var c = c
                c["all"] = nil
                if !c.isEmpty { self?.pageOp("noteShape", ["end": end, "props": c, "all": s.flag("all")]) }
            }, animated: true)
        }
    }

    func presentNoteMenu(end: Bool) {
        present(UIAlertController.pick(end ? "미주" : "각주", ["넣기", "목록·고치기", "모양·번호·구분선"]) { [weak self] i in
            [{ self?.insertNote(end: end) }, { self?.presentNotes() }, { self?.presentNoteShape(end: end) }][i]()
        }, animated: true)
    }

    func pageFeature(_ id: String) -> Bool {
        switch id {
        case "PG-01", "PG-02", "PG-32": presentPaper()
        case "PG-03", "PG-21": presentPaper(section: 1)
        case "PG-20", "PG-30": presentPaper(section: 2)
        case "PG-04.header", "PG-22": presentHeader(true)
        case "PG-04.footer": presentHeader(false)
        case "PG-05", "PG-29": presentPageNumber()
        case "PG-06": presentNewNumber()
        case "PG-07": presentPageHide()
        case "PG-08", "PG-23", "PG-35", "PG-36": presentPageBorder()
        case "PG-09", "PG-24", "PG-37": presentMasters()
        case "PG-10", "PG-27", "PG-28": presentColumns()
        case "PG-11": if needCaret() { pageOp("columnBreak", [:]) }
        case "PG-13": presentSection()
        case "PG-14": presentNoteMenu(end: false)
        case "PG-15": presentNoteMenu(end: true)
        case "PG-16", "PG-25": presentNoteShape(end: false)
        case "PG-26": presentNoteShape(end: true)
        case "PG-31": fx.showBreaks.toggle(); toggle(id, on: fx.showBreaks); refreshOverlays()
        case "IN-12": if needCaret() { presentNotes(reference: true) }
        default: return false
        }
        return true
    }
}
