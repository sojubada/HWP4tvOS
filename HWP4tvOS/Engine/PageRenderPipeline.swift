// 쪽 그림 = renderPagePdf(PDF 바이트) → CGPDFDocument → 비트맵. 계약서 9절, 설계 5.4절(v3.2).
// (`render`·`renderRegion` 은 애플TV 빌드에서 featureDisabled — native-skia 전용)
import UIKit

public struct RenderedPage {
    public let page: UInt32
    public let image: UIImage
    /// 문서 좌표계의 쪽 크기(pt). 화면 ↔ 문서 좌표 변환의 기준이다.
    public let pageSizePt: CGSize
    public let revision: UInt64
    public let fontGeneration: UInt64
    public let elapsedMs: Int
    public let fromCache: Bool
}

/// 쪽을 그려 오는 길.
///
/// **엔진 스레드 하나만 쓴다.** 자기 큐를 만들지 않는다 — 세션이 스레드에 묶여 있어서
/// 직렬 큐로도 안 된다(설계 5.1절). `RhwpEngineThread.perform` 이 결과를 메인으로 돌려준다.
///
/// 캐시는 우리 LRU 다. 엔진 캐시 상한은 애플TV 에서 쓸 수 없다(설계 11.2절).
public final class PageRenderPipeline {
    private let session: RhwpSession
    private let engine = RhwpEngineThread.shared
    public let cache: PageBitmapLRUCache

    /// 30초마다 캐시·메모리 숫자를 로그에 남긴다.
    private var statsTimer: Timer?

    public init(session: RhwpSession, cache: PageBitmapLRUCache = PageBitmapLRUCache()) {
        self.session = session
        self.cache = cache
        startStatsTimer()
    }

    deinit {
        statsTimer?.invalidate()
    }

