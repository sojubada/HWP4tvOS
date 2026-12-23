import CoreGraphics
import Foundation

/// 내보내기(FL-08) — PDF 와 글(txt). 4단계 6차.
///
/// PDF: 쪽마다 엔진 `renderPagePdf`(화면과 같은 경로)로 받은 한 쪽 PDF 를 CoreGraphics 로 한 파일에 이어 붙인다.
/// 인쇄 경로(UIPrint*)는 tvOS 에서 죽으므로 쓰지 않는다(플레이북 5절).
/// 쓰는 곳: Caches/Export/. NAS 에서 연 문서면 같은 NAS 폴더에도 올린다(DocumentSaver 와 같은 규칙).
public final class DocumentExporter {
    public enum Kind: String { case pdf, txt }

    public struct Report {
        public let url: URL
        public let bytes: Int
        public let pages: Int
        public let ms: Int
        public var uploadedPath: String?
        public var uploadError: Error?
    }

    private let session: RhwpSession
    private let sourceURL: URL
    private let nasOrigin: NasOrigin?
    private let engine = RhwpEngineThread.shared

    public init(session: RhwpSession, sourceURL: URL, nasOrigin: NasOrigin?) {
        self.session = session
        self.sourceURL = sourceURL
        self.nasOrigin = nasOrigin
    }

    public func export(_ kind: Kind, onProgress: @escaping (Int, Int) -> Void,
                       completion: @escaping (Result<Report, Error>) -> Void) {
        let session = self.session
        let name = sourceURL.deletingPathExtension().lastPathComponent + "." + kind.rawValue
        let traceId = DiagLog.newTrace()
        let started = Date()
        engine.perform({ () throws -> Report in
            let dir = try DocumentSaver.cachesSubdirectory("Export")
            let url = dir.appendingPathComponent(name)
            var pages = 0
            switch kind {
            case .txt:
                let text = try session.request(.hwp4PlainText, as: String.self, traceId: traceId)
                try Data(text.utf8).write(to: url, options: .atomic)
            case .pdf:
                let total = Int(try session.request(.info, as: RhwpInfoResult.self, traceId: traceId).pageCount)
                let temp = dir.appendingPathComponent(".\(name).part")
                guard total > 0 else {
                    throw RhwpError.engine(code: "documentError", message: "쪽이 없는 문서입니다", op: "export")
                }
                var box = CGRect(x: 0, y: 0, width: 595, height: 842)
                guard let context = CGContext(temp as CFURL, mediaBox: &box, nil) else {
                    throw RhwpError.engine(code: "documentError", message: "PDF 파일을 만들지 못했습니다", op: "export")
                }
                // 어떤 길로 빠져나가든 PDF 를 닫고, 다 쓰지 못한 임시 파일은 지운다.
                var finished = false
                defer {
                    if !finished {
                        context.closePDF()
                        try? FileManager.default.removeItem(at: temp)
                    }
                }
                for page in 1...total {
                    // 쪽마다 버퍼·CGPDFDocument 를 바로 놓아 준다(큰 문서에서 쌓이지 않게).
                    try autoreleasepool {
                        let pdfPage = try session.request(
                            .renderPagePdf(page: UInt32(page), scale: 1, fontPaths: BundledFonts.paths),
                            as: RhwpPdfPage.self, traceId: traceId)
                        let data = try session.takeBuffer(pdfPage.buffer, byteLength: pdfPage.byteLength)
                        guard let provider = CGDataProvider(data: data as CFData),
                              let doc = CGPDFDocument(provider), let first = doc.page(at: 1) else {
                            throw RhwpError.engine(code: "documentError", message: "\(page)쪽을 그리지 못했습니다", op: "export")
                        }
                        // 엔진의 쪽 PDF 는 96dpi 점 단위(A4 = 794×1122)다. PDF 의 단위인 72dpi 로 줄여야 종이 크기가 맞는다.
                        let k: CGFloat = 72.0 / 96.0
                        let source = first.getBoxRect(.mediaBox)
                        var media = CGRect(x: 0, y: 0, width: source.width * k, height: source.height * k)
                        context.beginPage(mediaBox: &media)
                        context.scaleBy(x: k, y: k)
                        context.translateBy(x: -source.minX, y: -source.minY)
                        context.drawPDFPage(first)
                        context.endPage()
                    }
                    pages += 1
                    let done = pages
                    DispatchQueue.main.async { onProgress(done, total) }
                }
                context.closePDF()
                finished = true
                // 기존 파일은 새 파일이 다 된 뒤에 바꾼다(옮기기 실패 때 기존 내보내기를 잃지 않게).
                let fm = FileManager.default
                if fm.fileExists(atPath: url.path) {
                    _ = try fm.replaceItemAt(url, withItemAt: temp)
                } else {
                    try fm.moveItem(at: temp, to: url)
                }
            }
            let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            DiagLog.info(.storage, "export", traceId: traceId,
                         detail: "kind=\(kind.rawValue) pages=\(pages) bytes=\(bytes) ms=\(ms)")
            return Report(url: url, bytes: bytes, pages: pages, ms: ms)
        }, completion: { [nasOrigin] result in
            guard case .success(var report) = result, let origin = nasOrigin else {
                if case .failure(let error) = result {
                    DiagLog.error(.storage, "export failed", traceId: traceId, error: error, detail: "kind=\(kind.rawValue) code=2")
                }
                completion(result)
                return
            }
            let folder = (origin.remotePath as NSString).deletingLastPathComponent
            let remote = (folder as NSString).appendingPathComponent(name)
            WebDAVClient(server: origin.server).upload(localPath: report.url.path, toRemotePath: remote) { up in
                switch up {
                case .success: report.uploadedPath = remote
                case .failure(let error):
                    report.uploadError = error
                    DiagLog.error(.storage, "export upload failed", traceId: traceId, error: error,
                                  detail: "bytes=\(report.bytes)")
                }
                completion(.success(report))
            }
        })
    }
}
