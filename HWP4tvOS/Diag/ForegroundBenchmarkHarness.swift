// ⚠️ 2026-12-09 — 세 모드가 **전제부터 틀렸습니다.**
// engineRender·engineRenderRegion 은 애플TV 에서 featureDisabled 입니다(계약서 9절).
// PDF 경로(renderPagePdf → CGPDFDocument) 기준으로 모드를 다시 정해야 합니다.
import UIKit

public struct ForegroundBenchmark {
    public let mode: ForegroundRenderMode
    public let samples: [Double]
    public let peakFootprintMB: Double

    public var count: Int { samples.count }
    public var medianMs: Double { percentile(0.50) }
    public var p95Ms: Double { percentile(0.95) }
    public var meanMs: Double {
        samples.isEmpty ? 0 : samples.reduce(0, +) / Double(samples.count)
    }
    public var minMs: Double { samples.min() ?? 0 }
    public var maxMs: Double { samples.max() ?? 0 }

    private func percentile(_ fraction: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted()
        let index = min(max(0, Int((Double(sorted.count) * fraction).rounded(.up)) - 1),
                        sorted.count - 1)
        return sorted[index]
    }

    /// 설계 3.1절 판정. 95분위 30ms 가 기준선이다.
    public var verdict: String {
        let p95 = format(p95Ms)
        switch mode {
        case .engineRenderRegion:
            if p95Ms <= 30 { return "통과 — 2안(RenderRegion) 고정 (95분위 \(p95)ms ≤ 30ms)" }
            if p95Ms <= 100 { return "전환 — 2안이 30ms 초과(\(p95)ms). 1안을 재어 본다" }
            return "느림 — 2안이 100ms 초과(\(p95)ms). 1안도 실패하면 3안(0.3초 디바운스)"
        case .directCoreGraphics:
            if p95Ms <= 30 { return "통과 — 1안(직접 그리기) 채택 (95분위 \(p95)ms ≤ 30ms)" }
            if p95Ms <= 100 { return "주의 — 1안이 30ms 초과(\(p95)ms). 손보거나 3안" }
            return "폴백 — 100ms 초과(\(p95)ms) → 3안(줄 나눔 0.3초 디바운스)"
        case .debouncedFallback:
            return "폴백 — 3안 95분위 \(p95)ms"
        }
    }

    /// `docs/RELEASE_002.md` 에 그대로 붙인다.
    public var releaseNoteMarkdown: String {
        """
        ### 전경 방식 실측 (\(mode.rawValue))
        - 반복: \(count)회
        - 중앙값: **\(format(medianMs))ms** · 95분위: **\(format(p95Ms))ms**
        - 평균 / 최소 / 최대: \(format(meanMs)) / \(format(minMs)) / \(format(maxMs))ms
        - 측정 중 최고 footprint: **\(Int(peakFootprintMB))MB**
        - 판정: **\(verdict)**
        """
    }

    private func format(_ value: Double) -> String { String(format: "%.2f", value) }
}

/// 전경 방식을 고르기 위한 200회 측정(설계 3.1절, 계획 2단계 통과 기준).
///
/// **세마포어를 쓰지 않는다.** 엔진 스레드 → 메인 → 엔진 스레드로 한 걸음씩 이어 간다.
/// 엔진 스레드에서 메인을 기다리고 메인이 엔진을 기다리면 그대로 멈춘다.
///
/// 글자 1개를 넣고 전경이 화면에 반영될 때까지를 재고, **측정 구간 밖에서** 되돌린다.
public final class ForegroundBenchmarkHarness {
    private let session: RhwpSession
    private let engine = RhwpEngineThread.shared

    public init(session: RhwpSession) {
        self.session = session
    }

