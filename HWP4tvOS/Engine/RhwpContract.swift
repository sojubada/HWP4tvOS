import Foundation

// rhwp 네이티브 세션 ABI 의 요청·응답 계약.
//
// **이 파일의 이름과 모양은 추측이 아니다.** 상류 v0.9.1 소스에서 읽어 적었다
// (bindings/Native/src/session.rs · src/document_core/native_interaction.rs ·
//  src/native_host/{mod,editor,save}.rs). 자세한 근거는 docs/hwpedit-session-abi-contract.md.
//
// 틀리면 조용히 실패하지 않고 바로 거부된다 — 상류가 요청·좌표 타입에
// `deny_unknown_fields` 를 걸어 두었기 때문이다. 이름 하나만 달라도 요청 전체가 떨어진다.

// MARK: - 오류

/// 상류 `NativeHostError::code()` 가 돌려주는 값. 오타를 막으려고 열거형으로 둔다.
public enum RhwpErrorCode: String {
    case invalidArgument
    case limitExceeded
    case unsupported
    case featureDisabled
    case staleRevision
    case documentError
    /// 네이티브 호스트가 패닉했다. **세션과 버퍼가 모두 무효가 된다.**
    case panic
}

public enum RhwpError: Error, LocalizedError {
    case nullPointer(String)
    case invalidUTF8(String)
    case encodingFailed(String)
    case decodingFailed(op: String, reason: String)
    /// 엔진이 `{"ok":false,"code":...,"error":...}` 로 거부했다.
    case engine(code: String, message: String, op: String)
    case sessionClosed
    case bufferCopyFailed(buffer: UInt64, byteLength: Int)
    case engineThreadGone

    public var errorDescription: String? {
        switch self {
        case .nullPointer(let fn):            return "rhwp \(fn) 이 널을 돌려줬습니다"
        case .invalidUTF8(let fn):            return "rhwp \(fn) 의 응답이 UTF-8 이 아닙니다"
        case .encodingFailed(let msg):        return "요청을 JSON 으로 만들지 못했습니다: \(msg)"
        case .decodingFailed(let op, let r):  return "응답을 읽지 못했습니다 op=\(op): \(r)"
        case .engine(let c, let m, let op):   return "엔진이 거부했습니다 op=\(op) code=\(c): \(m)"
        case .sessionClosed:                  return "세션이 이미 닫혔습니다"
        case .bufferCopyFailed(let b, let n): return "버퍼 복사 실패 buffer=\(b) bytes=\(n)"
        case .engineThreadGone:               return "엔진 스레드가 사라졌습니다"
        }
    }

    /// 리비전이 어긋나 재조회 후 다시 보내면 되는 경우인가(설계 4.4절 1항).
    public var isStaleRevision: Bool {
        if case .engine(let code, _, _) = self { return code == RhwpErrorCode.staleRevision.rawValue }
        return false
    }

    /// 세션·버퍼가 전부 무효가 된 경우인가.
    public var isHostPanic: Bool {
        if case .engine(let code, _, _) = self { return code == RhwpErrorCode.panic.rawValue }
        return false
    }

    /// `native-skia` 가 있어야 하는 요청을 불렀는가. 애플TV 빌드에서는 늘 이 값이다.
    public var isFeatureDisabled: Bool {
        if case .engine(let code, _, _) = self { return code == RhwpErrorCode.featureDisabled.rawValue }
        return false
    }
}

// MARK: - 좌표·선택 (src/document_core/native_interaction.rs)

/// 표·셀·문단을 한 단계 내려가는 경로 한 칸.
public struct RhwpCellPathEntry: Codable, Equatable, Sendable {
    public var control: UInt32
    public var cell: UInt32
    public var paragraph: UInt32

    public init(control: UInt32, cell: UInt32, paragraph: UInt32) {
        self.control = control
        self.cell = cell
        self.paragraph = paragraph
    }
}

