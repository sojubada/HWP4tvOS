import CoreBluetooth
import Foundation
import UIKit
import os.lock

/// 마우스 버튼 상태. 리포트는 **상태**(비트마스크)로 오고, 누름·뗌은 직전 상태와 비교해 만든다.
struct X1Buttons: OptionSet {
    let rawValue: Int
    static let left   = X1Buttons(rawValue: 1 << 0)
    static let right  = X1Buttons(rawValue: 1 << 1)
    static let middle = X1Buttons(rawValue: 1 << 2)
}

/// X1 중계기(ESP32-C3) 마우스 클라이언트.
///
/// 이식 원본: sojubada/Mouse4tvOS `AGENT_GUIDE.md` §6(Swift 클라이언트)·§4(배선 규약)·§8(어기면 안 되는 규칙).
/// 실기기 원본은 RD4tvOS `RDX1Mouse.m`, TV-safari `BrowserX1MouseController.m` 이다.
/// 지침의 print 를 DiagLog 로 바꾸고, 이 앱이 이미 쓰던 공개 창구(shared·speed·stateText·start)를 유지했다.
///
/// 규칙(§8 — 실제로 터진 버그만 담았다)
///  1. CBCentralManager 는 전용 직렬 큐. 메인 큐 금지(14초·34초 멈춤 뒤 클릭 몰림).
///  2. 이동은 블루투스 큐에서 합산, os_unfair_lock 으로 보호. dispatch_sync 금지.
///  3. 버튼·휠 **직전에** 대기 이동을 비운다 — 같은 메인 큐 블록 안에서.
///  4. 가속은 리포트 단위로 합산 **전에**. 기본 속도 0.4.
///  5. 백그라운드에서 연결을 놓는다(didEnterBackground — willResignActive 아님).
///  6. 끊기면 재스캔하지 않고 같은 기기에 연결을 걸어 둔다.
///  7. 0x2908(Report Reference)을 읽어 두 Report 특성을 가른다 — Data·NSNumber 양쪽 처리.
///  8. 로그를 #if DEBUG 로 감싸지 않는다.
/// 애플TV 블루투스 설정에 중계기가 **안 보이는 것이 정상**이다(HID 서비스를 광고하지 않는다).
final class X1MouseController: NSObject {
    static let shared = X1MouseController()

    private enum UUIDs {
        static let service   = CBUUID(string: "2B080000-BDB5-F6EB-24AE-9D6AB282AB63")
        static let proto     = "2A4E"
        static let report    = "2A4D"
        static let reportRef = "2908"
    }

    // MARK: 설정

