import Foundation

/// 리본 13탭. 순서는 **기능 원장 군 순서와 같다**(설계 9.1절). 원장을 고치면 화면이 따라온다.
public enum RibbonTab: String, CaseIterable {
    case file = "FL", edit = "ED", char = "CH", para = "PA", style = "ST"
    case table = "TB", object = "OB", eqChart = "EQCT", page = "PG", insert = "IN"
    case review = "RV", tools = "TL", view = "VW"

    public var title: String {
        switch self {
        case .file:    return "파일"
        case .edit:    return "편집"
        case .char:    return "글자"
        case .para:    return "문단"
        case .style:   return "스타일"
        case .table:   return "표"
        case .object:  return "개체"
        case .eqChart: return "수식·차트"
        case .page:    return "쪽"
        case .insert:  return "입력"
        case .review:  return "검토"
        case .tools:   return "도구"
        case .view:    return "보기"
        }
    }
}

/// 기능키 하나.
///
/// **`actionID` 와 `featureID` 를 나눈다.** 한 원장 항목이 기능키 여러 개로 나뉘는 경우가 있다 —
/// `PA-01`(정렬)은 왼쪽·가운데·오른쪽·양쪽 네 개이고, `PG-19`는 쪽맞춤·폭맞춤·두쪽 세 개다.
/// 버튼을 가리킬 때는 `actionID`("PA-01.center"), 원장·capabilities 를 볼 때는 `featureID`("PA-01").
/// 이걸 섞으면 원장에 없는 ID 로 조회해 **멀쩡한 기능이 비활성으로 칠해진다.**
public struct RibbonActionItem: Equatable {
    public let actionID: String
    public let featureID: String
    public let title: String
    public let iconID: String
    public let shortcutHint: String?
    /// 이 기능이 쓰는 엔진 요청 이름. **판정에 쓰지 않는다** — capabilities 에 요청 목록이 없다.
    /// 어느 요청을 쓰는지 사람이 읽기 위한 기록이다.
    public let engineOp: String?
    public let isToggle: Bool
    public let isDanger: Bool
    public let isMutating: Bool
    public let isAppLocal: Bool
    public let isDeferredOrOutOfScope: Bool
    public let enabledInStage2Viewer: Bool
    public let requiresTextSelection: Bool
    public let requiresTableContext: Bool
    public let requiresObjectSelection: Bool

    public init(actionID: String? = nil,
                featureID: String,
                title: String,
                iconID: String,
                shortcutHint: String? = nil,
                engineOp: String? = nil,
                isToggle: Bool = false,
                isDanger: Bool = false,
                isMutating: Bool = true,
                isAppLocal: Bool = false,
                isDeferredOrOutOfScope: Bool = false,
                enabledInStage2Viewer: Bool = false,
                requiresTextSelection: Bool = false,
                requiresTableContext: Bool = false,
                requiresObjectSelection: Bool = false) {
        self.actionID = actionID ?? featureID
        self.featureID = featureID
        self.title = title
        self.iconID = iconID
        self.shortcutHint = shortcutHint
        self.engineOp = engineOp
        self.isToggle = isToggle
        self.isDanger = isDanger
        self.isMutating = isMutating
        self.isAppLocal = isAppLocal
        self.isDeferredOrOutOfScope = isDeferredOrOutOfScope
        self.enabledInStage2Viewer = enabledInStage2Viewer
        self.requiresTextSelection = requiresTextSelection
        self.requiresTableContext = requiresTableContext
        self.requiresObjectSelection = requiresObjectSelection
    }
}

