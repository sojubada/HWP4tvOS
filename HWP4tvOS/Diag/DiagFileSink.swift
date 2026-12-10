import Foundation
import UIKit

/// 수집 경로 B (주 경로) — 앱 컨테이너 안에 하루 한 파일씩 남긴다.
/// 기기의 공용 위치는 쓸 수 없다: Documents 쓰기 거부, Application Support 생성 불가,
/// /var/mobile/Media/ 아래는 권한에 막힌다. 그래서 컨테이너 Library/Caches 아래에 쓴다.
/// Caches 는 시스템이 비울 수 있으므로 "지금 재현한 것을 바로 꺼내 본다"를 전제로 쓴다.
final class DiagFileSink {
    static let shared = DiagFileSink()

    private let q = DispatchQueue(label: "diag.file", qos: .utility)
    private var handle: FileHandle?
    private var openedDay: String = ""
    private var dirURL: URL?
    private var lines = 0
    private var bytes = 0
    private var capDropped = 0
    private var capNotifiedToday = false
    private var repeatsCollapsed = 0
    private var repeatCount = 0
    private var lastKey: (String, String, String)?
    private var lastStamp: String = ""
    private var writeFailCount = 0
    private var lastFailReport = Date.distantPast

    static let retentionDays = 7
    static let sizeCapBytes = 32 * 1024 * 1024
    static let dayCapBytes = 20 * 1024 * 1024

    private init() {}

    // MARK: 시작

    func start() {
        q.async { self.prepareDirectory(); self.rotateIfNeeded(); self.logStartLine(); self.pruneOld() }
    }