    /// 1800 DPI 기준 0.4 가 맞다(Moonlight 의 나눗수 2.5).
    var speed: Double {
        get { UserDefaults.standard.object(forKey: "x1.speed") as? Double ?? 0.4 }
        set {
            let v = min(2.0, max(0.1, (newValue * 10).rounded() / 10))
            UserDefaults.standard.set(v, forKey: "x1.speed")
            DiagLog.info(.input, "x1 speed", detail: "speed=\(v)")
        }
    }

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "x1.enabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "x1.enabled") }
    }

    // MARK: 대리자 — 모두 메인 큐에서 불린다

    /// 합산된 이동(pt).
    var onMove: ((CGPoint) -> Void)?
    /// 버튼 상태가 바뀔 때(누름·뗌 둘 다). 해석하지 않고 상태를 그대로 넘긴다(지침 §7.5).
    var onButtons: ((X1Buttons) -> Void)?
    /// 휠 노치(양수 = 사용자에게서 먼 쪽).
    var onWheel: ((Int) -> Void)?
    /// 연결·끊김.
    var onAvailable: ((Bool) -> Void)?

    private(set) var stateText = "미연결"
    /// 메인 큐 전용 — notify(available:) 가 메인에서 바꾼다(블루투스 큐의 peer 를 메인에서 읽지 않는다).
    private(set) var isConnected = false

    // MARK: 내부

    private let btq = DispatchQueue(label: "x1.mouse")                 // 규칙 1
    private var central: CBCentralManager?
    private var peer: CBPeripheral?
    private var xyChar: CBCharacteristic?
    private var btnChar: CBCharacteristic?

    private var accLock = os_unfair_lock_s()                            // 규칙 2
    private var accDX: CGFloat = 0
    private var accDY: CGFloat = 0
    private var deliveryPending = false

    private var lastButtons: X1Buttons = []
    private var wantScan = false
    /// 블루투스 큐 전용. 백그라운드에서 false — 끊김 콜백이 연결을 다시 걸지 않게 한다(규칙 5).
    /// 앞 판은 releaseLink 뒤 didDisconnect 가 곧바로 connect 를 다시 걸어, 백그라운드에서도
    /// 중계기의 하나뿐인 슬롯을 잡고 있었고 복귀 때 연결이 두 번 잡혔다(2026-12-11 로그: connect·services·report ref 가 두 번씩).
    private var linkHeld = true
    private var loggedFirstReport = false
    private var observers: [NSObjectProtocol] = []

    // 원인을 가를 숫자(30초마다 한 줄)
    private var xyN = 0, btnN = 0, mergedN = 0, clicksN = 0, wheelN = 0
    private var distance: CGFloat = 0
    private var statsTimer: Timer?

    private override init() { super.init() }

    // MARK: 시작·수명

    func start() {
        guard enabled else {
            DiagLog.info(.input, "x1 disabled", detail: "enabled=0")
            return
        }
        guard central == nil else { return }
        wantScan = true
        // 복원 식별자 없음: tvOS 는 백그라운드 BLE·상태 복원이 없다.
        central = CBCentralManager(delegate: self, queue: btq)
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            self?.releaseLink()                                         // 규칙 5
        })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            self?.reacquire()
        })
        statsTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            let state = self.stateText                 // 메인에서 읽고
            self.btq.async { self.logStats(state: state) }   // 숫자는 그것을 쓰는 블루투스 큐에서 읽는다
        }
        DiagLog.info(.input, "x1 start", detail: "speed=\(speed)")
    }

    private func setState(_ s: String) {
        DispatchQueue.main.async { self.stateText = s }
    }

    private func releaseLink() {
        btq.async {
            guard let central = self.central else { return }
            self.linkHeld = false
            if central.isScanning { central.stopScan() }
            if let p = self.peer { central.cancelPeripheralConnection(p) }
            self.setState("백그라운드")
            DiagLog.info(.input, "x1 release", detail: "reason=background")
        }
    }

    private func reacquire() {
        guard wantScan else { return }
        btq.async {
            self.linkHeld = true
            // 꺼져 있으면 여기서 걸지 않는다 — 켜질 때 centralManagerDidUpdateState 가 잇는다.
            guard let central = self.central, central.state == .poweredOn else { return }
            if let p = self.peer {
                guard p.state == .disconnected else { return }        // 이미 붙었거나 붙는 중이면 두 번 걸지 않는다
                p.delegate = self
                central.connect(p, options: nil)                       // 규칙 6
                DiagLog.info(.input, "x1 reconnect", detail: "reason=active name=\(p.name ?? "-")")
            } else {
                self.scanIfPossible()
            }
        }
    }

    // MARK: 탐색·연결 (블루투스 큐)

    private func scanIfPossible() {
        guard wantScan, let central, central.state == .poweredOn, peer == nil else { return }
        let known = central.retrieveConnectedPeripherals(withServices: [UUIDs.service])
        if let first = known.first {
            DiagLog.info(.input, "x1 known peripheral", detail: "name=\(first.name ?? "-")")
            connect(first)
            return
        }
        central.scanForPeripherals(withServices: [UUIDs.service],
                                   options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        setState("탐색")
        DiagLog.info(.input, "x1 scan", detail: "service=\(UUIDs.service.uuidString)")
    }

    private func connect(_ p: CBPeripheral) {
        guard let central else { return }
        if central.isScanning { central.stopScan() }
        peer = p
        p.delegate = self
        central.connect(p, options: nil)          // 대기 연결, 타임아웃 없음 — 중계기를 켜는 순간 붙는다
        setState("연결 중")
    }

    // MARK: 합산·전달 (규칙 2·3·4)

    /// 가속은 리포트 하나 단위로, 합산 **전에** 적용한다.
    private func applyRaw(dx: Int16, dy: Int16) {
        let fx = CGFloat(dx), fy = CGFloat(dy)
        let mag = (fx * fx + fy * fy).squareRoot()
        let gain = CGFloat(speed) * min(3.0, 1.0 + 0.06 * max(0.0, mag - 3.0))
        distance += mag
        var schedule = false
        os_unfair_lock_lock(&accLock)
        accDX += fx * gain
        accDY += fy * gain
        if !deliveryPending { deliveryPending = true; schedule = true } else { mergedN += 1 }
        os_unfair_lock_unlock(&accLock)
        guard schedule else { return }
        DispatchQueue.main.async { [weak self] in self?.drainOnMain() }
    }

    /// 메인 큐 전용.
    private func drainOnMain() {
        os_unfair_lock_lock(&accLock)
        let delta = CGPoint(x: accDX, y: accDY)
        accDX = 0; accDY = 0
        deliveryPending = false
        os_unfair_lock_unlock(&accLock)
        guard delta.x != 0 || delta.y != 0 else { return }
        onMove?(delta)
    }

    private func notify(available: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.isConnected = available
            self?.onAvailable?(available)
        }
    }

    /// 12비트 부호 확장.
    static func sx12(_ v: UInt16) -> Int16 {
        let m = v & 0x0FFF
        return (m & 0x0800) != 0 ? Int16(bitPattern: m | 0xF000) : Int16(m)
    }

    /// 블루투스 큐 전용(통계 숫자를 쓰는 큐와 같은 큐).
    private func logStats(state: String) {
        // merged 가 0 에 가까우면 메인이 여유 있고, 크면 메인이 밀린다 — 숫자로 판정한다.
        let parts = ["xy=\(xyN)", "merged=\(mergedN)", "buttons=\(btnN)", "clicks=\(clicksN)",
                     "wheel=\(wheelN)", "dist=\(Int(distance))", "speed=\(speed)", "state=\(state)"]
        DiagLog.info(.input, "x1 stats", detail: parts.joined(separator: " "))
    }
}

