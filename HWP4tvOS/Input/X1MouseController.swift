import Foundation
import CoreBluetooth
import UIKit

/// X1 중계기(ESP32-C3) 마우스. docs/rd4tvos-pointer-guide.md 1절을 **하나도 빼지 않고** 따른다.
///
/// 이식 원본: sojubada/TV-safari 의 `BrowserX1MouseController.m`.
/// TODO(제미나이): 아래 `parse(report:)` 와 서비스·특성 UUID 를 원본에서 그대로 옮긴다.
///   원본에 있는 리포트 구분값(report reference) 처리와 첫 리포트 바이트 로그도 함께 옮긴다.
///   **새로 설계하지 말 것** — 실기기에서 검증된 코드다.
///
/// 지켜야 할 규칙(어기면 메인이 밀려 클릭이 몰린다)
///  1. CBCentralManager 는 전용 직렬 큐에서 돈다. 메인 큐 금지.
///  2. 이동은 블루투스 큐에서 합산하고, 메인에는 대기 전달이 없을 때만 넘긴다.
///  3. 합산값 보호는 os_unfair_lock. dispatch_sync 금지(두 큐가 서로를 기다리지 않게).
///  4. 버튼·휠 전에 대기 중인 이동을 먼저 비운다.
///  5. 백그라운드로 가면 연결을 놓고, 활성 복귀 시 다시 잡는다. willResignActive 로는 놓지 않는다.
///  6. 화면 끝 자동 스크롤 없음(마우스는 손 떼는 이벤트가 없다).
final class X1MouseController: NSObject {
    static let shared = X1MouseController()

    // MARK: 설정

    /// 1679 는 1800 DPI 라 1.0 이면 너무 빠르다. Moonlight 의 나눗수 2.5 와 같은 값.
    var speed: Double {
        get { UserDefaults.standard.object(forKey: "x1.speed") as? Double ?? 0.4 }
        set { UserDefaults.standard.set(min(2.0, max(0.1, newValue)), forKey: "x1.speed")
              DiagLog.info(.input, "x1 speed", detail: "speed=\(newValue)") }
    }

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "x1.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "x1.enabled") }
    }

    // MARK: 대리자 — 화면이 꽂는다

    /// 합산된 이동(pt). 메인 큐에서 불린다.
    var onMove: ((CGFloat, CGFloat) -> Void)?
    /// 버튼. button 0 왼쪽 1 오른쪽 2 가운데.
    var onButton: ((Int, Bool) -> Void)?
    /// 휠 노치.
    var onWheel: ((Int) -> Void)?

    // MARK: 내부

    private let bleQueue = DispatchQueue(label: "x1.ble")
    private var central: CBCentralManager?
    private var peripheral: CBPeripheral?

    private var lock = os_unfair_lock_s()
    private var pendingDX: Double = 0
    private var pendingDY: Double = 0
    private var deliveryScheduled = false

    private var xyReports = 0
    private var merged = 0
    private var buttonReports = 0
    private var clicks = 0
    private var distance: Double = 0
    private var firstReportLogged = false
    private var statsTimer: Timer?
    private(set) var stateText = "미연결"

    private override init() { super.init() }

    // MARK: 시작·수명

    func start() {
        guard enabled else {
            DiagLog.info(.input, "x1 disabled", detail: "enabled=0")
            return
        }
        central = CBCentralManager(delegate: self, queue: bleQueue)   // 규칙 1
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(didEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(didBecomeActive),
                       name: UIApplication.didBecomeActiveNotification, object: nil)
        statsTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            self?.logStats()
        }
        DiagLog.info(.input, "x1 start", detail: "speed=\(speed)")
    }

    /// 규칙 5 — 백그라운드에서 연결을 놓는다. 안 그러면 Moonlight·브라우저가 중계기를 못 찾는다.
    @objc private func didEnterBackground() {
        bleQueue.async {
            if let p = self.peripheral { self.central?.cancelPeripheralConnection(p) }
            self.stateText = "백그라운드"
            DiagLog.info(.input, "x1 release", detail: "reason=background")
        }
    }

    @objc private func didBecomeActive() {
        bleQueue.async {
            guard let p = self.peripheral else { self.scan(); return }
            self.central?.connect(p, options: nil)           // 규칙: 걸어 둔다(타임아웃 없음)
            DiagLog.info(.input, "x1 reconnect", detail: "reason=active")
        }
    }

    private func scan() {
        guard central?.state == .poweredOn else { return }
        // TODO(제미나이): 원본의 서비스 UUID 로 바꿘다. 전체 스캔은 배터리·성능에 좋지 않다.
        central?.scanForPeripherals(withServices: nil, options: nil)
        stateText = "탐색"
        DiagLog.info(.input, "x1 scan", detail: "services=TODO")
    }

    // MARK: 리포트 → 입력 (규칙 2·3·4)

    /// 중계기에서 온 원본 바이트. **블루투스 큐에서만** 불린다.
    private func handle(report: Data) {
        if !firstReportLogged {
            firstReportLogged = true
            DiagLog.info(.input, "x1 first report", detail: DiagLog.safeBlob(report, head: 12))
        }

        // TODO(제미나이): 원본 BrowserX1MouseController.m 의 파싱을 그대로 옮긴다.
        guard let r = Self.parse(report: report) else { return }

        if r.dx != 0 || r.dy != 0 {
            xyReports += 1
            // 가속은 리포트 하나 단위로, 합산 **전에** 적용한다.
            let d = max(abs(Double(r.dx)), abs(Double(r.dy)))
            let gain = speed * min(3.0, 1 + 0.06 * max(0, d - 3))
            accumulate(dx: Double(r.dx) * gain, dy: Double(r.dy) * gain)
            distance += d
        }

        if let btn = r.button {
            flushPendingMoveNow()        // 규칙 4 — 클릭이 커서가 보이는 자리에서 일어나게
            buttonReports += 1
            if btn.pressed { clicks += 1 }
            DispatchQueue.main.async { self.onButton?(btn.index, btn.pressed) }
        }

        if r.wheel != 0 {
            flushPendingMoveNow()        // 규칙 4
            let notches = r.wheel
            DispatchQueue.main.async { self.onWheel?(notches) }
        }
    }

    private func accumulate(dx: Double, dy: Double) {
        os_unfair_lock_lock(&lock)       // 규칙 3
        pendingDX += dx
        pendingDY += dy
        let needSchedule = !deliveryScheduled
        if needSchedule { deliveryScheduled = true } else { merged += 1 }
        os_unfair_lock_unlock(&lock)

        guard needSchedule else { return }   // 규칙 2 — 대기 전달이 있으면 합산만 한다
        DispatchQueue.main.async { self.deliverPendingMove() }
    }

    private func deliverPendingMove() {
        os_unfair_lock_lock(&lock)
        let dx = pendingDX, dy = pendingDY
        pendingDX = 0; pendingDY = 0
        deliveryScheduled = false
        os_unfair_lock_unlock(&lock)
        guard dx != 0 || dy != 0 else { return }
        onMove?(CGFloat(dx), CGFloat(dy))
    }

    /// 버튼·휠 직전에 부른다. 블루투스 큐에서 불리므로 메인을 기다리지 않는다(dispatch_sync 금지).
    private func flushPendingMoveNow() {
        os_unfair_lock_lock(&lock)
        let has = pendingDX != 0 || pendingDY != 0
        os_unfair_lock_unlock(&lock)
        guard has else { return }
        DispatchQueue.main.async { self.deliverPendingMove() }
    }

    private func logStats() {
        // merged 가 0 이면 메인이 여유 있다는 뜻이고, 크면 메인이 밀리고 있다는 뜻이다 — 숫자로 판정한다.
        DiagLog.info(.input, "x1 stats",
                     detail: "xy=\(xyReports) merged=\(merged) buttons=\(buttonReports) clicks=\(clicks) "
                           + "dist=\(Int(distance)) speed=\(speed) state=\(stateText)")
    }

    // MARK: 파싱 (이식 대상)

    struct Report { var dx: Int16 = 0; var dy: Int16 = 0; var wheel: Int = 0
                    var button: (index: Int, pressed: Bool)? }

    /// TODO(제미나이): 원본의 리포트 형식을 그대로 옮긴다. 아래는 자리만 잡아 둔 것이며
    /// 실제 바이트 배치는 **원본 코드와 기기 로그(`x1 first report`)로 확인**한다.
    static func parse(report: Data) -> Report? {
        guard report.count >= 3 else { return nil }
        return nil
    }
}

