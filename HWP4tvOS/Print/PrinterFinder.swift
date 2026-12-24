import Foundation

/// 찾은 프린터. 같은 프린터의 ipps 와 ipp 를 하나로 묶고 ipps 를 먼저 쓴다.
struct FoundPrinter: Equatable {
    var name: String
    var note = ""
    var secure: PrinterAddress?
    var plain: PrinterAddress?
    var addresses: [PrinterAddress] { [secure, plain].compactMap { $0 } }
}

/// 같은 네트워크의 AirPrint(IPP) 프린터 찾기 — Bonjour. 결과는 메인 스레드에서 준다.
final class PrinterFinder: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private(set) var printers: [FoundPrinter] = []
    var onChange: (() -> Void)?
    private var browsers: [NetServiceBrowser] = []
    private var services: [NetService] = []
    private let started = Date()

    func start() {
        for type in ["_ipps._tcp.", "_ipp._tcp."] {
            let b = NetServiceBrowser()
            b.delegate = self
            b.searchForServices(ofType: type, inDomain: "local.")
            browsers.append(b)
        }
    }
    func stop() {
        onChange = nil
        browsers.forEach { $0.delegate = nil; $0.stop() }
        services.forEach { $0.delegate = nil; $0.stop() }
        browsers = []
        services = []
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 8)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        services.removeAll { $0 == service }
        guard let i = printers.firstIndex(where: { $0.name == service.name }) else { return }
        if service.type.hasPrefix("_ipps") { printers[i].secure = nil } else { printers[i].plain = nil }
        if printers[i].addresses.isEmpty { printers.remove(at: i) }
        onChange?()
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        DiagLog.warn(.storage, "printer browse", detail: "error=\(errorDict.values.first ?? 0)")
    }
    func netServiceDidResolveAddress(_ s: NetService) {
        guard var host = s.hostName, s.port > 0 else { return }
        if host.hasSuffix(".") { host.removeLast() }
        let txt = s.txtRecordData().map(NetService.dictionary(fromTXTRecord:)) ?? [:]
        func value(_ k: String) -> String? { txt.first { $0.key.lowercased() == k }.flatMap { String(data: $0.value, encoding: .utf8) } }
        let secure = s.type.hasPrefix("_ipps")
        let path = (value("rp") ?? "ipp/print").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? "ipp/print"
        guard let a = PrinterAddress(uri: "\(secure ? "ipps" : "ipp")://\(host):\(s.port)/\(path)") else { return }
        let i = printers.firstIndex { $0.name == s.name } ?? { printers.append(FoundPrinter(name: s.name)); return printers.count - 1 }()
        if secure { printers[i].secure = a } else { printers[i].plain = a }
        if let note = value("note"), !note.isEmpty { printers[i].note = note }
        printers.sort { $0.name < $1.name }
        DiagLog.info(.storage, "printer found", detail: "count=\(printers.count) secure=\(secure ? 1 : 0) port=\(s.port) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
        onChange?()
    }
}
