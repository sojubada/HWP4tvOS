import UIKit

/// 글자·문단·스타일·찾기 — ED·CH·PA·ST.
enum FormLists {
    static let lines: [(String, Any)] = ["없음", "실선", "긴 점선", "점선", "일점쇄선", "이점쇄선", "긴 파선", "원형 점선", "이중선",
        "가는·굵은 이중선", "굵은·가는 이중선", "삼중선", "물결선", "이중 물결선", "입체 굵은 선", "입체 굵은 선(반대)", "입체 가는 선", "입체 가는 선(반대)"]
        .enumerated().map { ($0.element, $0.offset) }
    static let widths: [(String, Any)] = ["0.1mm", "0.12mm", "0.15mm", "0.2mm", "0.25mm", "0.3mm", "0.4mm", "0.5mm", "0.6mm", "0.7mm",
        "1.0mm", "1.5mm", "2.0mm", "3.0mm", "4.0mm", "5.0mm"].enumerated().map { ($0.element, $0.offset) }
    static let shapes: [(String, Any)] = ["실선", "긴 점선", "점선", "일점쇄선", "이점쇄선", "긴 파선", "원형 점선", "이중선",
        "가는·굵은 이중선", "굵은·가는 이중선", "삼중선"].enumerated().map { ($0.element, $0.offset) }
    static let alignments: [(String, Any)] = [("양쪽", "justify"), ("왼쪽", "left"), ("가운데", "center"), ("오른쪽", "right"), ("배분", "distribute"), ("나눔", "split")]
    static let langs = ["한글", "영문", "한자", "일본어", "외국어", "기호", "사용자"]
    static let numbers: [(String, Any)] = ["1, 2, 3", "①, ②, ③", "I, II, III", "i, ii, iii", "A, B, C", "a, b, c", "Ⓐ, Ⓑ, Ⓒ", "ⓐ, ⓑ, ⓒ",
        "가, 나, 다", "㉮, ㉯, ㉰", "ㄱ, ㄴ, ㄷ", "㉠, ㉡, ㉢", "일, 이, 삼", "一, 二, 三", "동그라미 一, 二", "갑, 을, 병", "甲, 乙, 丙"]
        .enumerated().map { ($0.element, $0.offset) }

    static func borders(_ title: String = "테두리") -> [FormSection] {
        [("Left", "왼쪽"), ("Right", "오른쪽"), ("Top", "위"), ("Bottom", "아래")].map { key, name in
            FormSection("\(title) — \(name)", [
                .choice("border\(key).type", "\(name) 선 종류", lines), .choice("border\(key).width", "\(name) 굵기", widths),
                .color("border\(key).color", "\(name) 색"),
            ])
        }
    }
    static let fill = FormSection("배경", [
        .choice("fillType", "채우기", [("없음", "none"), ("단색", "solid")]), .color("fillColor", "배경 색"),
        .choice("patternType", "무늬", [("없음", -1), ("가로줄", 0), ("세로줄", 1), ("오른 빗금", 2), ("왼 빗금", 3), ("십자", 4), ("엇십자", 5)]),
        .color("patternColor", "무늬 색"),
    ])
}

extension DocumentViewerViewController {

    func say(_ text: String) { editNote = text; updateStatus() }

    /// 캐럿이 있어야 하는 기능. 없으면 지금 쪽 처음에 둔다.
    func needCaret() -> Bool {
        guard editor != nil else { say("읽기 전용 문서입니다"); return false }
        if isTextEditing { return true }
        say("캐럿을 먼저 두십시오(Enter 또는 마우스로 누르기)")
        return false
    }
    var hasTextSelected: Bool { !(caretController?.currentSelection?.isCaret ?? true) }

    // MARK: 글자 모양(CH-28·29·30 — 기본·확장·테두리와 배경)

    func presentCharForm(section first: Int = 0) {
        guard let editor, needCaret() else { return }
        guard hasTextSelected || cellBlockMode else { say("글을 먼저 고르십시오(F3 또는 Shift+방향키)"); return }
        editor.loadCharProperties { [weak self] _, raw in
            guard let self, let raw else { return }
            var v = raw.object
            v["spaces"] = FeatureStore.spaces
            v["ratio"] = raw["ratios"][0].int ?? 100
            v["spacing"] = raw["spacings"][0].int ?? 0
            v["offset"] = raw["charOffsets"][0].int ?? 0
            v["relative"] = raw["relativeSizes"][0].int ?? 100
            var sections = [
                FormSection("기본", [
                    .text("fontName", "글꼴"), .number("fontSize", "크기", .pt, 1...4096), .toggle("bold", "굵게"), .toggle("italic", "기울임"),
                    .color("textColor", "글자 색"), .color("shadeColor", "음영 색"),
                    .number("ratio", "장평", .percent, 50...200, step: 5), .number("spacing", "자간", .percent, -50...50),
                    .number("relative", "상대 크기", .percent, 10...250, step: 5), .number("offset", "글자 위치(올림·내림)", .percent, -100...100, step: 5),
                ]),
                FormSection("밑줄·취소선", [
                    .choice("underlineType", "밑줄 위치", [("없음", "None"), ("아래", "Bottom"), ("위", "Top")]),
                    .choice("underlineShape", "밑줄 모양", FormLists.shapes), .color("underlineColor", "밑줄 색"),
                    .toggle("strikethrough", "취소선"), .choice("strikeShape", "취소선 모양", FormLists.shapes), .color("strikeColor", "취소선 색"),
                ]),
                FormSection("확장", [
                    .choice("outlineType", "외곽선", ["없음", "실선", "점선", "굵은 실선", "파선", "일점쇄선", "이점쇄선"].enumerated().map { ($0.element, $0.offset) }),
                    .choice("shadowType", "그림자", [("없음", 0), ("비연속", 1), ("연속", 2)]), .color("shadowColor", "그림자 색"),
                    .number("shadowOffsetX", "그림자 가로", .percent, -100...100, step: 5), .number("shadowOffsetY", "그림자 세로", .percent, -100...100, step: 5),
                    .toggle("emboss", "양각"), .toggle("engrave", "음각"), .toggle("superscript", "위 첨자"), .toggle("subscript", "아래 첨자"),
                    .choice("emphasisDot", "강조점", ["없음", "●", "○", "ˇ", "˜", "･", ":"].enumerated().map { ($0.element, $0.offset) }),
                    .toggle("kerning", "커닝"), .toggle("spaces", "빈칸에도 적용"),
                ]),
            ] + FormLists.borders("글자 테두리") + [FormLists.fill]
            sections.append(FormSection("언어별", [
                .run("언어별 글꼴·자간·장평…", "한글·영문 따로") { [weak self] _ in self?.presentLangForm() },
                .run("기본 모양으로 되돌리기", "Ctrl+\\") { [weak self] _ in self?.editor?.op("clearFormat") },
            ]))
            if first > 0, first < sections.count { sections.insert(sections.remove(at: first), at: 0) }
            let send: ([String: Any]) -> Void = { [weak self] changes in self?.sendChar(changes) }
            let form = FormSheet("글자 모양", sections: sections, values: v) { c, _ in send(c) }
            form.livePreview = send
            form.undoPreview = { [weak self] in self?.editor?.undo() }
            self.present(form, animated: true)
        }
    }

