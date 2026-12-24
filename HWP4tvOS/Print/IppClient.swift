import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

enum PrintError: LocalizedError {
    case http(Int), refused(UInt16), noFormat(String), notPrinter, busy, canceled, noPages
    var errorDescription: String? {
        switch self {
        case .http(401), .http(403): return "프린터가 암호를 요구합니다 — 프린터 설정에서 인쇄 인증을 끄십시오"
        case .http(404): return "그 주소에는 인쇄 창구가 없습니다"
        case .http(let n): return "프린터 응답 오류(HTTP \(n))"
        case .refused(0x0507): return "프린터가 바쁩니다 — 잠시 뒤 다시 하십시오"
        case .refused(0x0506): return "프린터가 지금 작업을 받지 않습니다"
        case .refused(0x040A): return "프린터가 받지 않는 문서 형식입니다"
        case .refused(let c): return String(format: "프린터가 거절했습니다(IPP 0x%04X)", Int(c))
        case .noFormat(let f): return "지원하지 않는 프린터입니다(받는 형식: \(f))"
        case .notPrinter: return "프린터가 아닌 응답입니다"
        case .busy: return "이미 인쇄 중입니다"
        case .canceled: return "인쇄를 취소했습니다"
        case .noPages: return "인쇄할 쪽이 없습니다"
        }
    }
    /// 화면에 보일 까닭. 통신 오류는 시스템 말(기기 언어)을 따르지 않고 우리말로 적는다.
    static func text(_ e: Error) -> String {
        guard let u = e as? URLError else { return e.localizedDescription }
        switch u.code {
        case .timedOut: return "프린터가 응답하지 않습니다"
        case .cannotFindHost, .dnsLookupFailed: return "그 주소를 찾을 수 없습니다"
        case .cannotConnectToHost: return "프린터에 연결할 수 없습니다 — 전원과 주소를 보십시오"
        case .notConnectedToInternet: return "네트워크에 닿지 않습니다 — 설정에서 로컬 네트워크 허용을 보십시오"
        case .networkConnectionLost: return "프린터와 연결이 끊겼습니다"
        case .secureConnectionFailed, .serverCertificateUntrusted: return "암호화 연결을 맺지 못했습니다"
        default: return "통신 오류(\(u.errorCode))"
        }
    }
}

/// 프린터 주소. `ipp://`·`ipps://` 는 HTTP(S) 631 번에 싣는다.
struct PrinterAddress: Equatable {
    var uri: String                 // ipp(s)://…  IPP 안에 적는 값
    var url: URL                    // http(s)://… 실제로 접속하는 곳

    init?(uri: String) {
        guard var c = URLComponents(string: uri), let scheme = c.scheme?.lowercased(), ["ipp", "ipps"].contains(scheme), let host = c.host, !host.isEmpty else { return nil }
        if c.path.isEmpty { c.path = "/ipp/print" }
        if c.port == nil { c.port = 631 }
        guard let full = c.string else { return nil }
        self.uri = full
        c.scheme = scheme == "ipps" ? "https" : "http"
        guard let u = c.url else { return nil }
        url = u
    }

    /// 사람이 친 것: `192.168.0.20`, `printer.local:631/ipp/print`, `ipp://…`.
    static func typed(_ text: String) -> PrinterAddress? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        if let r = t.range(of: "://") {
            let scheme = t[..<r.lowerBound].lowercased(), rest = t[r.upperBound...]
            return PrinterAddress(uri: (["https", "ipps"].contains(scheme) ? "ipps://" : "ipp://") + rest)
        }
        return PrinterAddress(uri: "ipp://" + t)
    }
}

/// 프린터 한 대와의 통신. 결과는 뒤 스레드에서 돌려준다.
final class IppClient: NSObject, URLSessionTaskDelegate {
    let address: PrinterAddress
    var onProgress: ((Double) -> Void)?
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 600          // 프린터는 종이를 뽑는 동안 응답을 미루기도 한다
        c.timeoutIntervalForResource = 3600
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()
    private var upload: URLSessionTask?

    init(_ address: PrinterAddress) { self.address = address }
    func finish() { session.finishTasksAndInvalidate() }
    func cancelUpload() { upload?.cancel() }

    private func request(_ seconds: Double) -> URLRequest {
        var r = URLRequest(url: address.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: seconds)
        r.httpMethod = "POST"
        r.setValue("application/ipp", forHTTPHeaderField: "Content-Type")
        return r
    }