    private func startStatsTimer() {
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            DiagLog.info(.storage, "page cache", detail: self.cache.stats().logLine)
        }
        RunLoop.main.add(timer, forMode: .common)
        statsTimer = timer
    }

    /// 메모리 경고를 받았을 때. 비트맵을 전부 버리고 엔진 캐시도 털어 낸다.
    public func handleMemoryPressure() {
        let before = cache.stats()
        cache.clearAll()
        engine.async { [session] in
            try? session.request(.clearCaches)
        }
        DiagLog.warn(.storage, "메모리 경고 — 캐시 비움", detail: before.logLine)
    }

    /// 쪽 하나를 그린다. 캐시에 있으면 그것을 쓴다.
    public func renderPage(page: UInt32,
                           scale: Double,
                           traceId: String? = nil,
                           completion: @escaping (Result<RenderedPage, Error>) -> Void) {
        let traceId = traceId ?? DiagLog.newTrace()
        engine.perform({ [session, cache] () throws -> RenderedPage in
            let started = Date()

            // ① 캐시. 키에 (revision, fontGeneration) 이 들어 있으므로 옛 그림은 애초에 안 맞는다.
            let key = PageCacheKey(page: page, scale: scale,
                                   revision: session.lastRevision,
                                   fontGeneration: session.lastFontGeneration)
            if let hit = cache.lookup(key) {
                return RenderedPage(page: page, image: hit.image, pageSizePt: hit.pageSize,
                                    revision: key.revision, fontGeneration: key.fontGeneration,
                                    elapsedMs: 0, fromCache: true)
            }

            // ② 쪽 PDF 는 엔진 스레드에서 받고, 그 자리에서 비트맵으로 굽는다.
            let engineStarted = Date()
            let pdfPage = try session.request(
                .renderPagePdf(page: page, scale: scale, fontPaths: BundledFonts.paths),
                as: RhwpPdfPage.self, traceId: traceId)
            let pdf = try session.takeBuffer(pdfPage.buffer, byteLength: pdfPage.byteLength)
            let engineMs = Int(Date().timeIntervalSince(engineStarted) * 1000)

            let rasterStarted = Date()
            let image = try Self.rasterize(pdf: pdf, widthPt: pdfPage.widthPt,
                                           heightPt: pdfPage.heightPt, scale: scale)
            let rasterMs = Int(Date().timeIntervalSince(rasterStarted) * 1000)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            let pageSizePt = CGSize(width: pdfPage.widthPt, height: pdfPage.heightPt)
            let cost = max(1, Int(image.size.width * image.size.height * 4))

            // ③ 캐시에 넣기 전에 옛 리비전·글꼴 세대를 버린다.
            let dropped = cache.invalidateStale(revision: pdfPage.revision,
                                                fontGeneration: pdfPage.fontGeneration)
            let finalKey = PageCacheKey(page: page, scale: scale,
                                        revision: pdfPage.revision,
                                        fontGeneration: pdfPage.fontGeneration)
            cache.insert(key: finalKey, image: image, pageSize: pageSizePt,
                         revision: pdfPage.revision, fontGeneration: pdfPage.fontGeneration,
                         cost: cost)

            let ptText = "\(Int(pdfPage.widthPt.rounded()))x\(Int(pdfPage.heightPt.rounded()))"
            let pxText = "\(Int(image.size.width))x\(Int(image.size.height))"
            // 긴 + 연결은 타입 검사 시간 초과를 낸 적이 있다(RhwpSession:30) → 조각을 배열로 잇는다.
            let parts: [String] = [
                "p=\(page)", "scale=\(scale)",
                "rev=\(pdfPage.revision)", "fg=\(pdfPage.fontGeneration)",
                "pt=\(ptText)", "px=\(pxText)",
                "pdfBytes=\(pdf.count)", "fonts=\(BundledFonts.paths.count)",
                "engineMs=\(engineMs)", "rasterMs=\(rasterMs)",
                "stale버림=\(dropped)", "ms=\(elapsed)",
                // 엔진 안쪽 시간 — 느릴 때 글꼴 준비·SVG·PDF 중 어디인지 가른다
                "fontDb=\(pdfPage.fontDbCached.map { $0 ? "hit" : "miss" } ?? "-")",
                "faces=\(pdfPage.fontFaces ?? -1)", "fontFail=\(pdfPage.fontLoadFailed ?? -1)",
                "svgBytes=\(pdfPage.svgBytes ?? -1)",
                "msFont=\(pdfPage.msFont ?? -1)", "msSvg=\(pdfPage.msSvg ?? -1)", "msPdf=\(pdfPage.msPdf ?? -1)",
            ]
            DiagLog.info(.render, "page", traceId: traceId, detail: parts.joined(separator: " "))

            return RenderedPage(page: page, image: image, pageSizePt: pageSizePt,
                                revision: pdfPage.revision,
                                fontGeneration: pdfPage.fontGeneration,
                                elapsedMs: elapsed, fromCache: false)
        }, completion: { result in
            if case .failure(let error) = result {
                DiagLog.error(.render, "page 실패", traceId: traceId, error: error,
                              detail: "p=\(page) scale=\(scale)")
            }
            completion(result)
        })
    }

    /// 한 쪽짜리 PDF 를 비트맵으로 굽는다. CGPDF 쪽 번호는 1부터다.
    private static func rasterize(pdf: Data, widthPt: Double, heightPt: Double,
                                  scale: Double) throws -> UIImage {
        let pxW = (widthPt * scale).rounded()
        let pxH = (heightPt * scale).rounded()
        guard pxW.isFinite, pxH.isFinite, pxW > 0, pxH > 0, pxW <= 16384, pxH <= 16384 else {
            throw PdfRasterError.badSize(w: pxW, h: pxH)
        }
        guard let provider = CGDataProvider(data: pdf as CFData),
              let doc = CGPDFDocument(provider) else {
            throw PdfRasterError.badPdf(bytes: pdf.count)
        }
        guard let pdfPage = doc.page(at: 1) else {
            throw PdfRasterError.noPage
        }

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: pxW, height: pxH)
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.translateBy(x: 0, y: pxH)
            cg.scaleBy(x: scale, y: -scale)
            cg.drawPDFPage(pdfPage)
        }
    }

    /// 쪽 하나를 **그려만 두고** 캐시에 남긴다. 다음 쪽 미리 받기에 쓴다.
    public func prefetch(page: UInt32, scale: Double) {
        renderPage(page: page, scale: scale) { _ in }
    }

    /// 2단계 통과 기준 — 쪽을 끝까지 넘기며 footprint 최고값을 잰다.
    ///
    /// 엔진 캐시 상한을 쓸 수 없게 됐으므로(설계 11.2절) **우리 LRU 가 버티는지**가
    /// 2단계에서 판정돼야 한다. 세마포어를 쓰지 않고 한 쪽씩 이어서 돈다.
    public func measureFootprint(pages: [UInt32],
                                 scale: Double,
                                 onPage: ((UInt32, Double) -> Void)? = nil,
                                 completion: @escaping (Result<FootprintReport, Error>) -> Void) {
        var peakMB = MachTaskMemory.currentFootprintMB()
        var slowestMs = 0
        let traceId = DiagLog.newTrace()

        func step(_ index: Int) {
            guard index < pages.count else {
                let report = FootprintReport(pagesMeasured: pages.count,
                                             peakFootprintMB: peakMB,
                                             slowestPageMs: slowestMs,
                                             cache: cache.stats())
                DiagLog.info(.storage, "footprint 측정 끝", traceId: traceId,
                             detail: report.logLine)
                completion(.success(report))
                return
            }
            renderPage(page: pages[index], scale: scale, traceId: traceId) { result in
                switch result {
                case .success(let rendered):
                    peakMB = max(peakMB, MachTaskMemory.currentFootprintMB())
                    slowestMs = max(slowestMs, rendered.elapsedMs)
                    onPage?(pages[index], peakMB)
                    step(index + 1)
                case .failure(let error):
                    completion(.failure(error))
                }
            }
        }
        step(0)
    }
}

