import UIKit

/// 첫 화면. 왼쪽은 앱의 얼굴, 오른쪽은 할 일 — 새 문서, 여는 곳, 최근 문서, 설정.
/// docx4tvOS·xlsx4tvOS·pptx4tvOS 의 첫 화면과 같은 틀이다. 줄이 화면보다 길면 포커스를 따라 스크롤한다.
final class RootViewController: UIViewController {
    /// 알림창은 작은 창으로 바꿔 띄운다(문서를 가리지 않게).
    override func present(_ vc: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let small = SmallWindow.swap(vc, from: self)
        super.present(small, animated: flag && small === vc, completion: completion)
    }

    private let list = UIStackView(), scroll = UIScrollView()
    /// 마지막으로 실행한 줄 — 돌아왔을 때 그 자리에 포커스를 둔다.
    private var lastTitle: String?
    private var makingDocument = false

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "HWP4tvOS"
        view.backgroundColor = HomeStyle.shell

        let motif = HomeMotifView(frame: .zero)
        let rule = UIView(), head = UILabel(), tag = UILabel(), foot = UILabel()
        rule.backgroundColor = HomeStyle.accent
        rule.layer.cornerRadius = 4
        head.text = "한글"
        head.font = .systemFont(ofSize: 112, weight: .black)
        head.textColor = HomeStyle.text
        tag.text = "큰 화면에서 크게 보고\n바로 고쳐 쓰는 한글(hwp·hwpx) 편집기"
        tag.numberOfLines = 0
        tag.font = .systemFont(ofSize: 28, weight: .semibold)
        tag.textColor = HomeStyle.text.withAlphaComponent(0.82)
        foot.text = "HWP4tvOS \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")"
        foot.font = .systemFont(ofSize: 20, weight: .semibold)
        foot.textColor = HomeStyle.text.withAlphaComponent(0.6)
        list.axis = .vertical
        list.spacing = 12
        scroll.clipsToBounds = false

        for (v, parent) in [(motif, view!), (scroll, view!), (rule, motif), (head, motif), (tag, motif), (foot, motif), (list, scroll)] as [(UIView, UIView)] {
            v.translatesAutoresizingMaskIntoConstraints = false
            parent.addSubview(v)
        }
        NSLayoutConstraint.activate([
            motif.leadingAnchor.constraint(equalTo: view.leadingAnchor), motif.topAnchor.constraint(equalTo: view.topAnchor),
            motif.bottomAnchor.constraint(equalTo: view.bottomAnchor), motif.widthAnchor.constraint(equalToConstant: 720),
            rule.leadingAnchor.constraint(equalTo: motif.leadingAnchor, constant: 90), rule.widthAnchor.constraint(equalToConstant: 72),
            rule.heightAnchor.constraint(equalToConstant: 10), rule.bottomAnchor.constraint(equalTo: head.topAnchor, constant: -18),
            head.leadingAnchor.constraint(equalTo: rule.leadingAnchor), head.bottomAnchor.constraint(equalTo: tag.topAnchor, constant: -8),
            tag.leadingAnchor.constraint(equalTo: rule.leadingAnchor), tag.trailingAnchor.constraint(equalTo: motif.trailingAnchor, constant: -60),
            tag.bottomAnchor.constraint(equalTo: foot.topAnchor, constant: -40),
            foot.leadingAnchor.constraint(equalTo: rule.leadingAnchor), foot.bottomAnchor.constraint(equalTo: motif.bottomAnchor, constant: -70),
            scroll.leadingAnchor.constraint(equalTo: motif.trailingAnchor, constant: 70), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -80),
            scroll.topAnchor.constraint(equalTo: view.topAnchor, constant: 60), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -50),
            list.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 10),
            list.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -20),
            list.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), list.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            list.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])
        DiagLog.info(.ui, "screen enter", detail: "screen=root")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
        rebuild()       // 최근 문서·키보드·마우스 상태가 그새 바뀌었을 수 있다
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 다른 화면은 제목 줄을 쓴다.
        if navigationController?.topViewController !== self { navigationController?.setNavigationBarHidden(false, animated: false) }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        let rows = list.arrangedSubviews.compactMap { $0 as? HomeRow }
        return [rows.first { $0.title == lastTitle } ?? rows.first].compactMap { $0 }
    }

    // MARK: 줄

    private func section(_ text: String) {
        let l = UILabel()
        l.text = text
        l.font = .systemFont(ofSize: 24, weight: .bold)
        l.textColor = HomeStyle.dim
        if let last = list.arrangedSubviews.last { list.setCustomSpacing(28, after: last) }
        list.addArrangedSubview(l)
    }

    private func row(_ icon: String, _ title: String, _ detail: String = "", _ action: @escaping () -> Void) {
        list.addArrangedSubview(HomeRow(icon: icon, title: title, detail: detail) { [weak self] in
            self?.lastTitle = title
            action()
        })
    }

    private func rebuild() {
        for v in list.arrangedSubviews { v.removeFromSuperview() }
        row("ic.fl.new", "새 문서", ".hwpx") { [weak self] in self?.newDocument() }
        section("열기")
        row("ic.fl.open", "이 기기", "저장한 사본 · 받아 둔 문서") { [weak self] in self?.push(LocalDocsViewController()) }
        let server = DiagConfig.shared.webdav.flatMap { $0.isValid ? $0 : nil }
        row("ic.fl.cloud", "NAS", server?.kind.label ?? "아직 없음 · 진단에서 주소 넣기") { [weak self] in self?.openNasBrowser() }
        let recent = RecentDocuments.list(6)
        if !recent.isEmpty {
            section("최근 문서")
            for item in recent {
                row("ic.fl.recent", item.url.lastPathComponent, item.source) { [weak self] in
                    self?.present(DocumentViewerViewController(fileURL: item.url), animated: true)
                }
            }
        }
        section("설정")
        row("ic.tl.keyboard", "키보드 맞추기", KeyboardProfileStore.shared.profile?.summary ?? "아직 안 함") { [weak self] in self?.push(KeyboardSetupViewController()) }
        row("ic.ap.mouse", "마우스·리모컨 포인터", "리모컨 \(RemotePointer.shared.enabled ? "켬" : "끔") · 마우스 \(X1MouseController.shared.stateText)") { [weak self] in self?.showMouseSettings() }
        row("ic.ap.help", "단축키와 도움말") { [weak self] in self?.present(ShortcutHelpViewController(), animated: true) }
        row("ic.ap.diag", "진단") { [weak self] in self?.push(DiagScreenViewController()) }
        row("ic.ap.probe", "입력 탐침", "키보드·리모컨 누름 보기") { [weak self] in self?.push(KeyProbeViewController()) }
        row("ic.ed.erase", "캐시 비우기", "저장한 사본은 남김") { [weak self] in self?.confirmClearCaches() }
        setNeedsFocusUpdate()
    }

    // MARK: 새 문서

    /// 문서 화면의 '새 문서'(FL-16)와 같은 엔진 기능으로 만든다. 엔진은 열린 문서가 있어야 하므로 번들의 빈 문서를 잠깐 연다.
    private func newDocument() {
        guard !makingDocument, let seed = Bundle.main.url(forResource: "blank", withExtension: "hwp"),
              let url = DocumentViewerViewController.freshURL("Saved", "새 문서", "hwpx") else { return }
        makingDocument = true
        let args = JSONValue.text(["file": url.path, "format": "hwpx", "text": ""])
        DispatchQueue.global(qos: .userInitiated).async {
            let made = Result {
                let session = try RhwpSession(data: Data(contentsOf: seed))
                defer { session.close() }
                _ = try session.request(.hwp4Query(name: "blank", position: nil, end: nil, args: args), as: String.self)
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.makingDocument = false
                switch made {
                case .success: self.present(DocumentViewerViewController(fileURL: url), animated: true)
                case .failure(let e):
                    DiagLog.error(.storage, "new document", error: e, detail: "from=root")
                    let ac = UIAlertController(title: "새 문서를 만들지 못했습니다", message: e.localizedDescription, preferredStyle: .alert)
                    ac.addAction(UIAlertAction(title: "확인", style: .cancel))
                    self.present(ac, animated: true)
                }
            }
        }
    }

    private func openNasBrowser() {
        let initialPath: String
        if let server = DiagConfig.shared.webdav, server.isValid {
            if let saved = UserDefaults.standard.string(forKey: "nas.lastFolder"),
               !saved.isEmpty,
               saved.hasPrefix(server.rootPath) {
                initialPath = saved
            } else {
                initialPath = server.rootPath
            }
        } else {
            initialPath = "/"
        }
        push(NasBrowserViewController(path: initialPath))
    }

    private func push(_ vc: UIViewController) {
        navigationController?.pushViewController(vc, animated: true)
    }

    /// 캐시 비우기(AP-12) — NAS 에서 내려받은 문서·쪽 그림·임시 파일·내보낸 파일을 지운다.
    /// 저장한 사본(Saved)과 자동 저장본(AutoSave)·진단 로그(Diag)는 남긴다.
    private func confirmClearCaches() {
        let fm = FileManager.default
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first
        let keep: Set<String> = ["Saved", "AutoSave", "Diag"]
        var targets: [URL] = (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
        if let caches, let items = try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil) {
            targets += items.filter { !keep.contains($0.lastPathComponent) }
        }
        func size(_ url: URL) -> Int {
            guard let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) else {
                return (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            }
            var total = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            for case let f as URL in e { total += (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
            return total
        }
        let bytes = targets.reduce(0) { $0 + size($1) }
        let ac = UIAlertController(title: "캐시 비우기",
                                   message: "\(targets.count)개 항목, \(bytes / 1_048_576)MB 를 지웁니다.\n저장한 사본·자동 저장본·진단 로그는 남깁니다.",
                                   preferredStyle: .alert)
        ac.addAction(UIAlertAction(title: "지우기", style: .destructive) { _ in
            var removed = 0, failed = 0
            for url in targets {
                do { try fm.removeItem(at: url); removed += 1 } catch { failed += 1 }
            }
            DiagLog.info(.storage, "cache cleared", detail: "removed=\(removed) failed=\(failed) bytes=\(bytes)")
            self.rebuild()      // 지운 문서가 최근 문서에 남지 않게
        })
        ac.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(ac, animated: true)
    }

    private func showMouseSettings() {
        let m = X1MouseController.shared
        let r = RemotePointer.shared
        let ac = UIAlertController(title: "마우스·리모컨 포인터",
                                   message: "리모컨: \(r.summary)\n터치판을 쓸면 포인터가 나옵니다. 가운데 단추 = 누르기, 길게 = 메뉴, 누른 채 쓸기 = 끌기.\n마우스(중계기): \(m.stateText) · 속도 \(m.speed)\nGCMouse \(GCMouseProbe.shared.summary)",
                                   preferredStyle: .alert)
        func add(_ title: String, _ run: @escaping () -> Void) {
            ac.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in run(); self?.rebuild(); self?.showMouseSettings() })
        }
        add(r.enabled ? "리모컨 포인터 끄기" : "리모컨 포인터 켜기") { r.enabled.toggle() }
        if r.enabled {
            add("리모컨 포인터 빠르게") { r.speed += 0.2 }
            add("리모컨 포인터 느리게") { r.speed -= 0.2 }
        }
        add("마우스 빠르게") { m.speed += 0.1 }
        add("마우스 느리게") { m.speed -= 0.1 }
        ac.addAction(UIAlertAction(title: "닫기", style: .cancel))
        present(ac, animated: true)
    }
}

