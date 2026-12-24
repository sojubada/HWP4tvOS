import Foundation

/// 프린터가 알아듣는 쪽 그림 형식 두 가지.
/// - URF(image/urf, Apple Raster): AirPrint 프린터는 모두 받는다.
/// - PWG(image/pwg-raster, PWG 5102.4): IPP Everywhere 프린터가 받는다.
/// 둘 다 줄 단위로 압축하므로 A4 300dpi 한 쪽(25MB)을 통째로 들고 있지 않아도 된다.
final class RasterStream {
    enum Format: String { case urf = "image/urf", pwg = "image/pwg-raster" }
    enum Sides { case one, longEdge, shortEdge }

    struct Page {
        var width: Int, height: Int, dpi: Int
        var color: Bool
        var sides: Sides = .one
        var highQuality = false
        /// 종이 크기(포인트)와 이름 — PWG 머리에 적는다.
        var points: (Int, Int) = (595, 842)
        var mediaName = ""
        /// 뒷면을 어떻게 뒤집어 그렸는지(PWG 머리에 적는다). 1 또는 -1.
        var crossFeed = 1, feed = 1
        var channels: Int { color ? 3 : 1 }
    }

    private let format: Format
    private let write: (Data) throws -> Void
    private let total: Int
    private var page: Page?
    private var line: [UInt8] = []
    private var repeats = 0
    private var rows = 0
    private var out = Data()
    private(set) var bytes = 0

    init(_ format: Format, pages: Int, write: @escaping (Data) throws -> Void) throws {
        self.format = format
        self.write = write
        total = pages
        switch format {
        case .urf: out.append(Data("UNIRAST\0".utf8)); out.put32(UInt32(pages))
        case .pwg: out.append(Data("RaS2".utf8))
        }
        try flush()
    }

    private func flush() throws { bytes += out.count; try write(out); out.removeAll(keepingCapacity: true) }

    func begin(_ p: Page) throws {
        page = p
        rows = 0
        repeats = 0
        line = []
        out.append(format == .urf ? Self.urfHeader(p) : Self.pwgHeader(p, total: total))
    }

    /// 위에서 아래로 줄을 더한다. 한 줄은 width × channels 바이트.
    func add(_ row: UnsafeBufferPointer<UInt8>) throws {
        guard let page, rows < page.height, row.count == page.width * page.channels else { return }
        rows += 1
        let same = repeats > 0 && line.withUnsafeBufferPointer { memcmp($0.baseAddress!, row.baseAddress!, row.count) == 0 }
        if same, repeats < 256 { repeats += 1; return }
        pack(page.channels)
        line = Array(row)
        repeats = 1
        if out.count > 256 * 1024 { try flush() }
    }

    /// 모자란 줄은 흰색으로 채우고 쪽을 닫는다.
    func end() throws {
        guard let page else { return }
        if rows < page.height {
            let white = [UInt8](repeating: 255, count: page.width * page.channels)
            while rows < page.height { try white.withUnsafeBufferPointer { try add($0) } }
        }
        pack(page.channels)
        repeats = 0
        self.page = nil
        try flush()
    }

    /// 고친 PackBits: [줄 되풀이 수 − 1] 다음에 0…127 = 다음 화소를 n+1번, 129…255 = 다음 257−n 화소를 그대로.
    private func pack(_ n: Int) {
        guard repeats > 0 else { return }
        out.append(UInt8(repeats - 1))
        let count = line.count / n
        line.withUnsafeBufferPointer { p in
            func equal(_ a: Int, _ b: Int) -> Bool {
                for k in 0..<n where p[a * n + k] != p[b * n + k] { return false }
                return true
            }
            var i = 0
            while i < count {
                var j = i + 1
                if j < count, equal(i, j) {
                    while j < count, j - i < 128, equal(i, j) { j += 1 }
                    out.append(UInt8(j - i - 1))
                    out.append(UnsafeBufferPointer(rebasing: p[(i * n)..<((i + 1) * n)]))
                } else {
                    while j < count, j - i < 128, j + 1 >= count || !equal(j, j + 1) { j += 1 }
                    out.append(UInt8(j - i == 1 ? 0 : 257 - (j - i)))
                    out.append(UnsafeBufferPointer(rebasing: p[(i * n)..<(j * n)]))
                }
                i = j
            }
        }
    }

    // MARK: 머리

    static func urfHeader(_ p: Page) -> Data {
        var d = Data([UInt8(p.channels * 8), p.color ? 1 : 0,                       // 1 = sRGB, 0 = sGray
                      p.sides == .one ? 1 : p.sides == .shortEdge ? 2 : 3, p.highQuality ? 5 : 4,
                      0, 0, 0, 0, 0, 0, 0, 0])
        d.put32(UInt32(p.width)); d.put32(UInt32(p.height)); d.put32(UInt32(p.dpi))
        d.append(Data(count: 8))
        return d
    }

    static func pwgHeader(_ p: Page, total: Int) -> Data {
        var d = Data(count: 1796)
        func text(_ at: Int, _ s: String) { for (i, b) in s.utf8.prefix(63).enumerated() { d[at + i] = b } }
        func num(_ at: Int, _ v: Int) { let u = UInt32(bitPattern: Int32(v)); for i in 0..<4 { d[at + i] = UInt8(u >> (24 - 8 * i) & 255) } }
        text(0, "PwgRaster")
        num(272, p.sides == .one ? 0 : 1)
        num(276, p.dpi); num(280, p.dpi)
        num(340, 1)
        num(352, p.points.0); num(356, p.points.1)
        num(368, p.sides == .shortEdge ? 1 : 0)
        num(372, p.width); num(376, p.height)
        num(384, 8); num(388, p.channels * 8); num(392, p.width * p.channels)
        num(400, p.color ? 19 : 18)                                                  // 19 = sRGB, 18 = sGray
        num(420, p.channels)
        num(452, total)
        num(456, p.crossFeed); num(460, p.feed)
        num(472, p.width); num(476, p.height)                                        // 그림 상자(왼쪽·위는 0)
        num(480, 0xFFFFFF)
        num(484, p.highQuality ? 5 : 4)
        text(1732, p.mediaName)
        return d
    }
}