    /// 창의 값 이름을 엔진 이름으로(장평·자간 등은 언어 7칸 배열).
    func sendChar(_ changes: [String: Any]) {
        var c = changes
        if let on = c.removeValue(forKey: "spaces") as? Bool { FeatureStore.spaces = on }
        for (key, array) in [("ratio", "ratios"), ("spacing", "spacings"), ("offset", "charOffsets"), ("relative", "relativeSizes")] {
            if let v = c.removeValue(forKey: key) { c[array] = Array(repeating: v, count: 7) }
        }
        if let line = c["underlineType"] as? String { c["underline"] = line != "None" }
        guard !c.isEmpty else { return }
        editor?.op("charFormat", ["props": c, "skipSpaces": !FeatureStore.spaces])
    }

    /// 한글·영문 글꼴·자간·장평 따로(CH-31·32·33).
    func presentLangForm() {
        guard let editor, needCaret() else { return }
        editor.loadCharProperties { [weak self] _, raw in
            guard let self, let raw else { return }
            var v: [String: Any] = [:]
            var sections: [FormSection] = []
            for i in [0, 1, 2, 5] {
                v["r\(i)"] = raw["ratios"][i].int ?? 100
                v["s\(i)"] = raw["spacings"][i].int ?? 0
                v["f\(i)"] = ""
                sections.append(FormSection(FormLists.langs[i], [
                    .text("f\(i)", "\(FormLists.langs[i]) 글꼴", "그대로"),
                    .number("s\(i)", "\(FormLists.langs[i]) 자간", .percent, -50...50),
                    .number("r\(i)", "\(FormLists.langs[i]) 장평", .percent, 50...200, step: 5),
                ]))
            }
            self.present(FormSheet("언어별 글자 모양", sections: sections, values: v) { c, _ in
                for (key, value) in c {
                    guard let lang = Int(key.dropFirst()) else { continue }
                    switch key.first {
                    case "f": if let n = value as? String, !n.isEmpty { editor.op("langChar", ["key": "fontIds", "langs": [lang], "name": n]) }
                    case "s": editor.op("langChar", ["key": "spacings", "langs": [lang], "value": value])
                    default: editor.op("langChar", ["key": "ratios", "langs": [lang], "value": value])
                    }
                }
            }, animated: true)
        }
    }

    /// 버튼 하나로 켜고 끄는 글자 모양.
    func charQuick(_ id: String) {
        guard let editor, needCaret() else { return }
        guard hasTextSelected || cellBlockMode else { say("글을 먼저 고르십시오"); return }
        editor.loadCharProperties { [weak self] _, raw in
            guard let self, let raw else { return }
            switch id {
            case "CH-07": self.sendChar(["outlineType": (raw["outlineType"].int ?? 0) == 0 ? 1 : 0])
            case "CH-08": self.sendChar(["shadowType": (raw["shadowType"].int ?? 0) == 0 ? 1 : 0, "shadowColor": "#7F7F7F", "shadowOffsetX": 10, "shadowOffsetY": 10])
            case "CH-09":
                self.present(UIAlertController.pick("양각·음각", ["양각", "음각", "없애기"]) { [weak self] i in
                    self?.sendChar(["emboss": i == 0, "engrave": i == 1])
                }, animated: true)
            case "CH-14":
                let list = [50, 70, 80, 90, 95, 100, 110, 120, 150, 200]
                self.present(UIAlertController.pick("장평", list.map { "\($0)%" }) { [weak self] i in self?.sendChar(["ratio": list[i]]) }, animated: true)
            case "CH-15":
                let list = [30, 20, 10, 0, -10, -20, -30]
                self.present(UIAlertController.pick("글자 위치", list.map { $0 == 0 ? "기준선" : ($0 > 0 ? "올림 \($0)%" : "내림 \(-$0)%") }) { [weak self] i in
                    self?.sendChar(["offset": -list[i]])
                }, animated: true)
            case "CH-16":
                self.present(UIAlertController.pick("강조점", ["● 검은 점", "○ 빈 점", "ˇ", "˜", "･ 가운뎃점", ": 쌍점", "없애기"]) { [weak self] i in
                    self?.sendChar(["emphasisDot": i == 6 ? 0 : i + 1])
                }, animated: true)
            default: break
            }
        }
    }

    // MARK: 문단 모양

    /// 읽은 문단 값은 화면 픽셀이다 — 파일 단위(1/200pt)로 바꿔 담는다.
    /// 문단 위·아래 간격만은 엔진이 두 배로 돌려준다(2026-12-29 시뮬레이터: 5pt 를 주면 13.3px). 여백과 같은 셈이면 5pt 가 10pt 로 보인다.
    static func paraValues(_ raw: JSONValue) -> [String: Any] {
        var v = raw.object
        for key in ["marginLeft", "marginRight", "indent", "spacingBefore", "spacingAfter"] {
            v[key] = Int(((raw[key].number ?? 0) * (key.hasPrefix("spacing") ? 75 : 150)).rounded())
        }
        if (raw["lineSpacingType"].string ?? "Percent") != "Percent" { v["lineSpacing"] = Int(((raw["lineSpacing"].number ?? 0) * 150).rounded()) }
        else { v["lineSpacing"] = Int((raw["lineSpacing"].number ?? 160).rounded()) }
        return v
    }

