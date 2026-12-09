// ⚠️ 2026-12-09 — 이 파일은 **다시 써야 합니다.**
// `render`·`renderRegion` 은 애플TV 빌드에서 featureDisabled 입니다(native-skia 조건부,
// 그 feature 는 기본값이 아님). 쪽 그림은 fork 확장 `renderPagePdf` 로 PDF 바이트를 받아
// CGPDFDocument 로 그립니다. 근거: docs/hwpedit-session-abi-contract.md 9절,
// 설계 5.4절(v3.2). 아래 코드는 구조 참고용으로만 둡니다.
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

            // ② 쪽 크기와 픽셀. 둘 다 엔진 스레드 안에서 부른다.
            let size = try session.request(.pageSize(page: page), as: RhwpPageSize.self,
                                           traceId: traceId)
            let frame = try session.request(.render(page: page, scale: scale),
                                            as: RhwpFrame.self, traceId: traceId)
            let pixels = try session.takeBuffer(frame.buffer, byteLength: frame.byteLength)
            let image = try RenderBufferDecoder.decode(pixels: pixels, frame: frame)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)

            // ③ 캐시에 넣기 전에 옛 리비전·글꼴 세대를 버린다.
            let dropped = cache.invalidateStale(revision: frame.revision,
                                                fontGeneration: frame.fontGeneration)
            let finalKey = PageCacheKey(page: page, scale: scale,
                                        revision: frame.revision,
                                        fontGeneration: frame.fontGeneration)
            cache.insert(key: finalKey, image: image,
                         pageSize: CGSize(width: size.width, height: size.height),
                         revision: frame.revision, fontGeneration: frame.fontGeneration,
                         cost: RenderBufferDecoder.byteCost(of: frame))

            DiagLog.info(.render, "page", traceId: traceId,
                         detail: "p=\(page) scale=\(scale) rev=\(frame.revision) "
                               + "fg=\(frame.fontGeneration) \(frame.width)x\(frame.height) "
                               + "stride=\(frame.stride) bytes=\(frame.byteLength) "
                               + "stale버림=\(dropped) ms=\(elapsed)")

            return RenderedPage(page: page, image: image,
                                pageSizePt: CGSize(width: size.width, height: size.height),
                                revision: frame.revision, fontGeneration: frame.fontGeneration,
                                elapsedMs: elapsed, fromCache: false)
        }, completion: { result in
            if case .failure(let error) = result {
                DiagLog.error(.render, "page 실패", traceId: traceId, error: error,
                              detail: "p=\(page) scale=\(scale)")
            }
            completion(result)
        })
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
