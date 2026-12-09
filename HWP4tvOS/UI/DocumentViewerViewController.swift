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
        statusLabel.text = line
        readOnlyLabel.text = documentFormat.readOnlyBannerText
    }

    // MARK: - 리모컨·키보드

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var handled = false
        for press in presses {
            if let key = press.key {
                handled = handle(key) || handled
                continue
            }
            switch press.type {
            case .leftArrow:  load(page: page == 1 ? 1 : page - 1); handled = true
            case .rightArrow: load(page: page + 1); handled = true
            case .upArrow:    canvas.scrollBy(dx: 0, dy: -160); handled = true
            case .downArrow:  canvas.scrollBy(dx: 0, dy: 160); handled = true
            case .menu:       dismiss(animated: true); handled = true
            default:          break
            }
        }
        if !handled { super.pressesBegan(presses, with: event) }
    }

    private func handle(_ key: UIKey) -> Bool {
        let command = key.modifierFlags.contains(.command)
        switch key.keyCode {
        case .keyboardPageUp:              load(page: page == 1 ? 1 : page - 1); return true
        case .keyboardPageDown:            load(page: page + 1); return true
        case .keyboardEqualSign where command: canvas.stepZoom(delta: 0.25); return true
        case .keyboardHyphen where command:    canvas.stepZoom(delta: -0.25); return true
        case .keyboard0 where command:     canvas.setFitMode(.fitPage); return true
        case .keyboard9 where command:     canvas.setFitMode(.fitWidth); return true
        case .keyboardD where command:
            canvas.setNightMode(!canvas.isNightMode)
            toggle("VW-06", on: canvas.isNightMode)
            refreshRibbon()
            return true
        case .keyboardW where command:     dismiss(animated: true); return true
        default:                           return false
        }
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