/// 탭별 기능키. 단축키는 **원장 14절이 유일한 출처**다.
/// 2026-12-09 교정 반영: `ED-21 ⌥⌫`·`OB-45 ⌃D`·`OB-15 ⌃G · ⌃⇧G`·`FL-15 ⌘⇧] · ⌘⇧[`,
/// 그리고 기계 검사로 찾은 충돌 넷 — `CH-17 → ⌘\`·`PG-38 → 없음`·`OB-19 → ⌥↩`·`OB-20 → ⌃⇧방향`.
public enum RibbonCatalog {
    public static func items(for tab: RibbonTab) -> [RibbonActionItem] {
        // 줄에 다 놓지 못하는 기능은 탭마다 '더보기' 창에 모두 있다.
        base(for: tab) + extra(for: tab) + [
            .init(actionID: "MORE.\(tab.rawValue)", featureID: "VW-07", title: "더보기", iconID: "ic.vw.grid", isMutating: false, isAppLocal: true)
        ]
    }

    /// 5~7단계에서 더한 기능키.
    private static func extra(for tab: RibbonTab) -> [RibbonActionItem] {
        switch tab {
        case .file:
            return [.init(featureID: "FL-06", title: "문서 암호", iconID: "ic.fl.lockset", isMutating: false),
                    .init(featureID: "FL-07", title: "글 가져오기", iconID: "ic.fl.import", isMutating: false, isAppLocal: true)]
        case .edit:
            return [.init(featureID: "ED-22", title: "문자표", iconID: "ic.ed.symbol", shortcutHint: "⌘F10"),
                    .init(featureID: "ED-25", title: "상용구", iconID: "ic.ed.glossary", shortcutHint: "⌥I"),
                    .init(featureID: "ED-27", title: "블록 계산", iconID: "ic.ed.calc")]
        case .char:
            return [.init(featureID: "CH-16", title: "강조점", iconID: "ic.ch.emphasis", requiresTextSelection: true),
                    .init(featureID: "CH-18", title: "대소문자", iconID: "ic.ch.case", requiresTextSelection: true),
                    .init(featureID: "CH-28", title: "글자 모양", iconID: "ic.ch.fontsub", requiresTextSelection: true)]
        case .para:
            return [.init(featureID: "PA-07", title: "탭", iconID: "ic.pa.tabs"),
                    .init(featureID: "PA-02", title: "배분·나눔", iconID: "ic.pa.aligndist"),
                    .init(featureID: "PA-13", title: "문단 모양", iconID: "ic.pa.spacing")]
        case .style: return []
        case .table:
            return [.init(featureID: "TB-23", title: "자동 채우기", iconID: "ic.tb.autofill", shortcutHint: "A", requiresTableContext: true),
                    .init(featureID: "TB-24", title: "표 마당", iconID: "ic.tb.style", requiresTableContext: true),
                    .init(featureID: "TB-26", title: "글 ↔ 표", iconID: "ic.tb.convert"),
                    .init(actionID: "TB.more", featureID: "TB-25", title: "표 기능", iconID: "ic.tb.wrap", requiresTableContext: true)]
        case .object:
            return [.init(featureID: "OB-08", title: "도형 모두", iconID: "ic.ob.shapes"),
                    .init(featureID: "OB-12", title: "회전·뒤집기", iconID: "ic.ob.rotate", requiresObjectSelection: true),
                    .init(featureID: "OB-16", title: "맞춤", iconID: "ic.ob.align", requiresObjectSelection: true),
                    .init(featureID: "OB-18", title: "캡션", iconID: "ic.ob.caption", requiresObjectSelection: true),
                    .init(featureID: "OB-19", title: "속성", iconID: "ic.ob.props", shortcutHint: "⌥↩", requiresObjectSelection: true),
                    .init(featureID: "OB-28", title: "개체 목록", iconID: "ic.st.list", isMutating: false)]
        case .eqChart: return [.init(featureID: "EQ-07", title: "수식 목록", iconID: "ic.ed.find", isMutating: false)]
        case .page:
            return [.init(featureID: "PG-08", title: "테두리·배경", iconID: "ic.pg.pageborder"),
                    .init(featureID: "PG-09", title: "바탕쪽", iconID: "ic.pg.master"),
                    .init(featureID: "PG-13", title: "구역", iconID: "ic.pg.section"),
                    .init(featureID: "PG-11", title: "단 나누기", iconID: "ic.pg.colbreak", shortcutHint: "⌘⇧↩")]
        case .insert: return [.init(featureID: "IN-17", title: "하이퍼링크", iconID: "ic.ob.link", shortcutHint: "⌘K")]
        case .review: return [.init(featureID: "RV-08", title: "변경 목록", iconID: "ic.st.list", isMutating: false)]
        case .tools: return [.init(featureID: "TL-10", title: "사용자 글자판", iconID: "ic.ed.symbol", isMutating: false, isAppLocal: true)]
        case .view: return [.init(featureID: "VW-22", title: "부호 종류", iconID: "ic.ed.findfmt", isMutating: false)]
        }
    }

