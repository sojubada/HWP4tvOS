// 인쇄 코드(HWP4tvOS/Print)의 규약 시험 — CUPS 의 가상 프린터(ippeveprinter)에 실제로 보낸다. 리눅스에서 돈다.
// 쓰는 법: print-smoke <ipp 주소> <임시 폴더>
import Foundation

var failed = 0
func check(_ what: String, _ ok: Bool, _ seen: Any = "") { print(ok ? "ok   \(what)" : "FAIL \(what): \(seen)"); if !ok { failed += 1 } }
func wait<T>(_ body: (@escaping (T) -> Void) -> Void) -> T {
    let s = DispatchSemaphore(value: 0)
    var out: T!
    body { out = $0; s.signal() }
    s.wait()
    return out
}

// 1. 메시지 왕복과 망가진 응답
let m = IppMessage(code: 2, groups: [IppGroup(tag: 1, attributes: [IppAttribute("a", [.keyword("x"), .keyword("한글")]), IppAttribute("n", .integer(-5)), IppAttribute("b", .boolean(true)),
    IppAttribute("r", .range(1, 99)), IppAttribute("d", .resolution(x: 300, y: 600, unit: 3)),
    IppAttribute("c", [.collection([IppAttribute("size", .collection([IppAttribute("x", .integer(21000)), IppAttribute("y", .integer(29700))])), IppAttribute("k", [.keyword("p"), .keyword("q")])]), .collection([])])])])
let raw = m.encoded()
check("IPP 왕복", (try? IppMessage(raw))?.groups == m.groups, (try? IppMessage(raw))?.groups as Any)
var survived = 0
for n in 0..<raw.count { if (try? IppMessage(raw.prefix(n))) == nil { survived += 1 } }
check("잘린 응답 거절", survived == raw.count, survived)
var seed: UInt64 = 7
for _ in 0..<20000 {
    var d = [UInt8](raw)
    for _ in 0..<3 { seed = seed &* 6364136223846793005 &+ 1442695040888963407; d[Int(seed >> 33) % d.count] = UInt8(truncatingIfNeeded: seed >> 20) }
    _ = try? IppMessage(Data(d))
}
check("깨진 응답 2만 개에도 죽지 않음", true)

// 2. 설정 읽기
check("쪽 범위", PrintRange.parse("1-3, 5,2", total: 9) == [1, 2, 3, 5] && PrintRange.parse("3~4", total: 4) == [3, 4], "")
check("틀린 쪽 범위", ["", "0", "5-3", "1-10", "a", "1-2-3", "-"].allSatisfy { PrintRange.parse($0, total: 9) == nil })
check("용지 이름", PrintMedia("iso_a4_210x297mm")?.width == 21000 && PrintMedia("na_letter_8.5x11in")?.height == 27940 && PrintMedia("auto") == nil && PrintMedia("custom_min_a") == nil)
check("주소", PrinterAddress.typed("192.168.0.20")?.url.absoluteString == "http://192.168.0.20:631/ipp/print" && PrinterAddress.typed("https://p.local:443/x")?.uri == "ipps://p.local:443/x"
    && PrinterAddress.typed("p.local:8631/ipp/print")?.uri == "ipp://p.local:8631/ipp/print" && PrinterAddress.typed("a b") == nil && PrinterAddress.typed("") == nil, PrinterAddress.typed("192.168.0.20") as Any)
var duplex = PrinterInfo()
duplex.formats = ["image/urf"]; duplex.urf = ["W8", "SRGB24", "DM3", "RS300-600"]
check("뒷면 방향", duplex.backTransform(.longEdge) == (-1, -1) && duplex.backTransform(.shortEdge) == (1, 1))
check("해상도", duplex.dpi(high: false) == 300 && duplex.dpi(high: true) == 600)

// 3. 프린터에 물어보고 형식별로 인쇄
let address = PrinterAddress(uri: CommandLine.arguments[1])!
let dir = URL(fileURLWithPath: CommandLine.arguments[2])
let client = IppClient(address)
var info: PrinterInfo
switch wait({ client.info($0) }) {
case .failure(let e): print("FAIL 프린터 정보: \(e)"); exit(1)
case .success(let i): info = i
}
print("printer \(info.name) model=\(info.model) out=\(info.output?.mime ?? "-") urf=\(info.urf) pwg=\(info.pwgDPI) \(info.pwgTypes) back=\(info.pwgBack) sides=\(info.sides) media=\(info.media.count) copies=\(info.maxCopies) margin=\(info.margin)")
check("프린터 정보", !info.name.isEmpty && info.output != nil && info.media.contains { $0.keyword == "iso_a4_210x297mm" })

