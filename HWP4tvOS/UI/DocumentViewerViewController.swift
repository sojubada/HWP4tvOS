import GameController
import UIKit

/// 문서 보기 화면 — 2단계 실용 지점 1.
///
/// 열기·렌더·캐럿·측정이 모두 **엔진 스레드 하나**로만 들어간다.
/// `.sheet` 가 아니라 `.fullScreen` 으로 띄운다 — 리모컨 누름이 밖으로 새기 때문이다(설계 8.1절).
public final class DocumentViewerViewController: GCEventViewController {
    private let fileURL: URL
    private let password: String?

    private var documentFormat: HwpDocumentFormat = .unknown
    private var session: RhwpSession?
    private var pipeline: PageRenderPipeline?
    private var caretController: CaretSelectionController?
    private var benchmark: ForegroundBenchmarkHarness?

    private var totalPages: UInt32 = 1
    private var page: UInt32 = 1
    private var renderScale = 2.0
    private var activeToggleActionIDs: Set<String> = ["PG-19.fitPage", "VW-05"]
    private var isEngineEditing = false

    /// 리모컨 조작 대상. false(문서) = 좌우 쪽 넘김·상하 스크롤, true(리본) = 포커스 엔진이 기능키 사이를 옮긴다.
    /// 둘을 가르지 않으면 리모컨 좌우 한 번에 리본 탭 이동과 쪽 넘김이 **같이** 일어난다(2026-12-10 실기기).
    /// 마우스·키보드의 포커스 요청은 모드와 무관하게 통과한다(FocusDriver.isRequesting).
    private var ribbonMode = false {
        didSet {
            guard ribbonMode != oldValue else { return }
            DiagLog.info(.input, "viewer mode", detail: "mode=\(ribbonMode ? "ribbon" : "document")")
            updateStatus()
        }
    }

    private let statusBar = UIView()
    private let statusLabel = UILabel()
    private let readOnlyLabel = UILabel()
    private let ribbon = RibbonBarView()
    private let canvas = PageCanvasView()
    private let liveLayer = LiveEditLayerView()
    private let decorations = DecorationOverlayView()

    public init(fileURL: URL, password: String? = nil) {
        self.fileURL = fileURL
        self.password = password
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.08, green: 0.08, blue: 0.10, alpha: 1)
        buildLayout()
        wireRibbon()
        NotificationCenter.default.addObserver(
            self, selector: #selector(memoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        open()
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        guard isBeingDismissed else { return }
        session?.close()      // 안에서 엔진 스레드로 보낸다
        session = nil
    }

    @objc private func memoryWarning() {
        pipeline?.handleMemoryPressure()
    }

    // MARK: - 배치

    private func buildLayout() {
        statusBar.backgroundColor = RibbonColors.panelBg
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusBar)