public struct FootprintReport {
    public let pagesMeasured: Int
    public let peakFootprintMB: Double
    public let slowestPageMs: Int
    public let cache: PageCacheStats

    /// 1,400MB 밑이어야 2단계를 통과한다(설계 11.2절).
    public var passes: Bool {
        peakFootprintMB < 1_400
    }

    public var logLine: String {
        "쪽=\(pagesMeasured) 최고footprint=\(Int(peakFootprintMB))MB "
        + "가장느린쪽=\(slowestPageMs)ms 판정=\(passes ? "통과" : "초과") | \(cache.logLine)"
    }

    public var releaseNoteMarkdown: String {
        """
        ### 메모리 실측 (쪽 \(pagesMeasured)장 연속)
        - 최고 footprint: **\(Int(peakFootprintMB))MB** (상한 1,400MB)
        - 가장 느린 쪽: \(slowestPageMs)ms
        - 캐시: \(cache.logLine)
        - 판정: **\(passes ? "통과" : "초과 — 캐시 예산을 줄여야 한다")**
        """
    }
}

enum PdfRasterError: Error, LocalizedError {
    case badPdf(bytes: Int)
    case noPage
    case badSize(w: Double, h: Double)

    var errorDescription: String? {
        switch self {
        case .badPdf(let bytes):   return "PDF 디코딩 실패 (bytes=\(bytes))"
        case .noPage:              return "PDF에 1쪽이 없음"
        case .badSize(let w, let h): return "잘못된 래스터 크기 (\(w)x\(h))"
        }
    }
}

/// 앱 번들 `Fonts/` 의 글꼴 경로. CI 가 빌드 때 받아 넣는다(저장소에는 없다).
/// 엔진이 이 경로로 usvg 글꼴 DB 를 채운다 — 엔진의 setFonts 는 애플TV 에서 featureDisabled.
enum BundledFonts {
    static let paths: [String] = {
        let fontsDir = Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true)
        let dirPath = fontsDir?.path ?? "-"
        let allowed: Set<String> = ["ttf", "otf", "ttc"]
        let urls = fontsDir.flatMap {
            try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil,
                                                         options: [.skipsHiddenFiles])
        } ?? []
        let matched = urls
            .filter { allowed.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        if matched.isEmpty {
            DiagLog.warn(.render, "번들 글꼴 없음 — 글자가 빠진다", detail: "dir=\(dirPath)")
            return []
        }
        let names = matched.map(\.lastPathComponent).joined(separator: ",")
        DiagLog.info(.render, "번들 글꼴", detail: "n=\(matched.count) 이름=\(names)")
        return matched.map(\.path)
    }()
}
