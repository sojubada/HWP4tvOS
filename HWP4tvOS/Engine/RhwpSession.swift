import Foundation

/// rhwp 네이티브 세션 ABI 위의 얇은 Swift 래퍼.
///
/// 설계 4.4절 6항대로 **상태를 갖지 않는다** — 핸들과 마지막 리비전·글꼴 세대만 들고 있고
/// 문서 내용을 Swift 쪽에 복사해 두지 않는다.
///
/// 모든 FFI 호출은 `RhwpEngineThread` 로 보낸다(세션이 스레드에 묶이기 때문. 그 파일의 설명 참고).
/// 그래서 이 타입의 메서드는 **어느 스레드에서 불러도 안전**하고, 대신 엔진 스레드가 끝날 때까지
/// 기다린다. 화면 스레드에서 직접 부르지 말고 호출하는 쪽에서 자기 큐를 쓴다.
public final class RhwpSession {
    public private(set) var handle: UInt64 = 0
    public private(set) var lastRevision: UInt64 = 0
    public private(set) var lastFontGeneration: UInt64 = 0
    public private(set) var pageCount: UInt32 = 0
    public private(set) var isClosed = false

    private let engine = RhwpEngineThread.shared
    private let stateLock = NSLock()

    // MARK: - capabilities (핸들이 필요 없다)

    /// 앱 시작 때 **1회** 읽어 보관한다(설계 4.4절 2항). 없는 기능의 기능키는 비활성으로 그린다.
    public static func capabilities() throws -> RhwpCapabilities {
        let started = Date()
        let raw = try RhwpEngineThread.shared.sync { () throws -> String in
            try consume(rhwp_session_capabilities(), fn: "rhwp_session_capabilities")
        }
        let caps: RhwpCapabilities = try decode(raw, op: "capabilities")
        let ta = String(caps.threadAffine)
        let mx = String(caps.maxSessions)
        let fc = caps.features?.count ?? 0
        let el = Self.ms(since: started)
        DiagLog.info(.parse, "capabilities",
                     detail: "threadAffine=\(ta) maxSessions=\(mx) features=\(fc) ms=\(el)")
        return caps
    }

    // MARK: - 열기 · 닫기

    /// 문서를 연다. `password` 는 암호 문서(FL-05)에만.
    public init(data: Data, password: String? = nil, traceId: String? = nil) throws {
        let traceId = traceId ?? DiagLog.newTrace()
        let started = Date()
        let pwData = password?.data(using: .utf8)

        let raw: String = try engine.sync { () throws -> String in
            try data.withUnsafeBytes { doc -> String in
                let docPtr = doc.bindMemory(to: UInt8.self).baseAddress
                if let pwData {
                    return try pwData.withUnsafeBytes { pw -> String in
                        try Self.consume(
                            rhwp_session_open(docPtr, data.count,
                                              pw.bindMemory(to: UInt8.self).baseAddress, pwData.count),
                            fn: "rhwp_session_open")
                    }
                }
                return try Self.consume(
                    rhwp_session_open(docPtr, data.count, nil, 0),
                    fn: "rhwp_session_open")
            }
        }

        do {
            let opened: RhwpOpenResult = try Self.decode(raw, op: "open")
            handle = opened.handle
            lastRevision = opened.revision
            pageCount = opened.pageCount
            DiagLog.info(.parse, "open", traceId: traceId,
                         detail: "handle=\(opened.handle) bytes=\(data.count) "
                               + "pages=\(opened.pageCount) rev=\(opened.revision) "
                               + "pw=\(password == nil ? 0 : 1) ms=\(Self.ms(since: started))")
        } catch {
            DiagLog.error(.parse, "open 실패", traceId: traceId, error: error,
                          detail: "bytes=\(data.count) pw=\(password == nil ? 0 : 1) "
                                + "ms=\(Self.ms(since: started))")
            throw error
        }
    }

    deinit { closeNow() }

    public func close() { closeNow() }

    private func closeNow() {
        stateLock.lock()
        guard !isClosed, handle != 0 else { stateLock.unlock(); return }
        isClosed = true
        let doomed = handle
        stateLock.unlock()

        // 결과를 보지 않는다. 다만 **엔진 스레드에서** 닫아야 한다.
        engine.async {
            if let ptr = rhwp_session_close(doomed) { _ = rhwp_string_free(ptr) }
        }
        DiagLog.info(.lifecycle, "session close", detail: "handle=\(doomed)")
    }