/// 문서 안의 한 지점.
///
/// 상류 필드 이름이 `section`·`paragraph`·`scalarOffset`·`cellPath` 다.
/// `sectionIndex`·`charOffset` 같은 이름으로 보내면 `deny_unknown_fields` 에 걸려 거부된다.
/// `cellPath` 는 기본값이 없으므로 **빈 배열이라도 반드시 보낸다**.
public struct RhwpTextPosition: Codable, Equatable, Sendable {
    public var section: UInt32
    public var paragraph: UInt32
    public var scalarOffset: UInt32
    public var cellPath: [RhwpCellPathEntry]

    public init(section: UInt32 = 0,
                paragraph: UInt32 = 0,
                scalarOffset: UInt32 = 0,
                cellPath: [RhwpCellPathEntry] = []) {
        self.section = section
        self.paragraph = paragraph
        self.scalarOffset = scalarOffset
        self.cellPath = cellPath
    }
}

public struct RhwpTextSelection: Codable, Equatable, Sendable {
    public var anchor: RhwpTextPosition
    public var focus: RhwpTextPosition

    public init(anchor: RhwpTextPosition, focus: RhwpTextPosition) {
        self.anchor = anchor
        self.focus = focus
    }

    public init(caretAt position: RhwpTextPosition) {
        self.anchor = position
        self.focus = position
    }

    public var isCaret: Bool { anchor == focus }
}

public struct RhwpBounds: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
}

/// 쪽 안의 캐럿 사각형. `width` 가 없다 — 캐럿 굵기는 화면이 정한다.
public struct RhwpCaretRect: Codable, Equatable, Sendable {
    public var page: UInt32
    public var x: Double
    public var y: Double
    public var height: Double
    public var cellBounds: RhwpBounds?
    public var cellOverflowed: Bool
}

public struct RhwpSelectionRect: Codable, Equatable, Sendable {
    public var page: UInt32
    public var bounds: RhwpBounds
}

/// `caret` 이 nil 인 것은 "사각형 없음"이고 0 사각형이 아니다. 그대로 다뤄야 한다.
public struct RhwpHitTest: Codable, Equatable, Sendable {
    public var position: RhwpTextPosition
    public var caret: RhwpCaretRect?
}

public struct RhwpVerticalMove: Codable, Equatable, Sendable {
    public var position: RhwpTextPosition
    public var caret: RhwpCaretRect?
    /// 엔진이 "원래 열"을 들고 있어 준다. 우리가 기억하지 않는다.
    public var preferredX: Double
}

public enum RhwpVerticalDirection: String, Codable, Sendable {
    case up
    case down
}

// MARK: - 편집 결과 (src/native_host/editor.rs)

/// 모든 편집 요청의 공통 결과.
///
/// **더티 영역이 없다.** 어디를 다시 그릴지는 우리가 `selection` 과 캐럿 조회로 정한다
/// (설계 5.1절 — v3 초판의 "응답이 더티 범위를 준다"는 사실이 아니었다).
public struct RhwpEditOutcome: Codable, Equatable, Sendable {
    public var revision: UInt64
    public var selection: RhwpTextSelection
    /// 내용이 바뀌었다. 조합 미리보기·되돌림도 포함한다.
    public var documentChanged: Bool
    /// 되돌리기 이력이 바뀌었다. 미리보기 확정은 다시 그릴 필요가 없을 수 있다.
    public var historyChanged: Bool
    /// 조합 식별자. 늦게 도착한 이전 조합의 사건을 거르는 데 쓴다.
    public var compositionId: UInt64?
}

public enum RhwpCompositionFocusLoss: String, Codable, Sendable {
    case commit
    case cancel
}

public enum RhwpSaveFormat: String, Codable, Sendable {
    case hwp
    case hwpx
}

// MARK: - 응답 (bindings/Native/src/session.rs)

public struct RhwpOpenResult: Decodable, Sendable {
    public var handle: UInt64
    public var pageCount: UInt32
    public var revision: UInt64
}

public struct RhwpInfoResult: Decodable, Sendable {
    public var pageCount: UInt32
    public var revision: UInt64
    public var fontGeneration: UInt64
    public var canUndo: Bool
    public var canRedo: Bool
    public var compositionId: UInt64?
    public var isDirty: Bool
}

public struct RhwpPageSize: Decodable, Sendable {
    public var width: Double
    public var height: Double
}

