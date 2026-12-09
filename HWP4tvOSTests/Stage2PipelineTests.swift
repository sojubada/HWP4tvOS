import XCTest
import UIKit
@testable import HWP4tvOS

/// 2단계 묶음 C·D·E 의 기기 없이 확인되는 부분.
///
/// 머리글 판정·stride 디코딩·LRU 예산·리본 정합성은 **엔진도 기기도 필요 없다.**
/// CI 에서 돌고, 틀리면 거기서 빨개진다.
final class Stage2PipelineTests: XCTestCase {

    // MARK: - 형식 머리글 (설계 2.1절)

    func test_확장자가_hwp라도_머리글이_3_0이면_읽기전용() {
        let data = Data("HWP Document File V3.00 \u{1A}\u{01}\u{02}".utf8)
        let format = HwpFormatDetector.detect(data: data)
        XCTAssertEqual(format, .hwp3)
        XCTAssertTrue(format.isPermanentlyReadOnly)
        // 6단계에서 hwp 저장을 열어도 3.0 은 저장되지 않는다.
        XCTAssertFalse(format.allowsDirectSave(enableBinaryHwpSave: true))
        XCTAssertEqual(format.engineSaveFormat, .hwpx)   // 피난은 hwpx 로만
    }

    func test_CFB_서명은_hwp5() {
        let bytes: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1, 0, 0]
        let format = HwpFormatDetector.detect(data: Data(bytes))
        XCTAssertEqual(format, .hwp5)
        XCTAssertFalse(format.isPermanentlyReadOnly)
        XCTAssertFalse(format.allowsDirectSave(enableBinaryHwpSave: false))  // 4·5단계
        XCTAssertTrue(format.allowsDirectSave(enableBinaryHwpSave: true))    // 6단계
        XCTAssertEqual(format.engineSaveFormat, .hwp)
    }

    func test_hwpx는_mimetype이_있어야_한다() {
        var data = Data([0x50, 0x4B, 0x03, 0x04])
        data.append(Data("mimetypeapplication/hwp+zip".utf8))
        XCTAssertEqual(HwpFormatDetector.detect(data: data), .hwpx)
        XCTAssertTrue(HwpFormatDetector.detect(data: data).allowsDirectSave(enableBinaryHwpSave: false))
    }

    func test_hwpx가_아닌_ZIP은_알_수_없음으로_둔다() {
        // docx·xlsx 를 hwpx 라고 단정하면 엔진에서 깨진다. 모르면 모른다고 한다.
        var data = Data([0x50, 0x4B, 0x03, 0x04])
        data.append(Data("word/document.xml".utf8))
        XCTAssertEqual(HwpFormatDetector.detect(data: data), .unknown)
    }

    func test_HWPML은_hml() {
        let xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?><HWPML Version=\"2.8\"></HWPML>"
        XCTAssertEqual(HwpFormatDetector.detect(data: Data(xml.utf8)), .hml)
    }

    // MARK: - 렌더 버퍼 디코딩 (계약서 6절)

    private func frame(width: Int, height: Int, stride: Int,
                       pixelFormat: String = "rgba8Premultiplied",
                       colorSpace: String = "srgb") throws -> RhwpFrame {
        let json = """
        {"buffer":7,"width":\(width),"height":\(height),"stride":\(stride),
         "byteLength":\(stride * height),"revision":3,"fontGeneration":1,
         "originX":0,"originY":0,"pixelFormat":"\(pixelFormat)","colorSpace":"\(colorSpace)"}
        """
        return try JSONDecoder().decode(RhwpFrame.self, from: Data(json.utf8))
    }

    func test_stride가_width_곱_4보다_클_때_그대로_쓴다() throws {
        // 10픽셀이면 40바이트인데 줄이 64바이트로 채워져 오는 경우.
        // width*4 를 bytesPerRow 로 넣으면 그림이 기울어진다.
        let decoded = try frame(width: 10, height: 4, stride: 64)
        let pixels = Data(repeating: 0xFF, count: 64 * 4)
        let image = try RenderBufferDecoder.decode(pixels: pixels, frame: decoded)
        XCTAssertEqual(image.cgImage?.width, 10)
        XCTAssertEqual(image.cgImage?.height, 4)
        XCTAssertEqual(image.cgImage?.bytesPerRow, 64, "bytesPerRow 는 stride 여야 한다")
    }

    func test_stride가_너무_작으면_던진다() throws {
        let decoded = try frame(width: 10, height: 10, stride: 32)
        XCTAssertThrowsError(
            try RenderBufferDecoder.decode(pixels: Data(repeating: 0, count: 320), frame: decoded))
    }

    func test_버퍼가_모자라면_던진다() throws {
        let decoded = try frame(width: 10, height: 10, stride: 40)
        XCTAssertThrowsError(
            try RenderBufferDecoder.decode(pixels: Data(repeating: 0, count: 100), frame: decoded))
    }

    func test_모르는_픽셀모양은_추측하지_않고_던진다() throws {
        // PNG·BGRA 같은 것이 오면 계약이 바뀐 것이다. 그려 보려 하지 않는다.
        let decoded = try frame(width: 4, height: 4, stride: 16, pixelFormat: "bgra8Straight")
        XCTAssertThrowsError(
            try RenderBufferDecoder.decode(pixels: Data(repeating: 0, count: 64), frame: decoded))
    }

    func test_바이트비용은_stride_기준이다() throws {
        let decoded = try frame(width: 100, height: 50, stride: 448)
        XCTAssertEqual(RenderBufferDecoder.byteCost(of: decoded), 448 * 50)
    }

    // MARK: - 쪽 캐시 LRU (설계 11.2절)

    /// 캐시는 `cost` 로 넘긴 바이트로만 예산을 센다(실제 그림 크기를 재지 않는다).
    /// 그래서 시험에서는 작은 그림 + 큰 cost 로 예산 동작만 본다.
    private func dummyImage() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { _ in }
    }

    func test_예산을_넘으면_오래된_것부터_버린다() {
        let cache = PageBitmapLRUCache(budgetBytes: 16 * 1024 * 1024)
        let chunk = 6 * 1024 * 1024
        for page in UInt32(1)...UInt32(4) {
            cache.insert(key: PageCacheKey(page: page, scale: 2, revision: 1, fontGeneration: 1),
                         image: dummyImage(), pageSize: .init(width: 595, height: 842),
                         revision: 1, fontGeneration: 1, cost: chunk)
        }
        let stats = cache.stats()
        XCTAssertLessThanOrEqual(stats.usedBytes, stats.budgetBytes)
        XCTAssertGreaterThan(stats.evictions, 0)
        // 가장 오래된 1쪽은 빠졌고 마지막 4쪽은 남아 있다.
        XCTAssertNil(cache.lookup(PageCacheKey(page: 1, scale: 2, revision: 1, fontGeneration: 1)))
        XCTAssertNotNil(cache.lookup(PageCacheKey(page: 4, scale: 2, revision: 1, fontGeneration: 1)))
    }

    func test_글꼴세대가_바뀌면_옛_그림을_버린다() {
        // 리비전만 보면 글꼴 교체 뒤 옛 조판이 남는다(설계 5.1절).
        let cache = PageBitmapLRUCache()
        let key = PageCacheKey(page: 1, scale: 2, revision: 5, fontGeneration: 1)
        cache.insert(key: key, image: dummyImage(),
                     pageSize: .init(width: 1, height: 1),
                     revision: 5, fontGeneration: 1, cost: 1024)
        XCTAssertNotNil(cache.lookup(key))

        let dropped = cache.invalidateStale(revision: 5, fontGeneration: 2)
        XCTAssertEqual(dropped, 1)
        XCTAssertNil(cache.lookup(key))
    }

    func test_배율은_정수로_비교한다() {
        // 2.0 과 2.0000001 이 다른 키가 되면 캐시가 늘 빗나간다.
        let a = PageCacheKey(page: 1, scale: 2.0, revision: 1, fontGeneration: 1)
        let b = PageCacheKey(page: 1, scale: 2.0000001, revision: 1, fontGeneration: 1)
        XCTAssertEqual(a, b)
    }

    // MARK: - 리본 정합성 (원장 14절)

    func test_featureID는_원장_ID_모양이다() {
        for item in RibbonCatalog.allItems {
            XCTAssertNotNil(item.featureID.range(of: "^[A-Z]{2}-[0-9]{2}[a-z]?$",
                                                 options: .regularExpression),
                            "원장 ID 모양이 아니다: \(item.featureID) (action=\(item.actionID))")
        }
    }

    func test_actionID는_겹치지_않는다() {
        var seen = Set<String>()
        for item in RibbonCatalog.allItems {
            XCTAssertTrue(seen.insert(item.actionID).inserted,
                          "actionID 가 겹친다: \(item.actionID)")
        }
    }

    func test_같은_단축키에_두_기능을_걸지_않는다() {
        // 원장 14.0절 — 문맥으로 가르지 않는다. ⌘Y·⌘D 충돌이 여기서 걸린다.
        var owner: [String: String] = [:]
        for item in RibbonCatalog.allItems {
            guard let shortcut = item.shortcutHint else { continue }
            if let existing = owner[shortcut] {
                XCTFail("단축키 충돌 \(shortcut): \(existing) ↔ \(item.actionID)")
            }
            owner[shortcut] = item.actionID
        }
    }

    func test_아이콘_ID는_군과_맞는다() {
        for item in RibbonCatalog.allItems {
            let parts = item.iconID.split(separator: ".")
            XCTAssertEqual(parts.count, 3, "아이콘 ID 모양이 아니다: \(item.iconID)")
            XCTAssertEqual(parts.first, "ic", "아이콘 ID 는 ic 로 시작한다: \(item.iconID)")
        }
    }

    func test_같은_탭에_같은_아이콘을_두_번_두지_않는다() {
        // 아이콘 설계서 4절 1항 — 한 화면에 같은 그림이 두 번 나오면 안 된다.
        for tab in RibbonTab.allCases {
            var seen = Set<String>()
            for item in RibbonCatalog.items(for: tab) {
                XCTAssertTrue(seen.insert(item.iconID).inserted,
                              "\(tab.rawValue) 탭에 아이콘 중복: \(item.iconID)")
            }
        }
    }

    // MARK: - 기능키 활성 판정 (설계 4.4절 2항)

    func test_읽기전용_문서에서는_변경_기능키가_비활성이다() {
        let store = CapabilitiesStore.shared
        let save = RibbonCatalog.items(for: .file).first { $0.featureID == "FL-03" }!
        XCTAssertFalse(store.isEnabled(save, context: RibbonContext(isReadOnlyDocument: true,
                                                                    isEditing: true)))
    }

    func test_편집을_열기_전에는_변경_기능키가_비활성이다() {
        // beginEdit 전에는 엔진이 거부한다(계약서 7.1절). 눌러 보고 실패하게 두지 않는다.
        let store = CapabilitiesStore.shared
        let bold = RibbonCatalog.items(for: .char).first { $0.featureID == "CH-03" }!
        XCTAssertFalse(store.isEnabled(bold, context: RibbonContext(isEditing: false)))
    }

    func test_앱_자체_기능은_엔진과_무관하게_활성이다() {
        let store = CapabilitiesStore.shared
        let night = RibbonCatalog.items(for: .view).first { $0.featureID == "VW-06" }!
        XCTAssertTrue(store.isEnabled(night, context: RibbonContext()))
    }

    func test_Y군은_늘_비활성이다() {
        let store = CapabilitiesStore.shared
        let wordart = RibbonCatalog.items(for: .object).first { $0.featureID == "OB-22" }!
        XCTAssertFalse(store.isEnabled(wordart, context: RibbonContext(isEditing: true)))
    }
}
