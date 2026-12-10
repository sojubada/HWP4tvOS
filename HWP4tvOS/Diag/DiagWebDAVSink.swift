import Foundation
import UIKit

/// 오늘 로그 파일을 60초 주기 및 백그라운드 진입 시 WebDAV 로 스트리밍 업로드한다.
/// 이 파일 안에서는 DiagLog 를 절대 호출하지 않는다(되먹임 방지).
final class DiagWebDAVSink {
    static let shared = DiagWebDAVSink()

    struct Status {
        var configured: Bool = false
        var host: String = "-"
        var uploads: Int = 0
        var failures: Int = 0
        var lastResult: String = "-"
        var lastAt: Date? = nil
    }

    private let q = DispatchQueue(label: "diag.webdav.sink", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var bgObserver: NSObjectProtocol?
    private var started = false
    private var inFlight = false
    private var directoriesEnsured = false
    private var lastUploadedBytes: [String: Int] = [:]
    /// URLSession 이 delegate(=클라이언트)를 붙잡아 클라이언트가 풀리지 않는다. 60초마다 새로 만들면 세션이 쌓인다 → 설정이 같으면 재사용.
    private var cachedClient: WebDAVClient?
    private var cachedClientKey = ""

    private func client(for server: WebDAVServer) -> WebDAVClient {
        let key = [server.urlString, server.username, server.password, server.allowInsecureTLS ? "1" : "0"].joined(separator: "\u{1}")
        if let c = cachedClient, cachedClientKey == key { return c }
        let c = WebDAVClient(server: server)
        cachedClient = c
        cachedClientKey = key
        return c
    }

    private var uploads = 0
    private var failures = 0
    private var lastResult = "-"
    private var lastAt: Date?

    private init() {}

    deinit {
        if let obs = bgObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        timer?.cancel()
    }

    static func sanitizedDeviceName() -> String {
        let raw = UIDevice.current.name
        let filtered = raw.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar == "-"
        }
        let cleaned = String(filtered)
        return cleaned.isEmpty ? "appletv" : cleaned
    }

    func start() {
        q.async {
            if !self.started {
                self.started = true
                self.installBackgroundObserver()
                self.installTimer()
            }
            self.directoriesEnsured = false
            self.lastUploadedBytes.removeAll()
        }
        triggerUpload(forceEvenIfUnchanged: false, completion: nil)
    }

    func reconfigure() {
        q.async {
            self.directoriesEnsured = false
            self.lastUploadedBytes.removeAll()
        }
        triggerUpload(forceEvenIfUnchanged: true, completion: nil)
    }

    func flushNow(_ done: @escaping (Bool, String) -> Void) {
        triggerUpload(forceEvenIfUnchanged: true) { ok, msg in
            DispatchQueue.main.async {
                done(ok, msg)
            }
        }
    }

    func status(_ done: @escaping (Status) -> Void) {
        q.async {
            let server = DiagConfig.shared.webdav
            let valid = server?.isValid == true
            let host = server.flatMap { URL(string: $0.urlString)?.host } ?? "-"
            let s = Status(
                configured: valid,
                host: valid ? host : "-",
                uploads: self.uploads,
                failures: self.failures,
                lastResult: self.lastResult,
                lastAt: self.lastAt
            )
            DispatchQueue.main.async {
                done(s)
            }
        }
    }

    // MARK: 내부 스케줄·업로드

    private func installTimer() {
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now() + 60, repeating: 60)
        t.setEventHandler { [weak self] in
            self?.triggerUpload(forceEvenIfUnchanged: false, completion: nil)
        }
        t.resume()
        timer = t
    }

    private func installBackgroundObserver() {
        bgObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.triggerUpload(forceEvenIfUnchanged: true, completion: nil)
        }
    }

    private func triggerUpload(
        forceEvenIfUnchanged: Bool,
        completion: ((Bool, String) -> Void)?
    ) {
        q.async {
            guard let server = DiagConfig.shared.webdav, server.isValid else {
                completion?(false, "미설정")
                return
            }

            if self.inFlight {
                completion?(false, "업로드 진행 중")
                return
            }

            self.inFlight = true
            let client = self.client(for: server)
            let appDir = WebDAVClient.child(server.rootPath, "HWP4tvOS")
            let devDir = WebDAVClient.child(appDir, Self.sanitizedDeviceName())

            let startUpload = {
                DiagFileSink.shared.recentLogURLs { urls in
                    self.q.async {
                        guard let latestURL = urls.first else {   // recentLogURLs = [오늘, 어제]
                            self.inFlight = false
                            completion?(false, "로그 파일 없음")
                            return
                        }

                        let attrs = try? FileManager.default.attributesOfItem(atPath: latestURL.path)
                        let fileSize = (attrs?[.size] as? NSNumber)?.intValue ?? 0

                        if !forceEvenIfUnchanged,
                           let prevSize = self.lastUploadedBytes[latestURL.path],
                           prevSize == fileSize {
                            self.inFlight = false
                            completion?(true, "변경 없음")
                            return
                        }

                        let remotePath = WebDAVClient.child(devDir, latestURL.lastPathComponent)
                        client.upload(localPath: latestURL.path, toRemotePath: remotePath) { res in
                            self.q.async {
                                self.inFlight = false
                                self.lastAt = Date()
                                switch res {
                                case .success:
                                    self.uploads += 1
                                    self.lastUploadedBytes[latestURL.path] = fileSize
                                    let msg = "ok \(fileSize / 1024)KB"
                                    self.lastResult = msg
                                    completion?(true, msg)
                                case .failure(let err):
                                    self.failures += 1
                                    let msg = Self.formatFailure(err)
                                    self.lastResult = msg
                                    completion?(false, msg)
                                }
                            }
                        }
                    }
                }
            }

            if self.directoriesEnsured {
                startUpload()
            } else {
                client.createDirectory(at: appDir) { res1 in
                    guard Self.isDirReady(res1) else {
                        self.q.async {
                            self.inFlight = false
                            self.failures += 1
                            self.lastAt = Date()
                            let msg = Self.formatFailure(res1)
                            self.lastResult = msg
                            completion?(false, msg)
                        }
                        return
                    }
                    client.createDirectory(at: devDir) { res2 in
                        guard Self.isDirReady(res2) else {
                            self.q.async {
                                self.inFlight = false
                                self.failures += 1
                                self.lastAt = Date()
                                let msg = Self.formatFailure(res2)
                                self.lastResult = msg
                                completion?(false, msg)
                            }
                            return
                        }
                        self.q.async {
                            self.directoriesEnsured = true
                        }
                        startUpload()
                    }
                }
            }
        }
    }

    private static func isDirReady(_ result: Result<Void, Error>) -> Bool {
        switch result {
        case .success:
            return true
        case .failure(let err as WebDAVError):
            if case .http(let code) = err, code == 405 {
                return true
            }
            return false
        case .failure:
            return false
        }
    }

    private static func formatFailure(_ result: Result<Void, Error>) -> String {
        guard case .failure(let err) = result else { return "ok" }
        return formatFailure(err)
    }

    private static func formatFailure(_ error: Error) -> String {
        if let webErr = error as? WebDAVError {
            switch webErr {
            case .http(let code) where code == 401:
                return "401 인증 실패"
            case .http(let code):
                return "\(code) \(webErr.localizedDescription)"
            case .transport(let detail):
                return "transport \(detail)"
            case .badURL:
                return "badURL"
            case .emptyResponse:
                return "emptyResponse"
            case .parseFailure:
                return "parseFailure"
            }
        }
        return "transport \(error.localizedDescription)"
    }
}

