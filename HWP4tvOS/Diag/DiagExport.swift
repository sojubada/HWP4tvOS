import Foundation

/// 로그 꺼내기. 꺼낸 뒤에도 원본은 지우지 않는다(지우기는 별도 단추).
///
/// 경로 둘
///  - WebDAV PUT: DiagConfig.shared.webdav + WebDAVClient 로 파일 스트리밍 업로드.
///  - AirDrop: 프로젝트의 AirDrop_tvOS 에서 이미 동작이 확인된 기능이므로 **그 코드를 이식**한다.
///    TODO(제미나이): sojubada/AirDrop_tvOS 의 전송 진입점을 AirDropSender 로 감싸 연결.
enum DiagExport {

    enum Result { case ok(String), fail(String) }

    static func uploadRecentToWebDAV(_ done: @escaping (Result) -> Void) {
        let trace = DiagLog.newTrace()
        guard let server = DiagConfig.shared.webdav, server.isValid else {
            DiagLog.warn(.storage, "export webdav skipped", traceId: trace, detail: "target=invalid")
            done(.fail("WebDAV 주소가 설정되지 않았습니다"))
            return
        }

        let host = URL(string: server.urlString)?.host ?? "-"
        DiagFileSink.shared.recentLogURLs { urls in
            guard !urls.isEmpty else {
                let parts = ["files=0", "ok=0", "fail=0", "bytes=0", "host=\(host)"]
                DiagLog.info(.storage, "export webdav", traceId: trace, detail: parts.joined(separator: " "))
                done(.fail("보낼 로그가 없습니다"))
                return
            }

            let client = WebDAVClient(server: server)
            let remoteDir = WebDAVClient.child(
                WebDAVClient.child(server.rootPath, "HWP4tvOS"),
                DiagWebDAVSink.sanitizedDeviceName()
            )

            var okCount = 0
            var failCount = 0
            var totalBytes = 0
            var firstErrorDesc: String?

            func uploadNext(at index: Int) {
                guard index < urls.count else {
                    var parts = [
                        "files=\(urls.count)",
                        "ok=\(okCount)",
                        "fail=\(failCount)",
                        "bytes=\(totalBytes)",
                        "host=\(host)",
                    ]
                    if let firstErrorDesc {
                        parts.append("err=\(firstErrorDesc)")
                    }
                    DiagLog.info(.storage, "export webdav", traceId: trace, detail: parts.joined(separator: " "))
                    if failCount == 0 {
                        done(.ok("\(okCount)개 올렸습니다 (\(totalBytes / 1024)KB)"))
                    } else {
                        let reason = firstErrorDesc.map { " (\($0))" } ?? ""
                        done(.fail("\(okCount)개 성공, \(failCount)개 실패\(reason)"))
                    }
                    return
                }

                let fileURL = urls[index]
                let fileSize = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                let remotePath = WebDAVClient.child(remoteDir, fileURL.lastPathComponent)

                client.upload(localPath: fileURL.path, toRemotePath: remotePath) { res in
                    switch res {
                    case .success:
                        okCount += 1
                        totalBytes += fileSize
                    case .failure(let e):
                        failCount += 1
                        if firstErrorDesc == nil {
                            firstErrorDesc = e.localizedDescription
                        }
                    }
                    uploadNext(at: index + 1)
                }
            }

            uploadNext(at: 0)
        }
    }

    // MARK: AirDrop (이식 대상)

    /// TODO(제미나이): AirDrop_tvOS 의 전송 코드를 여기에 연결한다.
    /// 요구 사항 — 파일 여러 개를 한 번에 보내고, 성공·실패를 숫자로 로그에 남긴다.
    static func sendRecentByAirDrop(_ done: @escaping (Result) -> Void) {
        let trace = DiagLog.newTrace()
        DiagFileSink.shared.recentLogURLs { urls in
            DiagLog.info(.storage, "export airdrop requested",
                         traceId: trace, detail: "files=\(urls.count) implemented=0")
            done(.fail("AirDrop 전송은 AirDrop_tvOS 코드 이식 후 동작합니다"))
        }
    }
}

