import UIKit

/// 앱 안에 이미 있는 hwp·hwpx 를 골라 연다 — NAS 에 붙지 않아도 된다.
///
/// 찾는 곳(모두 앱 자신의 컨테이너 안 — `/var/mobile/Media/` 아래는 쓰지도 읽지도 않는다)
///  - `Library/Caches/NasDocs` : NAS 에서 내려받은 문서(시스템이 공간이 모자라면 비울 수 있다)
///  - `tmp`                    : 임시 폴더
/// 한 단계 아래 폴더까지만 본다.
final class LocalDocsViewController: UITableViewController {

    struct Item {
        let url: URL
        let bytes: Int64
        let modified: Date
        let source: String
    }

    private let allowed: Set<String>
    private let onPick: ((URL) -> Void)?
    private var items: [Item] = []
    private let traceId = DiagLog.newTrace()
    private let emptyLabel = UILabel()

    init(allowed: Set<String> = ["hwp", "hwpx", "hml"], onPick: ((URL) -> Void)? = nil) {
        self.allowed = allowed
        self.onPick = onPick
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = onPick == nil ? "기기 안 문서" : "기기 안 파일"
        view.backgroundColor = HomeStyle.shell
        tableView.backgroundColor = .clear
        tableView.rowHeight = FocusListCell.height
        tableView.sectionHeaderTopPadding = 0
        tableView.cellLayoutMarginsFollowReadableWidth = false

        emptyLabel.text = "앱 안에 \(allowed.sorted().joined(separator: "·")) 파일이 없습니다.\nNAS 에서 한 번 연 문서가 여기 남습니다."
        emptyLabel.numberOfLines = 0
        emptyLabel.textAlignment = .center
        emptyLabel.font = .systemFont(ofSize: 32, weight: .regular)
        emptyLabel.textColor = UIColor(white: 0.72, alpha: 1)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        reload()        // 문서를 닫고 돌아올 때도 다시 센다
    }

    private func reload() {
        items = Self.scan(allowed, traceId: traceId)
        tableView.backgroundView = items.isEmpty ? emptyLabel : nil
        tableView.reloadData()
    }

    /// 앱 안의 문서를 새것부터.
    static func scan(_ allowed: Set<String>, traceId: String) -> [Item] {
        let started = Date()
        let fm = FileManager.default
        var roots: [(URL, String)] = []
        if let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first {
            roots.append((caches.appendingPathComponent("Saved", isDirectory: true), "저장한 사본"))
            roots.append((caches.appendingPathComponent("NasDocs", isDirectory: true), "NAS 내려받음"))
            // 4단계 6차 — 자동 저장본(복구용)과 원본 덮어쓰기 때 남긴 .bak 은 Saved·NasDocs 옆에서 보인다.
            roots.append((caches.appendingPathComponent("AutoSave", isDirectory: true), "자동 저장본"))
            for name in ["Export", "Pictures"] { roots.append((caches.appendingPathComponent(name, isDirectory: true), "내보낸 것")) }
        }
        roots.append((URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true), "임시"))
        // Documents 는 읽기도 거부된다(2026-12-11 기기: "don't have permission to view it") — 찾지 않는다.

        var found: [Item] = []
        var seen: Set<String> = []
        var unreadable = 0
        for (root, source) in roots {
            guard fm.fileExists(atPath: root.path) else { continue }
            let level1: [URL]
            do {
                level1 = try fm.contentsOfDirectory(at: root,
                                                    includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
                                                    options: [.skipsHiddenFiles])
            } catch {
                unreadable += 1
                DiagLog.warn(.storage, "local list", traceId: traceId,
                             detail: "root=\(source) err=\(error.localizedDescription)")
                continue
            }
            var candidates: [URL] = []
            for u in level1 {
                if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    let sub = (try? fm.contentsOfDirectory(at: u,
                                                           includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                                                           options: [.skipsHiddenFiles])) ?? []
                    candidates.append(contentsOf: sub)
                } else {
                    candidates.append(u)
                }
            }
            for u in candidates where allowed.contains(u.pathExtension.lowercased()) {
                let path = u.standardizedFileURL.path
                guard seen.insert(path).inserted else { continue }
                let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let bytes = Int64(v?.fileSize ?? 0)
                guard bytes > 0 else { continue }       // 받다 만 빈 파일은 보이지 않는다
                found.append(Item(url: u, bytes: bytes,
                                  modified: v?.contentModificationDate ?? .distantPast, source: source))
            }
        }
        let items = found.sorted { $0.modified > $1.modified }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        DiagLog.info(.storage, "local list", traceId: traceId,
                     detail: "docs=\(items.count) roots=\(roots.count) unreadable=\(unreadable) ms=\(ms)")
        return items
    }

    // MARK: - 표

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { ListHeaderView.height }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        ListHeaderView(title: title ?? "", detail: items.isEmpty ? "" : "새로 고친 차례 · \(items.count)개")
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "LocalDoc")
            ?? FocusListCell(style: .value1, reuseIdentifier: "LocalDoc")
        let item = items[indexPath.row]
        (cell as? FocusListCell)?.set(icon: "ic.fl.template", title: item.url.lastPathComponent,
                                      detail: "\(item.source)    \(Self.date(item.modified))    \(Self.size(item.bytes))")
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = items[indexPath.row]
        guard FileManager.default.fileExists(atPath: item.url.path) else {
            // 캐시는 시스템이 비울 수 있다 — 목록을 다시 센다.
            DiagLog.warn(.storage, "local open", traceId: traceId, detail: "missing file=\(item.url.lastPathComponent)")
            reload()
            return
        }
        DiagLog.info(.storage, "local open", traceId: traceId,
                     detail: "file=\(item.url.lastPathComponent) bytes=\(item.bytes) source=\(item.source)")
        if let onPick {
            presentingViewController?.dismiss(animated: true) { onPick(item.url) }
            return
        }
        present(DocumentViewerViewController(fileURL: item.url), animated: true)
    }

    // MARK: - 표시

    private static func size(_ b: Int64) -> String {
        if b < 1024 { return "\(b)B" }
        if b < 1024 * 1024 { return String(format: "%.0fKB", Double(b) / 1024) }
        return String(format: "%.1fMB", Double(b) / 1024 / 1024)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ko_KR")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    private static func date(_ d: Date) -> String { dateFormatter.string(from: d) }
}

/// 언제 열었는지 — 첫 화면의 '최근 문서'. 컨테이너 경로는 앱을 새로 깔면 바뀌므로 '폴더/이름' 으로 적는다.
enum RecentDocuments {
    private static let key = "recent.opened"

    private static func name(_ url: URL) -> String { url.deletingLastPathComponent().lastPathComponent + "/" + url.lastPathComponent }

    static func note(_ url: URL) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        all[name(url)] = Date().timeIntervalSince1970
        if all.count > 60 { all = Dictionary(uniqueKeysWithValues: all.sorted { $0.value > $1.value }.prefix(40).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(all, forKey: key)
    }

    /// 앱 안에 남아 있는 문서를 연 때·고친 때 가운데 늦은 것부터.
    static func list(_ count: Int) -> [LocalDocsViewController.Item] {
        let opened = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        func when(_ i: LocalDocsViewController.Item) -> Double { max(i.modified.timeIntervalSince1970, opened[name(i.url)] ?? 0) }
        return Array(LocalDocsViewController.scan(["hwp", "hwpx", "hml"], traceId: "-")
            .filter { $0.source != "자동 저장본" }.map { ($0, when($0)) }.sorted { $0.1 > $1.1 }.prefix(count).map(\.0))
    }
}
