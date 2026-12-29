import UIKit

final class NasBrowserViewController: UITableViewController {
    /// 알림창은 작은 창으로 바꿔 띄운다(문서를 가리지 않게).
    override func present(_ vc: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let small = SmallWindow.swap(vc, from: self)
        super.present(small, animated: flag && small === vc, completion: completion)
    }


    private let currentPath: String?
    private let traceId: String = DiagLog.newTrace()

    private var entries: [WebDAVItem] = []
    /// 이 화면이 보여 주는 폴더(끝 "/" 없음). 상위 폴더 이동 때 되돌아갈지 판단한다.
    fileprivate(set) var shownPath: String = ""
    private var hasParentRow = false
    private var isDownloading = false
    private var activeTask: URLSessionDownloadTask?

    private let statusBanner = UILabel()
    private let progressBanner = UILabel()
    private let spinner = UIActivityIndicatorView(style: .large)

    private static let lastFolderKey = "nas.lastFolder"
    /// 보일 확장자와, 문서를 여는 대신 고른 파일을 돌려줄 곳(그림·글 고르기).
    private let allowed: Set<String>
    private let onPick: ((URL) -> Void)?

    init(path: String? = nil, allowed: Set<String> = ["hwp", "hwpx", "hml"], onPick: ((URL) -> Void)? = nil) {
        self.currentPath = path
        self.allowed = allowed
        self.onPick = onPick
        super.init(style: .plain)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    deinit {
        activeTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = HomeStyle.shell      // 표가 곧 화면이다. 비워 두면 검게 보인다

        tableView.rowHeight = FocusListCell.height
        tableView.sectionHeaderTopPadding = 0
        tableView.estimatedRowHeight = FocusListCell.height
        tableView.cellLayoutMarginsFollowReadableWidth = false

        setupOverlays()
        loadDirectory()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isMovingFromParent {
            activeTask?.cancel()
            activeTask = nil
        }
    }

    // MARK: - 화면 구성

    private func setupOverlays() {
        statusBanner.numberOfLines = 0
        statusBanner.textAlignment = .center
        statusBanner.font = .systemFont(ofSize: 34, weight: .semibold)
        statusBanner.textColor = UIColor(white: 0.88, alpha: 1)
        statusBanner.isHidden = true
        statusBanner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusBanner)

        progressBanner.numberOfLines = 1
        progressBanner.textAlignment = .center
        progressBanner.font = .monospacedDigitSystemFont(ofSize: 34, weight: .bold)
        progressBanner.textColor = .white
        progressBanner.backgroundColor = UIColor(red: 0.14, green: 0.14, blue: 0.17, alpha: 0.95)
        progressBanner.layer.cornerRadius = 14
        progressBanner.layer.masksToBounds = true
        progressBanner.isHidden = true
        progressBanner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(progressBanner)

        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)

        NSLayoutConstraint.activate([
            statusBanner.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            statusBanner.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            statusBanner.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 80),
            statusBanner.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -80),

