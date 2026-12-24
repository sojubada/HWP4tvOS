import Foundation

/// 용지 하나. 치수는 1/100 mm(IPP 와 같다).
struct PrintMedia: Equatable {
    let keyword: String
    let width: Int, height: Int

    /// `iso_a4_210x297mm`, `na_letter_8.5x11in` 같은 이름에서 크기를 읽는다.
    init?(_ keyword: String) {
        guard let tail = keyword.split(separator: "_").last else { return nil }
        let unit: Double
        let body: Substring
        if tail.hasSuffix("mm") { unit = 100; body = tail.dropLast(2) } else if tail.hasSuffix("in") { unit = 2540; body = tail.dropLast(2) } else { return nil }
        let n = body.split(separator: "x").compactMap { Double($0) }
        guard n.count == 2, n[0] > 0, n[1] > 0, n[0] < 5000, n[1] < 5000 else { return nil }
        self.keyword = keyword
        width = Int((n[0] * unit).rounded())
        height = Int((n[1] * unit).rounded())
    }

    /// 봉투·사진 용지까지 다 늘어놓지 않도록 문서에 쓰는 것만 이름을 붙인다.
    private static let names = ["iso_a3_297x420mm": "A3", "iso_a4_210x297mm": "A4", "iso_a5_148x210mm": "A5", "iso_a6_105x148mm": "A6",
                                "iso_b4_250x353mm": "B4(ISO)", "iso_b5_176x250mm": "B5(ISO)", "jis_b4_257x364mm": "B4", "jis_b5_182x257mm": "B5",
                                "na_letter_8.5x11in": "레터", "na_legal_8.5x14in": "리갈"]
    var known: String? { Self.names[keyword] }
    var title: String { known ?? "\(width / 100)×\(height / 100)mm" }
    func fits(_ w: Int, _ h: Int) -> Bool {
        (abs(w - width) <= 200 && abs(h - height) <= 200) || (abs(h - width) <= 200 && abs(w - height) <= 200)
    }
}

enum PrintRange {
    /// "1-3, 5" → [1, 2, 3, 5]. 쪽 수를 벗어나거나 읽을 수 없으면 nil.
    static func parse(_ text: String, total: Int) -> [Int]? {
        var out: [Int] = []
        let parts = text.replacingOccurrences(of: "~", with: "-").split(separator: ",", omittingEmptySubsequences: true)
        for part in parts {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard (1...2).contains(ends.count), let a = ends[0], let b = ends[ends.count - 1], a >= 1, a <= b, b <= total else { return nil }
            out += Array(a...b).filter { !out.contains($0) }
        }
        return out.isEmpty ? nil : out
    }
}

struct PrintSettings {
    var copies = 1
    var sides = RasterStream.Sides.one
    var color = true
    var highQuality = false
    /// nil = 문서 용지대로.
    var media: String?
    /// 인쇄할 수 있는 영역 안으로 줄인다. 끄면 실제 크기.
    var fit = false
}

/// 프린터가 알려 준 것(Get-Printer-Attributes).
struct PrinterInfo {
    var name = "", model = ""
    var formats: [String] = []
    var urf: [String] = []
    var pwgDPI: [Int] = [], pwgTypes: [String] = [], pwgBack = "normal"
    var sides: [String] = []
    var colorModes: [String] = []
    var qualities: [Int] = []
    var media: [PrintMedia] = [], ready: [String] = [], mediaDefault: String?
    var maxCopies = 1
    var margin = 423                    // 1/100 mm
    var state = 0
    var reasons: [String] = []
    var accepting = true

    init() {}
    init(_ g: IppGroup) {
        func strings(_ n: String) -> [String] { g[n].compactMap(\.string) }
        name = strings("printer-info").first { !$0.isEmpty } ?? strings("printer-name").first ?? ""
        model = strings("printer-make-and-model").first ?? ""
        formats = strings("document-format-supported").map { $0.lowercased() }
        urf = strings("urf-supported").flatMap { $0.uppercased().split(separator: ",").map(String.init) }
        pwgDPI = g["pwg-raster-document-resolution-supported"].compactMap { if case .resolution(let x, let y, 3) = $0, x == y { return Int(x) } else { return nil } }
        pwgTypes = strings("pwg-raster-document-type-supported")
        pwgBack = strings("pwg-raster-document-sheet-back").first ?? "normal"
        sides = strings("sides-supported")
        colorModes = strings("print-color-mode-supported")
        if colorModes.isEmpty, g["color-supported"].first?.bool == true { colorModes = ["color", "monochrome"] }
        qualities = g["print-quality-supported"].compactMap(\.int)
        media = strings("media-supported").compactMap(PrintMedia.init)
        ready = strings("media-ready")
        mediaDefault = strings("media-default").first
        if case .range(_, let hi)? = g["copies-supported"].first { maxCopies = max(1, Int(hi)) }
        margin = ["left", "right", "top", "bottom"].compactMap { g["media-\($0)-margin-supported"].compactMap(\.int).min() }.max() ?? 423
        state = g["printer-state"].first?.int ?? 0
        reasons = strings("printer-state-reasons")
        accepting = g["printer-is-accepting-jobs"].first?.bool ?? true
    }

    /// 보낼 형식. URF → PWG → PDF. 그림으로 보내야 우리 화면과 똑같이 나온다.
    enum Output: Equatable { case raster(RasterStream.Format), pdf
        var mime: String { if case .raster(let f) = self { return f.rawValue }; return "application/pdf" }
    }
    var output: Output? {
        if formats.contains("image/urf") || !urf.isEmpty && formats.isEmpty { return .raster(.urf) }
        if formats.contains("image/pwg-raster") { return .raster(.pwg) }
        return formats.contains("application/pdf") ? .pdf : nil
    }

