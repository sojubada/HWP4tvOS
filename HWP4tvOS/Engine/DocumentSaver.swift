import Foundation

/// NAS 에서 연 문서의 출처. 저장한 사본을 같은 폴더에 올린다.
public struct NasOrigin {
    let server: WebDAVServer
    /// 원본 파일의 NAS 경로(폴더 + 이름).
    let remotePath: String
}

/// 4단계 저장 — **사본** `원본이름 (편집).hwpx` (계획서 결정 5).
///
/// 엔진 계약(계약서 7절): `prepareSave{format}` → 바이트·token → 우리가 검증 → `acknowledgeSave{token}`
/// (통과) 또는 `cancelSave{token}`(실패, 엔진이 더티 상태 유지).
///
/// 검증 1겹(4단계): 저장한 바이트를 **새 세션으로 다시 열어** 쪽 수가 편집 중 문서와 같은지 본다.
/// 열리지 않거나 쪽 수가 다르면 파일을 쓰지 않는다. 2·3겹(글자 수·표·개체 대조)은 6단계 hwp5 저장 때 더한다.
///
/// 쓰는 곳: 앱 컨테이너 `Library/Caches/Saved/`. `Documents` 는 쓰기·읽기가 거부되고
/// `/var/mobile/Media/` 아래는 쓰지 않는다(작업 규칙). Caches 는 시스템이 비울 수 있으므로
/// NAS 에서 온 문서는 같은 NAS 폴더에도 올린다.
public final class DocumentSaver {

    public struct Report {
        public let localURL: URL
        public let bytes: Int
        public let pages: UInt32
        public let ms: Int
        /// nil = NAS 출처 없음(올리지 않음)
        public var uploadedPath: String?
        public var uploadError: Error?
    }

    private let session: RhwpSession
    private let sourceURL: URL
    private let nasOrigin: NasOrigin?
    /// 원본을 연 암호 — 저장본이 암호를 지니면 검증용 다시 열기에 쓴다(Gemini 낮음).
    private let password: String?
    private let engine = RhwpEngineThread.shared

    public init(session: RhwpSession, sourceURL: URL, password: String? = nil, nasOrigin: NasOrigin?) {
        self.session = session
        self.sourceURL = sourceURL
        self.password = password
        self.nasOrigin = nasOrigin
    }

    /// 사본 이름. 이미 "(편집)" 이면 겹쳐 붙이지 않는다.
    static func copyName(for source: URL) -> String {
        var stem = source.deletingPathExtension().lastPathComponent
        if stem.hasSuffix(" (편집)") { stem = String(stem.dropLast(" (편집)".count)) }
        return "\(stem) (편집).hwpx"
    }

    static func savedDirectory() throws -> URL {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw RhwpError.engine(code: "documentError", message: "Caches 폴더를 찾지 못했습니다", op: "save")
        }
        let dir = caches.appendingPathComponent("Saved", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    public func save(completion: @escaping (Result<Report, Error>) -> Void) {
        let session = self.session
        let password = self.password
        let name = Self.copyName(for: sourceURL)
        let traceId = DiagLog.newTrace()
        let started = Date()

        engine.perform({ () throws -> Report in
            var savedURL: URL?
            let prepared = try session.request(.prepareSave(format: .hwpx),
                                               as: RhwpPrepareSaveResult.self, traceId: traceId)
            // prepareSave 가 성공한 뒤로는 어느 단계에서 실패해도 cancelSave 를 **한 번** 부른다(Gemini 높음 —
            // 쪽 수 읽기·폴더 만들기 실패가 빠져 있었다). acknowledgeSave 가 끝나면 더는 부르지 않는다.
            let data: Data
            let expected: UInt32
            do {
                data = try session.takeBuffer(prepared.buffer, byteLength: prepared.byteLength)

                // 검증 1겹 — 다시 열어 쪽 수를 맞춘다.
                expected = try session.request(.info, as: RhwpInfoResult.self, traceId: traceId).pageCount
                let reopenedPages: UInt32
                do {
                    let probe = try RhwpSession(data: data, password: password, traceId: traceId)
                    defer { probe.close() }
                    reopenedPages = try probe.request(.info, as: RhwpInfoResult.self, traceId: traceId).pageCount
                } catch {
                    DiagLog.error(.storage, "save verify reopen failed", traceId: traceId, error: error,
                                  detail: "bytes=\(data.count)")
                    throw RhwpError.engine(code: "documentError",
                                           message: "저장본을 다시 열지 못했습니다 — 파일을 쓰지 않았습니다", op: "save")
                }
                guard reopenedPages == expected else {
                    DiagLog.warn(.storage, "save verify mismatch", traceId: traceId,
                                 detail: "pages=\(expected) reopened=\(reopenedPages) bytes=\(data.count)")
                    throw RhwpError.engine(code: "documentError",
                                           message: "저장본 쪽 수가 다릅니다(\(expected)→\(reopenedPages)) — 파일을 쓰지 않았습니다",
                                           op: "save")
                }
                let url = try Self.savedDirectory().appendingPathComponent(name)
                try data.write(to: url, options: .atomic)      // 임시 파일에 다 쓴 뒤 바꾼다
                savedURL = url
            } catch {
                try? session.request(.cancelSave(token: prepared.token), traceId: traceId)
                throw error
            }
            try session.request(.acknowledgeSave(token: prepared.token), traceId: traceId)
            let url = savedURL!

            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let parts: [String] = [
                "file=\(name)", "bytes=\(data.count)", "pages=\(expected)", "rev=\(prepared.revision)",
                "caretSaved=\(prepared.caretSaved ? 1 : 0)", "ms=\(ms)",
            ]
            DiagLog.info(.storage, "save", traceId: traceId, detail: parts.joined(separator: " "))
            return Report(localURL: url, bytes: data.count, pages: expected, ms: ms,
                          uploadedPath: nil, uploadError: nil)
        }, completion: { [nasOrigin] result in
            guard case .success(var report) = result, let origin = nasOrigin else {
                if case .failure(let error) = result {
                    DiagLog.error(.storage, "save failed", traceId: traceId, error: error, detail: "file=\(name)")
                }
                completion(result)
                return
            }
            // 같은 NAS 폴더에 올린다.
            let folder = (origin.remotePath as NSString).deletingLastPathComponent
            let remote = (folder as NSString).appendingPathComponent(name)
            let upStarted = Date()
            WebDAVClient(server: origin.server).upload(localPath: report.localURL.path,
                                                       toRemotePath: remote) { up in
                let ms = Int(Date().timeIntervalSince(upStarted) * 1000)
                switch up {
                case .success:
                    report.uploadedPath = remote
                    DiagLog.info(.storage, "save upload", traceId: traceId,
                                 detail: "path=\(DiagLog.safePath(remote)) bytes=\(report.bytes) ms=\(ms)")
                case .failure(let error):
                    report.uploadError = error
                    DiagLog.error(.storage, "save upload failed", traceId: traceId, error: error,
                                  detail: "path=\(DiagLog.safePath(remote)) ms=\(ms)")
                }
                completion(.success(report))
            }
        })
    }
}
