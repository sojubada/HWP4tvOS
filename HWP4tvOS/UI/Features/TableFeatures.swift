import UIKit

/// 표 — TB.
extension DocumentViewerViewController {
    func needCell() -> Bool {
        guard editor != nil else { say("읽기 전용 문서입니다"); return false }
        if caretInCell { return true }
        say("표 칸을 먼저 누르십시오")
        return false
    }

    /// 표 기능 하나. 고른 칸(없으면 캐럿 칸)에 한다.
    func tableOp(_ name: String, _ args: [String: Any] = [:], note: String? = nil) {
        guard needCell() else { return }
        editor?.op(name, args, note: note)
    }

    /// 테두리(TB-12·39) — L.
    func presentCellBorder() {
        guard needCell() else { return }
        let which: [(String, Any)] = [("모두", "all"), ("바깥", "outer"), ("안쪽 모두", "inner"), ("안쪽 가로", "innerH"), ("안쪽 세로", "innerV"),
                                      ("위", "top"), ("아래", "bottom"), ("왼쪽", "left"), ("오른쪽", "right")]
        let send: (FormSheet) -> Void = { [weak self] s in
            self?.tableOp("cellBorder", ["which": s.string("which"), "type": Int(s.number("type")), "width": Int(s.number("width")), "color": s.string("color")])
        }
        present(FormSheet("칸 테두리", sections: [FormSection("", [
            .choice("which", "자리", which), .choice("type", "선 종류", FormLists.lines), .choice("width", "굵기", FormLists.widths), .color("color", "색"),
        ]), FormSection("바로 하기", [
            .run("모든 선 지우기") { [weak self] _ in self?.tableOp("cellBorder", ["which": "all", "type": 0, "width": 0, "color": "#000000"]) },
            .run("대각선…") { [weak self] _ in self?.presentCellDiagonal() },
        ])], values: ["which": "all", "type": 1, "width": 1, "color": "#000000"]) { _, s in send(s) }, animated: true)
    }

    /// 대각선(TB-13).
    func presentCellDiagonal() {
        guard needCell() else { return }
        present(FormSheet("칸 대각선", sections: [FormSection("", [
            .choice("diagonalSlash", "／ 대각선", [("없음", 0), ("하나", 2), ("둘", 3), ("셋", 7)]),
            .choice("diagonalBackSlash", "＼ 대각선", [("없음", 0), ("하나", 2), ("둘", 3), ("셋", 7)]),
            .choice("centerLine", "가운데 선", [("없음", 0), ("세로", 1), ("가로", 2), ("십자", 3)]),
            .choice("diagonalLine", "선 종류", FormLists.lines), .choice("diagonalWidth", "굵기", FormLists.widths), .color("diagonalColor", "색"),
        ])], values: ["diagonalSlash": 2, "diagonalBackSlash": 0, "centerLine": 0, "diagonalLine": 1, "diagonalWidth": 1, "diagonalColor": "#000000"]) { [weak self] _, s in
            var props: [String: Any] = ["diagonalColor": s.string("diagonalColor")]
            for k in ["diagonalSlash", "diagonalBackSlash", "centerLine", "diagonalLine", "diagonalWidth"] { props[k] = Int(s.number(k)) }
            self?.tableOp("cellDiagonal", ["props": props])
        }, animated: true)
    }

