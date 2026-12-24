import CoreGraphics
import Foundation

/// 문서 인쇄(FL-29) — 쪽을 그려 프린터 형식으로 바꾸고 보낸 뒤 끝날 때까지 지켜본다.
///
/// 엔진 스레드는 쪽 PDF 만 만들고, 그림으로 바꾸는 일은 따로 둔 줄에서 한다(그동안에도 편집할 수 있게).
final class DocumentPrinter {
    struct Report { var pages = 0, bytes = 0, ms = 0, dpi = 0; var format = "", watched = false }
    typealias Loader = (UInt32, @escaping (Result<Data, Error>) -> Void) -> Void

    private let client: IppClient
    private let info: PrinterInfo
    private let settings: PrintSettings
    private let jobName: String
    private let queue = DispatchQueue(label: "hwp4tvos.print", qos: .userInitiated)
    private let lock = NSLock()
    private var stopped = false
    private var over = false
    private var jobID: Int?
    /// 메인 스레드에서 부른다.
    var onStatus: ((String) -> Void)?

    init(client: IppClient, info: PrinterInfo, settings: PrintSettings, jobName: String) {
        self.client = client
        self.info = info
        self.settings = settings
        self.jobName = jobName
    }

    private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        guard !over else { return }                     // 끝난 뒤에는 연결이 닫혀 있다
        guard let id = jobID else { stopped = true; client.cancelUpload(); return }
        // 이미 프린터로 넘어갔으면 프린터가 받아들였을 때만 취소된 것이다.
        client.cancel(id) { [self] r in
            switch r {
            case .success: lock.lock(); stopped = true; lock.unlock()
            case .failure: tell("프린터가 취소를 받지 않았습니다 — 프린터에서 직접 멈추십시오")
            }
        }
    }
    private func tell(_ s: String) { DispatchQueue.main.async { self.onStatus?(s) } }

    /// `load` 는 쪽 하나의 PDF 를 준다. 끝나면 메인 스레드에서 알린다.
    func run(pages: [UInt32], load: @escaping Loader, _ completion: @escaping (Result<Report, Error>) -> Void) {
        let started = Date()
        var file: URL?
        func finish(_ r: Result<Report, Error>) {
            if let file { try? FileManager.default.removeItem(at: file) }
            lock.lock(); over = true; lock.unlock()
            client.finish()
            DispatchQueue.main.async { completion(self.isStopped ? .failure(PrintError.canceled) : r) }
        }
        guard let first = pages.first else { finish(.failure(PrintError.noPages)); return }
        guard let output = info.output else { finish(.failure(PrintError.noFormat(info.formats.joined(separator: ", ")))); return }
        load(first) { [self] r in
            queue.async { [self] in
                do {
                    let box = try Self.page(r.get()).getBoxRect(.mediaBox)
                    let media = info.media(for: (Int((box.width * 2540 / 96).rounded()), Int((box.height * 2540 / 96).rounded())), chosen: settings.media)
                    // 프린터가 여러 부를 못 세면 쪽을 되풀이해 보낸다.
                    let copies = settings.copies <= info.maxCopies ? settings.copies : 1
                    var sheets = pages
                    if copies != settings.copies {
                        // 양면이면 다음 부가 뒷면에서 시작하지 않게 빈 쪽(0)을 끼운다.
                        let gap: [UInt32] = settings.sides != .one && pages.count % 2 == 1 ? [0] : []
                        for _ in 1..<settings.copies { sheets += gap + pages }
                    }
                    let order = sheets
                    let url = try DocumentSaver.cachesSubdirectory("Print").appendingPathComponent("\(UUID().uuidString).ipp")
                    file = url
                    try info.printRequest(uri: client.address.uri, job: jobName, settings: settings, media: media, copies: copies).encoded().write(to: url)
                    let handle = try FileHandle(forWritingTo: url)
                    try handle.seekToEnd()
                    var report = Report(pages: pages.count, format: output.mime)
                    let sink: Sink
                    switch output {
                    case .raster(let f):
                        report.dpi = info.dpi(high: settings.highQuality)
                        sink = try RasterSink(f, pages: order.count, dpi: report.dpi, media: media, info: info, settings: settings) { try handle.write(contentsOf: $0) }
                    case .pdf: sink = try PdfSink(media: media, info: info, settings: settings) { try handle.write(contentsOf: $0) }
                    }
                    func next(_ i: Int) {
                        if isStopped { try? handle.close(); finish(.failure(PrintError.canceled)); return }
                        guard i < order.count else {
                            do { try sink.close(); try handle.close() } catch { finish(.failure(error)); return }
                            report.bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                            deliver(url, report, started, finish)
                            return
                        }
                        tell("인쇄할 쪽 만드는 중 \(i + 1)/\(order.count)")
                        if order[i] == 0 {
                            do { try sink.add(nil, index: i) } catch { try? handle.close(); finish(.failure(error)); return }
                            next(i + 1)
                            return
                        }
                        load(order[i]) { [self] r in
                            queue.async {
                                do { try autoreleasepool { try sink.add(Self.page(r.get()), index: i) } } catch {
                                    try? handle.close()
                                    finish(.failure(error))
                                    return
                                }
                                next(i + 1)
                            }
                        }
                    }
                    next(0)
                } catch { finish(.failure(error)) }
            }
        }
    }

    private func deliver(_ url: URL, _ report: Report, _ started: Date, _ finish: @escaping (Result<Report, Error>) -> Void) {
        let made = Int(Date().timeIntervalSince(started) * 1000)
        DiagLog.info(.storage, "print send", detail: "format=\(report.format) dpi=\(report.dpi) pages=\(report.pages) bytes=\(report.bytes) ms=\(made)")
        var shown = -1
        client.onProgress = { [weak self] p in
            let n = Int(p * 100)
            if n / 5 != shown { shown = n / 5; self?.tell("프린터로 보내는 중 \(n)%") }
        }
        client.print(file: url) { [self] r in
            switch r {
            case .failure(let e): finish(.failure(e))
            case .success(let m):
                var report = report
                report.ms = Int(Date().timeIntervalSince(started) * 1000)
                guard let id = m.group(IppGroup.job)?["job-id"].first?.int else { finish(.success(report)); return }
                lock.lock(); jobID = id; let late = stopped; lock.unlock()
                if late { client.cancel(id) { _ in finish(.failure(PrintError.canceled)) }; return }
                tell("프린터에 보냈습니다 — 인쇄를 기다리는 중")
                watch(id, report, started, tries: 0, finish)
            }
        }
    }

    /// 2초마다 묻되 10분까지만. 응답을 못 받아도 이미 보낸 뒤이므로 실패로 보지 않는다.
    private func watch(_ id: Int, _ report: Report, _ started: Date, tries: Int, _ finish: @escaping (Result<Report, Error>) -> Void) {
        client.job(id) { [self] r in
            var report = report
            guard case .success(let s) = r, s.state > 0, !isStopped, tries < 300 else { finish(.success(report)); return }
            if s.isOver {
                report.ms = Int(Date().timeIntervalSince(started) * 1000)
                report.watched = true
                let why = PrinterInfo.explain(s.reasons)
                DiagLog.info(.storage, "print job", detail: "id=\(id) state=\(s.state) sheets=\(s.sheets ?? -1) ms=\(report.ms)")
                switch s.state {
                case 9: finish(.success(report))
                case 7: finish(.failure(PrintError.canceled))
                default: finish(.failure(NSError(domain: "print", code: s.state, userInfo: [NSLocalizedDescriptionKey: "프린터가 작업을 중단했습니다" + (why.isEmpty ? "" : "(\(why))")])))
                }
                return
            }
            // 용지 없음 같은 까닭은 작업이 아니라 프린터 쪽에 적히는 기종이 많다.
            client.info { [self] p in
                let why = PrinterInfo.explain(s.reasons + ((try? p.get())?.reasons ?? []))
                tell((s.state == 5 ? "인쇄 중" : s.state == 6 ? "프린터가 멈췄습니다" : "프린터에서 차례를 기다리는 중") + (why.isEmpty ? "" : " — \(why)"))
                queue.asyncAfter(deadline: .now() + 2) { self.watch(id, report, started, tries: tries + 1, finish) }
            }
        }
    }

    private static func page(_ data: Data) throws -> CGPDFPage {
        guard let p = CGDataProvider(data: data as CFData), let d = CGPDFDocument(p), let first = d.page(at: 1) else { throw CocoaError(.fileReadCorruptFile) }
        return first
    }

    // MARK: 종이에 놓기

    /// 종이(가로 W, 세로 H, 1인치 = dpi) 위에 쪽을 놓는다. 가로 쪽은 돌리고, 크기가 다르면 가운데에.
    static func place(_ page: CGPDFPage, in c: CGContext, paper: CGSize, dpi: CGFloat, fit: Bool, margin: Int) {
        let box = page.getBoxRect(.mediaBox)
        guard box.width > 0, box.height > 0 else { return }
        var area = paper
        if (box.width > box.height) != (paper.width > paper.height), abs(box.width - box.height) > 1 {
            c.translateBy(x: paper.width, y: 0)
            c.rotate(by: .pi / 2)
            area = CGSize(width: paper.height, height: paper.width)
        }
        let edge = fit ? CGFloat(margin) / 2540 * dpi : 0
        let limit = min((area.width - 2 * edge) / box.width, (area.height - 2 * edge) / box.height)
        let actual = dpi / 96                                    // 엔진의 쪽 PDF 는 96dpi 점 단위다
        // 종이와 2mm 안으로 같은 쪽은 줄이지 않는다.
        let slack = 1 + 0.0787 * dpi / min(area.width, area.height)
        let k = fit ? limit : (actual <= limit * slack ? actual : limit)
        c.translateBy(x: (area.width - box.width * k) / 2, y: (area.height - box.height * k) / 2)
        c.scaleBy(x: k, y: k)
        c.translateBy(x: -box.minX, y: -box.minY)
        c.drawPDFPage(page)
    }
}

