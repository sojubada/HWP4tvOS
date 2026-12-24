import UIKit

/// 쪽에 놓인 개체 하나. 좌표는 문서 좌표(1 = 75 HWPUNIT).
struct PageObject: Equatable {
    var section: Int, paragraph: Int, control: Int
    var path: [[Int]]
    var kind: String
    var rect: CGRect
    var wrap: String
    var zOrder: Int
    var locked = false
    var inline = false
    var label = ""

    /// 엔진에 보내는 개체 주소.
    var ref: [String: Any] {
        var r: [String: Any] = ["s": section, "p": paragraph, "c": control]
        if !path.isEmpty { r["path"] = path }
        return r
    }
    func isSame(_ o: PageObject) -> Bool { section == o.section && paragraph == o.paragraph && control == o.control && path == o.path }
    /// 단위: HWPUNIT ↔ 문서 좌표.
    static let unit: CGFloat = 75
    static let names = ["table": "표", "picture": "그림", "equation": "수식", "form": "양식", "line": "선", "textbox": "글상자",
                        "rectangle": "사각형", "ellipse": "타원", "arc": "호", "polygon": "다각형", "curve": "곡선",
                        "group": "묶음", "chart": "차트", "ole": "OLE"]
    var name: String { Self.names[kind] ?? kind }
}

/// 5~7단계 기능이 화면마다 들고 있는 상태.
final class FeatureState {
    /// 지금 쪽의 개체(그린 뒤마다 새로 읽는다).
    var objects: [PageObject] = []
    var selected: [PageObject] = []
    /// 끌기 — 손잡이 번호(0~7) 또는 nil(옮기기), 시작점, 지금 옮긴 거리.
    var drag: (handle: Int?, start: CGPoint, delta: CGPoint)?
    /// 여러 개 고르기(끌어서) 상자.
    var marquee: (start: CGPoint, end: CGPoint)?
    /// 끌어서 그리는 도형(그리는 중이면 종류).
    var drawKind: String?
    var drawPoints: [CGPoint] = []

    /// 지금 누름이 개체·작업 창의 것인가.
    var objectPress = false, panelPress = false
    /// 메모가 있는 문서인가(nil = 모름, 고친 뒤 다시 본다).
    var memosKnown: Bool?

    var showMarks = false, showCodes = false, showBorders = false
    var markKinds: Set<String> = []
    var markSpots: [RhwpCaretRect] = []
    var showRuler = false, showGrid = false, showGuides = false, showBreaks = false, showShade = false
    var memoRects: [RhwpSelectionRect] = []
    var breakSpots: [RhwpCaretRect] = []
    /// 쪽 정보(여백 안내선·눈금자). 쪽을 바꾸거나 고치면 다시 읽는다.
    var pageInfo: JSONValue?
    var paraInfo: JSONValue?

    var panelTab: Int?
    var lastEdit: RhwpTextPosition?
    var lastEditLength = 0

    /// 문서를 연 때와 견준 변경 목록(RV-01·07·08).
    var changes: [DocumentChange] = []
    var changeIndex = -1
    var showChanges = false
    var changeRects: [RhwpSelectionRect] = []
    var compareName = ""

    var copiedCellsText: String?
    var copiedCellsRevision = 0
    var searchHits: [(RhwpTextPosition, Int)] = []
    var searchIndex = -1
    var lastPattern = ""
    var isSwitching = false
}

struct DocumentChange {
    enum Kind: String { case added = "넣음", removed = "지움", edited = "고침" }
    var kind: Kind
    var old: String
    var new: String
    /// 지금 문서에서의 자리(지운 문단이면 그 앞 문단).
    var at: RhwpTextPosition?
}

