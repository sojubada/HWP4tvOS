import XCTest
@testable import HWP4tvOS

/// 엔진이 실제로 붙었는지 보는 연기 시험.
///
/// 샘플 문서는 저장소에 넣지 않는다(남의 문서를 공개 저장소에 올리지 않는다).
/// 번들에 `sample.hwpx` 가 없으면 건너뛴다 — **없다고 빨개지지는 않는다.**
/// 2단계 기기 검증에서 Rob 의 실제 문서로 돌린다.
final class RhwpSessionTests: XCTestCase {

    func test_capabilities_가_스레드친화를_알린다() throws {
        let caps = try RhwpSession.capabilities()
        // 이 설계 전체가 threadAffine 전제 위에 서 있다(RhwpEngineThread 참고).
        // 상류가 이 값을 false 로 바꾸면 전용 스레드를 유지할 이유가 줄어든다 — 그때 알아야 한다.
        XCTAssertEqual(caps.threadAffine, true,
                       "threadAffine 이 참이 아닙니다 — RhwpEngineThread 의 전제를 다시 보십시오")
        XCTAssertNotNil(caps.maxSessions)
    }

    func test_엔진스레드는_같은_스레드를_유지한다() throws {
        // DispatchQueue 로는 보장되지 않는 것이 바로 이것이다.
        var observed = Set<ObjectIdentifier>()
        for _ in 0..<20 {
            try RhwpEngineThread.shared.sync {
                observed.insert(ObjectIdentifier(Thread.current))
            }
        }
        XCTAssertEqual(observed.count, 1, "엔진 호출이 여러 스레드에 걸쳐 돌았습니다")
    }

    func test_엔진스레드는_다른_큐에서_불러도_한_스레드다() throws {
        let group = DispatchGroup()
        let lock = NSLock()
        var observed = Set<ObjectIdentifier>()
        for _ in 0..<8 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                try? RhwpEngineThread.shared.sync {
                    lock.lock()
                    observed.insert(ObjectIdentifier(Thread.current))
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.wait()
        XCTAssertEqual(observed.count, 1)
    }

    private func sampleData() throws -> Data {
        let bundle = Bundle(for: type(of: self))
        guard let url = bundle.url(forResource: "sample", withExtension: "hwpx") else {
            throw XCTSkip("번들에 sample.hwpx 가 없습니다 — 기기 검증에서 실제 문서로 돌립니다")
        }
        return try Data(contentsOf: url)
    }

    func test_열기와_쪽크기와_히트테스트() throws {
        let session = try RhwpSession(data: try sampleData())
        defer { session.close() }

        XCTAssertGreaterThan(session.pageCount, 0)

        let size = try session.request(.pageSize(page: 1), as: RhwpPageSize.self)
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)

        // 0단계 컨테이너 실측과 같은 좌표. 그때 (200,300) → 구역 0 · 문단 3 이 나왔다.
        let hit = try session.request(.hitTest(page: 1, x: 200, y: 300), as: RhwpHitTest.self)
        XCTAssertGreaterThanOrEqual(hit.position.paragraph, 0)

        // 캐럿 사각형은 없을 수 있다(rectValid:false). nil 을 0 으로 바꿔 읽지 않는다.
        if let caret = hit.caret {
            XCTAssertGreaterThan(caret.height, 0)
            XCTAssertEqual(caret.page, 1)
        }
    }

    func test_info_가_리비전과_글꼴세대를_준다() throws {
        let session = try RhwpSession(data: try sampleData())
        defer { session.close() }
        let info = try session.request(.info, as: RhwpInfoResult.self)
        XCTAssertEqual(info.pageCount, session.pageCount)
        XCTAssertFalse(info.isDirty)
        XCTAssertEqual(session.lastFontGeneration, info.fontGeneration)
    }

    func test_래스터캐시_상한은_애플TV에서_막혀_있다() throws {
        // native-skia 없이는 featureDisabled 다(설계 11.2절). 되는 줄 알고 쓰면 안 된다.
        let session = try RhwpSession(data: try sampleData())
        defer { session.close() }
        do {
            try session.request(.setRasterCacheLimit(maxBytes: 256 * 1024 * 1024))
            XCTFail("setRasterCacheLimit 가 통과했습니다 — native-skia 가 섞여 들어왔는지 보십시오")
        } catch let error as RhwpError {
            XCTAssertTrue(error.isFeatureDisabled, "뜻밖의 오류: \(error)")
        }
    }

    func test_닫힌_세션은_요청을_거부한다() throws {
        let session = try RhwpSession(data: try sampleData())
        session.close()
        XCTAssertThrowsError(try session.request(.info, as: RhwpInfoResult.self)) { error in
            guard case RhwpError.sessionClosed = error else {
                return XCTFail("뜻밖의 오류: \(error)")
            }
        }
    }

    func test_렌더는_생픽셀과_stride_를_준다() throws {
        let session = try RhwpSession(data: try sampleData())
        defer { session.close() }
        let frame = try session.request(.render(page: 1, scale: 1.0), as: RhwpFrame.self)
        XCTAssertEqual(frame.pixelFormat, "rgba8Premultiplied")
        XCTAssertEqual(frame.colorSpace, "srgb")
        XCTAssertGreaterThanOrEqual(frame.stride, frame.width * 4,
                                    "stride 가 width*4 보다 작습니다")
        XCTAssertEqual(frame.byteLength, frame.stride * frame.height)

        let pixels = try session.takeBuffer(frame.buffer, byteLength: frame.byteLength)
        XCTAssertEqual(pixels.count, frame.byteLength)

        // 같은 버퍼를 두 번 가져가면 실패해야 한다 — 이미 풀었기 때문이다.
        XCTAssertThrowsError(try session.takeBuffer(frame.buffer, byteLength: frame.byteLength))
    }
}