/// `render` · `renderRegion` · `renderTiledRegion` 의 공통 응답.
///
/// **PNG 가 아니다.** RGBA8 프리멀티플라이드·sRGB 생픽셀이고, 줄 간격은
/// `width * 4` 가 아니라 **`stride`** 다. 이것을 틀리면 그림이 기울어진다.
public struct RhwpFrame: Decodable, Sendable {
    public var buffer: UInt64
    public var width: Int
    public var height: Int
    public var stride: Int
    public var byteLength: Int
    public var revision: UInt64
    public var fontGeneration: UInt64
    public var originX: Double
    public var originY: Double
    public var pixelFormat: String
    public var colorSpace: String
}

/// `renderPagePdf`(포크 확장) 응답. buffer 는 **한 쪽짜리 PDF 바이트**다(픽셀 아님).
/// 엔진은 scale 을 쓰지 않는다 — 래스터화는 Swift 가 한다. 계약서 9절.
public struct RhwpPdfPage: Decodable, Sendable {
    public var buffer: UInt64
    public var byteLength: Int
    public var revision: UInt64
    public var fontGeneration: UInt64
    public var widthPt: Double
    public var heightPt: Double
}

public struct RhwpPrepareSaveResult: Decodable, Sendable {
    public var buffer: UInt64
    public var byteLength: Int
    public var token: UInt64
    public var revision: UInt64
    public var caretSaved: Bool
    public var caretPreservedFromSource: Bool
}

public struct RhwpSaveStatus: Decodable, Sendable {
    public var isDirty: Bool
}

public struct RhwpFrameCurrent: Decodable, Sendable {
    public var current: Bool
}

public struct RhwpFontStateResult: Decodable, Sendable {
    public var fontGeneration: UInt64
    public var changed: Bool?
}

/// `capabilities` 응답 — 상류가 실제로 싣는 것만 적었다.
///
/// **지원 요청·명령 목록이 없다.** 상류는 요청 이름을 열거해 주지 않는다. 그래서 설계 4.4절 2항의
/// "capabilities 가 유일한 출처"는 **우리 포크가 `features` 대응표를 실어 줄 때만** 성립한다.
/// 그때까지 기능키 비활성 판정은 우리 정적 표(`RibbonActionItem.enabledInStage2Viewer`)가 맡는다.
public struct RhwpCapabilities: Decodable, Sendable {
    /// 1 이다. 바뀌면 계약이 바뀐 것이므로 **빌드를 멈추고 계약서를 다시 읽는다.**
    public var abiVersion: Int

    /// 세션이 스레드에 묶이는가. 이 설계 전체의 전제다(`RhwpEngineThread`).
    public var threadAffine: Bool

    // native-skia 가 있어야 되는 것들. 애플TV 빌드에서는 모두 false 다.
    public var nativeSkia: Bool
    /// `renderTiledRegion` 요청이 되는가. **애플TV 에서는 false** — `render`·`renderRegion` 만 쓴다.
    public var renderTiledRegion: Bool
    /// `setRasterCacheLimit`·`cacheStats`·`rasterCacheStats` 가 되는가.
    /// **애플TV 에서는 false** 이므로 쪽 캐시는 우리가 관리한다(설계 11.2절).
    public var rasterCacheControls: Bool

    public var recoveryOpen: Bool
    public var atomicImeEdits: Bool
    public var viewState: Bool
    public var accessibilitySnapshots: Bool

    // 실제 상한. 넘기면 요청이 거부된다.
    public var maxSessions: Int
    public var maxDocumentBytes: Int
    public var maxRequestBytes: Int
    public var maxBufferBytes: Int

    /// 픽셀 모양. 프레임 응답과 같은 값이어야 한다.
    public var pixelFormat: String
    public var colorSpace: String

    /// 원장 기능 ID 대응표. **상류에는 없고 우리 포크가 더한다**(설계 4.3절 1항).
    /// nil 이면 아직 안 붙인 것이고, 그때는 우리 정적 표로 판정한다.
    public var features: [String: [String]]?

    /// 이 코드가 맞춰 쓴 ABI 판. 다르면 계약서를 다시 읽어야 한다.
    public static let expectedAbiVersion = 1
}

