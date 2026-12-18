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

    /// 사본(기본) · 원본 덮어쓰기(hwpx 원본만, 검증 통과 뒤 .bak 를 남기고) · 자동 저장(복구용, 엔진 더티 유지).
    public enum Mode: String { case copy, overwrite, autosave }

    public struct Report {
        public let localURL: URL
        public let bytes: Int
        public let pages: UInt32
        public let ms: Int
        /// nil = NAS 출처 없음(올리지 않음)
        public var uploadedPath: String?
        public var uploadError: Error?
        // 4단계 6차 — 저장 검증 보고(FL-22·AP-05)·저장 경로(AP-06)·ZIP 항목(FL-23)·.bak(FL-24)
        public var mode: Mode = .copy
        /// 다시 열어 센 쪽 수(자동 저장은 검증하지 않아 nil).
        public var verifiedPages: UInt32?
        public var zip: ZipProbe.Summary?
        public var backupPath: String?
        /// 저장 경로 — 엔진은 문서 모델을 hwpx 로 다시 쓴다(원본 바이트 보존이 아님).
        public var pathNote = "문서 모델 → hwpx 다시 쓰기"
    }

    private let session: RhwpSession
    private let sourceURL: URL
    private let nasOrigin: NasOrigin?
    /// 원본을 연 암호 — 저장본이 암호를 지니면 검증용 다시 열기에 쓴다(Gemini 낮음).
    private let password: String?
    private let engine = RhwpEngineThread.shared

    private let mode: Mode

    public init(session: RhwpSession, sourceURL: URL, password: String? = nil, nasOrigin: NasOrigin?,
                mode: Mode = .copy) {
        self.session = session
        self.sourceURL = sourceURL
        self.password = password
        self.nasOrigin = nasOrigin
        self.mode = mode
    }

    /// 원본 덮어쓰기는 hwpx 원본만(hwp 원본에 hwpx 바이트를 쓰면 형식이 깨진다 — hwp 저장은 6단계).
    public static func canOverwrite(_ source: URL) -> Bool { source.pathExtension.lowercased() == "hwpx" }

    static func cachesSubdirectory(_ name: String) throws -> URL {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            throw RhwpError.engine(code: "documentError", message: "Caches 폴더를 찾지 못했습니다", op: "save")
        }
        let dir = caches.appendingPathComponent(name, isDirectory: true)
        if !fm.fileExists(atPath: dir.path) { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir
    }

    /// 자동 저장본 자리 — Caches/AutoSave/`이름.autosave.hwpx`.
    public static func autosaveURL(for source: URL) -> URL? {
        var stem = source.deletingPathExtension().lastPathComponent
        // 자동 저장본을 열어 다시 자동 저장해도 이름이 불어나지 않게(`이름.autosave.autosave…` 방지).
        while stem.hasSuffix(".autosave") { stem = String(stem.dropLast(".autosave".count)) }
        return try? cachesSubdirectory("AutoSave").appendingPathComponent("\(stem).autosave.hwpx")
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
        let mode = self.mode
        let source = self.sourceURL
        if mode == .overwrite && !Self.canOverwrite(source) {
            completion(.failure(RhwpError.engine(code: "unsupported",
                                                 message: "hwp 원본은 덮어쓸 수 없습니다(hwpx 사본으로 저장하십시오)", op: "save")))
            return
        }
        let name = mode == .overwrite ? source.lastPathComponent
            : (mode == .autosave ? (Self.autosaveURL(for: source)?.lastPathComponent ?? "autosave.hwpx")
                                 : Self.copyName(for: source))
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
            var verified: UInt32?
            var zip: ZipProbe.Summary?
            var backup: String?
            do {
                data = try session.takeBuffer(prepared.buffer, byteLength: prepared.byteLength)

                // 검증 1겹 — 다시 열어 쪽 수를 맞춘다.
                expected = try session.request(.info, as: RhwpInfoResult.self, traceId: traceId).pageCount
                zip = ZipProbe.summary(data)
                let reopenedPages: UInt32
                if mode == .autosave {
                    // 자동 저장은 복구용 — 다시 열기 검증을 건너뛴다(편집을 오래 막지 않게). ZIP 구조만 본다.
                    reopenedPages = expected
                } else {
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
                }
                guard reopenedPages == expected else {
                    DiagLog.warn(.storage, "save verify mismatch", traceId: traceId,
                                 detail: "pages=\(expected) reopened=\(reopenedPages) bytes=\(data.count)")
                    throw RhwpError.engine(code: "documentError",
                                           message: "저장본 쪽 수가 다릅니다(\(expected)→\(reopenedPages)) — 파일을 쓰지 않았습니다",
                                           op: "save")
                }
                if let zip, !zip.mimetypeFirstStored {
                    DiagLog.warn(.storage, "save zip layout", traceId: traceId,
                                 detail: "entries=\(zip.entries) first=\(zip.names.first ?? "-")")
                }
                if mode != .autosave { verified = reopenedPages }
                let url: URL
                switch mode {
                case .copy:
                    url = try Self.savedDirectory().appendingPathComponent(name)
                case .autosave:
                    url = try Self.cachesSubdirectory("AutoSave").appendingPathComponent(name)
                case .overwrite:
                    // 덮어쓰기 전에 원본을 `.bak` 으로 남긴다(있으면 바꾼다).
                    url = source
                    // 옛 .bak 은 새 백업이 다 만들어진 뒤에만 바꾼다(복사 실패 때 옛 백업까지 잃지 않게).
                    let bak = source.appendingPathExtension("bak")
                    let fm = FileManager.default
                    if fm.fileExists(atPath: source.path) {
                        let temp = source.deletingLastPathComponent()
                            .appendingPathComponent(".\(source.lastPathComponent).bak.part")
                        if fm.fileExists(atPath: temp.path) { try fm.removeItem(at: temp) }
                        try fm.copyItem(at: source, to: temp)
                        if fm.fileExists(atPath: bak.path) {
                            _ = try fm.replaceItemAt(bak, withItemAt: temp)
                        } else {
                            try fm.moveItem(at: temp, to: bak)
                        }
                    }
                    backup = bak.path
                }
                try data.write(to: url, options: .atomic)      // 임시 파일에 다 쓴 뒤 바꾼다
                savedURL = url
            } catch {
                try? session.request(.cancelSave(token: prepared.token), traceId: traceId)
                throw error
            }
            if mode == .autosave {
                // 자동 저장은 사용자가 저장한 것이 아니다 — 엔진의 '고침' 표시를 그대로 둔다.
                try? session.request(.cancelSave(token: prepared.token), traceId: traceId)
            } else {
                try session.request(.acknowledgeSave(token: prepared.token), traceId: traceId)
            }
            let url = savedURL!

            let ms = Int(Date().timeIntervalSince(started) * 1000)
            let parts: [String] = [
                "file=\(name)", "bytes=\(data.count)", "pages=\(expected)", "rev=\(prepared.revision)",
                "caretSaved=\(prepared.caretSaved ? 1 : 0)", "ms=\(ms)",
                "mode=\(mode.rawValue)", "zipEntries=\(zip?.entries ?? -1)", "zipOK=\(zip?.mimetypeFirstStored == true ? 1 : 0)",
            ]
            DiagLog.info(.storage, "save", traceId: traceId, detail: parts.joined(separator: " "))
            var report = Report(localURL: url, bytes: data.count, pages: expected, ms: ms,
                                uploadedPath: nil, uploadError: nil)
            report.mode = mode
            report.verifiedPages = verified
            report.zip = zip
            report.backupPath = backup
            return report
        }, completion: { [nasOrigin] result in
            // 자동 저장은 NAS 에 올리지 않는다.
            guard case .success(var report) = result, let origin = nasOrigin, mode != .autosave else {
                if case .failure(let error) = result {
                    DiagLog.error(.storage, "save failed", traceId: traceId, error: error,
                                  detail: "file=\(name) mode=\(mode.rawValue) stage=1")
                }
                completion(result)
                return
            }
            // 같은 NAS 폴더에 올린다.
            let folder = (origin.remotePath as NSString).deletingLastPathComponent
            let remote = mode == .overwrite ? origin.remotePath : (folder as NSString).appendingPathComponent(name)
            let upStarted = Date()
            let client = WebDAVClient(server: origin.server)
            // 덮어쓰기면 NAS 원본을 먼저 `.bak` 으로 복사(서버 COPY)한 뒤 올린다. 복사가 실패하면 올리지 않는다.
            let prepare: (@escaping (Result<Void, Error>) -> Void) -> Void = { next in
                guard mode == .overwrite else { next(.success(())); return }
                client.transfer(copy: true, from: origin.remotePath, to: origin.remotePath + ".bak", completion: next)
            }
            prepare { backed in
            if case .failure(let error) = backed {
                report.uploadError = error
                DiagLog.error(.storage, "save nas backup failed", traceId: traceId, error: error,
                              detail: "path=\(DiagLog.safePath(origin.remotePath)) bytes=\(report.bytes)")
                completion(.success(report))
                return
            }
            if mode == .overwrite { report.backupPath = (report.backupPath.map { $0 + " · " } ?? "") + "NAS " + origin.remotePath + ".bak" }
            client.upload(localPath: report.localURL.path, toRemotePath: remote) { up in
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
            }
        })
    }
}

