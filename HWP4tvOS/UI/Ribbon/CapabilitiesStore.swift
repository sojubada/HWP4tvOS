import Foundation

public struct RibbonContext: Equatable {
    public var isReadOnlyDocument = false
    public var hasTextSelection = false
    public var isInTable = false
    public var hasObjectSelection = false
    public var isInEquation = false
    /// 편집을 열었는가(`beginEdit`). 2단계 뷰어에서는 거짓이다(계약서 7.1절).
    public var isEditing = false

    public init(isReadOnlyDocument: Bool = false,
                hasTextSelection: Bool = false,
                isInTable: Bool = false,
                hasObjectSelection: Bool = false,
                isInEquation: Bool = false,
                isEditing: Bool = false) {
        self.isReadOnlyDocument = isReadOnlyDocument
        self.hasTextSelection = hasTextSelection
        self.isInTable = isInTable
        self.hasObjectSelection = hasObjectSelection
        self.isInEquation = isInEquation
        self.isEditing = isEditing
    }
}

/// 엔진이 무엇을 할 수 있는지 한 번 읽어 두는 곳.
///
/// **상류 `capabilities` 에는 지원 요청 목록이 없다**(계약서 참고). 있는 것은
/// `abiVersion`·`threadAffine`·`rasterCacheControls`·상한값 들이다. 그래서 설계 4.4절 2항의
/// "capabilities 가 유일한 출처"는 **우리 포크가 `features` 대응표를 실어 줄 때만** 성립한다.
/// 그때까지는 우리 정적 표(`RibbonActionItem.enabledInStage2Viewer`)로 판정하고,
/// 그 사실을 로그에 남긴다 — 모르면서 아는 척하지 않는다.
public final class CapabilitiesStore {
    public static let shared = CapabilitiesStore()

    public private(set) var capabilities: RhwpCapabilities?
    public private(set) var featureIDs: Set<String> = []
    public private(set) var isLoaded = false
    /// 포크가 기능 ID 대응표를 실어 줬는가. 거짓이면 정적 표로 판정한다.
    public var hasFeatureTable: Bool { !featureIDs.isEmpty }

    private init() {}

    /// 앱 시작 때 1회. 엔진 스레드에서 읽는다.
    public func load(completion: ((Bool) -> Void)? = nil) {
        RhwpEngineThread.shared.perform({
            try RhwpSession.capabilities()
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let caps):
                self.capabilities = caps
                self.featureIDs = Set((caps.features ?? [:]).values.flatMap { $0 })
                self.isLoaded = true

                if caps.abiVersion != RhwpCapabilities.expectedAbiVersion {
                    DiagLog.error(.lifecycle, "ABI 판이 다르다",
                                  detail: "엔진=\(caps.abiVersion) "
                                        + "코드=\(RhwpCapabilities.expectedAbiVersion) "
                                        + "— 계약서를 다시 읽어야 한다")
                }
                if !caps.threadAffine {
                    DiagLog.warn(.lifecycle, "threadAffine 이 거짓",
                                 detail: "전용 스레드를 유지할 이유가 줄었다 — 설계 5.1절 재검토")
                }
                DiagLog.info(.lifecycle, "capabilities",
                             detail: "abi=\(caps.abiVersion) threadAffine=\(caps.threadAffine ? 1 : 0) "
                                   + "skia=\(caps.nativeSkia ? 1 : 0) "
                                   + "rasterCache=\(caps.rasterCacheControls ? 1 : 0) "
                                   + "tiled=\(caps.renderTiledRegion ? 1 : 0) "
                                   + "maxBuffer=\(caps.maxBufferBytes / 1024 / 1024)MB "
                                   + "features=\(self.featureIDs.count)")
                completion?(true)

            case .failure(let error):
                self.capabilities = nil
                self.featureIDs = []
                self.isLoaded = true
                DiagLog.error(.lifecycle, "capabilities 실패", error: error,
                              detail: "앱 자체 기능만 활성으로 둔다")
                completion?(false)
            }
        })
    }

    /// 쪽 캐시 상한을 엔진에 맡길 수 있는가. 애플TV 에서는 늘 거짓이다(설계 11.2절).
    public var canDelegateRasterCache: Bool {
        capabilities?.rasterCacheControls ?? false
    }

    /// 3단계(입력·되돌리기·클립보드)와 4단계 1차(찾기·바꾸기·글자 모양·정렬·저장)에서 구현한 기능.
    static let implemented: Set<String> = [
        "ED-06", "ED-07", "ED-08", "ED-09", "ED-10", "ED-11", "ED-12", "ED-13",
        "CH-02", "CH-03", "CH-04", "CH-05", "CH-06", "CH-11",
        "CH-01", "CH-12", "CH-13", "PG-12", "ED-28", "RV-05", "FL-08", "FL-10", "IN-01", "IN-02", "IN-03", "PA-01", "PA-03", "PA-04", "PA-05", "PA-17", "PA-18", "FL-03", "FL-04",
        "TB-01", "TB-05", "TB-06", "TB-07", "TB-08", "TB-09",
    ]

    /// 앱 기능(isAppLocal·2단계 보기 기능) 중 처리기가 아직 없는 것.
    static let pendingActions: Set<String> = [
        "FL-09", "FL-15", "FL-16", "FL-18", "TL-02", "TL-04", "TL-05", "VW-03", "VW-07", "VW-09",
    ]

    /// 기능키를 활성으로 그릴 것인가. **비활성이어도 숨기지 않는다**(설계 4.4절 2항).
    public func isEnabled(_ item: RibbonActionItem, context: RibbonContext) -> Bool {
        if item.isDeferredOrOutOfScope { return false }
        if context.isReadOnlyDocument, item.isMutating { return false }
        if item.requiresTextSelection, !context.hasTextSelection { return false }
        if item.requiresTableContext, !context.isInTable { return false }
        if item.requiresObjectSelection, !context.hasObjectSelection { return false }
        // 편집 요청은 beginEdit 뒤에만 된다(계약서 7.1절).
        if item.isMutating, !context.isEditing { return false }
        // 화면에서 아직 처리하지 않는 앱 기능은 흐리게(눌러도 '미구현' 로그만 남던 것 — 2026-12-19 기기 로그).
        if Self.pendingActions.contains(item.actionID) { return false }
        if item.isAppLocal { return true }
        // 앱이 이미 구현한 것(3·4단계). 엔진 기능표에 없어도 켠다 — 포크 확장 요청으로 돈다.
        if Self.implemented.contains(item.featureID) { return true }
        if hasFeatureTable { return featureIDs.contains(item.featureID) }
        return item.enabledInStage2Viewer
    }
}