// MARK: - CBCentralManagerDelegate (블루투스 큐)

extension X1MouseController: CBCentralManagerDelegate {

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        DiagLog.info(.input, "x1 state", detail: "state=\(c.state.rawValue)")
        if c.state == .poweredOn {
            if let p = peer, linkHeld, p.state == .disconnected {
                p.delegate = self
                c.connect(p, options: nil)                 // 블루투스를 다시 켰을 때 — 재스캔 대신 같은 기기
            } else {
                scanIfPossible()
            }
        } else {
            setState("블루투스 꺼짐")
            notify(available: false)
        }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        // 서비스 UUID 로 걸러 스캔했으므로 찾은 것이 곧 중계기다.
        DiagLog.info(.input, "x1 found", detail: "name=\(p.name ?? "-") rssi=\(RSSI.intValue)")
        connect(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        loggedFirstReport = false
        setState("연결")
        DiagLog.info(.input, "x1 connect", detail: "name=\(p.name ?? "-")")
        p.discoverServices([UUIDs.service])
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        DiagLog.warn(.input, "x1 connect failed",
                     detail: "name=\(p.name ?? "-") err=\(error?.localizedDescription ?? "-")")
        peer = nil
        setState("연결 실패")
        btq.asyncAfter(deadline: .now() + 2) { self.scanIfPossible() }
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        DiagLog.warn(.input, "x1 disconnected",
                     detail: "xy=\(xyN) buttons=\(btnN) err=\(error?.localizedDescription ?? "-")")
        xyChar = nil; btnChar = nil
        // 누른 채 끊기면 다음 연결의 첫 누름이 "변화 없음"으로 버려진다 — 상태를 비운다.
        // 화면 쪽(끌기 중인 대상의 뗌)은 PointerController 가 available=0 에서 정리한다.
        lastButtons = []
        notify(available: false)
        if wantScan && linkHeld {
            peer = p                                   // 규칙 6 — 재스캔 대신 걸어 둔다
            p.delegate = self
            c.connect(p, options: nil)
            setState("끊김(대기 연결)")
        } else if wantScan {
            peer = p                                   // 백그라운드: 기기만 기억하고 걸지 않는다 — 복귀 때 reacquire
            setState("백그라운드")
        } else {
            peer = nil
            setState("미연결")
        }
    }
}

// MARK: - CBPeripheralDelegate (블루투스 큐)