/// hwpx(ZIP) 구조 진단 — 중앙 디렉터리를 읽어 항목 수와 `mimetype` 이 첫 항목·무압축인지 본다(FL-23).
/// 한글은 mimetype 이 첫 항목·무압축이 아니면 열지 않는다.
public enum ZipProbe {
    public struct Summary {
        public let entries: Int
        public let mimetypeFirstStored: Bool
        public let names: [String]
    }

    public static func summary(_ data: Data) -> Summary? {
        data.withUnsafeBytes { raw in summary(raw.bindMemory(to: UInt8.self)) }
    }

    private static func summary(_ bytes: UnsafeBufferPointer<UInt8>) -> Summary? {
        func u16(_ o: Int) -> Int { o + 2 <= bytes.count ? Int(bytes[o]) | Int(bytes[o + 1]) << 8 : 0 }
        func u32(_ o: Int) -> Int { o + 4 <= bytes.count ? u16(o) | u16(o + 2) << 16 : 0 }
        // 끝에서 EOCD(0x06054b50)를 찾는다(주석 최대 64KB).
        guard bytes.count >= 22 else { return nil }
        var eocd = -1
        var i = bytes.count - 22
        while i >= max(0, bytes.count - 22 - 65_535) {
            // 주석 길이까지 맞아야 진짜 EOCD(주석 안의 우연한 시그니처 오탐 방지).
            if u32(i) == 0x0605_4b50 && i + 22 + u16(i + 20) == bytes.count { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { return nil }
        let count = u16(eocd + 10)
        var offset = u32(eocd + 16)
        var names: [String] = []
        var firstStoredMime = false
        for index in 0..<count {
            guard u32(offset) == 0x0201_4b50 else { break }
            let method = u16(offset + 10)
            let nameLength = u16(offset + 28), extra = u16(offset + 30), comment = u16(offset + 32)
            let localHeader = u32(offset + 42)
            let start = offset + 46
            guard start + nameLength <= bytes.count else { break }
            let name = String(decoding: bytes[start..<start + nameLength], as: UTF8.self)
            if index == 0 { firstStoredMime = name == "mimetype" && method == 0 && localHeader == 0 }
            names.append(name)
            offset = start + nameLength + extra + comment
        }
        return Summary(entries: names.count, mimetypeFirstStored: firstStoredMime, names: names)
    }
}
