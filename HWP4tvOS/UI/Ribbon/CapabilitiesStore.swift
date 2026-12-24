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

    /// 3~7단계에서 구현한 기능.
    static let implemented: Set<String> = [
        "CH-01", "CH-02", "CH-03", "CH-04", "CH-05", "CH-06", "CH-07", "CH-08", "CH-09", "CH-11", "CH-12", "CH-13",
        "CH-14", "CH-15", "CH-16", "CH-17", "CH-18", "CH-20", "CH-21", "CH-22", "CH-23", "CH-24", "CH-28", "CH-29",
        "CH-30", "CH-31", "CH-32", "CH-33", "CH-34", "CH-35", "CH-36", "CT-04", "CT-13", "CT-14", "ED-06", "ED-07",
        "ED-08", "ED-09", "ED-10", "ED-11", "ED-12", "ED-13", "ED-15", "ED-16", "ED-17", "ED-20", "ED-21", "ED-22",
        "ED-23", "ED-24", "ED-25", "ED-26", "ED-27", "ED-28", "ED-31", "ED-32", "ED-33", "EQ-02", "EQ-03", "EQ-04",
        "EQ-05", "EQ-06", "EQ-07", "EQ-08", "FL-03", "FL-03b", "FL-04", "FL-04b", "FL-06", "FL-07", "FL-08", "FL-10",
        "FL-15", "FL-16", "FL-18", "FL-26", "FL-29", "IN-01", "IN-02", "IN-03", "IN-04", "IN-06", "IN-07", "IN-09", "IN-12",
        "IN-14", "IN-15", "IN-16", "IN-17", "IN-18", "IN-19", "IN-22", "IN-23", "IN-24", "IN-25", "OB-01", "OB-02",
        "OB-03", "OB-04", "OB-05", "OB-06", "OB-07", "OB-08", "OB-09", "OB-10", "OB-11", "OB-12", "OB-13", "OB-14",
        "OB-15", "OB-16", "OB-18", "OB-19", "OB-20", "OB-21", "OB-23", "OB-24", "OB-25", "OB-26", "OB-27", "OB-28",
        "OB-29", "OB-31", "OB-32", "OB-33", "OB-34", "OB-35", "OB-36", "OB-37", "OB-38", "OB-39", "OB-40", "OB-41",
        "OB-42", "OB-43", "OB-45", "OB-46", "PA-01", "PA-02", "PA-03", "PA-04", "PA-05", "PA-07", "PA-08", "PA-09",
        "PA-10", "PA-11", "PA-12", "PA-13", "PA-14", "PA-15", "PA-16", "PA-17", "PA-18", "PA-19", "PA-20", "PA-25",
        "PA-26", "PA-27", "PA-28", "PA-29", "PA-30", "PG-01", "PG-02", "PG-03", "PG-04", "PG-05", "PG-06", "PG-07",
        "PG-08", "PG-09", "PG-10", "PG-11", "PG-12", "PG-13", "PG-14", "PG-15", "PG-16", "PG-20", "PG-21", "PG-22",
        "PG-23", "PG-24", "PG-25", "PG-26", "PG-27", "PG-28", "PG-29", "PG-30", "PG-31", "PG-32", "PG-35", "PG-36",
        "PG-37", "RV-01", "RV-03", "RV-04", "RV-05", "RV-07", "RV-08", "RV-09", "RV-10", "RV-11", "RV-12", "ST-01",
        "ST-02", "ST-03", "ST-04", "ST-05", "ST-06", "ST-07", "ST-09", "ST-10", "ST-11", "ST-12", "TB-01", "TB-04",
        "TB-05", "TB-06", "TB-07", "TB-08", "TB-09", "TB-10", "TB-11", "TB-12", "TB-13", "TB-14", "TB-15", "TB-16",
        "TB-17", "TB-18", "TB-19", "TB-20", "TB-21", "TB-22", "TB-23", "TB-24", "TB-25", "TB-26", "TB-27", "TB-28",
        "TB-29", "TB-30", "TB-31", "TB-32", "TB-33", "TB-34", "TB-35", "TB-36", "TB-37", "TB-38", "TB-39", "TB-40",
        "TL-01", "TL-02", "TL-03", "TL-07", "TL-09", "TL-10", "VW-01", "VW-02", "VW-03", "VW-07", "VW-08", "VW-14",
        "VW-15", "VW-16", "VW-17", "VW-18", "VW-19", "VW-20", "VW-21", "VW-22", "VW-23",
    ]

    /// 앱 기능(isAppLocal·2단계 보기 기능) 중 처리기가 아직 없는 것.
    static let pendingActions: Set<String> = [
        "FL-09", "TL-04", "VW-09",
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