            progressBanner.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            progressBanner.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -36),
            progressBanner.widthAnchor.constraint(greaterThanOrEqualToConstant: 420),
            progressBanner.heightAnchor.constraint(equalToConstant: 72),

            spinner.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
        ])
    }

    private func resolvedTargetPath(for server: WebDAVServer) -> String {
        if let explicit = currentPath, !explicit.isEmpty {
            return explicit
        }
        if let saved = UserDefaults.standard.string(forKey: Self.lastFolderKey),
           !saved.isEmpty,
           saved.hasPrefix(server.rootPath) {
            return saved
        }
        return server.rootPath
    }

    private func normalizedPath(_ p: String) -> String {
        if p.count > 1 && p.hasSuffix("/") {
            return String(p.dropLast())
        }
        return p
    }

    // MARK: - 목록 조회

    private func loadDirectory() {
        guard let server = DiagConfig.shared.webdav, server.isValid else {
            title = "NAS 문서"
            entries = []
            hasParentRow = false
            tableView.reloadData()
            statusBanner.text = "진단 화면 → NAS WebDAV 에서 먼저 주소를 넣어 주십시오"
            statusBanner.isHidden = false
            return
        }

        let targetPath = resolvedTargetPath(for: server)
        let normTarget = normalizedPath(targetPath)
        shownPath = normTarget
        let normRoot = normalizedPath(server.rootPath)
        let lastComp = DiagLog.safePath(normTarget)
        title = lastComp.isEmpty || lastComp == "/" ? "NAS" : lastComp
        hasParentRow = (normTarget != normRoot)

        statusBanner.isHidden = true
        spinner.startAnimating()

        let started = Date()
        let client = WebDAVClient(server: server)
        client.list(path: targetPath) { [weak self] result in
            guard let self else { return }
            self.spinner.stopAnimating()
            let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)

            switch result {
            case .success(let items):
                UserDefaults.standard.set(targetPath, forKey: Self.lastFolderKey)

                var dirs: [WebDAVItem] = []
                var docs: [WebDAVItem] = []
                var hiddenCount = 0

                for item in items {
                    if item.isDirectory {
                        dirs.append(item)
                    } else {
                        let ext = (item.name as NSString).pathExtension.lowercased()
                        if self.allowed.contains(ext) {
                            docs.append(item)
                        } else {
                            hiddenCount += 1
                        }
                    }
                }

                self.entries = dirs + docs
                self.tableView.reloadData()

                if self.entries.isEmpty {
                    self.statusBanner.text = "표시할 파일이 없습니다(\(self.allowed.sorted().joined(separator: " · ")))"
                    self.statusBanner.isHidden = false
                }

                let parts = [
                    "path=\(DiagLog.safePath(targetPath))",
                    "dirs=\(dirs.count)",
                    "docs=\(docs.count)",
                    "hidden=\(hiddenCount)",
                    "ms=\(elapsedMs)",
                ]
                DiagLog.info(.storage, "nas list", traceId: self.traceId, detail: parts.joined(separator: " "))

            case .failure(let error):
                self.entries = []
                self.tableView.reloadData()
                let parts = ["path=\(DiagLog.safePath(targetPath))"]
                DiagLog.error(.storage, "nas list failed", traceId: self.traceId, error: error, detail: parts.joined(separator: " "))
                self.showAlert(title: "목록 조회 실패", message: error.localizedDescription)
            }
        }
    }

    // MARK: - UITableViewDataSource

    override func numberOfSections(in tableView: UITableView) -> Int {
        1
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        (hasParentRow ? 1 : 0) + entries.count
    }

    override func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat { ListHeaderView.height }

    override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        ListHeaderView(title: title ?? "", detail: summary)
    }

    private var summary: String {
        guard !shownPath.isEmpty else { return "" }
        let folders = entries.filter(\.isDirectory).count
        return "\(shownPath)   ·   폴더 \(folders) · 문서 \(entries.count - folders)개"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let reuseID = "NasItemCell"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseID)
            ?? FocusListCell(style: .value1, reuseIdentifier: reuseID)

        guard let cell = cell as? FocusListCell else { return cell }
        if hasParentRow && indexPath.row == 0 {
            cell.set(icon: "ic.pa.levelup", title: "상위 폴더", detail: "", folder: true)
            return cell
        }
        let item = entries[indexPath.row - (hasParentRow ? 1 : 0)]
        if item.isDirectory {
            cell.set(icon: "ic.fl.open", title: item.name, detail: "", folder: true)
        } else {
            cell.set(icon: "ic.fl.template", title: item.name, detail: Self.formatByteSize(item.size))
        }
        return cell
    }

    // MARK: - UITableViewDelegate

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !isDownloading else { return }
        guard let server = DiagConfig.shared.webdav, server.isValid else { return }

        if hasParentRow && indexPath.row == 0 {
            let current = resolvedTargetPath(for: server)
            let parentPath = WebDAVClient.parent(of: current)
            // 바로 앞 화면이 그 상위 폴더면 되돌아간다 — 매번 push 하면 뒤로 가기 스택이 끝없이 쌓인다.
            if let nav = navigationController, nav.viewControllers.count >= 2,
               let prev = nav.viewControllers[nav.viewControllers.count - 2] as? NasBrowserViewController,
               prev.shownPath == normalizedPath(parentPath) {
                nav.popViewController(animated: true)
            } else {
                navigationController?.pushViewController(NasBrowserViewController(path: parentPath, allowed: allowed, onPick: onPick), animated: true)
            }
            return
        }

        let itemIdx = indexPath.row - (hasParentRow ? 1 : 0)
        let item = entries[itemIdx]

        if item.isDirectory {
            navigationController?.pushViewController(NasBrowserViewController(path: item.path, allowed: allowed, onPick: onPick), animated: true)
        } else {
            openDocumentItem(item, server: server)
        }
    }

    // MARK: - 내려받기 및 열기

    private func openDocumentItem(_ item: WebDAVItem, server: WebDAVServer) {
        let fm = FileManager.default
        guard let cachesDir = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            let err = NSError(domain: "com.sojubada.hwp4tvos.nas", code: -1,
                              userInfo: [NSLocalizedDescriptionKey: "Caches 디렉터리를 찾을 수 없습니다"])
            let parts = ["path=\(DiagLog.safePath(item.path))"]
            DiagLog.error(.storage, "nas download failed", traceId: traceId, error: err, detail: parts.joined(separator: " "))
            showAlert(title: "열기 실패", message: err.localizedDescription)
            return
        }

        let docsDir = cachesDir.appendingPathComponent("NasDocs", isDirectory: true)
        if !fm.fileExists(atPath: docsDir.path) {
            do {
                try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
            } catch {
                let parts = ["path=\(DiagLog.safePath(item.path))"]
                DiagLog.error(.storage, "nas download failed", traceId: traceId, error: error, detail: parts.joined(separator: " "))
                showAlert(title: "폴더 생성 실패", message: error.localizedDescription)
                return
            }
        }

        let destURL = docsDir.appendingPathComponent(item.name)

        // 같은 이름·같은 크기가 이미 있으면 재사용
        if fm.fileExists(atPath: destURL.path),
           let attrs = try? fm.attributesOfItem(atPath: destURL.path),
           let localSize = (attrs[.size] as? NSNumber)?.int64Value,
           localSize == item.size,
           localSize > 0 {
            let parts = [
                "file=\(item.name)",
                "bytes=\(localSize)",
                "ms=0",
                "cached=1",
            ]
            DiagLog.info(.storage, "nas download", traceId: traceId, detail: parts.joined(separator: " "))
            presentViewer(fileURL: destURL, item: item, server: server)
            return
        }

        isDownloading = true
        progressBanner.text = "내려받는 중 0%"
        progressBanner.isHidden = false

        let started = Date()
        let client = WebDAVClient(server: server)
        activeTask = client.download(
            item: item,
            to: destURL.path,
            progress: { [weak self] fraction in
                let pct = max(0, min(100, Int((fraction * 100.0).rounded())))
                self?.progressBanner.text = "내려받는 중 \(pct)%"
            },
            completion: { [weak self] result in
                guard let self else { return }
                self.isDownloading = false
                self.activeTask = nil
                self.progressBanner.isHidden = true

                let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)

                switch result {
                case .success(let localPath):
                    let finalURL = URL(fileURLWithPath: localPath)
                    let finalBytes = (try? FileManager.default.attributesOfItem(atPath: localPath)[.size] as? NSNumber)?.int64Value ?? item.size
                    let parts = [
                        "file=\(item.name)",
                        "bytes=\(finalBytes)",
                        "ms=\(elapsedMs)",
                        "cached=0",
                    ]
                    DiagLog.info(.storage, "nas download", traceId: self.traceId, detail: parts.joined(separator: " "))
                    self.presentViewer(fileURL: finalURL, item: item, server: server)

                case .failure(let error):
                    let parts = ["path=\(DiagLog.safePath(item.path))"]
                    DiagLog.error(.storage, "nas download failed", traceId: self.traceId, error: error, detail: parts.joined(separator: " "))
                    self.showAlert(title: "내려받기 실패", message: error.localizedDescription)
                }
            }
        )
    }

    private func presentViewer(fileURL: URL, item: WebDAVItem, server: WebDAVServer) {
        if let onPick {
            presentingViewController?.dismiss(animated: true) { onPick(fileURL) }
            return
        }
        // 저장한 사본을 같은 NAS 폴더에 올릴 수 있게 출처를 넘긴다(4단계 저장).
        let viewer = DocumentViewerViewController(fileURL: fileURL,
                                                  nasOrigin: NasOrigin(server: server, remotePath: item.path))
        present(viewer, animated: true)
    }

    private func showAlert(title: String, message: String) {
        let ac = UIAlertController(title: title, message: message, preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "확인", style: .default))
        present(ac, animated: true)
    }

    private static func formatByteSize(_ bytes: Int64) -> String {
        if bytes < 1024 {
            return "\(bytes)B"
        }
        let kb = Double(bytes) / 1024.0
        if kb < 1024.0 {
            return String(format: "%.0fKB", kb)
        }
        let mb = kb / 1024.0
        return String(format: "%.1fMB", mb)
    }
}