// MARK: - CBCentralManagerDelegate

extension X1MouseController: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        DiagLog.info(.input, "x1 state", detail: "state=\(central.state.rawValue)")
        if central.state == .poweredOn { scan() } else { stateText = "블루투스 꺼짐" }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // TODO(제미나이): 원본의 후보 판정(candidate) 조건을 옮긴다. 이름·서비스로 가른다.
        DiagLog.debug(.input, "x1 candidate",
                      detail: "name=\(p.name ?? "-") rssi=\(RSSI.intValue)")
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        stateText = "연결"
        central.stopScan()
        p.discoverServices(nil)
        DiagLog.info(.input, "x1 connect", detail: "name=\(p.name ?? "-")")
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        stateText = "연결 실패"
        DiagLog.warn(.input, "x1 connect failed", detail: "name=\(p.name ?? "-")")
        // 연결 실패에만 2초 뒤 재스캔한다.
        bleQueue.asyncAfter(deadline: .now() + 2) { self.scan() }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        stateText = "끊김(대기 연결)"
        // 끊기면 같은 장치에 걸어 둔다(X1Kit 방식, 타임아웃 없음). 재스캔보다 빨리 붙는다.
        central.connect(p, options: nil)
        DiagLog.warn(.input, "x1 reconnect pending", detail: "name=\(p.name ?? "-")")
    }
}

// MARK: - CBPeripheralDelegate

extension X1MouseController: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
        DiagLog.info(.input, "x1 services", detail: "n=\(p.services?.count ?? 0)")
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        // TODO(제미나이): 원본에서 리포트 특성과 리포트 구분값(report reference)을 고르는 부분을 옮긴다.
        for c in s.characteristics ?? [] where c.properties.contains(.notify) {
            p.setNotifyValue(true, for: c)
        }
        DiagLog.info(.input, "x1 characteristics",
                     detail: "service=\(s.uuid.uuidString) n=\(s.characteristics?.count ?? 0)")
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = c.value else { return }
        handle(report: d)                 // 블루투스 큐에서 처리된다
    }
}