    private static func read(_ data: Data?, _ response: URLResponse?, _ error: Error?) -> Result<IppMessage, Error> {
        if let error { return .failure((error as? URLError)?.code == .cancelled ? PrintError.canceled : error) }
        if let h = response as? HTTPURLResponse, h.statusCode != 200 { return .failure(PrintError.http(h.statusCode)) }
        guard let data, let m = try? IppMessage(data) else { return .failure(PrintError.notPrinter) }
        return m.isSuccess ? .success(m) : .failure(PrintError.refused(m.code))
    }

    func send(_ message: IppMessage, timeout: Double = 15, _ done: @escaping (Result<IppMessage, Error>) -> Void) {
        var r = request(timeout)
        r.httpBody = message.encoded()
        session.dataTask(with: r) { data, response, error in
            let result = Self.read(data, response, error)
            // 옛 프린터는 IPP 1.1 만 안다.
            if case .failure(PrintError.refused(0x0503)) = result, message.version.0 == 2 {
                var old = message
                old.version = (1, 1)
                self.send(old, timeout: timeout, done)
            } else { done(result) }
        }.resume()
    }

    /// `file` = 요청 머리 + 문서. 통째로 올리지 않고 파일에서 흘려 보낸다.
    func print(file: URL, _ done: @escaping (Result<IppMessage, Error>) -> Void) {
        let t = session.uploadTask(with: request(600), fromFile: file) { data, response, error in done(Self.read(data, response, error)) }
        upload = t
        t.resume()
    }

    func info(_ done: @escaping (Result<PrinterInfo, Error>) -> Void) {
        let m = IppMessage(code: IppMessage.Operation.getPrinterAttributes, groups: [PrinterInfo.head(address.uri, [
            IppAttribute("requested-attributes", ["printer-description", "job-template"].map { .keyword($0) }),
        ])])
        send(m, timeout: 8) { r in
            done(r.flatMap { m in m.group(IppGroup.printer).map { .success(PrinterInfo($0)) } ?? .failure(PrintError.notPrinter) })
        }
    }

    struct JobStatus {
        var state = 0                  // 3 대기 4 보류 5 인쇄 중 6 멈춤 7 취소 8 중단 9 끝
        var reasons: [String] = []
        var sheets: Int?
        var isOver: Bool { state >= 7 }
    }
    func job(_ id: Int, _ done: @escaping (Result<JobStatus, Error>) -> Void) {
        let m = IppMessage(code: IppMessage.Operation.getJobAttributes, groups: [PrinterInfo.head(address.uri, [IppAttribute("job-id", .integer(Int32(clamping: id)))])].map(Self.jobFirst))
        send(m) { r in
            done(r.map { m in
                let g = m.group(IppGroup.job)
                return JobStatus(state: g?["job-state"].first?.int ?? 0, reasons: g?["job-state-reasons"].compactMap(\.string) ?? [], sheets: g?["job-impressions-completed"].first?.int)
            })
        }
    }
    func cancel(_ id: Int, _ done: @escaping (Result<IppMessage, Error>) -> Void) {
        send(IppMessage(code: IppMessage.Operation.cancelJob, groups: [PrinterInfo.head(address.uri, [IppAttribute("job-id", .integer(Int32(clamping: id)))])].map(Self.jobFirst)), done)
    }
    /// 규약은 job-id 가 printer-uri 바로 뒤에 오기를 바란다.
    private static func jobFirst(_ g: IppGroup) -> IppGroup {
        var g = g
        if let i = g.attributes.firstIndex(where: { $0.name == "job-id" }) { g.attributes.insert(g.attributes.remove(at: i), at: 3) }
        return g
    }

    // MARK: URLSession

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        if totalBytesExpectedToSend > 0 { onProgress?(Double(totalBytesSent) / Double(totalBytesExpectedToSend)) }
    }

    #if canImport(Security)
    /// 프린터의 ipps 인증서는 스스로 서명한 것이 보통이다. 고른 그 프린터에 한해 받아들인다(다른 곳으로는 보내지 않는다).
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        let space = challenge.protectionSpace
        if space.authenticationMethod == NSURLAuthenticationMethodServerTrust, space.host == address.url.host, let trust = space.serverTrust {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else { completionHandler(.performDefaultHandling, nil) }
    }
    #endif

    /// 다른 서버로 넘기는 응답은 따라가지 않는다 — 문서가 엉뚱한 곳으로 가지 않게.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