        statusLabel.textColor = RibbonColors.glyphNormal
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 22, weight: .semibold)
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(statusLabel)

        readOnlyLabel.textColor = UIColor(red: 1, green: 0.78, blue: 0.30, alpha: 1)
        readOnlyLabel.font = .systemFont(ofSize: 20, weight: .bold)
        readOnlyLabel.textAlignment = .right
        readOnlyLabel.translatesAutoresizingMaskIntoConstraints = false
        statusBar.addSubview(readOnlyLabel)

        ribbon.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(ribbon)

        canvas.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(canvas)

        // 배경(canvas) → 전경(liveLayer) → 장식(decorations) 순서로 얹는다(설계 3.1절).
        for overlay in [liveLayer, decorations] {
            overlay.translatesAutoresizingMaskIntoConstraints = false
            canvas.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.topAnchor.constraint(equalTo: canvas.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: canvas.bottomAnchor),
                overlay.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: canvas.trailingAnchor)
            ])
        }

        NSLayoutConstraint.activate([
            statusBar.topAnchor.constraint(equalTo: view.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 52),
            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 28),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            readOnlyLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -28),
            readOnlyLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            readOnlyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: statusLabel.trailingAnchor,
                                                   constant: 20),
            ribbon.topAnchor.constraint(equalTo: statusBar.bottomAnchor),
            ribbon.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ribbon.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: ribbon.bottomAnchor),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    // MARK: - 열기

    private func open() {
        canvas.showLoading()
        let traceId = DiagLog.newTrace()

        let data: Data
        do {
            // 큰 문서는 파일로 둔다. 파일 페이지는 footprint 에 잡히지 않는다(설계 11.2절).
            data = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        } catch {
            canvas.showError(error.localizedDescription)
            updateStatus(note: "파일 읽기 실패")
            DiagLog.error(.storage, "문서 읽기 실패", traceId: traceId, error: error,
                          detail: "file=\(DiagLog.safePath(fileURL.path))")
            return
        }

        // 형식은 **확장자가 아니라 머리글**로 판정한다(설계 2.1절).
        documentFormat = HwpFormatDetector.detect(data: data)
        DiagLog.info(.parse, "format", traceId: traceId,
                     detail: "format=\(documentFormat.rawValue) "
                           + "readonly=\(documentFormat.isPermanentlyReadOnly ? 1 : 0) "
                           + "bytes=\(data.count)")

        RhwpEngineThread.shared.perform({ [password] () throws -> (RhwpSession, RhwpInfoResult) in
            let opened = try RhwpSession(data: data, password: password, traceId: traceId)
            let info = try opened.request(.info, as: RhwpInfoResult.self, traceId: traceId)
            return (opened, info)
        }, completion: { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let error):
                self.canvas.showError(error.localizedDescription)
                self.updateStatus(note: "열기 실패")

            case .success(let (opened, info)):
                self.session = opened
                self.totalPages = max(1, info.pageCount)
                self.pipeline = PageRenderPipeline(session: opened)
                self.benchmark = ForegroundBenchmarkHarness(session: opened)

                let caret = CaretSelectionController(session: opened)
                caret.onChange = { [weak self] state in self?.apply(state) }
                self.caretController = caret

                self.refreshRibbon()
                self.updateStatus()
                self.load(page: 1)
            }
        })
    }

    private func load(page requested: UInt32) {
        guard let pipeline else { return }
        page = min(max(1, requested), max(1, totalPages))
        decorations.clearAll()
        liveLayer.clear()
        updateStatus()
        canvas.showLoading()

        pipeline.renderPage(page: page, scale: renderScale) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let rendered):
                self.canvas.show(rendered)
                self.updateStatus()
                // 다음 쪽을 미리 받아 둔다. 엔진 스레드가 하나라 넘김 체감이 여기서 갈린다.
                if self.page < self.totalPages {
                    pipeline.prefetch(page: self.page + 1, scale: self.renderScale)
                }
            case .failure(let error):
                self.canvas.showError(error.localizedDescription)
            }
        }
    }

    private func apply(_ state: CaretState) {
        decorations.updateCaret(viewRect: state.caret.flatMap { canvas.viewRect(forCaret: $0) })
        decorations.updateSelection(
            viewRects: state.selectionRects.compactMap { canvas.viewRect(forSelection: $0) })
        refreshRibbon(hasTextSelection: state.hasTextSelection)
    }

    // MARK: - 리본

    private func wireRibbon() {
        ribbon.onAction = { [weak self] item in
            guard let self else { return }
            switch item.actionID {
            case "FL-14":
                self.dismiss(animated: true)
            case "PG-19.fitPage":
                self.canvas.setFitMode(.fitPage)
                self.activeToggleActionIDs.remove("PG-19.fitWidth")
                self.activeToggleActionIDs.insert("PG-19.fitPage")
            case "PG-19.fitWidth":
                self.canvas.setFitMode(.fitWidth)
                self.activeToggleActionIDs.remove("PG-19.fitPage")
                self.activeToggleActionIDs.insert("PG-19.fitWidth")
            case "VW-04.in":
                self.canvas.stepZoom(delta: 0.25)
            case "VW-04.out":
                self.canvas.stepZoom(delta: -0.25)
            case "VW-05":
                self.canvas.setPageOutline(!self.canvas.showPageOutline)
                self.toggle("VW-05", on: self.canvas.showPageOutline)
            case "VW-06":
                self.canvas.setNightMode(!self.canvas.isNightMode)
                self.toggle("VW-06", on: self.canvas.isNightMode)
            case "FL-10":
                self.showDocumentInfo()
            default:
                DiagLog.info(.ui, "미구현 기능키", detail: "action=\(item.actionID)")
            }
            self.refreshRibbon()
        }
    }

    private func toggle(_ actionID: String, on: Bool) {
        if on { activeToggleActionIDs.insert(actionID) } else { activeToggleActionIDs.remove(actionID) }
    }

    private func refreshRibbon(hasTextSelection: Bool = false) {
        ribbon.refresh(context: RibbonContext(
            isReadOnlyDocument: documentFormat.isPermanentlyReadOnly,
            hasTextSelection: hasTextSelection,
            isEditing: isEngineEditing),
                       activeToggleActionIDs: activeToggleActionIDs)
    }

    private func showDocumentInfo() {
        guard let session else { return }
        RhwpEngineThread.shared.perform({
            try session.request(.info, as: RhwpInfoResult.self)
        }, completion: { [weak self] result in
            guard case .success(let info) = result else { return }
            self?.updateStatus(note: "쪽 \(info.pageCount) · rev \(info.revision)")
        })
    }

    private func updateStatus(note: String? = nil) {
        let footprint = Int(MachTaskMemory.currentFootprintMB().rounded())
        var line = "\(fileURL.lastPathComponent) · 쪽 \(page)/\(totalPages)"
            + " · \(documentFormat.rawValue.uppercased()) · \(footprint)MB"
        if let note { line += " · \(note)" }
        line += ribbonMode ? " · [리본] Menu·Esc=문서로" : " · [문서] ▶︎·Tab=리본"
        statusLabel.text = line
        readOnlyLabel.text = documentFormat.readOnlyBannerText
    }

    // MARK: - 리모컨
    //
    // 키보드는 여기로 오지 않는다 — AppApplication 이 맨 앞에서 KeyRouter 로 보내고,
    // 이 화면의 handleKey(KeyCommandTarget)가 받는다. 여기는 리모컨 누름(press.key == nil)만 온다.

    /// 문서 모드에서는 포커스 엔진이 리본 사이를 움직이지 못하게 막는다(마우스·키보드 요청은 통과).
    public override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        ribbonMode || FocusDriver.shared.isRequesting
    }

    /// 리본 모드의 리모컨 누름만 여기로 온다. 문서 모드의 누름은 AppApplication 이 포커스 엔진보다
    /// 먼저 가로채 remotePressBegan 으로 준다(RemotePressTarget) — 그래야 포커스된 리본 단추가
    /// 선택 누름을 먼저 먹지 않는다.
    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var passToSystem: Set<UIPress> = []
        for press in presses where press.key == nil {
            switch (ribbonMode, press.type) {
            case (_, .playPause):
                setRibbonMode(!ribbonMode)
            case (true, .menu):
                setRibbonMode(false)
            case (false, _):
                remotePressBegan(press.type)             // 가로채기가 빠졌을 때의 안전망
            default:
                passToSystem.insert(press)               // 리본: 방향·선택은 포커스 엔진의 몫
            }
        }
        passedPresses.formUnion(passToSystem.map { ObjectIdentifier($0) })
        if !passToSystem.isEmpty { super.pressesBegan(passToSystem, with: event) }
    }

    /// began 을 시스템에 넘긴 누름만 ended·cancelled 도 넘긴다. 모드를 바꾼 누름(문서에서 선택 → 리본)의
    /// ended 만 시스템에 가면 포커스된 리본 단추가 **같은 누름으로** 눌린다 — 그래서 짝을 기억한다.
    private var passedPresses: Set<ObjectIdentifier> = []

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let pass = presses.filter { passedPresses.remove(ObjectIdentifier($0)) != nil }
        if !pass.isEmpty { super.pressesEnded(pass, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let pass = presses.filter { passedPresses.remove(ObjectIdentifier($0)) != nil }
        if !pass.isEmpty { super.pressesCancelled(pass, with: event) }
    }

    private func documentModePress(_ type: UIPress.PressType) {
        switch type {
        case .leftArrow:  goToPage(page == 1 ? 1 : page - 1)
        case .rightArrow: goToPage(page + 1)
        case .upArrow:    canvas.scrollBy(dx: 0, dy: -160)
        case .downArrow:  canvas.scrollBy(dx: 0, dy: 160)
        case .menu:       dismiss(animated: true)
        case .select, .playPause: setRibbonMode(true)   // 문서에서 누르면 리본으로
        default: break
        }
    }

    private func setRibbonMode(_ on: Bool) {
        ribbonMode = on
        if on, FocusDriver.shared.focusedView == nil || !(FocusDriver.shared.focusedView?.isDescendant(of: ribbon) ?? false) {
            FocusDriver.shared.moveFocusSequential(forward: true)
        }
    }

    private func goToPage(_ p: UInt32) {
        let target = min(max(1, p), totalPages)
        guard target != page || canvas.currentPage == nil else { return }
        load(page: target)
    }

    // MARK: - 마우스 (X1 중계기)

    public func mouseDown(atCanvasPoint point: CGPoint) {
        guard let documentPoint = canvas.documentPoint(from: point) else { return }
        caretController?.beginDrag(page: page, documentPoint: documentPoint)
    }

    public func mouseDragged(toCanvasPoint point: CGPoint) {
        guard let documentPoint = canvas.documentPoint(from: point) else { return }
        caretController?.updateDrag(page: page, documentPoint: documentPoint)
    }

    public func mouseUp() {
        caretController?.endDrag()
    }

    // MARK: - 진단 화면에서 부르는 측정

    /// 200회 전경 측정. HWP 3.0 읽기 전용에서는 돌리지 않는다(편집 요청이 거부된다).
    public func runForegroundBenchmark(mode: ForegroundRenderMode = .engineRenderRegion,
                                       completion: @escaping (Result<ForegroundBenchmark, Error>) -> Void) {
        guard !documentFormat.isPermanentlyReadOnly,
              let benchmark, let rendered = canvas.currentPage else {
            completion(.failure(RhwpError.engine(code: "unsupported",
                                                 message: "읽기 전용 문서이거나 쪽이 아직 없습니다",
                                                 op: "benchmark")))
            return
        }
        let documentRect = CGRect(x: 40, y: 120,
                                  width: max(80, rendered.pageSizePt.width - 80), height: 60)
        let selectionRect = RhwpSelectionRect(
            page: page,
            bounds: RhwpBounds(x: documentRect.minX, y: documentRect.minY,
                               width: documentRect.width, height: documentRect.height))
        let viewRect = canvas.viewRect(forSelection: selectionRect)
            ?? CGRect(x: 80, y: 160, width: 800, height: 80)

        benchmark.run(mode: mode, page: page, dirtyDocumentRect: documentRect,
                      viewRect: viewRect, renderScale: renderScale, layer: liveLayer,
                      onProgress: { [weak self] done, total in
            self?.updateStatus(note: "전경 측정 \(done)/\(total)")
        }, completion: { [weak self] result in
            if case .success(let report) = result {
                self?.updateStatus(note: report.verdict)
            }
            completion(result)
        })
    }

    /// 200쪽 footprint 측정. 2단계 통과 기준이다(설계 11.2절).
    public func runFootprintMeasurement(completion: @escaping (Result<FootprintReport, Error>) -> Void) {
        guard let pipeline else { return }
        let pages = Array(1...totalPages)
        pipeline.measureFootprint(pages: pages, scale: renderScale, onPage: { [weak self] page, mb in
            self?.updateStatus(note: "메모리 측정 \(page)/\(pages.count) · \(Int(mb))MB")
        }, completion: completion)
    }
}