private protocol Sink {
    func add(_ page: CGPDFPage?, index: Int) throws
    func close() throws
}

/// 띠(512줄)로 나눠 그려 흘려 보낸다 — 600dpi 컬러 A4 도 한 번에 10MB 만 쓴다.
private final class RasterSink: Sink {
    private let stream: RasterStream
    private var spec: RasterStream.Page
    private let color: Bool, fit: Bool, margin: Int
    private let back: (Int, Int)
    private let band = 512

    init(_ format: RasterStream.Format, pages: Int, dpi: Int, media: PrintMedia, info: PrinterInfo, settings: PrintSettings, write: @escaping (Data) throws -> Void) throws {
        stream = try RasterStream(format, pages: pages, write: write)
        func px(_ v: Int) -> Int { Int((Double(v) / 2540 * Double(dpi)).rounded()) }
        color = settings.color && info.canColor
        // 흑백 형식을 못 받는 프린터에는 회색 그림을 컬러 형식에 담아 보낸다.
        spec = RasterStream.Page(width: px(media.width), height: px(media.height), dpi: dpi, color: color || !info.canGray)
        spec.sides = info.canDuplex ? settings.sides : .one
        spec.highQuality = settings.highQuality
        spec.points = (Int((Double(media.width) * 72 / 2540).rounded()), Int((Double(media.height) * 72 / 2540).rounded()))
        spec.mediaName = media.keyword
        back = info.backTransform(spec.sides)
        fit = settings.fit
        margin = info.margin
    }