extension X1MouseController: CBPeripheralDelegate {

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            DiagLog.error(.input, "x1 service discovery", error: error)
            return
        }
        DiagLog.info(.input, "x1 services", detail: "n=\(p.services?.count ?? 0)")
        p.services?.forEach { p.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        if let error {
            DiagLog.error(.input, "x1 characteristic discovery", error: error)
            return
        }
        var reports = 0
        for c in s.characteristics ?? [] {
            let u = c.uuid.uuidString.uppercased()
            if u.hasPrefix(UUIDs.proto) {
                p.writeValue(Data([0x00]), for: c, type: .withResponse)   // Boot Protocol
            } else if u.hasPrefix(UUIDs.report) {
                reports += 1
                p.discoverDescriptors(for: c)   // 두 Report 가 UUID 가 같다 — 0x2908 로 가른다(규칙 7)
            }
        }
        DiagLog.info(.input, "x1 characteristics",
                     detail: "n=\(s.characteristics?.count ?? 0) reports=\(reports)")
    }

    func peripheral(_ p: CBPeripheral, didDiscoverDescriptorsFor c: CBCharacteristic, error: Error?) {
        if let error {
            DiagLog.error(.input, "x1 descriptor discovery", error: error)
            return
        }
        for d in c.descriptors ?? [] where d.uuid.uuidString.uppercased().hasPrefix(UUIDs.reportRef) {
            p.readValue(for: d)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor d: CBDescriptor, error: Error?) {
        if let error {
            DiagLog.error(.input, "x1 report-ref read", error: error)
            return
        }
        // 0x2908 은 OS 판에 따라 Data 로도, NSNumber 로도 온다(규칙 7).
        var bytes: [UInt8] = []
        if let data = d.value as? Data {
            bytes = Array(data)
        } else if let n = d.value as? NSNumber {
            let v = n.uint16Value
            bytes = [UInt8(v & 0xFF), UInt8(v >> 8)]
        }
        guard bytes.count >= 2, let c = d.characteristic else { return }
        DiagLog.info(.input, "x1 report ref", detail: String(format: "id=%02x type=%02x", bytes[0], bytes[1]))

        switch bytes[0] {
        case 0x02: xyChar = c; p.setNotifyValue(true, for: c)
        case 0x01: btnChar = c; p.setNotifyValue(true, for: c)
        default:
            DiagLog.warn(.input, "x1 unknown report-ref", detail: String(format: "id=%02x", bytes[0]))
            return
        }
        if xyChar != nil {
            setState("연결")
            notify(available: true)
        }
    }

    /// 구독 결과. 중계기 쪽 "연결은 됐는데 리포트가 0" 을 가르려면 이 줄이 필요하다
    /// (2026-12-11 기기: connect·report ref 는 정상인데 xy=0 buttons=0).
    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        let which = c === xyChar ? "xy" : (c === btnChar ? "btn" : "?")
        if let error {
            DiagLog.error(.input, "x1 notify", error: error, detail: "ch=\(which)")
        } else {
            DiagLog.info(.input, "x1 notify", detail: "ch=\(which) on=\(c.isNotifying ? 1 : 0)")
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard error == nil, let data = c.value, !data.isEmpty else { return }
        let b = Array(data)

        if !loggedFirstReport {
            loggedFirstReport = true
            let hex = b.prefix(8).map { String(format: "%02x", $0) }.joined()
            DiagLog.info(.input, "x1 first report", detail: "len=\(b.count) bytes=\(hex)")
        }

        if c === xyChar {
            guard b.count >= 3 else { return }
            xyN += 1
            applyRaw(dx: Self.sx12(UInt16(b[0]) | (UInt16(b[1] & 0x0F) << 8)),
                     dy: Self.sx12((UInt16(b[2]) << 4) | (UInt16(b[1]) >> 4)))
            return
        }

        guard c === btnChar else { return }
        btnN += 1
        var m: X1Buttons = []
        if b[0] & 0x01 != 0 { m.insert(.left) }
        if b[0] & 0x02 != 0 { m.insert(.right) }
        if b[0] & 0x04 != 0 { m.insert(.middle) }

        var wheel = 0
        if b.count >= 5 {
            let rx = Self.sx12(UInt16(b[1]) | (UInt16(b[2] & 0x0F) << 8))
            let ry = Self.sx12((UInt16(b[3]) << 4) | (UInt16(b[2]) >> 4))
            if rx != 0 || ry != 0 { applyRaw(dx: rx, dy: ry) }
            wheel = Int(Int8(bitPattern: b[4]))
        } else if b.count >= 2 {
            wheel = Int(Int8(bitPattern: b[1]))
        }

        let changed = (m != lastButtons)
        if changed {
            if !m.subtracting(lastButtons).isEmpty { clicksN += 1 }
            lastButtons = m
        }
        if wheel != 0 { wheelN += 1 }
        guard changed || wheel != 0 else { return }

        // 규칙 3 — 이동을 먼저 비우고, 같은 블록에서 버튼·휠을 넘긴다.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.drainOnMain()
            if changed { self.onButtons?(m) }
            if wheel != 0 { self.onWheel?(wheel) }
        }
    }
}