/// `executeCommand` 응답 — `outcome` 과 **`preferredX` 가 나란히** 실린다.
///
/// `preferredX` 는 세로 이동에서 "원래 열"을 이어 가는 값이고, 세로 이동이 아닌 명령은 null 이다.
/// `outcome` 만 꺼내면 이 값을 잃어 ↑↓ 이동이 들쭉날쭉해진다.
/// `copySelection`·`cutSelection` 응답. 봉투에 `kind`·`payload`·`outcome` 이 나란히 실린다
/// (session.rs:891-894). 복사는 `outcome` 이 null 이다.
public struct RhwpClipboardPayload: Decodable, Sendable {
    public var plainText: String
    public var html: String?
}

public struct RhwpClipboardResult: Decodable, Sendable {
    public var payload: RhwpClipboardPayload
    public var outcome: RhwpEditOutcome?
}

public struct RhwpCommandResult: Decodable, Sendable {
    public var outcome: RhwpEditOutcome
    public var preferredX: Double?
}

// MARK: - 쪽 번호: 엔진(0부터) ↔ Swift(1부터). 요청 쪽은 RhwpRequest.wirePage.
// 확장(extension)에 두어 멤버별 생성자(RhwpSelectionRect(page:bounds:))를 살린다.

extension RhwpCaretRect {
    private enum CodingKeys: String, CodingKey { case page, x, y, height, cellBounds, cellOverflowed }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let wire = try c.decode(UInt32.self, forKey: .page)
        self.init(page: wire + 1,
                  x: try c.decode(Double.self, forKey: .x),
                  y: try c.decode(Double.self, forKey: .y),
                  height: try c.decode(Double.self, forKey: .height),
                  cellBounds: try c.decodeIfPresent(RhwpBounds.self, forKey: .cellBounds),
                  cellOverflowed: try c.decode(Bool.self, forKey: .cellOverflowed))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(try RhwpRequest.wirePage(page), forKey: .page)
        try c.encode(x, forKey: .x)
        try c.encode(y, forKey: .y)
        try c.encode(height, forKey: .height)
        try c.encodeIfPresent(cellBounds, forKey: .cellBounds)
        try c.encode(cellOverflowed, forKey: .cellOverflowed)
    }
}

extension RhwpSelectionRect {
    private enum CodingKeys: String, CodingKey { case page, bounds }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(page: try c.decode(UInt32.self, forKey: .page) + 1,
                  bounds: try c.decode(RhwpBounds.self, forKey: .bounds))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(try RhwpRequest.wirePage(page), forKey: .page)
        try c.encode(bounds, forKey: .bounds)
    }
}


// MARK: - 4단계 확장 요청 응답 (rust/patch-rhwp.py 의 hwp4tvos_ext.rs)

/// `hwp4CharPropertiesAt` 의 `props` — 코어 build_char_properties_json 그대로. 쓰는 키만 읽는다.
public struct RhwpCharProperties: Decodable, Sendable {
    public var fontFamily: String?
    public var fontSize: Int?          // 1/100 pt (1000 = 10pt)
    public var bold: Bool?
    public var italic: Bool?
    public var underline: Bool?
    public var strikethrough: Bool?
    public var textColor: String?      // "#RRGGBB"
    // 4단계 6차
    public var shadeColor: String?
    public var superscript: Bool?
    public var `subscript`: Bool?
    /// 언어별 자간 7개(%). 0이 기본.
    public var spacings: [Int]?
}

/// `hwp4ParaPropertiesAt` — 모양 복사에 쓰는 것만.
public struct RhwpParaProperties: Decodable, Sendable {
    public var alignment: String?
    public var lineSpacing: Double?
    public var lineSpacingType: String?
}

/// `hwp4DocStats`
public struct RhwpDocStats: Decodable, Sendable {
    public var sections: Int
    public var paragraphs: Int
    public var chars: Int
    public var charsNoSpace: Int
    public var words: Int
    public var tables: Int
    public var pictures: Int
    public var equations: Int
}

/// `hwp4FindText` 의 `result` — 코어 search_text_native 그대로.
public struct RhwpFindResult: Decodable, Sendable {
    public var found: Bool
    public var sec: UInt32?
    public var para: UInt32?
    public var charOffset: UInt32?
    public var length: UInt32?
    public var totalMatchCount: Int?
}