    public func run(mode: ForegroundRenderMode = .engineRenderRegion,
                    page: UInt32,
                    dirtyDocumentRect: CGRect,
                    viewRect: CGRect,
                    renderScale: Double = 2.0,
                    iterations: Int = 200,
                    layer: LiveEditLayerView,
                    onProgress: ((Int, Int) -> Void)? = nil,
                    completion: @escaping (Result<ForegroundBenchmark, Error>) -> Void) {
        var samples: [Double] = []
        samples.reserveCapacity(iterations)
        var peakMB = MachTaskMemory.currentFootprintMB()
        let traceId = DiagLog.newTrace()
        let session = self.session

        func finish(_ result: Result<ForegroundBenchmark, Error>) {
            layer.clear()
            if case .success(let report) = result {
                DiagLog.info(.render, "전경 측정 끝", traceId: traceId,
                             detail: "mode=\(mode.rawValue) n=\(report.count) "
                                   + "p50=\(Int(report.medianMs))ms p95=\(Int(report.p95Ms))ms "
                                   + "peak=\(Int(report.peakFootprintMB))MB")
            }
            completion(result)
        }

        // 0걸음 — beginEdit. 세션은 View 로 열리므로 이것 없이는 편집 요청이 거부된다(계약서 7.1절).
        engine.perform({ () throws -> RhwpEditOutcome in
            let caretHere = RhwpTextSelection(caretAt: RhwpTextPosition())
            return try session.edit(.beginEdit(selection: caretHere,
                                               expectedRevision: session.lastRevision),
                                    traceId: traceId)
        }, completion: { [weak self] opened in
            guard let self else { return }
            if case .failure(let error) = opened {
                DiagLog.error(.edit, "beginEdit 실패", traceId: traceId, error: error)
                finish(.failure(error))
                return
            }

            func step(_ index: Int) {
                guard index < iterations else {
                    finish(.success(ForegroundBenchmark(mode: mode, samples: samples,
                                                        peakFootprintMB: peakMB)))
                    return
                }
                let startedAt = CFAbsoluteTimeGetCurrent()

                // ① 글자 1개 + (2안이면) 영역 다시 그리기 — 엔진 스레드에서
                self.engine.perform({ () throws -> UIImage? in
                    _ = try session.edit(.replaceSelection(text: "가",
                                                           expectedRevision: session.lastRevision),
                                         traceId: traceId)
                    guard mode == .engineRenderRegion else { return nil }
                    let frame = try session.request(
                        .renderRegion(page: page,
                                      x: Double(dirtyDocumentRect.minX),
                                      y: Double(dirtyDocumentRect.minY),
                                      width: Double(dirtyDocumentRect.width),
                                      height: Double(dirtyDocumentRect.height),
                                      scale: renderScale),
                        as: RhwpFrame.self, traceId: traceId)
                    let pixels = try session.takeBuffer(frame.buffer, byteLength: frame.byteLength)
                    return try RenderBufferDecoder.decode(pixels: pixels, frame: frame)
                }, completion: { patch in
                    switch patch {
                    case .failure(let error):
                        finish(.failure(error))

                    case .success(let image):
                        // ② 화면 반영까지 포함해 잰다 — 메인에서
                        if mode == .engineRenderRegion, let image {
                            layer.mode = .engineRenderRegion
                            layer.applyRegionPatch(image: image, viewRect: viewRect)
                        } else {
                            layer.mode = .directCoreGraphics
                            layer.applyDirectDraw(text: "가", viewRect: viewRect, fontSizePt: 22)
                        }
                        layer.layoutIfNeeded()

                        samples.append((CFAbsoluteTimeGetCurrent() - startedAt) * 1000)
                        peakMB = max(peakMB, MachTaskMemory.currentFootprintMB())
                        if (index + 1) % 20 == 0 || index == iterations - 1 {
                            onProgress?(index + 1, iterations)
                        }

                        // ③ 측정 구간 밖에서 되돌린다. 문단 줄 수가 바뀌어 승격되는 것을 막는다.
                        self.engine.perform({ () throws -> RhwpCommandResult in
                            try session.request(
                                .executeCommand(command: .deleteBackward,
                                                expectedRevision: session.lastRevision),
                                as: RhwpCommandResult.self, traceId: traceId)
                        }, completion: { undone in
                            switch undone {
                            case .success:          step(index + 1)
                            case .failure(let error): finish(.failure(error))
                            }
                        })
                    }
                })
            }
            step(0)
        })
    }
}