    var canColor: Bool {
        switch output {
        case .raster(.urf)?: return urf.isEmpty ? colorModes.contains("color") : urf.contains("SRGB24")
        case .raster(.pwg)?: return pwgTypes.contains("srgb_8")
        default: return colorModes.isEmpty || colorModes.contains("color")
        }
    }
    var canGray: Bool {
        switch output {
        case .raster(.urf)?: return urf.isEmpty || urf.contains("W8")
        case .raster(.pwg)?: return pwgTypes.isEmpty || pwgTypes.contains("sgray_8")
        default: return true
        }
    }
    var canDuplex: Bool { sides.contains("two-sided-long-edge") }

    /// 보통은 300dpi 에 가장 가까운(그보다 낮지 않은) 값, 곱게는 600dpi 까지.
    func dpi(high: Bool) -> Int {
        var list: [Int] = []
        switch output {
        case .raster(.urf)?: list = urf.first { $0.hasPrefix("RS") }?.dropFirst(2).split(separator: "-").compactMap { Int($0) } ?? []
        case .raster(.pwg)?: list = pwgDPI
        default: break
        }
        list = list.filter { (72...1200).contains($0) }.sorted()
        if high { return list.last { $0 <= 600 } ?? list.first ?? 300 }
        return list.first { $0 >= 300 } ?? list.last ?? 300
    }

    /// 뒷면을 그릴 때의 방향(가로, 세로). -1 은 뒤집기. PWG 5102.4 와 URF DM1~4 의 뜻이 같다.
    func backTransform(_ s: RasterStream.Sides) -> (Int, Int) {
        guard s != .one else { return (1, 1) }
        let long = s == .longEdge
        let back: String
        if output == .raster(.urf) {
            back = ["DM2": "flipped", "DM3": "rotated", "DM4": "manual-tumble"].first { urf.contains($0.key) }?.value ?? "normal"
        } else { back = pwgBack }
        switch back {
        case "flipped": return long ? (1, -1) : (-1, 1)
        case "rotated": return long ? (-1, -1) : (1, 1)
        case "manual-tumble": return long ? (1, 1) : (-1, -1)
        default: return (1, 1)
        }
    }

    /// 문서 용지(1/100 mm)에 맞는 프린터 용지. 없으면 A4, 그것도 없으면 프린터 기본.
    func media(for size: (Int, Int), chosen: String?) -> PrintMedia {
        if let chosen, let m = PrintMedia(chosen) { return m }
        let same = media.filter { $0.fits(size.0, size.1) }
        return same.first { ready.contains($0.keyword) } ?? same.first { $0.known != nil } ?? same.first
            ?? media.first { $0.keyword == "iso_a4_210x297mm" } ?? mediaDefault.flatMap(PrintMedia.init) ?? media.first ?? PrintMedia("iso_a4_210x297mm")!
    }

    static func explain(_ reasons: [String]) -> String {
        let words: [(String, String)] = [("media-empty", "용지 없음"), ("media-needed", "용지를 넣으십시오"), ("media-jam", "용지 걸림"), ("cover-open", "덮개 열림"), ("door-open", "문 열림"),
                                         ("toner-empty", "토너 없음"), ("marker-supply-empty", "잉크·토너 없음"), ("toner-low", "토너 부족"), ("marker-supply-low", "잉크·토너 부족"),
                                         ("media-low", "용지 부족"), ("output-area-full", "출력함 가득 참"), ("paused", "프린터 일시 정지"), ("shutdown", "프린터 꺼짐"), ("offline", "프린터 연결 안 됨")]
        var out: [String] = []
        for r in reasons { if let w = words.first(where: { r.hasPrefix($0.0) }), !out.contains(w.1) { out.append(w.1) } }
        return out.joined(separator: ", ")
    }

    /// 인쇄 요청의 머리(뒤에 문서가 이어 붙는다).
    func printRequest(uri: String, job: String, settings s: PrintSettings, media: PrintMedia, copies: Int) -> IppMessage {
        var attrs: [IppAttribute] = []
        if copies > 1 { attrs.append(IppAttribute("copies", .integer(Int32(copies)))) }
        if !sides.isEmpty {
            let want = s.sides == .one ? "one-sided" : s.sides == .longEdge ? "two-sided-long-edge" : "two-sided-short-edge"
            if sides.contains(want) { attrs.append(IppAttribute("sides", .keyword(want))) }
        }
        attrs.append(IppAttribute("media", .keyword(media.keyword)))
        let mode = s.color ? "color" : "monochrome"
        if colorModes.contains(mode) { attrs.append(IppAttribute("print-color-mode", .keyword(mode))) }
        let quality = s.highQuality ? 5 : 4
        if qualities.contains(quality) { attrs.append(IppAttribute("print-quality", .enumeration(Int32(quality)))) }
        return IppMessage(code: IppMessage.Operation.printJob, groups: [
            Self.head(uri, [IppAttribute("job-name", .name(Self.clip(job))), IppAttribute("document-format", .mime(output?.mime ?? "application/pdf"))]),
            IppGroup(tag: IppGroup.job, attributes: attrs),
        ])
    }

    /// 이름 값은 255바이트까지다. 글자 중간에서 자르지 않는다.
    static func clip(_ s: String) -> String {
        var out = s
        while out.utf8.count > 255 { out.removeLast() }
        return out
    }

    static func head(_ uri: String, _ more: [IppAttribute]) -> IppGroup {
        IppGroup(tag: IppGroup.operation, attributes: [
            IppAttribute("attributes-charset", .charset("utf-8")),
            IppAttribute("attributes-natural-language", .language("en")),
            IppAttribute("printer-uri", .uri(uri)),
            IppAttribute("requesting-user-name", .name("HWP4tvOS")),
        ] + more)
    }
}