/// 앱에 저장하는 기능 설정.
enum FeatureStore {
    static let d = UserDefaults.standard
    static var glossary: [String: String] {
        get { d.dictionary(forKey: "glossary") as? [String: String] ?? ["감사": "감사합니다.", "수신": "수신자 참조"] }
        set { d.set(newValue, forKey: "glossary") }
    }
    static var corrections: [String: String] {
        get {
            d.dictionary(forKey: "autocorrect") as? [String: String]
                ?? ["됬": "됐", "몇일": "며칠", "어떻해": "어떡해", "할께": "할게", "(c)": "©", "(r)": "®", "->": "→", "=>": "⇒", "...": "…"]
        }
        set { d.set(newValue, forKey: "autocorrect") }
    }
    static var autoCorrect: Bool {
        get { d.object(forKey: "autocorrect.on") as? Bool ?? false }
        set { d.set(newValue, forKey: "autocorrect.on") }
    }
    /// 영문 첫 글자를 대문자로(기본 끔 — ED-32).
    static var autoCapital: Bool {
        get { d.bool(forKey: "autocapital.on") }
        set { d.set(newValue, forKey: "autocapital.on") }
    }
    static var autoIndent: Bool {
        get { d.bool(forKey: "autoindent.on") }
        set { d.set(newValue, forKey: "autoindent.on") }
    }
    static var styleKeys: [String: String] {          // "1"…"9" → 스타일 이름
        get { d.dictionary(forKey: "style.keys") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "style.keys") }
    }
    static var userKeys: [String: String] {           // 단축키 글 → 기능 번호
        get { d.dictionary(forKey: "user.keys") as? [String: String] ?? [:] }
        set { d.set(newValue, forKey: "user.keys") }
    }
    /// 마지막에 쓴 프린터(이름·주소들)와 인쇄 설정.
    static var printerName: String? {
        get { d.string(forKey: "print.name") }
        set { d.set(newValue, forKey: "print.name") }
    }
    static var printerURIs: [String] {
        get { d.stringArray(forKey: "print.uris") ?? [] }
        set { d.set(newValue, forKey: "print.uris") }
    }
    static var printOptions: [String: Any] {
        get { d.dictionary(forKey: "print.options") ?? [:] }
        set { d.set(newValue, forKey: "print.options") }
    }
    static var author: String {
        get { d.string(forKey: "memo.author") ?? "작성자" }
        set { d.set(newValue, forKey: "memo.author") }
    }
    static var statusItems: Set<String> {
        get { Set(d.stringArray(forKey: "status.items") ?? ["page", "format", "memory", "cell", "mode"]) }
        set { d.set(Array(newValue), forKey: "status.items") }
    }
    static var showMemos: Bool {
        get { d.object(forKey: "memo.show") as? Bool ?? true }
        set { d.set(newValue, forKey: "memo.show") }
    }
    static var exportDPI: Int {
        get { let v = d.integer(forKey: "export.dpi"); return v == 0 ? 150 : v }
        set { d.set(newValue, forKey: "export.dpi") }
    }
    static var snap: Bool {
        get { d.bool(forKey: "object.snap") }
        set { d.set(newValue, forKey: "object.snap") }
    }
    static var gridMM: Double {
        get { let v = d.double(forKey: "object.grid"); return v == 0 ? 5 : v }
        set { d.set(newValue, forKey: "object.grid") }
    }
    static var spaces: Bool {                          // 글자 모양을 빈칸에도 입힌다(CH-24)
        get { d.object(forKey: "char.spaces") as? Bool ?? true }
        set { d.set(newValue, forKey: "char.spaces") }
    }
    /// 문서마다 마지막으로 고친 자리(ED-33).
    static func lastEdit(_ url: URL) -> RhwpTextPosition? {
        guard let t = (d.dictionary(forKey: "last.edit") as? [String: String])?[url.lastPathComponent] else { return nil }
        return try? JSONDecoder().decode(RhwpTextPosition.self, from: Data(t.utf8))
    }
    static func setLastEdit(_ url: URL, _ p: RhwpTextPosition) {
        guard let data = try? JSONEncoder().encode(p) else { return }
        var all = d.dictionary(forKey: "last.edit") as? [String: String] ?? [:]
        all[url.lastPathComponent] = String(decoding: data, as: UTF8.self)
        if all.count > 50, let k = all.keys.sorted().first { all.removeValue(forKey: k) }
        d.set(all, forKey: "last.edit")
    }
}

/// 장식 겹 위의 기능 그림 — 개체 테두리·손잡이, 눈금자, 여백 안내선, 메모·누름틀 음영, 변경 표시.
final class FeatureOverlayView: UIView {
    enum Shape {
        case fill(CGRect, UIColor)
        case stroke(CGRect, UIColor, CGFloat, dashed: Bool)
        case line(CGPoint, CGPoint, UIColor, CGFloat)
        case text(String, CGPoint, UIColor, CGFloat)
    }
    var shapes: [Shape] = [] { didSet { if !(shapes.isEmpty && oldValue.isEmpty) { setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    override func draw(_ rect: CGRect) {
        guard let c = UIGraphicsGetCurrentContext() else { return }
        for s in shapes {
            switch s {
            case let .fill(r, color): c.setFillColor(color.cgColor); c.fill(r)
            case let .stroke(r, color, w, dashed):
                c.setStrokeColor(color.cgColor)
                c.setLineWidth(w)
                c.setLineDash(phase: 0, lengths: dashed ? [8, 6] : [])
                c.stroke(r)
            case let .line(a, b, color, w):
                c.setLineDash(phase: 0, lengths: [])
                c.setStrokeColor(color.cgColor)
                c.setLineWidth(w)
                c.move(to: a); c.addLine(to: b); c.strokePath()
            case let .text(t, p, color, size):
                (t as NSString).draw(at: p, withAttributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: color])
            }
        }
    }
}