    func presentParaForm(section first: Int = 0) {
        guard let editor, needCaret() else { return }
        editor.loadParaProperties { [weak self] raw in
            guard let self, let raw else { return }
            let v = Self.paraValues(raw)
            let percent = (raw["lineSpacingType"].string ?? "Percent") == "Percent"
            func basic(_ percent: Bool) -> FormSection {
                FormSection("기본", [
                    .choice("alignment", "정렬", FormLists.alignments),
                    .number("marginLeft", "왼쪽 여백", .paraPt, 0...1000, step: 5), .number("marginRight", "오른쪽 여백", .paraPt, 0...1000, step: 5),
                    .number("indent", "첫 줄(＋들여 －내어)", .paraPt, -500...500, step: 5),
                    .choice("lineSpacingType", "줄 간격 기준", [("글자에 따라(%)", "Percent"), ("고정 값", "Fixed"), ("여백만", "SpaceOnly"), ("최소", "Minimum")]),
                    percent ? .number("lineSpacing", "줄 간격", .percent, 0...500, step: 10) : .number("lineSpacing", "줄 간격", .paraPt, 0...500),
                    .number("spacingBefore", "문단 위", .paraPt, 0...500, step: 5), .number("spacingAfter", "문단 아래", .paraPt, 0...500, step: 5),
                ])
            }
            var sections = [
                basic(percent),
                FormSection("쪽 나눔·줄 나눔", [
                    .toggle("widowOrphan", "외톨이 줄 보호"), .toggle("keepLines", "문단 보호(쪽에서 안 나눔)"), .toggle("keepWithNext", "다음 문단과 함께"),
                    .toggle("pageBreakBefore", "문단 앞에서 쪽 나눔"),
                    .choice("koreanBreakUnit", "한글 줄 나눔", [("어절", 0), ("글자", 1)]),
                    .choice("englishBreakUnit", "영어 줄 나눔", [("단어", 0), ("하이픈", 1), ("글자", 2)]),
                    .toggle("autoSpaceKrEn", "한글·영어 사이 띄움"), .toggle("autoSpaceKrNum", "한글·숫자 사이 띄움"), .toggle("singleLine", "한 줄로 입력"),
                    .toggle("fontLineHeight", "글꼴에 어울리는 줄 높이"),
                    .choice("verticalAlign", "세로 정렬", [("글꼴 기준", 0), ("위", 1), ("가운데", 2), ("아래", 3)]),
                ]),
                FormSection("개요·번호", [
                    .choice("headType", "문단 머리", [("없음", "None"), ("개요", "Outline"), ("번호", "Number"), ("글머리표", "Bullet")]),
                    .number("paraLevel", "수준(0부터)", .plain, 0...6),
                ]),
            ] + FormLists.borders("문단 테두리") + [FormLists.fill, FormSection("테두리 옵션", [
                .toggle("borderConnect", "앞뒤 문단 테두리 이어 붙이기"), .toggle("borderIgnoreMargin", "여백 무시"),
                .run("탭 설정…", "\(raw["tabStops"].array.count)개") { [weak self] _ in self?.presentTabForm() },
            ])]
            if first > 0, first < sections.count { sections.insert(sections.remove(at: first), at: 0) }
            let send: ([String: Any]) -> Void = { [weak self] c in if !c.isEmpty { self?.editor?.applyPara(c) } }
            let form = FormSheet("문단 모양", sections: sections, values: v) { c, _ in send(c) }
            form.onChange = { sheet, key in
                guard key == "lineSpacingType" else { return }
                let p = sheet.string(key) == "Percent"
                if p == (sheet.number("lineSpacing") <= 500) { return }
                sheet.set("lineSpacing", p ? 160 : 3200)
                if let i = sheet.sections.firstIndex(where: { $0.title == "기본" }) {
                    var s = sheet.sections
                    s[i] = basic(p)
                    sheet.replace(sections: s)
                }
            }
            form.livePreview = send
            form.undoPreview = { [weak self] in self?.editor?.undo() }
            self.present(form, animated: true)
        }
    }

    /// 탭 설정(PA-07).
    func presentTabForm() {
        guard let editor, needCaret() else { return }
        editor.loadParaProperties { [weak self] raw in
            guard let self, let raw else { return }
            var stops = raw["tabStops"].array.map { ($0["position"].int ?? 0, $0["type"].int ?? 0, $0["fill"].int ?? 0) }
            let types: [(String, Any)] = [("왼쪽", 0), ("오른쪽", 1), ("가운데", 2), ("소수점", 3)]
            func values() -> [String: Any] {
                var v: [String: Any] = ["tabAutoLeft": raw["tabAutoLeft"].bool, "tabAutoRight": raw["tabAutoRight"].bool]
                for (i, s) in stops.enumerated() { v["p\(i)"] = s.0; v["t\(i)"] = s.1; v["f\(i)"] = s.2 }
                return v
            }
            let rows = stops.indices.map { i in
                FormSection("탭 \(i + 1)", [
                    .number("p\(i)", "위치", FormUnit(suffix: "mm", perUnit: 14400 / 25.4, digits: 1), 0...400, step: 5),
                    .choice("t\(i)", "종류", types), .choice("f\(i)", "채움", FormLists.lines),
                    .run("이 탭 지우기", "탭 \(i + 1)") { _ in
                        stops.remove(at: i)
                        editor.applyPara(["tabStops": stops.map { ["position": $0.0, "type": $0.1, "fill": $0.2] }])
                    },
                ])
            }
            let head = FormSection("", [
                .toggle("tabAutoLeft", "내어쓰기 자동 탭"), .toggle("tabAutoRight", "문단 오른쪽 끝 자동 탭"),
                .run("탭 추가", "마지막 탭 + 20mm") { [weak self] _ in
                    stops.append(((stops.map(\.0).max() ?? 0) + Int(20 * 14400 / 25.4), 0, 0))
                    editor.op("paraFormat", ["props": ["tabStops": stops.map { ["position": $0.0, "type": $0.1, "fill": $0.2] }]]) { [weak self] _ in self?.presentTabForm() }
                },
            ])
            self.present(FormSheet("탭 설정", sections: [head] + rows, values: values()) { _, sheet in
                let list = stops.indices.map { ["position": Int(sheet.number("p\($0)")), "type": Int(sheet.number("t\($0)")), "fill": Int(sheet.number("f\($0)"))] }
                editor.applyPara(["tabStops": list, "tabAutoLeft": sheet.flag("tabAutoLeft"), "tabAutoRight": sheet.flag("tabAutoRight")])
            }, animated: true)
        }
    }

    func paraQuick(_ id: String) {
        guard let editor, needCaret() else { return }
        let flags = ["PA-10": ("widowOrphan", "외톨이 줄 보호"), "PA-11": ("keepLines", "문단 보호"), "PA-12": ("keepWithNext", "다음 문단과 함께"),
                     "PA-16": ("pageBreakBefore", "문단 앞 쪽 나눔")]
        switch id {
        case "PA-02":
            present(UIAlertController.pick("정렬", ["배분 정렬", "나눔 정렬"]) { editor.applyPara(["alignment": $0 == 0 ? "distribute" : "split"]) }, animated: true)
        case "PA-19":
            present(UIAlertController.pick("개요 번호", (1...7).map { "\($0)수준" } + ["개요 없애기"]) { i in
                editor.applyPara(i == 7 ? ["headType": "None"] : ["headType": "Outline", "paraLevel": i])
            }, animated: true)
        case "PA-20.up", "PA-20.down": stepLevel(id == "PA-20.up" ? -1 : 1)
        case "PA-26":
            present(UIAlertController.pick("문단 번호", ["앞 번호에 이어", "이전 번호 목록에 이어", "1부터 새로 시작", "시작 번호 넣기…"]) { [weak self] i in
                guard i == 3 else { editor.op("numbering", ["mode": i, "start": 1]); return }
                self?.present(UIAlertController.ask("시작 번호", [("번호", "1")]) { editor.op("numbering", ["mode": 2, "start": Int($0[0]) ?? 1]) }, animated: true)
            }, animated: true)
        case "PA-25":
            present(UIAlertController.pick("첫 글자 장식", (2...5).map { "\($0)줄 크기" }) { editor.op("dropCap", ["lines": $0 + 2]) }, animated: true)
        case "PA-28":
            pickFile(["png", "jpg", "jpeg", "gif", "bmp"], "글머리표 그림") { editor.op("bulletPicture", ["file": $0.path]) }
        case "PA-29":
            FeatureStore.autoIndent.toggle()
            toggle("PA-29", on: FeatureStore.autoIndent)
            say("들여쓰기 자동: " + (FeatureStore.autoIndent ? "켬 — 새 문단의 첫 줄을 10pt 들여 씁니다" : "끔"))
        default:
            guard let (key, name) = flags[id] else { return }
            editor.loadParaProperties { [weak self] raw in
                let on = !(raw?[key].bool ?? false)
                editor.op("paraFormat", ["props": [key: on]], note: "\(name): " + (on ? "켬" : "끔"))
                _ = self
            }
        }
    }