    /// 채우기 창 — 칸(TB-14)·쪽 배경(PG-08·23·36)·도형(OB-09)이 함께 쓴다.
    func presentFill(_ title: String, _ send: @escaping ([String: Any]) -> Void) {
        present(UIAlertController.pick(title, ["단색", "무늬", "그러데이션", "그림", "배경 없애기"]) { [weak self] kind in
            guard let self else { return }
            let alpha = FormRow.number("alpha", "투명도", .percent, 0...100, step: 5)
            switch kind {
            case 0: self.present(FormSheet(title, sections: [FormSection("단색", [.color("color", "색"), alpha])], values: ["color": "#FFF2CC", "alpha": 0]) { _, s in
                send(["color": s.string("color"), "alpha": Int(s.number("alpha"))]) }, animated: true)
            case 1: self.present(FormSheet(title, sections: [FormSection("무늬", [.color("color", "바탕 색"), .color("patternColor", "무늬 색"),
                .choice("pattern", "무늬", [("가로줄", 0), ("세로줄", 1), ("오른 빗금", 2), ("왼 빗금", 3), ("십자", 4), ("엇십자", 5)]), alpha])],
                values: ["color": "#FFFFFF", "patternColor": "#7F7F7F", "pattern": 2, "alpha": 0]) { _, s in
                send(["color": s.string("color"), "patternColor": s.string("patternColor"), "pattern": Int(s.number("pattern")), "alpha": Int(s.number("alpha"))]) }, animated: true)
            case 2: self.present(FormSheet(title, sections: [FormSection("그러데이션", [.color("a", "시작 색"), .color("b", "끝 색"),
                .choice("type", "모양", [("줄무늬", 1), ("원형", 2), ("원뿔", 3), ("사각", 4)]), .number("angle", "각도", .degree, 0...360, step: 15), alpha])],
                values: ["a": "#BDD7EE", "b": "#FFFFFF", "type": 1, "angle": 90, "alpha": 0]) { _, s in
                send(["gradient": ["type": Int(s.number("type")), "angle": Int(s.number("angle")), "colors": [s.string("a"), s.string("b")]], "alpha": Int(s.number("alpha"))]) }, animated: true)
            case 3: self.pickFile(["png", "jpg", "jpeg", "gif", "bmp"], "배경 그림") { url in
                self.present(UIAlertController.pick("그림 놓기", ["크기에 맞춤", "바둑판으로", "가운데"]) { send(["file": url.path, "mode": ["fit", "tile", "center"][$0]]) }, animated: true)
            }
            default: send(["clearFill": true])
            }
        }, animated: true)
    }

    /// 칸 속성(TB-15·16·28·33·35·크기) · 표 속성(TB-18·19·25).
    func presentCellForm() {
        guard needCell(), let editor else { return }
        editor.ask("table") { [weak self] a in
            guard let self, let a else { return }
            self.present(FormSheet("칸 속성", message: "표 \(a["rows"].int ?? 0)줄 × \(a["cols"].int ?? 0)칸 — 고른 칸 모두에 적용합니다", sections: [
                FormSection("크기", [.number("width", "너비", .mm, 1...1000), .number("height", "높이", .mm, 1...1000)]),
                FormSection("글 자리", [.choice("verticalAlign", "세로 정렬", [("위", 0), ("가운데", 1), ("아래", 2)]), .choice("textDirection", "글자 방향", [("가로", 0), ("세로(눕힘)", 1), ("세로(세움)", 2)])]),
                FormSection("안 여백", [.toggle("applyInnerMargin", "이 칸만 따로"), .number("paddingLeft", "왼쪽", .mm, 0...50, step: 0.5), .number("paddingRight", "오른쪽", .mm, 0...50, step: 0.5),
                                      .number("paddingTop", "위", .mm, 0...50, step: 0.5), .number("paddingBottom", "아래", .mm, 0...50, step: 0.5)]),
                FormSection("성질", [.toggle("isHeader", "제목 칸"), .toggle("cellProtect", "칸 보호"), .toggle("editableInForm", "양식 모드에서 편집"), .text("fieldName", "필드 이름", "없음")]),
            ], values: a["cell"].object) { [weak self] c, _ in
                var c = c
                if c.keys.contains(where: { $0.hasPrefix("padding") }) { c["applyInnerMargin"] = true }
                if !c.isEmpty { self?.tableOp("cellProps", ["props": c]) }
            }, animated: true)
        }
    }

    func presentTableForm(obj: PageObject? = nil) {
        guard let editor, obj != nil || needCell() else { return }
        let base: [String: Any] = obj.map { ["obj": $0.ref] } ?? [:]
        editor.ask("table", base) { [weak self] a in
            guard let self, let a else { return }
            self.present(FormSheet("표 속성", sections: [
                FormSection("쪽 나눔", [.choice("pageBreak", "쪽 경계에서", [("나누지 않음", 0), ("칸을 나눔", 1), ("줄 단위로 나눔", 2)]), .toggle("repeatHeader", "제목 줄 되풀이")]),
                Self.layoutSection,
                FormSection("여백", [.number("cellSpacing", "칸 사이", .mm, 0...20, step: 0.5), .number("paddingLeft", "칸 안 왼쪽", .mm, 0...50, step: 0.5), .number("paddingRight", "칸 안 오른쪽", .mm, 0...50, step: 0.5),
                                   .number("paddingTop", "칸 안 위", .mm, 0...50, step: 0.5), .number("paddingBottom", "칸 안 아래", .mm, 0...50, step: 0.5),
                                   .number("outerLeft", "바깥 왼쪽", .mm, 0...50), .number("outerRight", "바깥 오른쪽", .mm, 0...50), .number("outerTop", "바깥 위", .mm, 0...50), .number("outerBottom", "바깥 아래", .mm, 0...50)]),
            ], values: a["table"].object) { c, _ in
                if !c.isEmpty { var args = base; args["props"] = c; editor.op("tableProps", args, quiet: obj != nil) }
            }, animated: true)
        }
    }