/// `hwp4ReplaceAll` — 바꿀 것이 없으면 outcome 이 null, count 0.
public struct RhwpReplaceAllResult: Decodable, Sendable {
    public var outcome: RhwpEditOutcome?
    public var count: UInt64
}

/// `hwp4CellInfo` 의 `info`.
public struct RhwpCellInfo: Decodable, Sendable {
    public var paragraphLength: UInt32
    public var paragraphCount: UInt32
    /// 칸 주소(0부터)와 표의 칸 수 — 4단계 6차.
    public var row: UInt32?
    public var col: UInt32?
    public var cellCount: UInt32?
    /// 이웃 칸 번호(없으면 nil) — 키보드 칸 이동.
    public var up: UInt32?
    public var down: UInt32?
    public var left: UInt32?
    public var right: UInt32?
}

/// `hwp4Navigate`·`hwp4DocEdge`·`hwp4PageStart` — 자리가 없으면 position 이 null.
public struct RhwpPlace: Decodable, Sendable {
    public var position: RhwpTextPosition?
}

/// `hwp4RangeObjects` — 지우면 함께 없어지는 개체 수.
public struct RhwpRangeObjects: Decodable, Sendable {
    public var tables: UInt32
    public var pictures: UInt32
    public var shapes: UInt32
    public var fields: UInt32
    public var others: UInt32
    /// "표 1개, 그림 2개" — 없으면 빈 글.
    public var summary: String {
        [("표", tables), ("그림", pictures), ("그리기 개체", shapes), ("누름틀·필드", fields), ("조판 부호", others)]
            .filter { $0.1 > 0 }.map { "\($0.0) \($0.1)개" }.joined(separator: ", ")
    }
}

/// `hwp4LineEdge` — 문단 안 오프셋. 자동으로 넘어간 줄의 end 는 다음 줄의 start 와 같다.
public struct RhwpLineEdge: Decodable, Sendable {
    public var start: UInt32
    public var end: UInt32
    public var line: UInt32
    public var lineCount: UInt32
}

/// `hwp4ParagraphText` — 오프셋이 엔진과 같은 문단 글과 그 칸·구역의 문단 수.
public struct RhwpParagraphText: Decodable, Sendable {
    public var text: String
    public var paragraphCount: UInt32
}

/// `hwp4CellEdit` — 바뀐 것이 없으면 outcome 이 null 이고 position 은 그대로.
public struct RhwpCellEditResult: Decodable, Sendable {
    public var outcome: RhwpEditOutcome?
    public var position: RhwpTextPosition
}

/// `hwp4Op` — result 는 JSON 글, position 은 편집 뒤 캐럿을 둘 자리(없으면 그대로).
public struct RhwpOpResult: Decodable, Sendable {
    public var outcome: RhwpEditOutcome?
    public var result: String
    public var position: RhwpTextPosition?
}

/// `hwp4CellRange` — 복사면 outcome 이 null, text 는 복사·자르기 때만.
public struct RhwpCellRangeResult: Decodable, Sendable {
    public var outcome: RhwpEditOutcome?
    public var position: RhwpTextPosition
    public var text: String?
}

/// `hwp4FieldList` 의 한 항목(코어 JSON 중 쓰는 것만). 누름틀은 fieldType "clickhere" 이고 cellField=false.
public struct RhwpFieldEntry: Decodable, Sendable {
    public var fieldId: UInt32
    public var fieldType: String
    public var cellField: Bool
    public var name: String
    public var guide: String
    public var value: String
    public var isClickHere: Bool { fieldType == "clickhere" && !cellField }
}

/// `hwp4FieldAt` — 캐럿이 필드 안이면 그 번호.
public struct RhwpFieldAt: Decodable, Sendable {
    public var inField: Bool
    public var fieldId: UInt32?
    public var guideName: String?
}

/// `hwp4BodyCandidates` 의 한 항목 — 편집기에 들어갈 수 있는 본문 문단.
public struct RhwpBodyCandidate: Decodable, Sendable {
    public var section: UInt32
    public var paragraph: UInt32
}