/// 쪽마다 다른 무늬: 테두리, 색 띠, 화소마다 바뀌는 바둑무늬, 긴 흰 부분.
func pixel(_ x: Int, _ y: Int, _ page: Int, _ w: Int, _ h: Int) -> (UInt8, UInt8, UInt8) {
    if x < 8 || y < 8 || x >= w - 8 || y >= h - 8 { return (0, 0, 0) }
    if (100..<200).contains(y) { return (UInt8(x % 256), UInt8(page * 60), 255) }
    if (300..<340).contains(y), x < 700 { return (x + y) % 2 == 0 ? (0, 0, 0) : (255, 255, 255) }
    if (400..<1000).contains(y), x > 200, x < 200 + 300 * page { return (200, 30, 30) }
    return (255, 255, 255)
}
for format in [RasterStream.Format.urf, .pwg] {
    for color in [true, false] {
        info.formats = [format.rawValue]
        let media = info.media(for: (21000, 29700), chosen: nil)
        var set = PrintSettings()
        set.color = color
        set.sides = info.canDuplex ? .longEdge : .one
        let name = "\(format)-\(color ? "color" : "gray")"
        let file = dir.appendingPathComponent(name + ".ipp")
        try info.printRequest(uri: address.uri, job: "한글 문서 \(name)", settings: set, media: media, copies: 1).encoded().write(to: file)
        let h = try FileHandle(forWritingTo: file)
        try h.seekToEnd()
        let head = try h.offset()
        let dpi = info.dpi(high: false), w = media.width * dpi / 2540, tall = media.height * dpi / 2540
        let s = try RasterStream(format, pages: 2) { try h.write(contentsOf: $0) }
        var sum: UInt64 = 0
        for page in 1...2 {
            var p = RasterStream.Page(width: w, height: tall, dpi: dpi, color: color)
            p.sides = set.sides; p.mediaName = media.keyword
            try s.begin(p)
            var row = [UInt8](repeating: 0, count: w * p.channels)
            for y in 0..<tall {
                for x in 0..<w {
                    let c = pixel(x, y, page, w, tall)
                    if color { row[x * 3] = c.0; row[x * 3 + 1] = c.1; row[x * 3 + 2] = c.2 } else { row[x] = UInt8((Int(c.0) + Int(c.1) + Int(c.2)) / 3) }
                }
                for b in row { sum = (sum &* 31 &+ UInt64(b)) & 0xFFFF_FFFF }
                try row.withUnsafeBufferPointer { try s.add($0) }
            }
            try s.end()
        }
        try h.close()
        try Data(contentsOf: file).dropFirst(Int(head)).write(to: dir.appendingPathComponent(name + ".ras"))
        print("SUM \(name) \(w) \(tall) \(dpi) \(sum) bytes=\(s.bytes)")
        switch wait({ client.print(file: file, $0) }) {
        case .failure(let e): check("보내기 \(name)", false, e.localizedDescription)
        case .success(let r):
            let id = r.group(IppGroup.job)?["job-id"].first?.int ?? -1
            var state = 0
            for _ in 0..<60 {
                if case .success(let j) = wait({ client.job(id, $0) }) as Result<IppClient.JobStatus, Error> { state = j.state; if j.isOver { break } }
                Thread.sleep(forTimeInterval: 0.5)
            }
            check("인쇄 \(name)", state == 9, "job=\(id) state=\(state)")
        }
    }
}
// 4. 거절을 알아듣는가
info.formats = ["application/x-none"]
check("모르는 형식", info.output == nil)
let bad = IppClient(PrinterAddress(uri: "ipp://localhost:1/ipp/print")!)
if case .success = wait({ bad.info($0) }) as Result<PrinterInfo, Error> { check("없는 프린터", false) } else { check("없는 프린터", true) }
if case .failure(let e) = wait({ client.job(9999, $0) }) as Result<IppClient.JobStatus, Error> { check("없는 작업", true); print("     \(e.localizedDescription)") } else { check("없는 작업", false) }
print("SUMMARY failed=\(failed)")
exit(failed == 0 ? 0 : 1)