    static let layoutSection = FormSection("배치", [
        .toggle("treatAsChar", "글자처럼 취급"),
        .choice("textWrap", "글과의 어울림", [("어울림", "Square"), ("자리 차지", "TopAndBottom"), ("글 뒤로", "BehindText"), ("글 앞으로", "InFrontOfText"), ("빈틈 채움", "Tight")]),
        .choice("horzRelTo", "가로 기준", [("종이", "Paper"), ("쪽", "Page"), ("단", "Column"), ("문단", "Para")]),
        .choice("horzAlign", "가로 자리", [("왼쪽", "Left"), ("가운데", "Center"), ("오른쪽", "Right"), ("안쪽", "Inside"), ("바깥쪽", "Outside")]),
        .number("horzOffset", "가로 떨어짐", .mm, -500...500),
        .choice("vertRelTo", "세로 기준", [("종이", "Paper"), ("쪽", "Page"), ("문단", "Para")]),
        .choice("vertAlign", "세로 자리", [("위", "Top"), ("가운데", "Center"), ("아래", "Bottom")]),
        .number("vertOffset", "세로 떨어짐", .mm, -500...500),
    ])

    /// 칸 크기 한 걸음(⌃방향, TB-10).
    func resizeCells(dw: Double, dh: Double) {
        tableOp("cellResize", ["dw": Int(dw * FormUnit.mm.perUnit), "dh": Int(dh * FormUnit.mm.perUnit)])
    }

    /// 계산(TB-21·22).
    func presentTableCalc() {
        guard needCell(), let editor else { return }
        present(FormSheet("표 계산", message: "칸 블록(F5)으로 고른 칸의 숫자를 셈합니다", sections: [
            FormSection("블록 계산 — 결과를 마지막 빈칸에 넣기", [("합계", "sum"), ("평균", "avg"), ("곱", "product")].map { name, kind in
                .run(name, "넣기") { [weak self] _ in
                    editor.op("blockCalc", ["kind": kind, "write": true]) { a in if let a { self?.say("\(name) \(a["value"].text) (숫자 \(a["count"].int ?? 0)개)") } }
                }
            }),
            FormSection("계산식 — 캐럿 칸에 넣기", [
                .run("위 칸 모두 더하기", "=SUM(ABOVE)") { [weak self] _ in self?.tableOp("formula", ["formula": "=SUM(ABOVE)"]) },
                .run("왼쪽 칸 모두 더하기", "=SUM(LEFT)") { [weak self] _ in self?.tableOp("formula", ["formula": "=SUM(LEFT)"]) },
                .run("직접 쓰기…", "예: =A1*B1") { [weak self] _ in
                    self?.present(UIAlertController.ask("계산식", message: "칸 주소는 A1, B2 처럼 씁니다. SUM(A1:A5) 도 됩니다.", [("=A1+B1", "=")]) { t in
                        let f = t[0].hasPrefix("=") ? t[0] : "=" + t[0]
                        self?.tableOp("formula", ["formula": f])
                    }, animated: true)
                },
            ]),
        ]), animated: true)
    }

    func presentTableStyle() {
        guard needCell() else { return }
        let styles: [(String, [String: Any])] = [
            ("기본 — 가는 선", ["line": "#000000", "inner": 1, "outer": 1]),
            ("굵은 바깥 선", ["line": "#000000", "inner": 1, "outer": 6]),
            ("회색 제목", ["head": "#D9D9D9", "line": "#7F7F7F", "inner": 1, "outer": 6]),
            ("파랑 제목·줄무늬", ["head": "#1F3864", "headText": "#FFFFFF", "band": "#DCE6F2", "line": "#1F3864", "inner": 1, "outer": 6]),
            ("초록 제목·줄무늬", ["head": "#375623", "headText": "#FFFFFF", "band": "#E2EFDA", "line": "#375623", "inner": 1, "outer": 6]),
            ("주황 제목", ["head": "#ED7D31", "headText": "#FFFFFF", "line": "#ED7D31", "inner": 1, "outer": 4]),
            ("좌우 열린 표", ["head": "#F2F2F2", "line": "#404040", "inner": 1, "outer": 7, "open": true]),
            ("좌우 열린 줄무늬", ["band": "#F2F2F2", "line": "#7F7F7F", "inner": 1, "outer": 6, "open": true]),
        ]
        present(UIAlertController.pick("표 마당", styles.map(\.0)) { [weak self] i in self?.tableOp("tableStyle", styles[i].1, note: "표 마당: \(styles[i].0)") }, animated: true)
    }

