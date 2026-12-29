import UIKit

/// 5~7단계 단축키와 '기능 더' 메뉴.
extension DocumentViewerViewController {
    var caretAtParagraphStart: Bool { hasTextSelected ? false : caretController?.currentSelection?.focus.scalarOffset == 0 }

    /// 새 단축키. 처리했으면 true. 키보드에 따라 Ctrl 이 단축키인 경우 Ctrl·⌘ 겹침은 `command` 로 본다.
    func handleFeatureKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        let command = KeyboardProfileStore.shared.isShortcut(modifiers)
        let control = modifiers.contains(.control), shift = modifiers.contains(.shift), alt = modifiers.contains(.alternate)
        let letter = LatinKeyMap.latin(code: code, shift: false) ?? ""
        let id: String?
        switch (code, letter) {
        case (HIDKey.f11, _) where !command && !alt: nextObject(shift ? -1 : 1); return true
        case (HIDKey.f4, _) where !command && !alt && !fx.searchHits.isEmpty: stepHit(shift ? -1 : 1); return true
        case (HIDKey.returnKey, _) where control && !command && !shift && isTextEditing: id = "ED-23"
        case (HIDKey.returnKey, _) where command && shift && isTextEditing && !caretInCell: id = "PG-11"
        case (_, "1") where command && !shift && !alt:
            if fx.panelTab == nil || sidePanel.active { runAction("VW-07") } else { sidePanel.active = true }
            return true
        case (_, "8") where command && shift: id = "VW-01"
        case (_, "\\") where command: id = "CH-17"
        case (_, "m") where command && alt: id = "IN-06"
        case (_, "k") where command && shift: id = "IN-17"
        case (_, "]") where command && alt: id = "FL-15.next"
        case (_, "[") where command && alt: id = "FL-15.prev"
        case (_, "o") where command && !shift && !alt: id = "FL-15"
        default: id = nil
        }
        guard let id else { return false }
        if editor == nil, !["VW-07", "FL-15", "FL-15.next", "FL-15.prev"].contains(id) { return false }
        runAction(id)
        return true
    }

    /// 개체를 고르고 오른쪽 클릭. 그 개체에 쓸 수 없는 줄은 흐리게.
    func presentObjectMenu() {
        guard let o = fx.selected.last else { return }
        let many = fx.selected.count > 1, inside = o.kind == "equation" ? "수식 고치기…" : o.kind == "chart" ? "차트 데이터…" : o.kind == "form" ? "양식 값…" : "글 고치기"
        let canEdit = ["equation", "chart", "form", "textbox", "rectangle", "ellipse", "polygon", "arc", "curve"].contains(o.kind)
        func item(_ t: String, _ id: String, _ hint: String = "", _ on: Bool = true) -> MenuItem { MenuItem(t, hint: hint, enabled: on) { [weak self] in self?.runAction(id) } }
        var items: [MenuItem] = [item(inside, "OB-35", "Enter", canEdit && !many), item("속성…", "OB-19", "Alt+Enter"), item("채우기 ▸", "OB-09"), item("회전·뒤집기 ▸", "OB-12"), item("순서 ▸", "OB-14"), item("맞춤 ▸", "OB-16"), .line]
        items += [item("묶기", "OB-15.group", "Ctrl+G", many), item("풀기", "OB-15.ungroup", "", o.kind == "group"), item(o.locked ? "잠금 풀기" : "잠그기", "OB-26"), item("캡션…", "OB-18"), .line]
        items += [item("그림 바꾸기…", "OB-39", "", o.kind == "picture"), item("그림 압축 ▸", "OB-40", "", o.kind == "picture"), item("그림으로 바꾸기", "EQ-08", "", o.kind != "picture"), .line, item("복제", "OB-45", "Ctrl+D"), item("지우기", "OB-del", "Delete")]
        popMenu(many ? "개체 \(fx.selected.count)개" : o.name, nil, items)
    }

    /// 리본에 다 놓지 못하는 기능까지 탭별로 모두(원장의 이름 그대로).
    static let more: [(String, [(String, String)])] = [
        ("파일", [("문서 전환·함께 열기", "FL-15"), ("새 문서", "FL-16"), ("양식으로 새 문서", "FL-18"), ("글(txt) 가져오기", "FL-07"), ("hwp 로 저장", "FL-03b"), ("HML 로 저장", "FL-04b"), ("암호 걸기·풀기", "FL-06"), ("인쇄(AirPrint)", "FL-29"), ("이 쪽을 PNG 로", "FL-08.png"), ("모든 쪽을 PNG 로", "FL-08.pngs"), ("내보내기 해상도", "FL-26"), ("CSV·JSON 병합", "TL-07")]),
        ("편집", [("줄 지우기", "ED-21.line"), ("문단 지우기", "ED-21.para"), ("문자표", "ED-22"), ("한자 변환", "ED-23"), ("문서 전체 한자 변환", "ED-23.all"), ("글자 겹치기", "ED-24"), ("상용구", "ED-25"), ("덧말", "ED-26"), ("블록 계산", "ED-27"), ("정규식 찾기", "ED-15"), ("글자 모양 찾기", "ED-16"), ("조판 부호 찾기", "ED-17"), ("마지막 고친 자리로", "ED-33")]),
        ("글자", [("글자 모양 자세히", "CH-28"), ("밑줄 위치·모양", "CH-22"), ("테두리·배경", "CH-20"), ("한글·영문 따로", "CH-31"), ("대문자·소문자", "CH-18"), ("외곽선", "CH-07"), ("그림자", "CH-08"), ("양각·음각", "CH-09"), ("장평", "CH-14"), ("글자 위치", "CH-15"), ("강조점", "CH-16"), ("서식 지우기", "CH-17")]),
        ("문단", [("문단 모양 자세히", "PA-13"), ("배분·나눔 정렬", "PA-02"), ("탭 설정", "PA-07"), ("문단 테두리·배경", "PA-08"), ("외톨이 줄 보호", "PA-10"), ("문단 보호", "PA-11"), ("다음 문단과 함께", "PA-12"), ("문단 앞 쪽 나눔", "PA-16"), ("개요 번호", "PA-19"), ("수준 올리기", "PA-20.up"), ("수준 내리기", "PA-20.down"), ("첫 글자 장식", "PA-25"), ("번호 새로 시작", "PA-26"), ("글머리표 그림", "PA-28"), ("자동 들여쓰기", "PA-29")]),
        ("스타일", [("스타일 적용", "ST-01"), ("스타일 관리", "ST-02"), ("새 스타일", "ST-03"), ("바탕글로", "ST-09")]),
        ("표", [("표 기능 모두", "TB.more"), ("셀 속성", "TB-10"), ("표 속성", "TB-18"), ("글 ↔ 표", "TB-26")]),
        ("개체", [("그림", "OB-01"), ("글상자", "OB-05"), ("도형 모두", "OB-08"), ("세로 글상자", "OB-36"), ("자유 곡선 그리기", "OB-07.curve"), ("개체 목록", "OB-28"), ("개체 찾기", "OB-46"), ("이 쪽 개체 모두 고르기", "OB-29"), ("다음 개체", "OB-next"), ("그림 모두 압축", "OB-40"), ("선택 상자(양식)", "IN-18"), ("입력 상자(양식)", "IN-19")]),
        ("수식·차트", [("수식", "EQ-02"), ("수식 목록·찾기", "EQ-07"), ("수식 번호", "EQ-06"), ("차트 데이터", "CT-04")]),
        ("쪽", [("용지·여백", "PG-01"), ("구역", "PG-13"), ("머리말", "PG-04.header"), ("꼬리말", "PG-04.footer"), ("쪽 번호", "PG-05"), ("새 번호로 시작", "PG-06"), ("감추기", "PG-07"), ("쪽 테두리·배경", "PG-08"), ("바탕쪽", "PG-09"), ("다단", "PG-10"), ("단 나누기", "PG-11"), ("각주", "PG-14"), ("미주", "PG-15"), ("쪽 나눔 흔적", "PG-31")]),
        ("입력", [("책갈피", "IN-04"), ("하이퍼링크", "IN-17"), ("날짜·시간", "IN-07"), ("각주 참조", "IN-12"), ("그림 번호", "IN-15"), ("표 번호", "IN-16")]),
        ("검토", [("메모 넣기", "IN-06"), ("메모 모아 보기", "RV-03"), ("메모 모양", "IN-22"), ("메모 작성자", "IN-23"), ("메모 표시·숨김", "IN-24"), ("문서 비교", "RV-04"), ("변경 표시", "RV-01"), ("변경 목록", "RV-08"), ("빠른 교정", "TL-03")]),
        ("보기·도구", [("작업 창", "VW-07"), ("조판 부호", "VW-01"), ("문단 기호·투명 선", "VW-02"), ("부호 종류별 표시", "VW-22"), ("눈금자·격자·안내선", "VW-03"), ("개체 음영", "VW-23"), ("상태줄 항목", "VW-21"), ("글자판", "TL-01"), ("사용자 글자판", "TL-10"), ("사용자 단축키", "TL-02"), ("저장 호환", "TL-09"), ("환경 설정", "TL-05")]),
    ]
    /// tab = 리본 탭 군 기호(nil = 모두).
    func presentMoreMenu(_ tab: String? = nil) {
        guard tab != nil else {
            // 다른 세 편집기의 F8 과 같은 창. 왼쪽 위에서 모두 펼쳐 놓고 찾는다.
            let icons = ["ic.fl.open", "ic.ed.paste", "ic.ch.color", "ic.pa.alignl", "ic.st.edit", "ic.tb.insert", "ic.ob.shapes", "ic.eq.edit", "ic.pg.paper", "ic.in.bookmark", "ic.in.memo", "ic.tl.settings"]
            present(AllMenu(zip(Self.more, icons).map { g, icon in
                CommandGroup(title: g.0, icon: icon, items: g.1.map { x in Command(x.0) { [weak self] in self?.runAction(x.1) } })
            }), animated: false)
            return
        }
        let order = ["FL", "ED", "CH", "PA", "ST", "TB", "OB", "EQCT", "PG", "IN", "RV", "VW"]
        let at = tab.flatMap { order.firstIndex(of: $0 == "TL" ? "VW" : $0) }
        present(FormSheet("기능 더", sections: (at.map { [Self.more[$0]] } ?? Self.more).map { g in
            FormSection(g.0, g.1.map { x in .run(x.0, x.1.split(separator: ".").first.map(String.init) ?? "") { [weak self] _ in self?.runAction(x.1) } })
        }), animated: true)
    }
}