    func add(_ page: CGPDFPage?, index: Int) throws {
        var s = spec
        let turned = index % 2 == 1 ? back : (1, 1)
        s.crossFeed = turned.0
        s.feed = turned.1
        try stream.begin(s)
        let w = s.width, h = s.height, inks = color ? 4 : 1
        let space = color ? CGColorSpace(name: CGColorSpace.sRGB)! : CGColorSpaceCreateDeviceGray()
        let info = color ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue
        guard let c = CGContext(data: nil, width: w, height: band, bitsPerComponent: 8, bytesPerRow: w * inks, space: space, bitmapInfo: info), let data = c.data else { throw CocoaError(.fileWriteUnknown) }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var row = [UInt8](repeating: 255, count: w * s.channels)
        var top = 0
        while top < h {
            memset(data, 255, w * inks * band)
            c.saveGState()
            c.interpolationQuality = .high
            c.translateBy(x: 0, y: CGFloat(band + top - h))       // 위에서 top 줄째부터가 이 띠에 들어온다
            if turned.0 < 0 { c.translateBy(x: CGFloat(w), y: 0); c.scaleBy(x: -1, y: 1) }
            if turned.1 < 0 { c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: 1, y: -1) }
            if let page { DocumentPrinter.place(page, in: c, paper: CGSize(width: w, height: h), dpi: CGFloat(s.dpi), fit: fit, margin: margin) }
            c.restoreGState()
            for y in 0..<min(band, h - top) {
                let from = pixels + y * w * inks
                if s.channels == inks {
                    try stream.add(UnsafeBufferPointer(start: from, count: w))
                } else {
                    row.withUnsafeMutableBufferPointer { to in
                        if inks == 4 {
                            for x in 0..<w { to[x * 3] = from[x * 4]; to[x * 3 + 1] = from[x * 4 + 1]; to[x * 3 + 2] = from[x * 4 + 2] }
                        } else {
                            for x in 0..<w { to[x * 3] = from[x]; to[x * 3 + 1] = from[x]; to[x * 3 + 2] = from[x] }
                        }
                    }
                    try row.withUnsafeBufferPointer { try stream.add($0) }
                }
            }
            top += band
        }
        try stream.end()
    }
    func close() throws {}
}

/// 그림 형식을 못 받는 프린터용 — 고른 용지 크기의 PDF 하나로.
private final class PdfSink: Sink {
    private let data = NSMutableData()
    private let c: CGContext
    private var paper: CGRect
    private let fit: Bool, margin: Int
    private let write: (Data) throws -> Void

    init(media: PrintMedia, info: PrinterInfo, settings: PrintSettings, write: @escaping (Data) throws -> Void) throws {
        paper = CGRect(x: 0, y: 0, width: Double(media.width) * 72 / 2540, height: Double(media.height) * 72 / 2540)
        fit = settings.fit
        margin = info.margin
        self.write = write
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let c = CGContext(consumer: consumer, mediaBox: &paper, nil) else { throw CocoaError(.fileWriteUnknown) }
        self.c = c
    }
    func add(_ page: CGPDFPage?, index: Int) throws {
        c.beginPage(mediaBox: &paper)
        if let page { DocumentPrinter.place(page, in: c, paper: paper.size, dpi: 72, fit: fit, margin: margin) }
        c.endPage()
    }
    func close() throws { c.closePDF(); try write(data as Data) }
}