    private static func base(for tab: RibbonTab) -> [RibbonActionItem] {
        switch tab {
        case .file:
            return [
                .init(featureID: "FL-01", title: "열기", iconID: "ic.fl.open",
                      shortcutHint: "⌘O", isMutating: false, isAppLocal: true),
                .init(featureID: "FL-02", title: "최근 문서", iconID: "ic.fl.recent",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "FL-16", title: "새 문서", iconID: "ic.fl.new",
                      shortcutHint: "⌘N", isMutating: false, isAppLocal: true),
                .init(featureID: "FL-18", title: "양식 새문서", iconID: "ic.fl.newtpl",
                      shortcutHint: "⌘⇧N", isMutating: false, isAppLocal: true),
                .init(featureID: "FL-03", title: "저장", iconID: "ic.fl.save",
                      shortcutHint: "⌘S", engineOp: "prepareSave"),
                .init(featureID: "FL-04", title: "사본 저장", iconID: "ic.fl.saveas",
                      shortcutHint: "⌘⇧S", engineOp: "prepareSave"),
                .init(featureID: "FL-08", title: "내보내기", iconID: "ic.fl.export",
                      shortcutHint: "⌘E", isMutating: false),
                .init(featureID: "FL-29", title: "인쇄", iconID: "ic.fl.print",
                      shortcutHint: "⌘P", isMutating: false),
                .init(featureID: "FL-09", title: "클라우드", iconID: "ic.fl.cloud",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "FL-10", title: "문서 정보", iconID: "ic.fl.info",
                      engineOp: "info", isMutating: false, enabledInStage2Viewer: true),
                .init(featureID: "FL-15", title: "문서 전환", iconID: "ic.fl.tabs",
                      shortcutHint: "⌘⇧]", isMutating: false, isAppLocal: true),
                .init(featureID: "FL-14", title: "닫기", iconID: "ic.fl.close",
                      shortcutHint: "⌘W", isMutating: false, isAppLocal: true)
            ]

        case .edit:
            return [
                .init(featureID: "ED-10", title: "되돌리기", iconID: "ic.ed.undo",
                      shortcutHint: "⌘Z", engineOp: "undo"),
                .init(featureID: "ED-11", title: "다시 실행", iconID: "ic.ed.redo",
                      shortcutHint: "⌘⇧Z", engineOp: "redo"),
                .init(featureID: "ED-06", title: "오려두기", iconID: "ic.ed.cut",
                      shortcutHint: "⌘X", engineOp: "cutSelection", requiresTextSelection: true),
                .init(featureID: "ED-07", title: "복사", iconID: "ic.ed.copy",
                      shortcutHint: "⌘C", engineOp: "copySelection",
                      isMutating: false, requiresTextSelection: true),
                .init(featureID: "ED-08", title: "붙이기", iconID: "ic.ed.paste",
                      shortcutHint: "⌘V", engineOp: "pasteHtml"),
                .init(featureID: "ED-09", title: "텍스트만", iconID: "ic.ed.pastetext",
                      shortcutHint: "⌘⇧V", engineOp: "pasteText"),
                .init(featureID: "ED-12", title: "찾기", iconID: "ic.ed.find",
                      shortcutHint: "⌘F", isMutating: false),
                .init(featureID: "ED-13", title: "바꾸기", iconID: "ic.ed.replace",
                      shortcutHint: "⌘H"),
                .init(featureID: "ED-28", title: "찾아가기", iconID: "ic.ed.goto",
                      shortcutHint: "⌘G", isMutating: false, isAppLocal: true),
                .init(featureID: "ED-23", title: "한자", iconID: "ic.ed.hanja",
                      shortcutHint: "⌃↩"),
                .init(featureID: "ED-20", title: "지우기", iconID: "ic.ed.erase",
                      shortcutHint: "⌫", isDanger: true, requiresTextSelection: true)
            ]

        case .char:
            return [
                .init(featureID: "CH-01", title: "글꼴", iconID: "ic.ch.font", shortcutHint: "⌥L"),
                .init(featureID: "CH-02", title: "크기", iconID: "ic.ch.size", shortcutHint: "⌘]"),
                .init(featureID: "CH-03", title: "굵게", iconID: "ic.ch.bold",
                      shortcutHint: "⌘B", isToggle: true),
                .init(featureID: "CH-04", title: "기울임", iconID: "ic.ch.italic",
                      shortcutHint: "⌘I", isToggle: true),
                .init(featureID: "CH-05", title: "밑줄", iconID: "ic.ch.underline",
                      shortcutHint: "⌘U", isToggle: true),
                .init(featureID: "CH-06", title: "취소선", iconID: "ic.ch.strike", isToggle: true),
                .init(featureID: "CH-11", title: "글자 색", iconID: "ic.ch.color"),
                .init(featureID: "CH-12", title: "음영 색", iconID: "ic.ch.highlight"),
                .init(featureID: "CH-13", title: "자간", iconID: "ic.ch.tracking"),
                .init(featureID: "CH-14", title: "장평", iconID: "ic.ch.scale"),
                // ⌘⇧C 는 PA-01 가운데 정렬이 쓴다. 2026-12-09 충돌 해소로 ⌘\ 로 옮겼다.
                .init(featureID: "CH-17", title: "서식 지움", iconID: "ic.ch.clearfmt",
                      shortcutHint: "⌘\\")
            ]

        case .para:
            return [
                .init(actionID: "PA-01.left", featureID: "PA-01", title: "왼쪽",
                      iconID: "ic.pa.alignl", shortcutHint: "⌘⇧L", isToggle: true),
                .init(actionID: "PA-01.center", featureID: "PA-01", title: "가운데",
                      iconID: "ic.pa.alignc", shortcutHint: "⌘⇧C", isToggle: true),
                .init(actionID: "PA-01.right", featureID: "PA-01", title: "오른쪽",
                      iconID: "ic.pa.alignr", shortcutHint: "⌘⇧R", isToggle: true),
                .init(actionID: "PA-01.justify", featureID: "PA-01", title: "양쪽",
                      iconID: "ic.pa.alignj", shortcutHint: "⌘⇧J", isToggle: true),
                .init(featureID: "PA-03", title: "줄 간격", iconID: "ic.pa.linespace"),
                .init(featureID: "PA-04", title: "여백", iconID: "ic.pa.indent"),
                .init(featureID: "PA-05", title: "첫줄", iconID: "ic.pa.firstline"),
                .init(featureID: "PA-17", title: "글머리표", iconID: "ic.pa.bullet", isToggle: true),
                .init(featureID: "PA-18", title: "번호", iconID: "ic.pa.number", isToggle: true),
                .init(featureID: "PA-19", title: "개요", iconID: "ic.pa.outline"),
                .init(featureID: "PA-08", title: "테두리", iconID: "ic.pa.border")
            ]

        case .style:
            return [
                .init(featureID: "ST-01", title: "적용", iconID: "ic.st.apply", shortcutHint: "F6"),
                .init(featureID: "ST-02", title: "목록", iconID: "ic.st.list", isMutating: false),
                .init(featureID: "ST-03", title: "새로 만들기", iconID: "ic.st.new"),
                .init(featureID: "ST-04", title: "고치기", iconID: "ic.st.edit"),
                .init(featureID: "ST-09", title: "바탕글", iconID: "ic.st.reset"),
                .init(featureID: "ST-05", title: "지우기", iconID: "ic.st.delete", isDanger: true),
                .init(featureID: "ST-08", title: "가져오기", iconID: "ic.st.import",
                      isDeferredOrOutOfScope: true)
            ]

        case .table:
            return [
                .init(featureID: "TB-01", title: "표 만들기", iconID: "ic.tb.insert",
                      shortcutHint: "⌘N,T"),
                .init(featureID: "TB-04", title: "셀 선택", iconID: "ic.tb.selcell",
                      shortcutHint: "F5", isMutating: false, requiresTableContext: true),
                .init(featureID: "TB-05", title: "합치기", iconID: "ic.tb.merge",
                      shortcutHint: "M", requiresTableContext: true),
                .init(featureID: "TB-06", title: "나누기", iconID: "ic.tb.split",
                      shortcutHint: "S", requiresTableContext: true),
                .init(featureID: "TB-07", title: "줄 추가", iconID: "ic.tb.rowadd",
                      requiresTableContext: true),
                .init(featureID: "TB-08", title: "칸 추가", iconID: "ic.tb.coladd",
                      requiresTableContext: true),
                .init(actionID: "TB-09.row", featureID: "TB-09", title: "줄 삭제",
                      iconID: "ic.tb.rowdel", isDanger: true, requiresTableContext: true),
                .init(actionID: "TB-09.col", featureID: "TB-09", title: "칸 삭제",
                      iconID: "ic.tb.coldel", isDanger: true, requiresTableContext: true),
                .init(featureID: "TB-12", title: "테두리", iconID: "ic.tb.border",
                      shortcutHint: "L", requiresTableContext: true),
                .init(featureID: "TB-14", title: "배경", iconID: "ic.tb.fill",
                      shortcutHint: "C", requiresTableContext: true),
                .init(featureID: "TB-21", title: "계산", iconID: "ic.tb.sum",
                      requiresTableContext: true)
            ]

        case .object:
            return [
                .init(featureID: "OB-01", title: "그림", iconID: "ic.ob.image",
                      shortcutHint: "⌘N,I"),
                .init(featureID: "OB-05", title: "글상자", iconID: "ic.ob.textbox",
                      shortcutHint: "⌘N,B"),
                .init(actionID: "OB-06.rect", featureID: "OB-06", title: "사각형",
                      iconID: "ic.ob.rect"),
                .init(actionID: "OB-06.ellipse", featureID: "OB-06", title: "타원",
                      iconID: "ic.ob.ellipse"),
                .init(actionID: "OB-07.line", featureID: "OB-07", title: "직선",
                      iconID: "ic.ob.line"),
                .init(featureID: "OB-09", title: "채우기", iconID: "ic.ob.fill",
                      requiresObjectSelection: true),
                .init(featureID: "OB-10", title: "선", iconID: "ic.ob.stroke",
                      requiresObjectSelection: true),
                .init(featureID: "OB-13", title: "배치", iconID: "ic.ob.wrap",
                      requiresObjectSelection: true),
                .init(featureID: "OB-14", title: "순서", iconID: "ic.ob.order",
                      requiresObjectSelection: true),
                .init(actionID: "OB-15.group", featureID: "OB-15", title: "묶기",
                      iconID: "ic.ob.group", shortcutHint: "⌃G", requiresObjectSelection: true),
                .init(actionID: "OB-15.ungroup", featureID: "OB-15", title: "풀기",
                      iconID: "ic.ob.ungroup", shortcutHint: "⌃⇧G", requiresObjectSelection: true),
                .init(featureID: "OB-45", title: "복제", iconID: "ic.ed.copy",
                      shortcutHint: "⌃D", requiresObjectSelection: true),
                .init(featureID: "OB-22", title: "글맵시", iconID: "ic.ob.wordart",
                      isDeferredOrOutOfScope: true)
            ]

        case .eqChart:
            return [
                .init(featureID: "EQ-02", title: "수식 편집", iconID: "ic.eq.edit",
                      shortcutHint: "⌘N,M"),
                .init(featureID: "EQ-03", title: "수식 틀", iconID: "ic.eq.palette"),
                .init(featureID: "CT-04", title: "차트 데이터", iconID: "ic.ct.data"),
                .init(featureID: "CT-02", title: "차트 추가", iconID: "ic.ct.insert",
                      isDeferredOrOutOfScope: true),
                .init(featureID: "CT-03", title: "종류 변경", iconID: "ic.ct.type",
                      isDeferredOrOutOfScope: true),
                .init(featureID: "CT-05", title: "축·범례", iconID: "ic.ct.axis",
                      isDeferredOrOutOfScope: true)
            ]

        case .page:
            return [
                .init(actionID: "PG-19.fitPage", featureID: "PG-19", title: "쪽 맞춤",
                      iconID: "ic.pg.fitpage", shortcutHint: "⌘0",
                      isToggle: true, isMutating: false, isAppLocal: true),
                .init(actionID: "PG-19.fitWidth", featureID: "PG-19", title: "폭 맞춤",
                      iconID: "ic.pg.fitwidth", shortcutHint: "⌘9",
                      isToggle: true, isMutating: false, isAppLocal: true),
                .init(actionID: "PG-19.twoPage", featureID: "PG-19", title: "두 쪽",
                      iconID: "ic.pg.twopage", shortcutHint: "⌘2",
                      isToggle: true, isMutating: false, isAppLocal: true),
                .init(featureID: "PG-01", title: "용지", iconID: "ic.pg.paper", shortcutHint: "F7"),
                .init(featureID: "PG-03", title: "여백", iconID: "ic.pg.margin"),
                .init(actionID: "PG-04.header", featureID: "PG-04", title: "머리말",
                      iconID: "ic.pg.header"),
                .init(actionID: "PG-04.footer", featureID: "PG-04", title: "꼬리말",
                      iconID: "ic.pg.footer"),
                .init(featureID: "PG-05", title: "쪽 번호", iconID: "ic.pg.pagenum"),
                .init(featureID: "PG-10", title: "다단", iconID: "ic.pg.columns"),
                .init(featureID: "PG-12", title: "쪽 나눔", iconID: "ic.pg.pagebreak",
                      shortcutHint: "⌘↩"),
                .init(featureID: "PG-14", title: "각주", iconID: "ic.pg.footnote",
                      shortcutHint: "⌘N,N"),
                .init(featureID: "PG-15", title: "미주", iconID: "ic.pg.endnote",
                      shortcutHint: "⌘N,E")
            ]

        case .insert:
            return [
                .init(featureID: "IN-01", title: "누름틀", iconID: "ic.in.field"),
                .init(featureID: "IN-03", title: "누름틀 목록", iconID: "ic.in.fieldlist",
                      isMutating: false),
                .init(featureID: "IN-02", title: "누름틀 추가", iconID: "ic.in.fieldnew"),
                .init(featureID: "IN-04", title: "책갈피", iconID: "ic.in.bookmark",
                      shortcutHint: "⌃K"),
                .init(featureID: "IN-06", title: "메모", iconID: "ic.in.memo",
                      shortcutHint: "⌘⌥M"),
                .init(featureID: "IN-07", title: "날짜·시간", iconID: "ic.in.datetime"),
                .init(featureID: "IN-09", title: "기호", iconID: "ic.in.symbolgroup"),
                .init(featureID: "IN-10", title: "차례", iconID: "ic.in.toc",
                      isDeferredOrOutOfScope: true),
                .init(featureID: "IN-05", title: "상호 참조", iconID: "ic.in.xref",
                      isDeferredOrOutOfScope: true)
            ]

        case .review:
            return [
                .init(featureID: "RV-05", title: "문서 통계", iconID: "ic.rv.stats",
                      isMutating: false),
                .init(featureID: "RV-03", title: "메모 보기", iconID: "ic.rv.memos",
                      isMutating: false),
                .init(featureID: "RV-09", title: "메모 추가", iconID: "ic.rv.memoadd"),
                .init(featureID: "RV-10", title: "메모 삭제", iconID: "ic.rv.memodel",
                      isDanger: true),
                .init(featureID: "RV-04", title: "문서 비교", iconID: "ic.rv.compare",
                      isMutating: false),
                .init(featureID: "RV-01", title: "변경 표시", iconID: "ic.rv.track",
                      isToggle: true, isMutating: false),
                .init(actionID: "RV-07.prev", featureID: "RV-07", title: "이전 변경",
                      iconID: "ic.rv.prev", isMutating: false),
                .init(actionID: "RV-07.next", featureID: "RV-07", title: "다음 변경",
                      iconID: "ic.rv.next", isMutating: false),
                .init(actionID: "RV-02.accept", featureID: "RV-02", title: "수락",
                      iconID: "ic.rv.accept", isDeferredOrOutOfScope: true),
                .init(actionID: "RV-02.reject", featureID: "RV-02", title: "거부",
                      iconID: "ic.rv.reject", isDeferredOrOutOfScope: true)
            ]

        case .tools:
            return [
                .init(featureID: "TL-05", title: "환경 설정", iconID: "ic.tl.settings",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "TL-04", title: "글꼴 꾸러미", iconID: "ic.tl.fonts",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "TL-01", title: "글자판", iconID: "ic.tl.keyboard",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "TL-03", title: "빠른 교정", iconID: "ic.tl.autocorrect",
                      isToggle: true),
                .init(featureID: "TL-02", title: "단축키", iconID: "ic.tl.shortcut",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "TL-07", title: "CSV 병합", iconID: "ic.tl.merge"),
                .init(featureID: "AP-01", title: "진단", iconID: "ic.ap.diag",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "AP-04", title: "단축키 안내", iconID: "ic.ap.help",
                      isMutating: false, isAppLocal: true)
            ]

        case .view:
            return [
                .init(actionID: "VW-04.in", featureID: "VW-04", title: "확대",
                      iconID: "ic.vw.zoomin", shortcutHint: "⌘+",
                      isMutating: false, isAppLocal: true),
                .init(actionID: "VW-04.out", featureID: "VW-04", title: "축소",
                      iconID: "ic.vw.zoomout", shortcutHint: "⌘-",
                      isMutating: false, isAppLocal: true),
                .init(featureID: "VW-05", title: "쪽 윤곽", iconID: "ic.vw.pageoutline",
                      isToggle: true, isMutating: false, isAppLocal: true),
                .init(featureID: "VW-06", title: "야간 모드", iconID: "ic.vw.night",
                      shortcutHint: "⌘D", isToggle: true, isMutating: false, isAppLocal: true),
                .init(featureID: "VW-09", title: "전체 화면", iconID: "ic.vw.fullscreen",
                      isToggle: true, isMutating: false, isAppLocal: true),
                .init(featureID: "VW-07", title: "작업 창", iconID: "ic.vw.panel",
                      shortcutHint: "⌘1", isToggle: true, isMutating: false, isAppLocal: true),
                .init(featureID: "VW-01", title: "조판 부호", iconID: "ic.vw.marks",
                      shortcutHint: "⌘⇧8", isToggle: true, isMutating: false),
                .init(featureID: "VW-02", title: "문단 기호", iconID: "ic.vw.para",
                      isToggle: true, isMutating: false),
                .init(featureID: "VW-03", title: "눈금자", iconID: "ic.vw.ruler",
                      isToggle: true, isMutating: false, isAppLocal: true),
                .init(featureID: "VW-08", title: "개요 보기", iconID: "ic.vw.outlineview",
                      isToggle: true, isMutating: false)
            ]
        }
    }

    /// 모든 탭의 기능키. 단축키 충돌·아이콘 누락 검사에 쓴다.
    public static var allItems: [RibbonActionItem] {
        RibbonTab.allCases.flatMap { items(for: $0) }
    }
}