    func presentConvertTable() {
        guard let editor else { return }
        let seps = [("탭", "tab"), ("쉼표", "comma"), ("빈칸", "space")]
        if caretInCell {
            present(UIAlertController.pick("표를 글로 — 칸 사이", seps.map(\.0) + ["줄 바꿈"]) { i in
                editor.op("tableToText", ["separator": i < 3 ? seps[i].1 : "line"], note: "표를 글로 바꿨습니다")
            }, animated: true)
        } else if hasTextSelected {
            present(UIAlertController.pick("글을 표로 — 칸 나누는 글자", ["알아서"] + seps.map(\.0)) { i in
                editor.op("textToTable", ["separator": i == 0 ? "auto" : seps[i - 1].1], note: "글을 표로 바꿨습니다")
            }, animated: true)
        } else { say("표 칸에 캐럿을 두거나, 표로 바꿀 글을 고르십시오") }
    }

    /// 칸 복사(TB-29) — 글과 모양을 엔진 안에 담는다.
    func copyCells() {
        guard needCell(), let editor else { return }
        editor.ask("cellsCopy") { [weak self] a in
            guard let self, let a else { return }
            self.fx.copiedCellsText = a["text"].text
            Self.cellsOwner = self.fileURL
            self.say("칸 \(a["count"].int ?? 0)개를 복사했습니다 — 붙일 첫 칸에서 Ctrl+V")
        }
    }
    static var cellsOwner: URL?

    /// 붙이기 — 마지막에 복사한 것이 칸이고 캐럿이 칸 안이면 칸째로, 아니면 글로.
    func pasteSmart() {
        if caretInCell, fx.copiedCellsText != nil { pasteCells() } else { editor?.paste() }
    }
    func copyText(cut: Bool = false) {
        fx.copiedCellsText = nil
        if cut { editor?.cut() } else { editor?.copy() }
    }

    func pasteCells() {
        // 다른 문서에서 복사한 칸은 모양 번호가 달라 글만 붙인다.
        editor?.op("cellsPaste", ["plain": Self.cellsOwner != fileURL], scope: .caret) { [weak self] a in
            if let a { self?.say("칸 \(a["count"].int ?? 0)개를 붙였습니다") }
        }
    }

    /// 표 기능 한곳에(리본 '표 더보기').
    func presentTableMore() {
        guard needCell() else { return }
        func r(_ t: String, _ d: String = "", _ id: String) -> FormRow { .run(t, d) { [weak self] _ in _ = self?.handleFeature(id) } }
        present(FormSheet("표", sections: [
            FormSection("고르기·크기", [r("표 전체 고르기", "", "TB-31"), r("줄 높이 같게", "", "TB-11.h"), r("칸 너비 같게", "", "TB-11.w"), r("표를 쪽 너비에 맞추기", "", "TB-40"), r("칸을 여러 개로 나누기…", "", "TB-06.n")]),
            FormSection("모양", [r("칸 속성…", "여백·세로 정렬·방향·보호", "TB-16"), r("표 속성…", "제목 줄·쪽 나눔·배치", "TB-25"), r("표 마당…", "", "TB-24"), r("대각선…", "", "TB-13"), r("캡션…", "", "TB-20"), r("테두리 지우기", "", "TB-39")]),
            FormSection("줄·칸", [r("줄 위로", "", "TB-30.up"), r("줄 아래로", "", "TB-30.down"), r("칸 왼쪽으로", "", "TB-30.left"), r("칸 오른쪽으로", "", "TB-30.right"), r("줄·칸 바꾸기(뒤집기)", "", "TB-30.t")]),
            FormSection("값", [r("오름차순 정렬", "", "TB-37.asc"), r("내림차순 정렬", "", "TB-37.desc"), r("자동 채우기", "A", "TB-23"), r("숫자 서식…", "", "TB-34"), r("계산…", "", "TB-21")]),
            FormSection("표", [r("표 나누기", "", "TB-17.split"), r("아래 표와 붙이기", "", "TB-17.join"), r("표를 글로…", "", "TB-26"), r("칸 안에 표 넣기…", "", "TB-38"), r("칸 복사", "Ctrl+C", "TB-29.copy"), r("칸 붙이기", "Ctrl+V", "TB-29.paste"), r("표 지우기", "", "TB-32")]),
        ]), animated: true)
    }

