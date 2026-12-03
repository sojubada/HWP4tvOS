import Foundation

/// 로그 꺼내기. 꺼낸 뒤에도 원본은 지우지 않는다(지우기는 별도 단추).
///
/// 경로 둘
///  - WebDAV PUT: 여기서 구현했다. NAS 주소·계정은 설정에 보관한다.
///  - AirDrop: 프로젝트의 AirDrop_tvOS 에서 이미 동작이 확인된 기능이므로 **그 코드를 이식**한다.
///    TODO(제미나이): sojubada/AirDrop_tvOS 의 전송 진입점을 AirDropSender 로 감싸 연결.
enum DiagExport {

    enum Result { case ok(String), fail(String) }

    // MARK: WebDAV

    struct WebDAVTarget {
        var baseURL: URL      // 예 https://nas.local/dav/logs/
        var user: String
        var password: String  // 로그에 절대 남기지 않는다
    }

    static var webdav: WebDAVTarget? {
        let d = UserDefaults.standard
        guard let s = d.string(forKey: "diag.webdav.url"), let u = URL(string: s) else { return nil }
        return WebDAVTarget(baseURL: u,
                            user: d.string(forKey: "diag.webdav.user") ?? "",
                            password: d.string(forKey: "diag.webdav.pass") ?? "")
    }

    static func uploadRecentToWebDAV(_ done: @escaping (Result) -> Void) {
        let trace = DiagLog.newTrace()
        guard let t = webdav else {
            DiagLog.warn(.storage, "export webdav skipped", traceId: trace, detail: "target=nil")
            done(.fail("WebDAV 주소가 설정되지 않았습니다")); return
        }
        DiagFileSink.shared.recentLogURLs { urls in
            guard !urls.isEmpty else { done(.fail("보낼 로그가 없습니다")); return }
            var okCount = 0, failCount = 0, totalBytes = 0
            let group = DispatchGroup()
            for u in urls {
                group.enter()
                let data = (try? Data(contentsOf: u)) ?? Data()
                totalBytes += data.count
                var req = URLRequest(url: t.baseURL.appendingPathComponent(u.lastPathComponent))
                req.httpMethod = "PUT"
                req.httpBody = data
                let cred = "\(t.user):\(t.password)".data(using: .utf8)?.base64EncodedString() ?? ""
                req.setValue("Basic \(cred)", forHTTPHeaderField: "Authorization")
                req.setValue("text/plain; charset=utf-8", forHTTPHeaderField: "Content-Type")
                URLSession.shared.dataTask(with: req) { _, resp, err in
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
                    if err == nil, (200...299).contains(code) { okCount += 1 } else { failCount += 1 }
                    group.leave()
                }.resume()
            }
            group.notify(queue: .main) {
                DiagLog.info(.storage, "export webdav",
                             traceId: trace,
                             detail: "files=\(urls.count) ok=\(okCount) fail=\(failCount) bytes=\(totalBytes) host=\(t.baseURL.host ?? "-")")
                done(failCount == 0 ? .ok("\(okCount)개 올렸습니다 (\(totalBytes / 1024)KB)")
                                    : .fail("\(okCount)개 성공, \(failCount)개 실패"))
            }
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