    private func prepareDirectory() {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            // 여기서 실패하면 로그가 없는 이유를 알 수 없으므로 반드시 남긴다.
            DiagLog.error(.storage, "diag dir resolve failed", detail: "caches=nil")
            return
        }
        let dir = caches.appendingPathComponent("Diag", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            do {
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            } catch {
                DiagLog.error(.storage, "diag dir create failed", error: error,
                              detail: "dir=\(DiagLog.safePath(dir.path))")
                return
            }
        }
        dirURL = dir
    }

    private func logStartLine() {
        // 어느 빌드의 로그인지 알 수 있어야 한다. 이 줄이 없으면 나머지 로그가 쓸모없다.
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
        let dev = UIDevice.current
        var freeMB = -1
        if let dir = dirURL,
           let vals = try? dir.resourceValues(forKeys: [.volumeAvailableCapacityKey]),
           let cap = vals.volumeAvailableCapacity {
            freeMB = cap / (1024 * 1024)
        }
        let webdavHost = DiagConfig.shared.webdav.flatMap { URL(string: $0.urlString)?.host } ?? "-"
        let startParts = [
            "app=\(v)(\(b))",
            "model=\(dev.model)",
            "tvos=\(dev.systemVersion)",
            "dir=\(DiagLog.safePath(dirURL?.path ?? "-"))",
            "freeMB=\(freeMB)",
            "webdav=\(webdavHost)",
        ]
        DiagLog.info(.lifecycle, "diag start", detail: startParts.joined(separator: " "))
        if let f = DiagConfig.shared.lastFailure {
            DiagLog.info(.lifecycle, "last failure carried over", detail: f)
        }
    }

    // MARK: 쓰기

    func write(category: DiagCategory, level: DiagLevel, line: String) {
        let stamp = DiagLog.stamp()
        q.async {
            self.rotateIfNeeded()
            guard let h = self.handle else { self.noteFailure(nil); return }

            let key = (category.rawValue, level.label, line)
            if let prev = self.lastKey, prev == key {
                self.repeatCount += 1
                self.repeatsCollapsed += 1
                self.lastStamp = stamp
                return
            }

            self.flushRepeatSummaryIfNeeded(handle: h, fallbackStamp: stamp)
            self.lastKey = key
            self.lastStamp = stamp

            let text = "\(stamp) [\(category.rawValue)] \(level.label) \(line)\n"
            guard let data = text.data(using: .utf8) else { return }
            self.appendRawData(data, handle: h, stamp: stamp, countAsLogLine: true)
        }
    }

    private func flushRepeatSummaryIfNeeded(handle: FileHandle, fallbackStamp: String) {
        guard repeatCount > 0, let prev = lastKey else {
            repeatCount = 0
            return
        }
        let summaryStamp = lastStamp.isEmpty ? fallbackStamp : lastStamp
        let summaryText = "\(summaryStamp) [\(prev.0)] \(prev.1) ↑ 같은 줄 ×\(repeatCount)회\n"
        repeatCount = 0
        if let data = summaryText.data(using: .utf8) {
            appendRawData(data, handle: handle, stamp: summaryStamp, countAsLogLine: false)
        }
    }

    private func appendRawData(_ data: Data, handle: FileHandle, stamp: String, countAsLogLine: Bool) {
        if self.bytes >= Self.dayCapBytes {
            self.capDropped += 1
            if !self.capNotifiedToday {
                self.capNotifiedToday = true
                let capLine = "\(stamp) [Storage] warn WARN diag day cap reached | capMB=20\n"
                if let capData = capLine.data(using: .utf8) {
                    try? handle.write(contentsOf: capData)
                }
            }
            return
        }

        do {
            try handle.write(contentsOf: data)
            if countAsLogLine {
                self.lines += 1
            }
            self.bytes += data.count
        } catch {
            self.noteFailure(error)
        }
    }

    /// 쓰기 실패는 한 번만 자세히 남기고 그 뒤로는 세어 둔다(로그 폭주 방지).
    private func noteFailure(_ error: Error?) {
        writeFailCount += 1
        if Date().timeIntervalSince(lastFailReport) > 30 {
            lastFailReport = Date()
            DiagLog.error(.storage, "diag write failed", error: error,
                          detail: "failCount=\(writeFailCount) lines=\(lines) bytes=\(bytes)")
        }
    }

    private func rotateIfNeeded() {
        guard let dir = dirURL else { return }
        let day = Self.dayFormatter.string(from: Date())
        guard day != openedDay || handle == nil else { return }
        if let h = handle {
            flushRepeatSummaryIfNeeded(handle: h, fallbackStamp: DiagLog.stamp())
        }
        try? handle?.close()
        handle = nil
        self.capDropped = 0
        self.capNotifiedToday = false
        self.repeatCount = 0
        self.lastKey = nil
        let url = dir.appendingPathComponent("\(day).log")
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            fm.createFile(atPath: url.path, contents: nil)
        }
        guard let h = try? FileHandle(forWritingTo: url) else {
            noteFailure(nil); return
        }
        let end = (try? h.seekToEnd()) ?? 0
        handle = h
        openedDay = day
        bytes = Int(end)   // 하루 상한(dayCapBytes)을 오늘 파일 크기 기준으로 재려고 — 재시작해도 이어서 센다
    }

    // MARK: 정리

    /// 7일 또는 32MB 상한. 넘으면 오래된 파일부터 지우고 그 사실을 남긴다.
    func pruneOld() {
        guard let dir = dirURL else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: dir,
                includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]) else { return }
        let cutoff = Date().addingTimeInterval(-Double(Self.retentionDays) * 86_400)
        var kept: [(URL, Date, Int)] = []
        var removedByAge = 0
        for u in items where u.pathExtension == "log" {
            let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let m = v?.contentModificationDate ?? Date()
            let s = v?.fileSize ?? 0
            if m < cutoff && u.lastPathComponent != "\(openedDay).log" {
                try? fm.removeItem(at: u); removedByAge += 1
            } else {
                kept.append((u, m, s))
            }
        }
        var total = kept.reduce(0) { $0 + $1.2 }
        var removedBySize = 0
        kept.sort { $0.1 < $1.1 }
        while total > Self.sizeCapBytes, let oldest = kept.first,
              oldest.0.lastPathComponent != "\(openedDay).log" {
            try? fm.removeItem(at: oldest.0)
            total -= oldest.2
            removedBySize += 1
            kept.removeFirst()
        }
        if removedByAge + removedBySize > 0 {
            DiagLog.info(.storage, "diag prune",
                         detail: "byAge=\(removedByAge) bySize=\(removedBySize) keptFiles=\(kept.count) totalMB=\(total / 1024 / 1024)")
        }
    }

    func clearAll() {
        q.async {
            guard let dir = self.dirURL else { return }
            try? self.handle?.close(); self.handle = nil
            let fm = FileManager.default
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            var n = 0
            for u in items where u.pathExtension == "log" { try? fm.removeItem(at: u); n += 1 }
            self.lines = 0; self.bytes = 0
            self.rotateIfNeeded()
            DiagLog.info(.storage, "diag cleared", detail: "removedFiles=\(n)")
        }
    }

    // MARK: 상태(진단 화면 표시용)

    struct Status {
        var files = 0
        var todayBytes = 0
        var lines = 0
        var writeFails = 0
        var capDropped = 0
        var repeatsCollapsed = 0
        var dir = "-"
    }

    func status(_ done: @escaping (Status) -> Void) {
        q.async {
            var s = Status()
            s.lines = self.lines
            s.todayBytes = self.bytes
            s.writeFails = self.writeFailCount
            s.capDropped = self.capDropped
            s.repeatsCollapsed = self.repeatsCollapsed
            s.dir = DiagLog.safePath(self.dirURL?.path ?? "-")
            if let dir = self.dirURL,
               let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                s.files = items.filter { $0.pathExtension == "log" }.count
            }
            DispatchQueue.main.async { done(s) }
        }
    }

    /// 내보내기용 — 오늘·어제 파일 경로
    func recentLogURLs(_ done: @escaping ([URL]) -> Void) {
        q.async {
            guard let dir = self.dirURL else { DispatchQueue.main.async { done([]) }; return }
            let today = Self.dayFormatter.string(from: Date())
            let yday = Self.dayFormatter.string(from: Date().addingTimeInterval(-86_400))
            let urls = [today, yday]
                .map { dir.appendingPathComponent("\($0).log") }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            DispatchQueue.main.async { done(urls) }
        }
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}