    /// 개요·번호 수준 올리기·내리기(PA-20).
    func stepLevel(_ delta: Int) {
        guard let editor else { return }
        editor.loadParaProperties { [weak self] raw in
            guard let raw, (raw["headType"].string ?? "None") != "None" else { self?.say("개요·번호·글머리표 문단에서만 수준을 바꿉니다"); return }
            let level = min(max((raw["paraLevel"].int ?? 0) + delta, 0), 6)
            editor.op("paraFormat", ["props": ["paraLevel": level]], note: "\(level + 1)수준")
        }
    }

    // MARK: 스타일

    /// 스타일 목록(ST-01·02·07) — 고르면 적용.
    func presentStyles(manage: Bool = false) {
        guard let editor, manage || needCaret() else { return }
        editor.ask("styles", scope: .caret) { [weak self] answer in
            guard let self, let answer else { return }
            let current = answer["current"].int
            let keys = FeatureStore.styleKeys
            let styles = answer["styles"].array
            func rows(_ type: Int) -> [FormRow] {
                styles.filter { ($0["type"].int ?? 0) == type }.map { s in
                    let id = s["id"].int ?? 0, name = s["name"].text
                    let key = keys.first { $0.value == name }.map { "Alt+\($0.key) · " } ?? ""
                    let c = s["char"]
                    let look = "\(c["fontName"].string ?? c["fontFamily"].text) \(FormUnit.pt.text(c["fontSize"].number ?? 1000))" + (c["bold"].bool ? " 굵게" : "")
                    return .run((id == current ? "✓ " : "") + name, key + look) { [weak self] _ in
                        if manage { self?.presentStyleActions(id, name, s, styles) } else {
                            editor.op("styleApply", ["id": id], note: "스타일 \(name)")
                        }
                    }
                }
            }
            var sections = [FormSection("문단 스타일", rows(0)), FormSection("글자 스타일", rows(1))].filter { !$0.rows.isEmpty }
            sections.append(FormSection("관리", [
                .run("지금 모양으로 새 스타일…", "캐럿 자리의 글자·문단 모양") { [weak self] _ in self?.presentNewStyle() },
                manage ? .run("적용 목록 보기") { [weak self] _ in self?.presentStyles() }
                    : .run("고치기·지우기·단축키…") { [weak self] _ in self?.presentStyles(manage: true) },
            ]))
            self.present(FormSheet(manage ? "스타일 관리" : "스타일", message: manage ? "고칠 스타일을 고르십시오" : "", sections: sections), animated: true)
        }
    }

    func presentNewStyle() {
        guard let editor, needCaret() else { return }
        present(FormSheet("새 스타일", message: "캐럿 자리의 모양을 그대로 담습니다", sections: [FormSection("", [
            .text("name", "이름", "예: 본문 강조"), .text("englishName", "영문 이름", "없어도 됨"),
            .choice("type", "종류", [("문단 스타일", 0), ("글자 스타일", 1)]),
        ])], values: ["type": 0, "name": "", "englishName": ""]) { _, s in
            editor.op("styleCreate", ["name": s.string("name"), "englishName": s.string("englishName"), "type": Int(s.number("type"))],
                      note: "스타일 '\(s.string("name"))' 을 만들었습니다")
        }, animated: true)
    }

    func presentStyleActions(_ id: Int, _ name: String, _ style: JSONValue, _ styles: [JSONValue]) {
        guard let editor else { return }
        let next = styles.first(where: { $0["id"].int == style["next"].int })?["name"].text ?? ""
        let key = FeatureStore.styleKeys.first(where: { $0.value == name }).map { "Alt+\($0.key)" } ?? "없음"
        var rows: [FormRow] = [
            .run("모양 고치기…", "글자·문단") { [weak self] _ in self?.presentStyleEdit(id, name) },
            .run("캐럿 자리 모양으로 바꾸기") { _ in editor.op("styleUpdate", ["id": id, "fromCaret": true], note: "스타일 '\(name)' 을 고쳤습니다") },
            .run("이름 바꾸기…") { [weak self] _ in
                self?.present(UIAlertController.ask("스타일 이름", [("이름", name)]) { editor.op("styleUpdate", ["id": id, "name": $0[0]]) }, animated: true)
            },
            .run("다음 문단 스타일…", next) { [weak self] _ in
                let list = styles.filter { ($0["type"].int ?? 0) == 0 }
                self?.present(UIAlertController.pick("다음 문단 스타일", list.map { $0["name"].text }) { i in
                    editor.op("styleUpdate", ["id": id, "next": list[i]["id"].int ?? id])
                }, animated: true)
            },
            .run("개요 수준 연결…") { [weak self] _ in
                self?.present(UIAlertController.pick("개요 수준", (1...7).map { "\($0)수준" } + ["연결 안 함"]) { i in
                    let head: [String: Any] = i == 7 ? ["headType": "None"] : ["headType": "Outline", "paraLevel": i]
                    editor.op("styleUpdate", ["id": id, "para": head])
                }, animated: true)
            },
            .run("단축키 지정…", key) { [weak self] _ in
                self?.present(UIAlertController.pick("단축키", (1...9).map { "Alt+\($0)" } + ["없애기"]) { i in
                    var keys = FeatureStore.styleKeys.filter { $0.value != name }
                    if i < 9 { keys["\(i + 1)"] = name }
                    FeatureStore.styleKeys = keys
                    self?.say(i < 9 ? "Alt+\(i + 1) = \(name)" : "단축키를 없앴습니다")
                }, animated: true)
            },
        ]
        if id != 0 {
            rows.append(.run("지우기", "쓰던 글은 바탕글로") { [weak self] _ in
                self?.present(UIAlertController.confirm("스타일 지우기", "'\(name)' 을 지웁니다. 이 스타일을 쓰던 문단은 바탕글이 됩니다.", ok: "지우기") {
                    editor.op("styleDelete", ["id": id], note: "스타일 '\(name)' 을 지웠습니다")
                }, animated: true)
            })
        }
        present(FormSheet(name, message: "스타일 관리", sections: [FormSection("", rows)]), animated: true)
    }