    func tableFeature(_ id: String) -> Bool {
        guard let editor else { return false }
        switch id {
        case "TB-04": if needCell() { cellBlockMode = true; blockStage = 0; editor.setCellBlock(true); say("칸 블록 — 방향키로 늘리기 · L 테두리 · C 배경 · A 자동 채우기 · M 합치기") }
        case "TB-31": if needCell() { cellBlockMode = true; editor.selectWholeTable() }
        case "TB-10", "TB-16", "TB-15", "TB-28", "TB-33", "TB-35": presentCellForm()
        case "TB-18", "TB-19", "TB-25": presentTableForm()
        case "TB-11.h": tableOp("cellEqualize", ["axis": "height"])
        case "TB-11.w": tableOp("cellEqualize", ["axis": "width"])
        case "TB-06.n":
            guard needCell() else { break }
            present(UIAlertController.ask("칸 나누기", [("줄 수", "1"), ("칸 수", "2")]) { [weak self] t in
                self?.tableOp("cellSplit", ["rows": min(max(Int(t[0]) ?? 1, 1), 20), "cols": min(max(Int(t[1]) ?? 1, 1), 20)])
            }, animated: true)
        case "TB-12": presentCellBorder()
        case "TB-39": tableOp("cellBorder", ["which": "all", "type": 0, "width": 0, "color": "#000000"], note: "테두리를 지웠습니다")
        case "TB-13": presentCellDiagonal()
        case "TB-14": if needCell() { presentFill("칸 배경") { [weak self] f in self?.tableOp("cellFill", f) } }
        case "TB-17.split": tableOp("tableSplit")
        case "TB-17.join": tableOp("tableJoin")
        case "TB-20": if needCell() { presentCaption(["whole": true], kind: "table") }
        case "TB-21", "TB-22": presentTableCalc()
        case "TB-23": tableOp("autofill")
        case "TB-24": presentTableStyle()
        case "TB-26": presentConvertTable()
        case "TB-29.copy": copyCells()
        case "TB-29.paste": if needCell() { pasteCells() }
        case "TB-30.up": tableOp("tableMove", ["axis": "row", "delta": -1])
        case "TB-30.down": tableOp("tableMove", ["axis": "row", "delta": 1])
        case "TB-30.left": tableOp("tableMove", ["axis": "col", "delta": -1])
        case "TB-30.right": tableOp("tableMove", ["axis": "col", "delta": 1])
        case "TB-30.t": tableOp("tableTranspose")
        case "TB-32":
            guard needCell() else { break }
            present(UIAlertController.confirm("표 지우기", "표 전체를 지웁니다(Ctrl+Z 로 되돌립니다).", ok: "지우기") { [weak self] in self?.tableOp("tableDelete") }, animated: true)
        case "TB-34":
            guard needCell() else { break }
            let list: [(String, [String: Any])] = [("1,234", ["format": "comma"]), ("1234", ["format": "plain"]), ("₩1,234", ["format": "won"]), ("12%", ["format": "percent"]),
                                                   ("1.0", ["format": "decimals", "places": 1]), ("1.00", ["format": "decimals", "places": 2])]
            present(UIAlertController.pick("숫자 서식", list.map(\.0)) { [weak self] i in self?.tableOp("numberFormat", list[i].1) }, animated: true)
        case "TB-36", "IN-16": insertNumber("table")
        case "TB-37.asc": tableOp("tableSort", ["desc": false, "header": true])
        case "TB-37.desc": tableOp("tableSort", ["desc": true, "header": true])
        case "TB-38":
            guard needCell() else { break }
            present(UIAlertController.ask("칸 안에 표", [("줄 수", "2"), ("칸 수", "2")]) { [weak self] t in
                self?.tableOp("nestedTable", ["rows": min(max(Int(t[0]) ?? 2, 1), 30), "cols": min(max(Int(t[1]) ?? 2, 1), 20)])
            }, animated: true)
        case "TB-40": tableOp("tableFit", note: "표를 쪽 너비에 맞췄습니다")
        case "TB.more": presentTableMore()
        default: return false
        }
        return true
    }
}