    // MARK: - 요청

    /// 값이 있는 요청. 응답의 어느 키에서 값을 꺼내는지는 요청이 스스로 안다.
    @discardableResult
    public func request<T: Decodable>(_ req: RhwpRequest,
                                      as type: T.Type,
                                      traceId: String = "-") throws -> T {
        let raw = try send(req, traceId: traceId)
        let value: T = try Self.decode(raw, op: req.op, payloadKey: req.payloadKey)
        absorbRevision(from: value)
        return value
    }

    /// 값을 보지 않는 요청(`clearCaches` 등). `ok` 만 확인한다.
    public func request(_ req: RhwpRequest, traceId: String = "-") throws {
        let raw = try send(req, traceId: traceId)
        _ = try Self.checkOk(raw, op: req.op)
    }

    /// 편집 요청의 공통 경로. 결과 리비전을 보관하고 돌려준다.
    @discardableResult
    public func edit(_ req: RhwpRequest, traceId: String = "-") throws -> RhwpEditOutcome {
        let outcome: RhwpEditOutcome = try request(req, as: RhwpEditOutcome.self, traceId: traceId)
        DiagLog.debug(.edit, req.op, traceId: traceId,
                      detail: "rev=\(outcome.revision) changed=\(outcome.documentChanged ? 1 : 0) "
                            + "history=\(outcome.historyChanged ? 1 : 0) "
                            + "compose=\(outcome.compositionId.map(String.init) ?? "-")")
        return outcome
    }

    private func send(_ req: RhwpRequest, traceId: String) throws -> String {
        stateLock.lock()
        let closed = isClosed
        let currentHandle = handle
        stateLock.unlock()
        guard !closed else { throw RhwpError.sessionClosed }

        let started = Date()
        let body: Data
        do {
            body = try JSONEncoder().encode(req)
        } catch {
            throw RhwpError.encodingFailed("\(req.op): \(error.localizedDescription)")
        }

        let raw: String = try engine.sync { () throws -> String in
            try body.withUnsafeBytes { buf -> String in
                try Self.consume(
                    rhwp_session_request(currentHandle,
                                         buf.bindMemory(to: UInt8.self).baseAddress,
                                         body.count),
                    fn: "rhwp_session_request(\(req.op))")
            }
        }

        let elapsed = Self.ms(since: started)
        // 쪽 그리기는 쪽마다 40~320ms 가 정상이다(2026-12-11 기기, 114쪽 문서) — 그 기준으로 50ms 면
        // 경고가 쪽마다 떠 진짜 느린 요청이 묻힌다. 쪽 그리기만 500ms, 나머지(편집 요청)는 50ms.
        let slowMs = req.op == "renderPagePdf" ? 500 : 50
        if elapsed >= slowMs {
            DiagLog.warn(.edit, "느린 요청", traceId: traceId,
                          detail: "op=\(req.op) ms=\(elapsed) bytes=\(body.count)")
        }
        return raw
    }

    private func absorbRevision<T>(from value: T) {
        stateLock.lock()
        defer { stateLock.unlock() }
        switch value {
        case let outcome as RhwpEditOutcome:
            lastRevision = outcome.revision
        case let command as RhwpCommandResult:
            lastRevision = command.outcome.revision
        case let clip as RhwpClipboardResult:
            if let outcome = clip.outcome { lastRevision = outcome.revision }
        case let replaced as RhwpReplaceAllResult:
            if let outcome = replaced.outcome { lastRevision = outcome.revision }
        case let cell as RhwpCellEditResult:
            if let outcome = cell.outcome { lastRevision = outcome.revision }
        case let op as RhwpOpResult:
            if let outcome = op.outcome { lastRevision = outcome.revision }
        case let range as RhwpCellRangeResult:
            if let outcome = range.outcome { lastRevision = outcome.revision }
        case let frame as RhwpFrame:
            lastRevision = frame.revision
            lastFontGeneration = frame.fontGeneration
        case let pdfPage as RhwpPdfPage:
            lastRevision = pdfPage.revision
            lastFontGeneration = pdfPage.fontGeneration
        case let info as RhwpInfoResult:
            lastRevision = info.revision
            lastFontGeneration = info.fontGeneration
            pageCount = info.pageCount
        case let font as RhwpFontStateResult:
            lastFontGeneration = font.fontGeneration
        case let prepared as RhwpPrepareSaveResult:
            lastRevision = prepared.revision
        default:
            break
        }
    }