    func presentStyleEdit(_ id: Int, _ name: String) {
        guard let editor else { return }
        editor.ask("styleDetail", ["id": id]) { [weak self] d in
            guard let self, let d else { return }
            var v: [String: Any] = [:]
            for (k, x) in FormSheet.flatten(d["char"].object) { v["c_\(k)"] = x }
            for (k, x) in Self.paraValues(d["para"]) { v["p_\(k)"] = x }
            self.present(FormSheet("스타일 — \(name)", sections: [
                FormSection("글자", [.text("c_fontName", "글꼴"), .number("c_fontSize", "크기", .pt, 1...4096), .toggle("c_bold", "굵게"),
                                   .toggle("c_italic", "기울임"), .color("c_textColor", "글자 색")]),
                FormSection("문단", [.choice("p_alignment", "정렬", FormLists.alignments), .number("p_lineSpacing", "줄 간격", .percent, 50...500, step: 10),
                                   .number("p_marginLeft", "왼쪽 여백", .paraPt, 0...500, step: 5), .number("p_indent", "첫 줄", .paraPt, -200...200, step: 5),
                                   .number("p_spacingBefore", "문단 위", .paraPt, 0...200, step: 5), .number("p_spacingAfter", "문단 아래", .paraPt, 0...200, step: 5)]),
            ], values: v) { c, _ in
                var char: [String: Any] = [:], para: [String: Any] = [:]
                for (k, x) in c { if k.hasPrefix("c_") { char[String(k.dropFirst(2))] = x } else { para[String(k.dropFirst(2))] = x } }
                editor.op("styleUpdate", ["id": id, "char": char, "para": para], note: "스타일 '\(name)' 을 고쳤습니다")
            }, animated: true)
        }
    }

    /// Alt+1~9(ST-10).
    func applyStyleKey(_ digit: String) -> Bool {
        guard let editor, let name = FeatureStore.styleKeys[digit] else { return false }
        editor.ask("styles", scope: .caret) { [weak self] a in
            guard let id = a?["styles"].array.first(where: { $0["name"].string == name })?["id"].int else { self?.say("이 문서에 '\(name)' 스타일이 없습니다"); return }
            editor.op("styleApply", ["id": id], note: "스타일 \(name)")
        }
        return true
    }

    // MARK: 찾기 확장

    /// 정규식 찾기·바꾸기(ED-15).
    func presentRegexFind() {
        guard let editor else { return }
        present(UIAlertController.ask("정규식 찾기", message: "예: [0-9]+원 · 바꿀 글은 비우면 찾기만 합니다($1 = 첫 묶음)",
                                      [("정규식", fx.lastPattern), ("바꿀 글(비우면 찾기만)", "")], ok: "찾기") { [weak self] t in
            guard let self, !t[0].isEmpty else { return }
            self.fx.lastPattern = t[0]
            guard let regex = try? NSRegularExpression(pattern: t[0]) else { self.say("정규식이 맞지 않습니다: \(t[0])"); return }
            editor.ask("paragraphs") { [weak self] list in
                guard let self, let list else { return }
                var hits: [(RhwpTextPosition, Int)] = []
                var items: [[String: Any]] = []
                for p in list.array {
                    let text = p["text"].text, whole = NSRange(text.startIndex..., in: text)
                    for m in regex.matches(in: text, range: whole) where m.range.length > 0 {
                        guard let r = Range(m.range, in: text), var at = p["at"].position else { continue }
                        at.scalarOffset = UInt32(text[..<r.lowerBound].unicodeScalars.count)
                        let length = text[r].unicodeScalars.count
                        hits.append((at, length))
                        if !t[1].isEmpty {
                            var o = p["at"].object
                            o["scalarOffset"] = Int(at.scalarOffset)
                            items.append(["at": o, "length": length, "text": regex.replacementString(for: m, in: text, offset: 0, template: t[1])])
                        }
                    }
                }
                guard !hits.isEmpty else { self.say("찾지 못했습니다: \(t[0])"); return }
                if t[1].isEmpty { self.showHits(hits, "정규식") }
                else {
                    self.present(UIAlertController.confirm("모두 바꾸기", "\(hits.count)곳을 바꿉니다(되돌리기 한 번으로 돌아갑니다).", ok: "바꾸기") {
                        editor.op("replaceMany", ["items": items], note: "\(hits.count)곳을 바꿨습니다")
                    }, animated: true)
                }
            }
        }, animated: true)
    }

    func showHits(_ hits: [(RhwpTextPosition, Int)], _ what: String) {
        fx.searchHits = hits
        fx.searchIndex = -1
        stepHit(1)
        say("\(what) \(hits.count)곳 — F4 다음 · Shift+F4 이전")
    }

    func stepHit(_ step: Int) {
        guard !fx.searchHits.isEmpty else { say("찾은 곳이 없습니다"); return }
        fx.searchIndex = (fx.searchIndex + step + fx.searchHits.count) % fx.searchHits.count
        let (at, length) = fx.searchHits[fx.searchIndex]
        editor?.go(to: at, length: UInt32(length))
        editNote = "\(fx.searchIndex + 1)/\(fx.searchHits.count)"
    }

    /// 조판 부호 찾기(ED-17).
    func presentMarkFind() {
        let kinds = [("탭", "tab"), ("쪽 나누기", "page"), ("단 나누기", "column"), ("구역 나누기", "section"), ("각주·미주", "note"),
                     ("책갈피", "bookmark"), ("필드(누름틀·링크)", "field"), ("개체", "object")]
        present(UIAlertController.pick("조판 부호 찾기", kinds.map(\.0)) { [weak self] i in
            self?.editor?.ask("marks", ["kind": kinds[i].1]) { a in
                let hits = (a?.array ?? []).compactMap { $0["at"].position }.map { ($0, 0) }
                if hits.isEmpty { self?.say("\(kinds[i].0) 이(가) 없습니다") } else { self?.showHits(hits, kinds[i].0) }
            }
        }, animated: true)
    }

    /// 서식 찾아 바꾸기(ED-16).
    func presentFormatFind() {
        guard let editor else { return }
        editor.loadCharProperties { [weak self] _, raw in
            guard let self else { return }
            let base = raw?.object ?? [:]
            func rows(_ p: String) -> [FormRow] {
                [.text("\(p)fontName", "글꼴"), .number("\(p)fontSize", "크기", .pt, 1...4096), .toggle("\(p)bold", "굵게"), .toggle("\(p)italic", "기울임"),
                 .toggle("\(p)underline", "밑줄"), .color("\(p)textColor", "글자 색"), .color("\(p)shadeColor", "음영 색")]
            }
            var v: [String: Any] = [:]
            for k in ["fontName", "fontSize", "bold", "italic", "underline", "textColor", "shadeColor"] { v["f_\(k)"] = base[k]; v["r_\(k)"] = base[k] }
            func part(_ c: [String: Any], _ p: String) -> [String: Any] {
                Dictionary(uniqueKeysWithValues: c.filter { $0.key.hasPrefix(p) }.map { (String($0.key.dropFirst(2)), $0.value) })
            }
            let form = FormSheet("서식 찾아 바꾸기", message: "값을 바꾼(굵은) 줄만 조건·바꿀 모양이 됩니다. 바꿀 모양이 없으면 찾기만 합니다.",
                                 sections: [FormSection("찾을 서식", rows("f_")), FormSection("바꿀 서식", rows("r_"))], values: v) { [weak self] c, _ in
                let find = part(c, "f_"), set = part(c, "r_")
                guard !find.isEmpty else { self?.say("찾을 서식을 하나 이상 바꾸십시오"); return }
                if set.isEmpty {
                    editor.ask("formatRuns", ["find": find]) { a in
                        let hits = (a?.array ?? []).compactMap { h in h["at"].position.map { ($0, h["length"].int ?? 0) } }
                        if hits.isEmpty { self?.say("그 서식의 글이 없습니다") } else { self?.showHits(hits, "서식") }
                    }
                } else {
                    editor.op("formatReplace", ["find": find, "set": set]) { a in self?.say("서식 \(a?["count"].int ?? 0)곳을 바꿨습니다") }
                }
            }
            form.applyTitle = "찾기·바꾸기"
            self.present(form, animated: true)
        }
    }