// MARK: - 키보드 (AppKeyboard 가 준다)

extension DocumentViewerViewController: KeyCommandTarget {
    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        let command = modifiers.contains(.command)
        if ribbonMode {
            // 리본에서는 방향·Return 을 기본 탐색(FocusDriver)에 맡긴다. 나가는 키만 받는다.
            switch code {
            // Tab 은 문서↔리본 전환 키(문서 모드의 Tab = 리본으로)와 짝이다. 리본 안 이동은 방향키.
            case HIDKey.escape: setRibbonMode(false); return true
            case HIDKey.tab where modifiers.isEmpty: setRibbonMode(false); return true
            default: return false
            }
        }
        // 쪽·스크롤 키는 수식키 없이 눌렀을 때만(⌘Space·⌥← 등 다른 조합을 쪽 넘김으로 먹지 않는다).
        let plain = modifiers.isEmpty
        switch code {
        case HIDKey.left where plain:     goToPage(page == 1 ? 1 : page - 1)
        case HIDKey.right where plain:    goToPage(page + 1)
        case HIDKey.up where plain:       canvas.scrollBy(dx: 0, dy: -160)
        case HIDKey.down where plain:     canvas.scrollBy(dx: 0, dy: 160)
        case HIDKey.pageUp where plain:   goToPage(page == 1 ? 1 : page - 1)
        case HIDKey.pageDown where plain, HIDKey.space where plain: goToPage(page + 1)
        case HIDKey.home where plain:     goToPage(1)
        case HIDKey.end where plain:      goToPage(totalPages)
        case HIDKey.tab where plain:      setRibbonMode(true)
        case HIDKey.escape:               dismiss(animated: true)
        case HIDKey.equal where command:  canvas.stepZoom(delta: 0.25)
        case HIDKey.minus where command:  canvas.stepZoom(delta: -0.25)
        case HIDKey.zero where command:   canvas.setFitMode(.fitPage)
        case HIDKey.nine where command:   canvas.setFitMode(.fitWidth)
        case HIDKey.d where command:
            canvas.setNightMode(!canvas.isNightMode)
            toggle("VW-06", on: canvas.isNightMode)
            refreshRibbon()
        case HIDKey.w where command:      dismiss(animated: true)
        default:                          return false
        }
        return true
    }
}