    // MARK: - 버퍼 (렌더 픽셀 · 저장 바이트)

    /// 버퍼를 복사해 오고 **반드시 풀어 준다**. 실패해도 푼다.
    public func takeBuffer(_ buffer: UInt64, byteLength: Int) throws -> Data {
        stateLock.lock(); let closed = isClosed; stateLock.unlock()
        guard !closed else { throw RhwpError.sessionClosed }
        guard byteLength > 0 else { return Data() }

        return try engine.sync { () throws -> Data in
            defer {
                if let ptr = rhwp_session_buffer_release(buffer) { _ = rhwp_string_free(ptr) }
            }
            var out = Data(count: byteLength)
            let raw: String = try out.withUnsafeMutableBytes { buf -> String in
                try Self.consume(
                    rhwp_session_buffer_copy(buffer,
                                             buf.bindMemory(to: UInt8.self).baseAddress,
                                             byteLength),
                    fn: "rhwp_session_buffer_copy")
            }
            _ = try Self.checkOk(raw, op: "bufferCopy")
            return out
        }
    }

    // MARK: - C 문자열 · 봉투

    /// C 가 돌려준 문자열을 Swift 로 옮기고 **반드시** 풀어 준다.
    private static func consume(_ ptr: UnsafeMutablePointer<CChar>?, fn: String) throws -> String {
        guard let ptr else { throw RhwpError.nullPointer(fn) }
        defer { _ = rhwp_string_free(ptr) }
        guard let text = String(validatingUTF8: ptr) else { throw RhwpError.invalidUTF8(fn) }
        return text
    }

    /// 봉투를 열어 `ok` 를 확인하고 사전을 돌려준다.
    ///
    /// 상류 모양은 `{"ok":true, <요청마다 다른 키>...}` 이고 실패는
    /// `{"ok":false,"code":"...","error":"..."}` 다. `data` 로 싸는 봉투가 **아니다**.
    @discardableResult
    private static func checkOk(_ raw: String, op: String) throws -> [String: Any] {
        guard let bytes = raw.data(using: .utf8) else { throw RhwpError.invalidUTF8("envelope(\(op))") }
        guard let object = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any] else {
            throw RhwpError.decodingFailed(op: op, reason: "JSON 객체가 아닙니다")
        }
        if (object["ok"] as? Bool) == true { return object }
        let code = object["code"] as? String ?? "unknown"
        let message = object["error"] as? String ?? raw
        DiagLog.error(.edit, "엔진 거부", detail: "op=\(op) code=\(code) msg=\(message)")
        throw RhwpError.engine(code: code, message: message, op: op)
    }

    /// 봉투에서 값을 꺼내 형으로 읽는다.
    ///
    /// `payloadKey` 가 있으면 그 키 아래를, 없으면 봉투 자체를 읽는다
    /// (상류가 `pageCount`·`buffer`·`revision` 처럼 평평하게 싣는 요청이 있다).
    private static func decode<T: Decodable>(_ raw: String,
                                             op: String,
                                             payloadKey: String? = nil) throws -> T {
        let object = try checkOk(raw, op: op)
        let target: Any
        if let payloadKey {
            guard let inner = object[payloadKey] else {
                throw RhwpError.decodingFailed(op: op, reason: "응답에 '\(payloadKey)' 키가 없습니다")
            }
            target = inner
        } else {
            target = object
        }
        do {
            let data = try JSONSerialization.data(withJSONObject: target,
                                                  options: [.fragmentsAllowed])
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw RhwpError.decodingFailed(op: op, reason: error.localizedDescription)
        }
    }

    private static func ms(since start: Date) -> Int {
        Int(Date().timeIntervalSince(start) * 1000)
    }
}