    // MARK: 입력 도우미

    /// 상용구(ED-25). 캐럿 앞 낱말이 이름과 같으면 바로 바꿔 넣는다.
    func presentGlossary() {
        guard let editor, needCaret() else { return }
        editor.loadParagraph { [weak self] p in
            guard let self else { return }
            let store = FeatureStore.glossary
            if let p, !self.hasTextSelected {
                let head = String(String.UnicodeScalarView(p.text.unicodeScalars.prefix(Int(p.position.scalarOffset))))
                let word = head.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? ""
                if !word.isEmpty, head.hasSuffix(word), let full = store[word] {
                    var at = p.position
                    at.scalarOffset -= UInt32(word.unicodeScalars.count)
                    editor.go(to: at, length: UInt32(word.unicodeScalars.count))
                    editor.insert(full)
                    self.editNote = "상용구 '\(word)'"
                    return
                }
            }
            var rows = store.keys.sorted().map { k in
                FormRow.run(k, String(store[k]!.prefix(30))) { _ in editor.insert(store[k]!) }
            }
            if rows.isEmpty { rows = [.info("등록한 상용구가 없습니다")] }
            self.present(FormSheet("상용구", message: "이름을 치고 Alt+I 를 누르면 바로 바뀝니다", sections: [FormSection("넣기", rows), FormSection("관리", [
                .run("고른 글을 상용구로 등록…") { [weak self] _ in
                    editor.loadSelectedText { text in
                        self?.present(UIAlertController.ask("상용구 등록", [("이름", ""), ("내용", text)]) { t in
                            guard !t[0].isEmpty, !t[1].isEmpty else { return }
                            FeatureStore.glossary[t[0]] = t[1]
                            self?.say("상용구 '\(t[0])' 을 등록했습니다")
                        }, animated: true)
                    }
                },
                .run("상용구 지우기…") { [weak self] _ in
                    let names = FeatureStore.glossary.keys.sorted()
                    self?.present(UIAlertController.pick("지울 상용구", names) { FeatureStore.glossary[names[$0]] = nil }, animated: true)
                },
            ])]), animated: true)
        }
    }

    /// 빠른 교정 치환표(TL-03·RV-12).
    func presentCorrections() {
        let on = FeatureStore.autoCorrect
        let table = FeatureStore.corrections
        let rows = table.keys.sorted().map { k in
            FormRow.run("\(k)  →  \(table[k]!)", "고르면 지우기") { [weak self] _ in
                self?.present(UIAlertController.confirm("치환 지우기", "\(k) → \(table[k]!)", ok: "지우기") { FeatureStore.corrections[k] = nil; self?.presentCorrections() }, animated: true)
            }
        }
        present(FormSheet("빠른 교정", message: "켜면 빈칸이나 Enter 를 칠 때 앞 낱말을 바꿉니다", sections: [
            FormSection("", [
                .run("빠른 교정: " + (on ? "켬" : "끔"), "고르면 바꿈") { [weak self] _ in
                    FeatureStore.autoCorrect.toggle()
                    self?.toggle("TL-03", on: FeatureStore.autoCorrect)
                    self?.refreshRibbon()
                    self?.say("빠른 교정: " + (FeatureStore.autoCorrect ? "켬" : "끔"))
                },
                .run("자동 대문자: " + (FeatureStore.autoCapital ? "켬" : "끔"), "영문 문장 첫 글자") { [weak self] _ in
                    FeatureStore.autoCapital.toggle()
                    self?.say("자동 대문자: " + (FeatureStore.autoCapital ? "켬" : "끔"))
                },
                .run("치환 추가…") { [weak self] _ in
                    self?.present(UIAlertController.ask("치환 추가", [("틀린 말", ""), ("바꿀 말", "")]) { t in
                        guard !t[0].isEmpty else { return }
                        FeatureStore.corrections[t[0]] = t[1]
                        self?.presentCorrections()
                    }, animated: true)
                },
            ]), FormSection("치환표 \(table.count)개", rows),
        ]), animated: true)
    }

    /// 빈칸·Enter 앞에서 앞 낱말을 고친다. 고칠 것이 없으면 그대로 이어 간다.
    func correctBeforeCaret(then go: @escaping () -> Void) {
        guard let editor, FeatureStore.autoCorrect || FeatureStore.autoCapital, !hasTextSelected else { go(); return }
        editor.finishComposition()
        editor.loadParagraph { p in
            defer { go() }
            guard let p else { return }
            let head = String(String.UnicodeScalarView(p.text.unicodeScalars.prefix(Int(p.position.scalarOffset))))
            guard let word = head.split(whereSeparator: \.isWhitespace).last.map(String.init), head.hasSuffix(word) else { return }
            var fixed = word
            if FeatureStore.autoCorrect { for (a, b) in FeatureStore.corrections.sorted(by: { $0.key.count > $1.key.count }) { fixed = fixed.replacingOccurrences(of: a, with: b) } }
            if FeatureStore.autoCapital, let f = fixed.first, f.isASCII, f.isLowercase {
                let before = head.dropLast(word.count).trimmingCharacters(in: .whitespaces)
                if before.isEmpty || ".!?".contains(before.last!) { fixed = fixed.prefix(1).uppercased() + fixed.dropFirst() }
            }
            guard fixed != word else { return }
            var at = p.position
            let n = UInt32(word.unicodeScalars.count)
            at.scalarOffset -= n
            editor.go(to: at, length: n)
            editor.insert(fixed)
        }
    }

    func presentRecase() {
        guard let editor, hasTextSelected else { say("글을 먼저 고르십시오"); return }
        let modes = [("모두 대문자", "upper"), ("모두 소문자", "lower"), ("대소문자 서로 바꾸기", "toggle"), ("낱말 첫 글자만 대문자", "title")]
        present(UIAlertController.pick("대문자·소문자", modes.map(\.0)) { editor.op("recase", ["mode": modes[$0].1]) }, animated: true)
    }

    /// 덧말(ED-26) · 글자 겹침(ED-24).
    func presentRuby() {
        guard let editor, needCaret() else { return }
        editor.loadSelectedText { [weak self] text in
            self?.present(FormSheet("덧말 넣기", sections: [FormSection("", [
                .text("mainText", "본말"), .text("rubyText", "덧말"), .choice("below", "덧말 자리", [("위", false), ("아래", true)]),
            ])], values: ["mainText": text, "rubyText": "", "below": false]) { _, s in
                editor.op("ruby", ["props": ["mainText": s.string("mainText"), "rubyText": s.string("rubyText"), "below": s.flag("below")]])
            }, animated: true)
        }
    }