// MARK: - 마우스 (PointerController 가 준다)

extension DocumentViewerViewController: PointerContentTarget {
    private func canvasPoint(_ windowPoint: CGPoint) -> CGPoint {
        canvas.convert(windowPoint, from: nil)
    }

    func pointerContentContains(_ windowPoint: CGPoint) -> Bool {
        canvas.bounds.contains(canvasPoint(windowPoint))
    }

    func pointerDown(at windowPoint: CGPoint) {
        ribbonMode = false               // 문서를 누르면 문서 모드
        mouseDown(atCanvasPoint: canvasPoint(windowPoint))
    }

    func pointerDrag(to windowPoint: CGPoint) {
        mouseDragged(toCanvasPoint: canvasPoint(windowPoint))
    }

    func pointerUp(at windowPoint: CGPoint) {
        mouseUp()
    }

    func pointerWheel(_ notches: Int, at windowPoint: CGPoint) {
        // 양수 = 사용자에게서 먼 쪽 = 위로 스크롤.
        canvas.scrollBy(dx: 0, dy: CGFloat(-notches) * 120)
    }

    /// 문서 위 오른쪽 클릭 = 기능 메뉴(Rob 2026-12-11, 3단계에서 편집 기능과 같이 넣는다).
    /// 그때까지는 아무것도 하지 않는다 — 기본(뒤로)으로 두면 문서가 닫힌다.
    func pointerSecondary(at windowPoint: CGPoint) -> Bool {
        DiagLog.info(.input, "context menu", detail: "pending=stage3 page=\(page)")
        return true
    }

    /// 리본 위 오른쪽 클릭 = 왼쪽 클릭(Rob 2026-12-11).
    var pointerSecondaryOutsideClicks: Bool { true }
}

// MARK: - 리모컨 (AppApplication 이 포커스 엔진보다 먼저 준다)

extension DocumentViewerViewController: RemotePressTarget {
    var interceptsRemotePresses: Bool { !ribbonMode }

    func remotePressBegan(_ type: UIPress.PressType) {
        documentModePress(type)
    }
}