    func presentOverlap() {
        guard let editor, needCaret() else { return }
        let shapes = ["글자만", "원", "반전 원", "사각형", "반전 사각형", "삼각형", "반전 삼각형", "해", "마름모", "반전 마름모", "둥근 사각형"]
        present(FormSheet("글자 겹치기", sections: [FormSection("", [
            .text("text", "겹칠 글자", "예: 1"), .choice("shape", "바깥 모양", shapes.enumerated().map { ($0.element, $0.offset) }),
            .number("innerSize", "안쪽 글자 크기", .percent, 50...150, step: 10), .toggle("overlap", "글자끼리 겹치기"),
        ])], values: ["text": "", "shape": 1, "innerSize": 100, "overlap": true]) { _, s in
            // 엔진(한/글)은 크기를 단계로 적는다: -3 이 100%, 한 단계가 10%.
            let size = max(-8, min(2, Int((s.number("innerSize") - 100) / 10) - 3))
            editor.op("overlap", ["props": ["text": s.string("text"), "shape": Int(s.number("shape")), "innerSize": size, "overlap": s.flag("overlap")]])
        }, animated: true)
    }

    /// 날짜·시간(IN-07).
    func presentDateTime() {
        guard let editor, needCaret() else { return }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        let list = ["yyyy년 M월 d일", "yyyy년 M월 d일 EEEE", "yyyy-MM-dd", "yyyy. M. d.", "a h시 m분", "HH:mm", "yyyy-MM-dd HH:mm"].map { p -> String in
            f.dateFormat = p
            return f.string(from: Date())
        }
        present(UIAlertController.pick("날짜·시간", list) { editor.insert(list[$0]) }, animated: true)
    }

    /// 한자 변환(ED-23) — 고른 글, 없으면 캐럿 앞 낱말. 글자마다 고른다.
    func presentHanja() {
        guard let editor, needCaret() else { return }
        editor.loadParagraph { [weak self] p in
            guard let self, let p else { return }
            editor.loadSelectedText { [weak self] picked in
                guard let self else { return }
                let head = String(String.UnicodeScalarView(p.text.unicodeScalars.prefix(Int(p.position.scalarOffset))))
                let word = picked.isEmpty ? (head.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? "") : picked
                guard !word.isEmpty, picked.isEmpty ? head.hasSuffix(word) : true, word.count <= 12 else { self.say("한자로 바꿀 낱말(12자까지) 뒤에 캐럿을 두십시오"); return }
                func put(_ text: String) {
                    if picked.isEmpty {
                        var at = p.position
                        let n = UInt32(word.unicodeScalars.count)
                        at.scalarOffset -= n
                        editor.go(to: at, length: n)
                    }
                    editor.insert(text)
                }
                if word.contains(where: Hanja.isHanja) {
                    let read = Hanja.reading(word)
                    self.present(UIAlertController.pick("한자 → 한글", [read, "\(word)(\(read))"]) { put($0 == 0 ? read : "\(word)(\(read))") }, animated: true)
                    return
                }
                var done = ""
                func next(_ rest: Substring) {
                    guard let ch = rest.first else {
                        let made = done
                        self.present(UIAlertController.pick("넣는 모양", [made, "\(word)(\(made))", "\(made)(\(word))"]) { i in put([made, "\(word)(\(made))", "\(made)(\(word))"][i]) }, animated: true)
                        return
                    }
                    let list = Hanja.candidates(String(ch))
                    guard !list.isEmpty else { done.append(ch); next(rest.dropFirst()); return }
                    self.present(UIAlertController.pick("\(done)[\(ch)]\(rest.dropFirst())", message: "후보 \(list.count)개", list + ["한글 그대로"]) { i in
                        done += i < list.count ? String(list[i].prefix(1)) : String(ch)
                        DispatchQueue.main.async { next(rest.dropFirst()) }
                    }, animated: true)
                }
                let words = Hanja.words(word)
                if words.isEmpty { next(word[...]) } else {
                    self.present(UIAlertController.pick("한자 낱말", words + ["글자마다 고르기"]) { i in
                        if i < words.count { put(words[i]) } else { DispatchQueue.main.async { next(word[...]) } }
                    }, animated: true)
                }
            }
        }
    }

    /// 문서 전체 한자 → 한글.
    func convertAllHanja() {
        guard let editor else { return }
        editor.ask("paragraphs") { [weak self] a in
            var items: [[String: Any]] = []
            for p in a?.array ?? [] {
                let u = Array(p["text"].text.unicodeScalars)
                var i = 0
                while i < u.count {
                    guard Hanja.isHanja(Character(u[i])) else { i += 1; continue }
                    let from = i
                    while i < u.count, Hanja.isHanja(Character(u[i])) { i += 1 }
                    var at = p["at"].object
                    at["scalarOffset"] = from
                    items.append(["at": at, "length": i - from, "text": Hanja.reading(String(String.UnicodeScalarView(u[from..<i])))])
                }
            }
            guard let self else { return }
            guard !items.isEmpty else { self.say("문서에 한자가 없습니다"); return }
            self.present(UIAlertController.confirm("한자를 한글로", "한자 \(items.count)곳을 한글로 바꿉니다(되돌리기 한 번).", ok: "바꾸기") {
                editor.op("replaceMany", ["items": items], note: "한자 \(items.count)곳을 한글로 바꿨습니다")
            }, animated: true)
        }
    }

    func presentBlockCalc() {
        guard let editor else { return }
        if caretInCell { presentTableCalc(); return }
        editor.loadSelectedText { [weak self] text in
            guard let self else { return }
            let numbers = text.components(separatedBy: CharacterSet(charactersIn: "0123456789.,-").inverted)
                .compactMap { Double($0.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "."))) }
            guard !numbers.isEmpty else { self.say("숫자가 든 글을 고르십시오"); return }
            func t(_ v: Double) -> String { let f = NumberFormatter(); f.numberStyle = .decimal; f.maximumFractionDigits = 4; return f.string(from: v as NSNumber) ?? "\(v)" }
            let r = [t(numbers.reduce(0, +)), t(numbers.reduce(0, +) / Double(numbers.count)), t(numbers.reduce(1, *))]
            self.present(UIAlertController.pick("블록 계산 — 숫자 \(numbers.count)개", message: "고르면 고른 글 뒤에 넣습니다", ["합 \(r[0])", "평균 \(r[1])", "곱 \(r[2])"]) { i in
                editor.collapseSelection()
                editor.insert(" " + r[i])
            }, animated: true)
        }
    }
}

/// 문자표(ED-22·IN-09) — 묶음을 고르고 글자를 누른다. 여러 개를 이어서 넣을 수 있다.
final class SymbolPicker: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    static let groups: [(String, String)] = [
        ("기호", "※☆★○●◎◇◆□■△▲▽▼→←↑↓↔〓◁◀▷▶♤♠♡♥♧♣⊙◈▣◐◑▒▤▥▨▧▦▩♨☏☎☜☞¶†‡↕↗↙↖↘♭♩♪♬㉿㈜№㏇™㏂㏘℡®ª"),
        ("괄호·점", "「」『』【】〔〕〈〉《》“”‘’…·‥、。々∥＼～―–"),
        ("단위", "℃℉Å￠￡￥¤‰€㎕㎖㎗ℓ㎘㏄㎣㎤㎥㎦㎙㎚㎛㎜㎝㎞㎟㎠㎡㎢㏊㎍㎎㎏㏏㎈㎉㏈㎧㎨㎰㎱㎲㎳㎴㎵㎶㎷㎸㎹㎀㎁㎂㎃㎄㎺㎻㎼㎽㎾㎿㎐㎑㎒㎓㎔Ω㏀㏁㎊㎋㎌㏖㏅㎭㎮㎯㏛㎩㎪㎫㎬㏝㏐㏓㏃㏉㏜㏆"),
        ("수학", "±×÷≠≤≥∞∴∠⊥⌒∂∇≡≒≪≫√∽∝∵∫∬∈∋⊆⊇⊂⊃∪∩∧∨￢⇒⇔∀∃∮∑∏"),
        ("분수·첨자", "½⅓⅔¼¾⅛⅜⅝⅞⅕⅖⅗⅘⅙⅚¹²³⁴⁵⁶⁷⁸⁹⁰ⁿ₁₂₃₄₅₆₇₈₉₀"),
        ("동그라미", "①②③④⑤⑥⑦⑧⑨⑩⑪⑫⑬⑭⑮㉠㉡㉢㉣㉤㉥㉦㉧㉨㉩㉪㉫㉬㉭㉮㉯㉰㉱㉲㉳㉴㉵㉶㉷㉸㉹㉺㉻ⓐⓑⓒⓓⓔⓕⓖⓗⓘⓙⓚⓛⓜⓝⓞⓟⓠⓡⓢⓣⓤⓥⓦⓧⓨⓩ"),
        ("괄호 문자", "⑴⑵⑶⑷⑸⑹⑺⑻⑼⑽⑾⑿⒀⒁⒂㈀㈁㈂㈃㈄㈅㈆㈇㈈㈉㈊㈋㈌㈍㈎㈏㈐㈑㈒㈓㈔㈕㈖㈗㈘㈙㈚㈛⒜⒝⒞⒟⒠⒡⒢⒣⒤⒥⒦⒧⒨⒩⒪⒫⒬⒭⒮⒯⒰⒱⒲⒳⒴⒵"),
        ("로마자", "ⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅰⅱⅲⅳⅴⅵⅶⅷⅸⅹ"),
        ("그리스", "ΑΒΓΔΕΖΗΘΙΚΛΜΝΞΟΠΡΣΤΥΦΧΨΩαβγδεζηθικλμνξοπρστυφχψω"),
        ("라틴", "ÆÐĦĲĿŁØŒÞŦŊæđðħıĳĸŀłøœßþŧŋŉÀÁÂÃÄÅÇÈÉÊËÌÍÎÏÑÒÓÔÕÖÙÚÛÜÝàáâãäåçèéêëìíîïñòóôõöùúûüý"),
        ("선", "─│┌┐┘└├┬┤┴┼━┃┏┓┛┗┣┳┫┻╋┠┯┨┷┿┝┰┥┸╂"),
        ("일본어", "ぁあぃいぅうぇえぉおかがきぎくぐけげこごさざしじすずせぜそぞただちぢっつづてでとどなにぬねのはばぱひびぴふぶぷへべぺほぼぽまみむめもゃやゅゆょよらりるれろわをんァアィイゥウェエォオカキクケコサシスセソタチツテトナニヌネノハヒフヘホマミムメモヤユヨラリルレロワヲン"),
    ]
    var onPick: ((String) -> Void)?
    private var group = 0
    private let grid = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    private let bar = UIStackView()
    private let made = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        // 문서 아래쪽에 낮게 깔린다 — 넣은 글자가 문서에 들어가는 것을 보며 고른다.
        view.backgroundColor = .clear
        let panel = UIView()
        panel.backgroundColor = HomeStyle.shell
        panel.layer.cornerRadius = HomeStyle.radius
        panel.layer.borderWidth = 2
        panel.layer.borderColor = HomeStyle.accent.withAlphaComponent(0.65).cgColor
        panel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(panel)
        made.text = "문자표 — 누르면 바로 들어갑니다(Esc=닫기)"
        made.textColor = .white
        made.font = .systemFont(ofSize: 24, weight: .semibold)
        bar.axis = .horizontal
        bar.spacing = 10
        for (i, g) in Self.groups.enumerated() {
            let b = UIButton(type: .system)
            b.setTitle(g.0, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 22, weight: .semibold)
            b.addAction(UIAction { [weak self] _ in self?.group = i; self?.grid.reloadData() }, for: .primaryActionTriggered)
            bar.addArrangedSubview(b)
        }
        grid.dataSource = self
        grid.delegate = self
        grid.backgroundColor = .clear
        grid.register(SymbolCell.self, forCellWithReuseIdentifier: "s")
        (grid.collectionViewLayout as? UICollectionViewFlowLayout)?.minimumLineSpacing = 12
        for v in [made, bar, grid] { v.translatesAutoresizingMaskIntoConstraints = false; panel.addSubview(v) }
        NSLayoutConstraint.activate([
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 60), panel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -60),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -20), panel.heightAnchor.constraint(equalToConstant: 440),
            made.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16), made.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 36),
            bar.topAnchor.constraint(equalTo: made.bottomAnchor, constant: 14), bar.leadingAnchor.constraint(equalTo: made.leadingAnchor),
            bar.trailingAnchor.constraint(lessThanOrEqualTo: panel.trailingAnchor, constant: -20),
            grid.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 18), grid.leadingAnchor.constraint(equalTo: made.leadingAnchor),
            grid.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -36), grid.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -14),
        ])
    }
    private var symbols: [String] { Self.groups[group].1.map(String.init) }
    func collectionView(_ c: UICollectionView, numberOfItemsInSection s: Int) -> Int { symbols.count }
    func collectionView(_ c: UICollectionView, cellForItemAt ip: IndexPath) -> UICollectionViewCell {
        let cell = c.dequeueReusableCell(withReuseIdentifier: "s", for: ip)
        (cell as? SymbolCell)?.label.text = symbols[ip.item]
        return cell
    }
    func collectionView(_ c: UICollectionView, layout: UICollectionViewLayout, sizeForItemAt ip: IndexPath) -> CGSize { CGSize(width: 78, height: 78) }
    func collectionView(_ c: UICollectionView, didSelectItemAt ip: IndexPath) {
        onPick?(symbols[ip.item])
        made.text = "넣음: \(symbols[ip.item])"
    }
}

final class SymbolCell: UICollectionViewCell {
    let label = UILabel()
    override init(frame: CGRect) {
        super.init(frame: frame)
        label.frame = contentView.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        label.textAlignment = .center
        label.font = .systemFont(ofSize: 38)
        label.textColor = .white
        contentView.addSubview(label)
        contentView.layer.cornerRadius = 8
        contentView.backgroundColor = UIColor(white: 1, alpha: 0.07)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }
    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        contentView.backgroundColor = isFocused ? .white : UIColor(white: 1, alpha: 0.07)
        label.textColor = isFocused ? .black : .white
    }
}
