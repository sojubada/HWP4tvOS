import GameController
import UIKit

/// 문서 보기 화면 — 2단계 실용 지점 1.
///
/// 열기·렌더·캐럿·측정이 모두 **엔진 스레드 하나**로만 들어간다.
/// `.sheet` 가 아니라 `.fullScreen` 으로 띄운다 — 리모컨 누름이 밖으로 새기 때문이다(설계 8.1절).
public final class DocumentViewerViewController: GCEventViewController {
    /// 알림창은 작은 창으로 바꿔 띄운다(문서를 가리지 않게).
    public override func present(_ vc: UIViewController, animated flag: Bool, completion: (() -> Void)? = nil) {
        let small = SmallWindow.swap(vc, from: self)
        super.present(small, animated: flag && small === vc, completion: completion)
    }

    let fileURL: URL
    let password: String?

    var documentFormat: HwpDocumentFormat = .unknown
    var session: RhwpSession?
    var pipeline: PageRenderPipeline?
    var caretController: CaretSelectionController?
    /// 3단계 편집 코어. 읽기 전용 문서(HWP 3.0)에서는 만들지 않는다.
    var editor: DocumentEditor?
    /// 편집 뒤 다시 그리기 — 한 번에 하나만 돌리고, 도는 동안 들어온 편집은 끝나고 한 번 더 그린다.
    var rerenderInFlight = false
    var rerenderDirty = false
    /// 마지막 편집 결과의 캐럿·선택(쪽이 바뀌어 다시 그릴 때 다시 얹는다).
    var lastCaret: RhwpCaretRect? {
        didSet { if lastCaret != nil { revealCaretPending = true } }
    }
    /// 새 캐럿이 오면 한 번 화면 안으로 스크롤한다(사용자가 휠로 움직인 뒤에는 끌어오지 않는다).
    var revealCaretPending = false
    /// 마지막 사용자 저장 뒤 문서가 바뀌었는가 — Esc·닫기 때 확인.
    var dirtySinceSave = false
    /// 겹글쇠(Ctrl+N,T 등)의 첫 키를 눌러 둔 상태.
    var pendingChord: String?
    /// F3 을 누른 횟수(0 = 블록 아님) · F5 칸 블록 중인가.
    var blockStage = 0
    var cellBlockMode = false
    var lastSelectionRects: [RhwpSelectionRect] = []
    var editNote: String?
    /// 화면에 그려져 있는 쪽. 쪽을 바꾼 뒤 새 그림이 오기 전에는 nil — 그동안 캐럿을 얹지 않는다.
    var shownPage: UInt32?
    var benchmark: ForegroundBenchmarkHarness?

    var totalPages: UInt32 = 1
    var page: UInt32 = 1
    var renderScale = 2.0
    var activeToggleActionIDs: Set<String> = ["VW-05"]
    var isEngineEditing = false

    /// 리모컨 조작 대상. false(문서) = 좌우 쪽 넘김·상하 스크롤, true(리본) = 포커스 엔진이 기능키 사이를 옮긴다.
    /// 둘을 가르지 않으면 리모컨 좌우 한 번에 리본 탭 이동과 쪽 넘김이 **같이** 일어난다(2026-12-10 실기기).
    /// 마우스·키보드의 포커스 요청은 모드와 무관하게 통과한다(FocusDriver.isRequesting).
    var ribbonMode = false {
        didSet {
            guard ribbonMode != oldValue else { return }
            ribbon.setExpanded(ribbonMode)      // 문서 모드 = 탭 줄만, 리본 모드 = 기능키까지(문서 위에 덮음)
            DiagLog.info(.input, "viewer mode", detail: "mode=\(ribbonMode ? "ribbon" : "document")")
            updateStatus()
        }
    }

    let statusBar = UIView()
    let statusLabel = UILabel()
    let readOnlyLabel = UILabel()
    let ribbon = RibbonBarView()
    let canvas = PageCanvasView()
    let liveLayer = LiveEditLayerView()
    let decorations = DecorationOverlayView()
    /// 5~7단계 — 개체 선택·눈금자·메모 음영 등(장식 겹 위).
    let fx = FeatureState()
    let featureOverlay = FeatureOverlayView()
    let sidePanel = SidePanelView()
    var canvasTrailing: NSLayoutConstraint?

    let nasOrigin: NasOrigin?
    var isSaving = false
    /// 칸 캐럿일 때 칸 주소(상태줄, TB-42).
    var cellAddress: String?
    /// 자동 저장(FL-11) — 마지막 자동 저장 뒤 문서가 바뀌었는가. 2분마다 본다.
    var dirtySinceAutosave = false
    var autosaveTimer: Timer?
    var autosaveOffered = false

    public init(fileURL: URL, password: String? = nil, nasOrigin: NasOrigin? = nil) {
        self.fileURL = fileURL
        self.password = password
        self.nasOrigin = nasOrigin
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        Self.live += 1
    }

    public required init?(coder: NSCoder) {
        fatalError("init(coder:) 는 쓰지 않습니다")
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        OpenDocuments.add(self)
        view.backgroundColor = HomeStyle.desk
        buildLayout()
        wireRibbon()
        NotificationCenter.default.addObserver(
            self, selector: #selector(memoryWarning),
            name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        open()
    }

    deinit {
        autosaveTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        Self.live -= 1
        DiagLog.info(.lifecycle, "viewer freed", detail: "live=\(Self.live)")
    }

    /// 살아 있는 문서 화면 수 — 닫은 문서가 메모리에 남는지 로그로 본다.
    private(set) static var live = 0
    /// 닫는 중(다른 문서로 바꾸는 것이 아니라).
    private var closing = false

    public override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard closing else { return }
        // 닫은 화면은 쪽 그림·캐시를 바로 놓는다 — 늦게 끝나는 일이 화면을 붙들고 있어도 메모리는 돌아온다.
        NSObject.cancelPreviousPerformRequests(withTarget: self)
        editor?.onUpdate = nil
        editor = nil
        pipeline?.cache.clearAll()
        pipeline = nil
        canvas.clear()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 다른 문서로 바꾸는 중이면 세션을 그대로 둔다(FL-15).
        guard isBeingDismissed, !fx.isSwitching else { return }
        closing = true
        OpenDocuments.remove(self)
        if let at = fx.lastEdit { FeatureStore.setLastEdit(fileURL, at) }
        // 조합 중인 글자를 굳힌 뒤 닫는다. close() 는 부르는 즉시 세션을 "닫힘"으로 표시하므로
        // 메인에서 바로 부르면 큐에 있는 굳히기가 sessionClosed 로 실패한다(Gemini 높음, 원문 확인) —
        // 닫기 자체를 엔진 큐 맨 뒤에 넣는다.
        autosaveTimer?.invalidate()
        autosaveTimer = nil
        ViewMemory.remember(page: page, for: fileURL)
        editor?.finishComposition()
        if editor?.hasBegunEditing == true {
            DiagLog.info(.edit, "close with edits", detail: "hint=저장하지 않은 편집은 버려짐")
        }
        if let closing = session {
            RhwpEngineThread.shared.perform({ closing.close() }, completion: { _ in })
        }
        session = nil
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        fx.isSwitching = false
        updateStatus()
    }

    @objc private func memoryWarning() {
        pipeline?.handleMemoryPressure()
    }

    // MARK: - 배치

    func buildLayout() {
        statusBar.backgroundColor = RibbonColors.panelBg
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusBar)

        statusLabel.textColor = HomeStyle.dim
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 20, weight: .semibold)
        statusLabel.lineBreakMode = .byTruncatingMiddle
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
        for overlay in [liveLayer, decorations, featureOverlay] {
            overlay.translatesAutoresizingMaskIntoConstraints = false
            canvas.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.topAnchor.constraint(equalTo: canvas.topAnchor),
                overlay.bottomAnchor.constraint(equalTo: canvas.bottomAnchor),
                overlay.leadingAnchor.constraint(equalTo: canvas.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: canvas.trailingAnchor)
            ])
        }

        sidePanel.isHidden = true
        sidePanel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(sidePanel)
        let trailing = canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        canvasTrailing = trailing

        // 2026-12-21 개편(Rob): 1920×1080 화면에서 위쪽 꾸밈이 240pt(22%)를 차지해 쪽이 작았다.
        // 2026-12-27(Rob): docx4tvOS 편집 화면과 같은 크기로 — 위 66pt(펼친 리본은 문서 위에 덮는다), 아래 상태줄 38pt,
        // 문서 자리 1920×976, 쪽 폭 1,536pt.
        NSLayoutConstraint.activate([
            statusBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            statusBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 38),
            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 40),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            readOnlyLabel.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -40),
            readOnlyLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
            readOnlyLabel.leadingAnchor.constraint(greaterThanOrEqualTo: statusLabel.trailingAnchor,
                                                   constant: 20),
            ribbon.topAnchor.constraint(equalTo: view.topAnchor),
            ribbon.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ribbon.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.topAnchor.constraint(equalTo: view.topAnchor, constant: RibbonBarView.collapsedHeight),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            trailing,
            sidePanel.topAnchor.constraint(equalTo: canvas.topAnchor),
            sidePanel.bottomAnchor.constraint(equalTo: canvas.bottomAnchor),
            sidePanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            sidePanel.widthAnchor.constraint(equalToConstant: SidePanelView.width),
            canvas.bottomAnchor.constraint(equalTo: statusBar.topAnchor)
        ])
        view.bringSubviewToFront(ribbon)        // 펼친 리본이 문서 위에 덮이게
        ribbon.setExpanded(false)
        // 스크롤하면 캐럿·선택 장식이 쪽을 따라가게(장식 겹은 스크롤 밖이다).
        canvas.onViewportChange = { [weak self] in self?.drawDecorations() }
    }

    // MARK: - 열기

    func open() {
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
                RecentDocuments.note(self.fileURL)
                self.session = opened
                self.totalPages = max(1, info.pageCount)
                self.pipeline = PageRenderPipeline(session: opened)
                self.benchmark = ForegroundBenchmarkHarness(session: opened)

                let caret = CaretSelectionController(session: opened)
                caret.onChange = { [weak self] state in self?.apply(state) }
                self.caretController = caret

                if !self.documentFormat.isPermanentlyReadOnly {
                    let editor = DocumentEditor(session: opened)
                    editor.onUpdate = { [weak self] update in self?.apply(update) }
                    AskField.board = ({ [weak editor] in editor?.clipboardText }, { [weak editor] in editor?.clipboardText = $0 })
                    editor.onModeChange = { [weak self] in self?.updateStatus() }
                    editor.onObjectsAtRisk = { [weak self] text, proceed in self?.askObjects(text, proceed) }
                    // 적중 판정 결과를 엔진 스레드에서 편집기로 바로 넘긴다(순서 보장).
                    caret.onEngineSelection = { [weak editor] selection in editor?.engineSelect(selection) }
                    self.editor = editor
                }

                self.refreshRibbon()
                self.updateStatus()
                // 보기 상태 기억(VW-13) — 지난번 보던 쪽으로.
                let remembered = ViewMemory.page(for: self.fileURL).map { min(max(1, $0), self.totalPages) } ?? 1
                self.page = remembered
                self.load(page: remembered)
                // 열자마자 캐럿을 둔다 — 마우스 없이 키보드로 바로 편집한다(2026-12-22).
                self.editor?.placeCaret(page: remembered)
                if self.editor != nil { self.startAutosave() }
                self.offerAutosaveRestore()
            }
        })
    }

    func load(page requested: UInt32) {
        guard let pipeline else { return }
        page = min(max(1, requested), max(1, totalPages))
        decorations.clearAll()
        fx.objects = []
        fx.selected = []
        featureOverlay.shapes = []
        liveLayer.clear()
        updateStatus()
        canvas.showLoading()
        shownPage = nil
        let requestedPage = page

        pipeline.renderPage(page: page, scale: renderScale) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let rendered):
                // 그사이 쪽이 바뀌었으면 옛 쪽 그림으로 덮지 않는다(Gemini 보통).
                guard rendered.page == self.page else { return }
                self.canvas.show(rendered)
                self.shownPage = rendered.page
                self.drawDecorations()          // 캐럿이 이 쪽에 있으면 다시 얹는다
                self.scheduleObjectRefresh()
                self.updateStatus()
                // 다음 쪽을 미리 받아 둔다. 엔진 스레드가 하나라 넘김 체감이 여기서 갈린다.
                if self.page < self.totalPages {
                    pipeline.prefetch(page: self.page + 1, scale: self.renderScale)
                }
            case .failure(let error):
                guard requestedPage == self.page else { return }
                self.canvas.showError(error.localizedDescription)
            }
        }
    }

    /// 마우스(클릭·끌기)로 캐럿·선택이 바뀌었다.
    func apply(_ state: CaretState) {
        lastCaret = state.caret
        lastSelectionRects = state.selectionRects
        drawDecorations()
        // 편집기에는 엔진 스레드에서 이미 넘어갔다(onEngineSelection).
        if state.selection != nil { offerKeyboardSetupIfNeeded() }
        editNote = nil
        showCellAddress(of: state.selection?.focus)
        refreshRibbon(hasTextSelection: state.hasTextSelection)
        updateStatus()
    }

    /// 마우스로 칸을 눌렀을 때도 상태줄에 칸 주소를 보인다(키로 움직일 때는 편집기가 함께 준다).
    private func showCellAddress(of position: RhwpTextPosition?) {
        cellAddress = nil
        guard let position, !position.cellPath.isEmpty, let session else { return }
        RhwpEngineThread.shared.perform({ () throws -> RhwpCellInfo in
            try session.request(.hwp4CellInfo(position: position), as: RhwpCellInfo.self)
        }, completion: { [weak self] result in
            guard let self, self.caretController?.currentSelection?.focus == position, self.cellAddress == nil,
                  case .success(let info) = result, let row = info.row, let col = info.col else { return }
            self.cellAddress = DocumentEditor.cellAddress(row: row, col: col)
            self.updateStatus()
        })
    }

    /// 편집기 결과. 캐럿·선택을 얹고, 문서가 바뀌었으면 쪽을 다시 그린다.
    func apply(_ update: DocumentEditor.Update) {
        defer { scheduleOverlayReload() }       // 눈금자·부호 표시는 캐럿과 고친 글을 따라간다
        if let error = update.error {
            // 넘긴 쪽에 캐럿을 못 두었다 — 편집을 끝낸다. 남겨 두면 보이지 않는 앞 쪽에 글이 들어간다.
            if update.op == "placePage" {
                DiagLog.info(.edit, "no caret on page", detail: "page=\(page)")
                endTextEditing()
                editNote = "이 쪽에는 캐럿을 둘 글이 없습니다 — 다른 쪽에서 Enter"
                updateStatus()
                return
            }
            let text = (error as? RhwpError).map { e -> String in
                if case .engine(let code, let message, _) = e {
                    guard code == RhwpErrorCode.unsupported.rawValue else { return message }
                    // 우리가 붙인 한국어 사유는 그대로, 엔진 영문 사유는 뜻만.
                    if message.unicodeScalars.contains(where: { $0.value >= 0xAC00 && $0.value <= 0xD7A3 }) {
                        return message
                    }
                    return message.contains("nested") ? "편집 불가(표 안의 표는 아직 안 됨)"
                                                      : "이 자리는 고칠 수 없습니다(글자처럼 놓인 그림·각주가 든 문단)"
                }
                return e.localizedDescription
            } ?? error.localizedDescription
            editNote = text
            updateStatus()
            return
        }
        if let info = update.info { totalPages = max(1, info.pageCount) }
        if update.outcome?.documentChanged == true { dirtySinceAutosave = true; dirtySinceSave = true }
        if update.outcome?.documentChanged == true {
            if let at = update.cellCaret ?? update.outcome?.selection.focus, !update.quiet { fx.lastEdit = at }
            fx.memosKnown = nil
        }
        // 화면에 캐럿이 없을 때 한 편집(개체·메모) — 다시 그리기만 한다.
        if update.quiet {
            page = min(page, totalPages)
            if let note = update.note { editNote = note }
            rerenderCurrentPage()
            refreshRibbon()
            updateStatus()
            return
        }
        cellAddress = update.cellAddress
        // 표 칸 편집 — 캐럿은 칸 안 자리(update.cellCaret), outcome.selection 은 편집기의 본문 자리라 쓰지 않는다.
        if let cell = update.cellCaret {
            if let editor, update.generation != editor.generation {
                if update.outcome?.documentChanged == true { rerenderCurrentPage() }
                return
            }
            editNote = update.note
            // 칸 안 선택이 있으면 그 사각형을 칠하고 캐럿은 숨긴다(본문 선택과 같은 모양).
            let cellSelection = update.cellSelection
            caretController?.adopt(selection: cellSelection ?? RhwpTextSelection(caretAt: cell),
                                   page: update.caret?.page)
            lastSelectionRects = update.selectionRects      // 칸 안 선택이거나 칸 블록
            lastCaret = lastSelectionRects.isEmpty ? update.caret : nil
            if let target = update.caret?.page, target != page, target >= 1 {
                page = min(target, totalPages)
                shownPage = nil
                drawDecorations()
                rerenderCurrentPage()
            } else if update.outcome?.documentChanged == true {
                rerenderCurrentPage()
            } else {
                drawDecorations()
            }
            refreshRibbon(hasTextSelection: cellSelection != nil)
            updateStatus()
            return
        }
        guard let outcome = update.outcome else {
            if let note = update.note { editNote = note; updateStatus() }
            refreshRibbon()
            return
        }
        // Esc 로 편집을 끝낸 뒤 도착한 앞 세대 결과(조합 굳히기 등)는 캐럿을 되살리지 않는다(Gemini 높음).
        // 문서는 바뀌었을 수 있으니 다시 그리기만 한다.
        if let editor, update.generation != editor.generation {
            if outcome.documentChanged { rerenderCurrentPage() }
            return
        }
        editNote = update.note
        caretController?.adopt(selection: outcome.selection, page: update.caret?.page)
        lastCaret = update.caret
        lastSelectionRects = update.selectionRects
        // 움직이는 끝(focus)의 쪽을 따라간다 — 선택을 앞 쪽으로 늘릴 때도(Gemini 보통).
        let targetPage = update.focusPage ?? update.caret?.page ?? update.selectionRects.last?.page
        if let target = targetPage, target != page, target >= 1 {
            page = min(target, totalPages)        // 글이 다음 쪽으로 넘어갔다 — 따라간다
            shownPage = nil                       // 새 그림이 올 때까지 캐럿을 얹지 않는다
            drawDecorations()
            rerenderCurrentPage()
        } else if outcome.documentChanged {
            rerenderCurrentPage()
        } else {
            drawDecorations()
        }
        refreshRibbon(hasTextSelection: !outcome.selection.isCaret)
        updateStatus()
    }

    /// 지금 쪽의 캐럿·선택만 그린다(다른 쪽 것은 숨긴다).
    func drawDecorations() {
        defer { drawFeatureOverlay() }
        guard shownPage == page else {              // 옛 쪽 그림 위에 새 쪽 좌표로 그리지 않는다
            decorations.updateCaret(viewRect: nil)
            decorations.updateSelection(viewRects: [])
            return
        }
        let caret = lastCaret.flatMap { $0.page == page ? canvas.viewRect(forCaret: $0) : nil }
        if let caret, revealCaretPending {
            revealCaretPending = false
            // 스크롤되면 onViewportChange 로 다시 그려진다. 안 움직였으면 이어서 그린다.
            if canvas.reveal(viewRect: caret) { return }
        }
        decorations.updateCaret(viewRect: caret)
        decorations.updateSelection(
            viewRects: lastSelectionRects.filter { $0.page == page }
                .compactMap { canvas.viewRect(forSelection: $0) })
    }

    /// 편집 뒤 지금 쪽을 다시 그린다. 화면을 비우지 않고(깜박임 없이) 새 그림으로 바꾼다.
    /// 캐시 키에 리비전이 들어 있어 옛 그림은 맞지 않는다.
    func rerenderCurrentPage() {
        guard let pipeline else { return }
        if rerenderInFlight { rerenderDirty = true; return }
        rerenderInFlight = true
        rerenderDirty = false
        let wanted = page
        pipeline.renderPage(page: wanted, scale: renderScale) { [weak self] result in
            guard let self else { return }
            self.rerenderInFlight = false
            switch result {
            case .success(let rendered) where rendered.page == self.page:
                self.canvas.show(rendered)
                self.shownPage = rendered.page
                self.drawDecorations()
                self.scheduleObjectRefresh()
            case .failure(let error):
                // 옛 그림이 남는다 — 사실을 알린다(Gemini 보통).
                DiagLog.error(.render, "rerender failed", error: error, detail: "p=\(wanted)")
                self.editNote = "다시 그리기 실패 — 쪽을 넘겼다 오면 다시 그립니다"
                self.updateStatus()
            default: break
            }
            if self.rerenderDirty || wanted != self.page {
                self.rerenderCurrentPage()
            }
        }
    }

    /// 문서 위에 캐럿이 있어 키보드가 글을 고치는 상태인가.
    var isTextEditing: Bool {
        editor != nil && (caretController?.hasCaret ?? false)
    }

    /// Esc(편집) — ① 조합 중이면 글자를 굳히고 편집 끝(Rob 2026-12-23: 버리지 않는다)
    /// ② 선택이 있으면 선택 풀기 ③ 아니면 편집 끝(보기 모드). 문서는 닫지 않는다.
    func escapeInEditing() {
        guard let editor else { endTextEditing(); return }
        let hasSelection = caretController?.currentSelection.map { $0.anchor != $0.focus } ?? false
        let step = editor.isComposing ? 1 : (hasSelection || blockStage > 0 ? 2 : 3)
        blockStage = 0
        editNote = nil
        DiagLog.info(.input, "escape", detail: "context=edit step=\(step)")
        switch step {
        case 2: editor.collapseSelection()
        default: endTextEditing()          // 조합 중이던 글자는 여기서 굳는다
        }
        updateStatus()
    }

    /// Esc(보기) — ① 배율을 직접 바꿨으면 기본 맞춤으로 ② 아니면 문서 닫기(저장 안 한 편집이 있으면 묻는다).
    func escapeInView() {
        if canvas.fitMode.isCustom {
            DiagLog.info(.input, "escape", detail: "context=view step=1")
            canvas.setFitMode(PageFitMode.saved)
            updateStatus()
            return
        }
        DiagLog.info(.input, "escape", detail: "context=view step=2 dirty=\(dirtySinceSave ? 1 : 0)")
        requestClose()
    }

    /// 닫기 — 저장하지 않은 편집이 있으면 먼저 묻는다(자동 저장본은 남는다).
    func requestClose() {
        editor?.finishComposition()
        guard dirtySinceSave, !documentFormat.isPermanentlyReadOnly else { closeViewer(); return }
        let alert = UIAlertController(title: "저장하지 않은 편집이 있습니다",
                                      message: "닫으면 마지막 자동 저장본만 남습니다(다시 열 때 복구를 묻습니다).",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "사본으로 저장", style: .default) { [weak self] _ in
            self?.saveDocument(mode: .copy)
        })
        alert.addAction(UIAlertAction(title: "저장하지 않고 닫기", style: .destructive) { [weak self] _ in
            self?.closeViewer()
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(alert, animated: true)
    }

    /// 닫고, 함께 연 문서가 있으면 그 문서로 간다.
    func closeViewer() {
        guard let next = OpenDocuments.list.last(where: { $0 !== self }), let presenter = presentingViewController else { dismiss(animated: true); return }
        dismiss(animated: false) { presenter.present(next, animated: false) }
    }

    /// 표·그림 등이 함께 지워질 때 묻는다.
    func askObjects(_ text: String, _ proceed: @escaping () -> Void) {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: "함께 지울까요?",
                                      message: "지우려는 범위에 든 개체도 함께 지워집니다: \(text)\n(지운 뒤 Ctrl+Z 로 되돌릴 수 있습니다)",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        alert.addAction(UIAlertAction(title: "함께 지우기", style: .destructive) { _ in
            DiagLog.info(.input, "objects delete confirmed", detail: "count=1 what=\(text)")
            proceed()
        })
        present(alert, animated: true)
    }

    /// F3 블록·F5 칸 블록 키 상태를 푼다. 엔진이 든 칸 범위는 두어 리본의 '합치기'가 그대로 되게 한다.
    func resetBlockKeys() {
        blockStage = 0
        cellBlockMode = false
    }

    func endTextEditing() {
        resetBlockKeys()
        editor?.endEditing()              // 조합을 굳히고 세대를 올린다
        caretController?.clear()
        lastCaret = nil
        lastSelectionRects = []
        drawDecorations()
        updateStatus()
    }

    // MARK: - 리본

    func wireRibbon() {
        ribbon.onTabTapped = { [weak self] _ in self?.setRibbonMode(true) }   // 접힌 탭 줄을 누르면 펼친다
        ribbon.onAction = { [weak self] item in self?.runAction(item.actionID) }
    }

    /// 기능 번호 하나를 실행한다(리본·작업 창·사용자 단축키).
    func runAction(_ actionID: String) {
            switch actionID {
            case "FL-14":
                self.requestClose()
            case "FL-01", "FL-02":
                // 열기·최근 문서 — 문서를 닫고 연 자리(기기 안 목록·NAS 목록)로 돌아간다(저장 안 한 편집은 묻는다).
                self.requestClose()
            case "AP-01":
                self.present(UINavigationController(rootViewController: DiagScreenViewController()), animated: true)
            case "AP-04": self.present(ShortcutHelpViewController(), animated: true)
            case "PG-19.fitPage":
                // 켜진 것을 다시 누르면 기본 크기(읽기 폭)로 돌아간다.
                self.canvas.setFitMode(self.canvas.fitMode == .fitPage ? .fitReading : .fitPage)
            case "PG-19.fitWidth":
                self.canvas.setFitMode(self.canvas.fitMode == .fitWidth ? .fitReading : .fitWidth)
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
            case "FL-03": self.saveDocument()
            case "FL-04": self.presentSaveMenu()
            case "FL-08": self.presentExportMenu()
            case "FL-29": self.presentPrint()
            case "FL-10", "RV-05": self.presentDocumentInfo()
            case "ED-28": self.presentGoTo()
            case "CH-12": self.presentShadeMenu()
            case "CH-13": self.presentSpacingMenu()
            case "PG-12": self.editor?.insertPageBreak()
            case "ED-12": self.presentFindDialog(replace: false)
            case "ED-13": self.presentFindDialog(replace: true)
            case "CH-02": self.presentFontSizeMenu()
            case "CH-03": self.editor?.toggle(.bold)
            case "CH-04": self.editor?.toggle(.italic)
            case "CH-05": self.editor?.toggle(.underline)
            case "CH-06": self.editor?.toggle(.strikethrough)
            case "CH-11": self.presentColorMenu()
            case "PA-01.left": self.editor?.align("left")
            case "PA-01.center": self.editor?.align("center")
            case "PA-01.right": self.editor?.align("right")
            case "PA-01.justify": self.editor?.align("justify")
            case "CH-01": self.presentFontMenu()
            case "IN-01": self.fillFieldAtCaret()
            case "IN-02": self.presentInsertField()
            case "IN-03": self.presentFieldList()
            case "PA-03": self.presentLineSpacingMenu()
            case "PA-04": self.presentMarginMenu()
            case "PA-05": self.presentIndentMenu()
            case "PA-17": self.editor?.toggleBullet()
            case "PA-18": self.editor?.toggleNumbering()
            case "TB-01": self.presentCreateTableMenu()
            case "TB-05": self.editor?.table("merge")
            case "TB-06": self.editor?.table("split")
            case "TB-07": self.presentTableInsertMenu(rows: true)
            case "TB-08": self.presentTableInsertMenu(rows: false)
            case "TB-09.row": self.editor?.table("deleteRow")
            case "TB-09.col": self.editor?.table("deleteCol")
            case "ED-10": self.editor?.undo()
            case "ED-11": self.editor?.redo()
            case "ED-06": self.copyText(cut: true)
            case "ED-07": self.copyText()
            case "ED-08", "ED-09": self.pasteSmart()
            default:
                if !self.handleFeature(actionID) { DiagLog.info(.ui, "미구현 기능키", detail: "action=\(actionID)") }
            }
            self.refreshRibbon()
    }

    func toggle(_ actionID: String, on: Bool) {
        if on { activeToggleActionIDs.insert(actionID) } else { activeToggleActionIDs.remove(actionID) }
    }

    /// 선택 여부를 주지 않으면 지금 선택을 본다 — 기본값 false 로 두면 다른 갱신이 복사·오려두기를 꺼 버린다(Gemini 높음).
    func refreshRibbon(hasTextSelection: Bool? = nil) {
        toggle("PG-19.fitPage", on: canvas.fitMode == .fitPage)
        toggle("PG-19.fitWidth", on: canvas.fitMode == .fitWidth)
        let selected = hasTextSelection ?? !(caretController?.currentSelection?.isCaret ?? true)
        ribbon.refresh(context: RibbonContext(
            isReadOnlyDocument: documentFormat.isPermanentlyReadOnly,
            hasTextSelection: selected,
            isInTable: caretInCell,
            hasObjectSelection: !fx.selected.isEmpty,
            isEditing: isEngineEditing || isTextEditing || (editor != nil && !fx.selected.isEmpty)),
                       activeToggleActionIDs: activeToggleActionIDs)
    }

    func showDocumentInfo() {
        guard let session else { return }
        RhwpEngineThread.shared.perform({
            try session.request(.info, as: RhwpInfoResult.self)
        }, completion: { [weak self] result in
            guard case .success(let info) = result else { return }
            self?.updateStatus(note: "쪽 \(info.pageCount) · rev \(info.revision)")
        })
    }

    func updateStatus(note: String? = nil) {
        let footprint = Int(MachTaskMemory.currentFootprintMB().rounded())
        let items = FeatureStore.statusItems
        ribbon.setDocument(name: fileURL.lastPathComponent
            + (OpenDocuments.list.count > 1 ? " (문서 \(OpenDocuments.list.count)개)" : ""), dirty: dirtySinceSave)
        var line = items.contains("page") ? "\(page) / \(totalPages)쪽" : "문서"
        if items.contains("format") { line += " · \(documentFormat.rawValue.uppercased())" }
        if items.contains("memory") { line += " · \(footprint)MB" }
        if items.contains("cell"), let cellAddress { line += " · 칸 \(cellAddress)" }
        if let note { line += " · \(note)" }
        if let editNote { line += " · ⚠︎ \(editNote)" }
        if !items.contains("mode") {
            // 조작 안내를 껐다(VW-21).
        } else if !fx.selected.isEmpty {
            line += " · [개체]"
        } else if ribbonMode {
            line += " · [리본] Esc·Tab=문서로"
        } else if isTextEditing, let editor {
            line += " · [편집 \(editor.koreanMode ? "한" : "영")] Esc=" + (editor.isComposing ? "굳히고 끝"
                : (caretController?.currentSelection.map { $0.anchor != $0.focus } == true ? "선택 풀기" : "편집 끝"))
                + " · F10(⇧Tab)=리본 · F1=단축키"
        } else {
            line += " · [보기] Enter=편집 · Tab=리본 · F1=단축키 · Esc=" + (canvas.fitMode.isCustom ? "맞춤 되돌리기" : "닫기")
        }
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
    var passedPresses: Set<ObjectIdentifier> = []

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let pass = presses.filter { passedPresses.remove(ObjectIdentifier($0)) != nil }
        if !pass.isEmpty { super.pressesEnded(pass, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let pass = presses.filter { passedPresses.remove(ObjectIdentifier($0)) != nil }
        if !pass.isEmpty { super.pressesCancelled(pass, with: event) }
    }

    func documentModePress(_ type: UIPress.PressType) {
        if sidePanel.active {
            let keys: [UIPress.PressType: Int] = [.upArrow: HIDKey.up, .downArrow: HIDKey.down, .leftArrow: HIDKey.left, .rightArrow: HIDKey.right, .select: HIDKey.returnKey]
            if let k = keys[type] { sidePanel.key(k) } else if type == .menu { sidePanel.active = false } else { setRibbonMode(true) }
            return
        }
        switch type {
        case .leftArrow:  goToPage(page == 1 ? 1 : page - 1)
        case .rightArrow: goToPage(page + 1)
        case .upArrow:    canvas.scrollBy(dx: 0, dy: -160)
        case .downArrow:  canvas.scrollBy(dx: 0, dy: 160)
        case .menu:       requestClose()
        case .select, .playPause: setRibbonMode(true)   // 문서에서 누르면 리본으로
        default: break
        }
    }

    func setRibbonMode(_ on: Bool) {
        ribbonMode = on
        if on, FocusDriver.shared.focusedView == nil || !(FocusDriver.shared.focusedView?.isDescendant(of: ribbon) ?? false) {
            FocusDriver.shared.moveFocusSequential(forward: true)
        }
    }

    func goToPage(_ p: UInt32) {
        let target = min(max(1, p), totalPages)
        guard target != page || canvas.currentPage == nil else { return }
        resetBlockKeys()
        let editing = isTextEditing
        if editing { lastCaret = nil; lastSelectionRects = [] }
        load(page: target)
        if editing { editor?.placeCaret(page: target) }      // 캐럿도 새 쪽으로(옛 쪽에서 글이 들어가지 않게)
    }

    // MARK: - 마우스 (X1 중계기)

    public func mouseDown(atCanvasPoint point: CGPoint) {
        guard let documentPoint = canvas.documentPoint(from: point) else { return }
        resetBlockKeys()
        editor?.pointerWillPlaceCaret()   // 조합 굳히기가 적중 판정보다 먼저 엔진 큐에 들어가게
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
        if KeyboardProfile.isModifierCode(code), !KeyboardProfileStore.shared.isHangulToggle(code) { return true }
        // F10 — 한/글의 메뉴 열기. 리본을 펴고 접는다.
        if code == HIDKey.f10, modifiers.isEmpty { pendingChord = nil; resetBlockKeys(); setRibbonMode(!ribbonMode); return true }
        if ribbonMode {
            // 리본에서는 방향·Return 을 기본 탐색(FocusDriver)에 맡긴다. 나가는 키만 받는다.
            switch code {
            case HIDKey.escape: setRibbonMode(false); return true
            case HIDKey.tab where modifiers.isEmpty: setRibbonMode(false); return true
            default: return false
            }
        }
        if sidePanel.active {
            switch code {
            case HIDKey.escape: sidePanel.active = false; return true
            case HIDKey.up, HIDKey.down, HIDKey.left, HIDKey.right, HIDKey.tab, HIDKey.returnKey, HIDKey.keypadEnter, HIDKey.space:
                if modifiers.isEmpty { sidePanel.key(code); return true }
            default: break
            }
        }
        if fx.drawKind != nil, code == HIDKey.escape { fx.drawKind = nil; fx.drawPoints = []; say("그리기를 그만뒀습니다"); refreshOverlays(); return true }
        if pendingChord == nil, let id = FeatureStore.userKeys[Self.keySignature(code, modifiers)] { runAction(id); return true }
        if let first = pendingChord { return finishChord(first, code: code, modifiers: modifiers) }
        if handleFeatureKey(code: code, modifiers: modifiers) { return true }
        if !fx.selected.isEmpty, handleObjectKey(code: code, modifiers: modifiers) { return true }
        if handleHancomCommon(code: code, modifiers: modifiers) {
            if pendingChord == nil { resetBlockKeys() }
            return true
        }
        if isTextEditing, handleEditKey(code: code, modifiers: modifiers) { return true }
        let command = KeyboardProfileStore.shared.isShortcut(modifiers)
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
        case HIDKey.returnKey where plain, HIDKey.keypadEnter where plain:
            editor?.placeCaret(page: page)          // 보기 → 편집(지금 쪽 첫 자리)
        case HIDKey.tab where plain:      setRibbonMode(true)
        case HIDKey.escape:               escapeInView()
        case HIDKey.equal where command:  canvas.stepZoom(delta: 0.25)
        case HIDKey.minus where command:  canvas.stepZoom(delta: -0.25)
        case HIDKey.zero where command:   canvas.setFitMode(.fitPage)
        case HIDKey.nine where command:   canvas.setFitMode(.fitWidth)
        case HIDKey.eight where command:  canvas.setFitMode(.fitReading)
        case HIDKey.d where command:
            canvas.setNightMode(!canvas.isNightMode)
            toggle("VW-06", on: canvas.isNightMode)
            refreshRibbon()
        case HIDKey.w where command:      requestClose()
        default:
            // 문서 모드에서 처리하지 않은 키는 삼킨다 — 넘기면 기본 탐색이 포커스된 리본 단추(문서 닫기 등)를
            // 눌러 버린다(Gemini 높음, 원문 확인).
            return true
        }
        return true
    }

    /// 보기·편집 어디서나 같은 한/글 단축키(파일·찾기·쪽 이동·두 번 누르기의 첫 키).
    func handleHancomCommon(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        let command = KeyboardProfileStore.shared.isShortcut(modifiers)
        let alt = modifiers.contains(.alternate) && !command
        let shift = modifiers.contains(.shift)
        let none = modifiers.isEmpty
        let letter = LatinKeyMap.latin(code: code, shift: false) ?? ""
        // 한자 키(키보드 맞추기에서 정한 것, 기본은 한자 키) = F9.
        if KeyboardProfileStore.shared.isHanja(code), modifiers.intersection([.control, .alternate, .command, .shift]).isEmpty { runAction("ED-23"); return true }
        switch code {
        case HIDKey.f1 where none:       present(ShortcutHelpViewController(), animated: true); return true
        case HIDKey.f2 where none:       presentFindDialog(replace: false); return true
        case HIDKey.f2 where command:    presentFindDialog(replace: true); return true
        case HIDKey.f3 where alt:        requestClose(); return true
        case HIDKey.f4 where command:    requestClose(); return true
        case HIDKey.pageUp where alt:    goToPage(page == 1 ? 1 : page - 1); return true
        case HIDKey.pageDown where alt:  goToPage(page + 1); return true
        case HIDKey.pageUp where command, HIDKey.pageDown where command:
            let end = code == HIDKey.pageDown
            if isTextEditing { editor?.jumpToEdge(end: end, extend: shift || blockStage > 0) } else { goToPage(end ? totalPages : 1) }
            return true
        case HIDKey.f6 where none: runAction("ST-01"); return true
        case HIDKey.f7 where none: runAction("PG-01"); return true
        case HIDKey.f9 where none: runAction("ED-23"); return true
        case HIDKey.f8 where none: notYet("맞춤법"); return true
        default: break
        }
        if alt && !shift {
            switch letter {
            case "s": saveDocument(); return true
            case "v": presentSaveMenu(); return true
            case "o", "x": requestClose(); return true
            case "p": presentPrint(); return true
            case "g": presentGoTo(); return true
            case "n": runAction("FL-16"); return true
            default: break
            }
        }
        if command && !modifiers.contains(.alternate) {
            switch (letter, shift) {
            case ("s", false): saveDocument(); return true
            case ("s", true): presentSaveMenu(); return true
            case ("p", false): presentPrint(); return true
            case ("p", true): presentExportMenu(); return true
            case ("f", false): presentFindDialog(replace: false); return true
            case ("h", false): presentFindDialog(replace: true); return true
            case ("l", false): findNext(forward: true); return true
            case ("n", false), ("k", false), ("q", false), ("g", false), ("m", false):
                pendingChord = letter
                editNote = "Ctrl+\(letter.uppercased()), … 다음 키를 누르십시오(Esc=취소)"
                updateStatus()
                return true
            default: break
            }
        }
        return false
    }

    /// 두 번 누르기(겹글쇠) 단축키의 둘째 키 — Ctrl+N,T 등.
    func finishChord(_ first: String, code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        pendingChord = nil
        resetBlockKeys()
        editNote = nil
        let second = LatinKeyMap.latin(code: code, shift: false) ?? ""
        DiagLog.info(.input, "chord", detail: "first=\(first) second=\(second) code=\(code)")
        defer { updateStatus() }
        if code == HIDKey.escape { return true }
        // Ctrl 을 누른 채 둘째 키를 치는 것은 받되(Ctrl+N, Ctrl+T), 겹글쇠에 없는 조합이면 새 단축키로 본다.
        let known: [String: String] = ["n": "tibmneh", "k": "enbh", "q": "falid", "g": "pwql", "m": "krbdgycw"]
        if !modifiers.isEmpty, modifiers != .shift, second.isEmpty || known[first]?.contains(second) != true {
            return handleKey(code: code, modifiers: modifiers)
        }
        // 글을 바꾸는 겹글쇠는 캐럿이 보일 때만(보기 모드에서 숨은 옛 캐럿 자리에 적용되지 않게).
        if !isTextEditing, first == "m" || (first == "k" && second == "n") {
            editNote = "캐럿을 먼저 두십시오(Enter)"
            return true
        }
        switch (first, second) {
        case ("n", "t"): presentCreateTableMenu()
        case ("n", "i"): runAction("OB-01")
        case ("n", "b"): runAction("OB-05")
        case ("n", "m"): runAction("EQ-02")
        case ("n", "n"): insertNote(end: false)
        case ("n", "e"): insertNote(end: true)
        case ("n", "h"): runAction("PG-04.header")
        case ("k", "b"): runAction("IN-04")
        case ("k", "h"): runAction("IN-17")
        case ("k", "e"): fillFieldAtCaret()
        case ("k", "n"): editor?.toggleNumbering()
        case ("q", "f"): presentFindDialog(replace: false)
        case ("q", "a"): presentFindDialog(replace: true)
        case ("q", "l"): findNext(forward: false)
        case ("q", "i"), ("q", "d"): presentDocumentInfo()
        case ("g", "p"): canvas.setFitMode(.fitPage)
        case ("g", "w"): canvas.setFitMode(.fitWidth)
        case ("g", "q"): canvas.setFitMode(.customScale(1))
        case ("g", "l"): canvas.setPageOutline(!canvas.showPageOutline)
        case ("m", _):
            let colors = ["k": "#000000", "r": "#FF0000", "b": "#0000FF", "d": "#800080", "g": "#008000",
                          "y": "#FFFF00", "c": "#00FFFF", "w": "#FFFFFF"]
            if let hex = colors[second] { editor?.setTextColor(hex) } else { notYet("Ctrl+M, \(second.uppercased())") }
        default: notYet("Ctrl+\(first.uppercased()), \(second.uppercased())")
        }
        return true
    }

    func notYet(_ name: String) {
        editNote = "\(name) — 아직 없는 기능입니다(F1=단축키 도움말)"
        updateStatus()
    }
}

// MARK: - 글 고치기 키 (한/글 단축키)

extension DocumentViewerViewController {
    /// 캐럿이 있을 때의 키. 처리했으면 true. 확대(Ctrl+=) 등은 아래 공통 처리로 넘긴다.
    func handleEditKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        guard let editor else { return false }
        let profile = KeyboardProfileStore.shared
        // 단축키 수식키는 키보드 설정에서 기억한 것(윈도우 배열 Ctrl · 맥 배열 ⌘).
        let command = profile.isShortcut(modifiers)
        let control = modifiers.contains(.control)
        let option = modifiers.contains(.alternate)
        let shift = modifiers.contains(.shift)
        let letter = LatinKeyMap.latin(code: code, shift: false) ?? ""
        let inCell = caretInCell

        // 한/영: 설정에서 기억한 한/영 키(+LANG1), ⌃Space, Shift+Space(한/글). 수식키로 오는 한/영은 AppKeyboard 가 LANG1 로 준다.
        // ⌃Space 는 단축키 판정(command)과 상관없이 날 수식키로 본다 — Ctrl 이 단축키인 키보드에서도 되게(Gemini 높음).
        if profile.isHangulToggle(code)
            || (code == HIDKey.space && control && !modifiers.contains(.command))
            || (code == HIDKey.space && modifiers == .shift) {
            editor.toggleKorean()
            return true
        }

        // F5 칸 블록 — 화살표로 늘리고 M 합치기 · S 나누기.
        if code == HIDKey.f5, inCell, modifiers.isEmpty {
            cellBlockMode.toggle()
            blockStage = 0
            editor.setCellBlock(cellBlockMode)
            return true
        }
        if cellBlockMode, !inCell { cellBlockMode = false }      // 표 밖으로 나갔다 — 방향키를 삼키지 않는다
        if cellBlockMode {
            let directions: [Int: DocumentEditor.CellDirection] = [HIDKey.up: .up, HIDKey.down: .down,
                                                                   HIDKey.left: .left, HIDKey.right: .right]
            let plain = modifiers.isEmpty || modifiers == .shift
            if let d = directions[code], plain { editor.moveCell(d, block: true); return true }
            if control, let d = directions[code] {
                let step = 283.0            // 1mm
                resizeCells(dw: d == .left ? -step : (d == .right ? step : 0), dh: d == .up ? -step : (d == .down ? step : 0))
                return true
            }
            // 자동 채우기는 둘 이상 골랐을 때만. 한 칸이면 다른 글자 키처럼 블록만 푼다.
            if modifiers.isEmpty, ["l", "c", "a"].contains(letter), letter != "a" || lastSelectionRects.count > 1 { runAction(["l": "TB-12", "c": "TB-14", "a": "TB-23"][letter]!); return true }
            if command, letter == "c" { copyCells(); return true }
            if command, letter == "v" { pasteCells(); return true }
            cellBlockMode = false
            if modifiers.isEmpty, letter == "m" { editor.table("merge"); return true }
            if modifiers.isEmpty, letter == "s" { editor.table("split"); return true }
            editor.setCellBlock(false)
            // 글자·지우기 키는 블록만 푼다(칸 글이 뜻밖에 바뀌지 않게). 이동 키와 단축키는 그대로 처리한다.
            let typing: Set<Int> = [HIDKey.escape, HIDKey.backspace, HIDKey.deleteForward, HIDKey.returnKey,
                                    HIDKey.keypadEnter, HIDKey.space]
            if plain, typing.contains(code) || !letter.isEmpty { return true }
        }

        // F3 블록 — 한 번: 이동키로 늘리기, 두 번: 낱말, 세 번: 문단, 네 번: 전체.
        if code == HIDKey.f3, modifiers.isEmpty {
            blockStage += 1
            switch blockStage {
            case 1: editNote = "블록 — 이동키로 늘리십시오(F3 한 번 더: 낱말, 문단, 전체 · Esc=풀기)"; updateStatus()
            case 2: editor.jump(.wordStart, extend: false); editor.jump(.wordEnd, extend: true)
            case 3: editor.jump(.paraStart, extend: false); editor.jump(.paraEnd, extend: true)
            default: editor.selectAll(); blockStage = 0
            }
            return true
        }
        let moves: Set<Int> = [HIDKey.left, HIDKey.right, HIDKey.up, HIDKey.down, HIDKey.home, HIDKey.end,
                               HIDKey.pageUp, HIDKey.pageDown]
        let extend = shift || (blockStage > 0 && moves.contains(code))
        if !moves.contains(code), code != HIDKey.escape { blockStage = 0 }

        if option && !command {
            if let digit = Int(letter), (1...9).contains(digit), applyStyleKey(letter) { return true }
            switch code {
            case HIDKey.backspace: if shift { deleteParagraph() } else { editor.delete(.line) }; return true
            case HIDKey.home: editor.jump(.paraStart, extend: extend); return true
            case HIDKey.end:  editor.jump(.paraEnd, extend: extend); return true
            case HIDKey.left where inCell:  editor.moveCell(.left, block: false); return true
            case HIDKey.right where inCell: editor.moveCell(.right, block: false); return true
            case HIDKey.up where inCell:    editor.moveCell(.up, block: false); return true
            case HIDKey.down where inCell:  editor.moveCell(.down, block: false); return true
            case HIDKey.insert where inCell: presentTableRowColumnMenu(delete: false); return true
            case HIDKey.deleteForward where inCell: presentTableRowColumnMenu(delete: true); return true
            default: break
            }
            switch (letter, shift) {
            case ("i", false): presentGlossary(); return true
            case ("l", false): presentCharMenu(); return true
            case ("t", false): presentParagraphMenu(); return true
            case ("y", false): editor.delete(.lineEnd); return true
            case ("c", false): copyOrPasteFormat(); return true
            case ("e", true): editor.stepFontSize(1); return true
            case ("r", true): editor.stepFontSize(-1); return true
            case ("w", true), ("]", true): editor.stepLetterSpacing(1); return true
            case ("n", true), ("[", true): editor.stepLetterSpacing(-1); return true
            case ("b", true): editor.toggle(.bold); return true
            case ("i", true): editor.toggle(.italic); return true
            case ("u", true): editor.toggle(.underline); return true
            case ("p", true): editor.toggle(.superscript); return true
            case ("s", true): editor.toggle(.subscriptText); return true
            case ("f", true), ("g", true): presentFontMenu(); return true
            case ("z", true): editor.stepLineSpacing(10); return true
            case ("a", true): editor.stepLineSpacing(-10); return true
            default: return true                         // 모르는 Alt 조합은 글자로 넣지 않는다
            }
        }
        if command {
            switch code {
            case HIDKey.left:  editor.jump(.wordLeft, extend: extend); return true
            case HIDKey.right: editor.jump(.wordRight, extend: extend); return true
            case HIDKey.up:    editor.jump(.paraUp, extend: extend); return true
            case HIDKey.down:  editor.jump(.paraDown, extend: extend); return true
            case HIDKey.returnKey, HIDKey.keypadEnter:
                if inCell { editor.table("insertRowBelow") } else { editor.insertPageBreak() }
                return true
            case HIDKey.backspace:
                if inCell { editor.table("deleteRow") } else { editor.delete(.wordLeft) }
                return true
            case HIDKey.deleteForward: if shift { editor.toggleBullet() } else { editor.delete(.wordRight) }; return true
            case HIDKey.insert: if shift { editor.toggleNumbering() } else { copyText() }; return true
            case HIDKey.f10: presentSymbols(); return true
            case HIDKey.f5:  editor.stepIndent(-1); return true
            case HIDKey.f6:  editor.stepIndent(1); return true
            case HIDKey.tab where inCell: editor.insertRaw("\t"); return true
            default: break
            }
            switch (letter, shift) {
            case ("m", true), ("j", true): editor.align("justify"); return true
            case ("l", true): editor.align("left"); return true
            case ("c", true): editor.align("center"); return true
            case ("r", true): editor.align("right"); return true
            case ("t", true): editor.align("distribute"); return true
            case ("w", true): editor.stepLineSpacing(10); return true
            case ("q", true): editor.stepLineSpacing(-10); return true
            case ("g", true): editor.stepMargin(1); return true
            case ("e", true): editor.stepMargin(-1); return true
            case ("d", true): editor.stepRightMargin(1); return true
            case ("f", true): editor.stepRightMargin(-1); return true
            case ("i", true): editor.stepIndent(1); return true
            case ("o", true): editor.stepIndent(-1); return true
            case ("z", true): editor.redo(); return true
            case ("z", false): editor.undo(); return true
            case ("y", false): editor.delete(.line); return true
            case ("t", false): editor.delete(.wordRight); return true
            case ("e", false): editor.deleteForward(); return true
            case ("j", false): editor.insertPageBreak(); return true
            case ("a", false): editor.selectAll(); return true
            case ("c", false): copyText(); return true
            case ("x", false): copyText(cut: true); return true
            case ("v", _): pasteSmart(); return true
            case ("b", false): editor.toggle(.bold); return true
            case ("i", false): editor.toggle(.italic); return true
            case ("u", false): editor.toggle(.underline); return true
            case ("]", false): editor.stepFontSize(1); return true
            case ("[", false): editor.stepFontSize(-1); return true
            default: return false                        // 확대·맞춤·야간 등 공통 처리로
            }
        }
        switch code {
        case HIDKey.escape:
            escapeInEditing(); return true
        case HIDKey.tab:
            // 칸 안: 다음·앞 칸. 본문: 탭 글자, Shift+Tab 은 리본으로(F10 이 없는 키보드용).
            if inCell { editor.stepCell(shift ? -1 : 1) } else if fx.paraInfo?["headType"].string == "Outline", caretAtParagraphStart { stepLevel(shift ? -1 : 1) } else if shift { setRibbonMode(true) } else { editor.insertRaw("\t") }
            return true
        case HIDKey.returnKey, HIDKey.keypadEnter:
            if shift { editor.insertRaw("\n") } else {
                correctBeforeCaret { [weak self] in
                    editor.splitParagraph()
                    if FeatureStore.autoIndent, self?.caretInCell == false { editor.stepIndent(0); editor.stepIndent(1) }
                }
            }
            return true
        case HIDKey.backspace:
            editor.backspace(); return true
        case HIDKey.deleteForward:
            if shift { copyText(cut: true) } else { editor.deleteForward() }
            return true
        case HIDKey.insert:
            if shift { pasteSmart() }
            return true
        case HIDKey.left:  editor.move(.left, extend: extend); return true
        case HIDKey.right: editor.move(.right, extend: extend); return true
        case HIDKey.up:    editor.move(.up, extend: extend); return true
        case HIDKey.down:  editor.move(.down, extend: extend); return true
        case HIDKey.home:  editor.move(.home, extend: extend); return true
        case HIDKey.end:   editor.move(.end, extend: extend); return true
        case HIDKey.pageUp where extend:
            if page > 1 { editor.extendToPage(page - 1) } else { editor.jumpToEdge(end: false, extend: true) }
            return true
        case HIDKey.pageDown where extend:
            if page < totalPages { editor.extendToPage(page + 1) } else { editor.jumpToEdge(end: true, extend: true) }
            return true
        default: break
        }
        // 글자 — 키 자리에서 읽는다(시스템 입력 언어가 한국어여도 같게).
        // ⌘·Ctrl·Alt 가 하나라도 눌려 있으면 글자로 넣지 않는다(Ctrl 단축키 키보드에서 ⌘A 가 'a' 로 들어가던 것).
        if !control, !option, !modifiers.contains(.command),
           let text = LatinKeyMap.latin(code: code, shift: shift),
           let ch = text.first {
            if ch == " " { correctBeforeCaret { editor.insert(" ") } } else { editor.typeKey(latin: ch) }
            return true
        }
        return false
    }

    /// Alt+C — 블록이 없으면 모양 복사, 블록이 있으면 복사해 둔 글자 모양을 입힌다(한/글과 같다).
    func copyOrPasteFormat() {
        let hasSelection = !(caretController?.currentSelection?.isCaret ?? true)
        if hasSelection, editor?.copiedFormat != nil {
            pasteFormat()                // 모두 · 글자만 · 문단만 고르기
        } else {
            copyFormat()
        }
    }

    /// Alt+L — 글자 모양 한곳에.
    func presentCharMenu() {
        let sheet = UIAlertController(title: "글자 모양", message: "블록으로 고른 글에 적용합니다", preferredStyle: .actionSheet)
        let items: [(String, () -> Void)] = [
            ("글꼴…", { [weak self] in self?.presentFontMenu() }),
            ("크기…", { [weak self] in self?.presentFontSizeMenu() }),
            ("색…", { [weak self] in self?.presentColorMenu() }),
            ("굵게", { [weak self] in self?.editor?.toggle(.bold) }),
            ("기울임", { [weak self] in self?.editor?.toggle(.italic) }),
            ("밑줄", { [weak self] in self?.editor?.toggle(.underline) }),
            ("취소선", { [weak self] in self?.editor?.toggle(.strikethrough) }),
            ("첨자·음영·자간…", { [weak self] in self?.presentCharMoreMenu() }),
            ("자세히(장평·밑줄 모양·그림자·강조점)…", { [weak self] in self?.presentCharForm() }),
            ("언어별…", { [weak self] in self?.presentLangForm() }),
        ]
        for (name, run) in items { sheet.addAction(UIAlertAction(title: name, style: .default) { _ in run() }) }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    /// Alt+Insert · Alt+Delete — 줄·칸 추가·지우기.
    func presentTableRowColumnMenu(delete: Bool) {
        guard let editor else { return }
        let sheet = UIAlertController(title: delete ? "줄·칸 지우기" : "줄·칸 추가하기", message: nil, preferredStyle: .actionSheet)
        let items = delete ? [("줄 지우기", "deleteRow"), ("칸 지우기", "deleteCol")]
            : [("위에 줄 추가", "insertRowAbove"), ("아래에 줄 추가", "insertRowBelow"),
               ("왼쪽에 칸 추가", "insertColLeft"), ("오른쪽에 칸 추가", "insertColRight")]
        for (name, action) in items { sheet.addAction(UIAlertAction(title: name, style: .default) { _ in editor.table(action) }) }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    /// Ctrl+F10 — 자주 쓰는 기호.
    func presentSymbolMenu() {
        guard let editor else { return }
        let sheet = UIAlertController(title: "문자표", message: nil, preferredStyle: .actionSheet)
        for symbol in ["※", "○", "●", "□", "■", "△", "▲", "▶", "→", "⇒", "·", "「」", "『』", "~", "±", "×", "℃", "㎡", "㎥", "①", "②", "③"] {
            sheet.addAction(UIAlertAction(title: symbol, style: .default) { _ in editor.insert(symbol) })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    // MARK: 4단계 — 저장·찾기·모양

    /// ⌘S · 리본 저장 — 사본 `이름 (편집).hwpx` 로 저장하고, NAS 에서 연 문서면 같은 폴더에 올린다.
    func saveDocument(mode: DocumentSaver.Mode = .copy) {
        guard let session, !documentFormat.isPermanentlyReadOnly else { return }
        guard !isSaving else {
            editNote = "저장하는 중입니다(자동 저장 포함) — 잠시 뒤 다시 저장하십시오"
            updateStatus()
            DiagLog.info(.storage, "save busy", detail: "mode=\(mode.rawValue) busy=1")
            return
        }
        isSaving = true
        editor?.finishComposition()
        editNote = "저장 중…"
        updateStatus()
        DocumentSaver(session: session, sourceURL: fileURL, password: password, nasOrigin: nasOrigin,
                      mode: mode).save { [weak self] result in
            guard let self else { return }
            self.isSaving = false
            switch result {
            case .success(let report):
                var text = "저장됨 \(report.localURL.lastPathComponent) · \(report.bytes / 1024)KB · \(report.ms)ms"
                if report.uploadedPath != nil { text += " · NAS 올림" }
                if report.uploadError != nil { text += " · NAS 올리기 실패" }
                self.editNote = text
                // 사용자가 저장했으니 자동 저장본은 버린다 — 단 NAS 덮어쓰기·올리기가 실패했으면 남긴다
                // (로컬만 저장된 상태이므로 복구 수단을 지우지 않는다).
                self.dirtySinceSave = false
                if report.uploadError == nil {
                    self.discardAutosave()
                } else {
                    self.editNote = text + " — 앱 안에만 저장됨, 자동 저장본은 남겨 둠"
                }
                self.presentSaveReport(report)
            case .failure(let error):
                self.editNote = "저장 실패: \(error.localizedDescription)"
            }
            self.updateStatus()
        }
    }

    /// 찾기(·바꾸기) 창. 글은 시스템 입력 창으로 받는다(한글 입력이 되는 곳).
    func presentFindDialog(replace: Bool) {
        guard let editor else { return }
        editor.finishComposition()
        let alert = UIAlertController(title: replace ? "찾아 바꾸기" : "찾기", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "찾을 글"
            field.text = editor.lastQuery
        }
        if replace { alert.addTextField { $0.placeholder = "바꿀 글" } }
        // 창을 약하게 잡는다 — 단추 처리기가 창을 강하게 잡으면 창이 풀리지 않는다(Gemini 보통).
        let query = { [weak alert] in alert?.textFields?.first?.text ?? "" }
        let replacement = { [weak alert] in alert?.textFields?.dropFirst().first?.text ?? "" }
        alert.addAction(UIAlertAction(title: "다음 찾기", style: .default) { _ in editor.find(query()) })
        alert.addAction(UIAlertAction(title: "이전 찾기", style: .default) { _ in editor.find(query(), forward: false) })
        if replace {
            alert.addAction(UIAlertAction(title: "바꾸기", style: .default) { _ in
                editor.replaceNext(query(), with: replacement())
            })
            alert.addAction(UIAlertAction(title: "모두 바꾸기", style: .destructive) { _ in
                editor.replaceAll(query(), with: replacement())
            })
        }
        for (title, id) in [("패턴·부호로 찾기…", "ED-15"), ("글자 모양으로 찾기…", "ED-16"), ("조판 부호 찾기…", "ED-17")] {
            alert.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in self?.handleFeature(id) })
        }
        // 찾기 옵션(ED-14) — 대소문자 구분. 바꾼 뒤 같은 창을 다시 연다.
        alert.addAction(UIAlertAction(title: editor.matchCase ? "대소문자 구분 끄기" : "대소문자 구분 켜기",
                                      style: .default) { [weak self] _ in
            editor.matchCase.toggle()
            let q = query()
            if !q.isEmpty { editor.setLastQuery(q) }
            self?.presentFindDialog(replace: replace)
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        DiagLog.info(.ui, "find dialog", detail: "replace=\(replace ? 1 : 0) matchCase=\(editor.matchCase ? 1 : 0)")
        present(alert, animated: true)
    }

    /// ⌘G · F3 — 마지막 찾은 글로 다시 찾는다.
    func findNext(forward: Bool) {
        guard let editor else { return }
        guard let query = editor.lastQuery else { presentFindDialog(replace: false); return }
        editor.find(query, forward: forward)
    }

    func presentFontSizeMenu() {
        guard let editor else { return }
        let sheet = UIAlertController(title: "글자 크기", message: "선택한 글에 적용합니다", preferredStyle: .actionSheet)
        for pt in [8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 32, 40, 48] {
            sheet.addAction(UIAlertAction(title: "\(pt)pt", style: .default) { _ in editor.applyChar(["fontSize": pt * 100]) })
        }
        sheet.addAction(UIAlertAction(title: "직접 적기…", style: .default) { [weak self] _ in
            self?.present(UIAlertController.ask("글자 크기", message: "1~400pt", [("크기(pt)", "")]) { t in
                guard let v = Double(t[0].trimmingCharacters(in: .whitespaces)), (1...400).contains(v) else { self?.say("1~400 사이로 적으십시오"); return }
                editor.applyChar(["fontSize": Int((v * 100).rounded())])
            }, animated: true)
        })
        for (title, delta) in [("+1pt  (Ctrl+])", 1), ("−1pt  (Ctrl+[)", -1)] {
            sheet.addAction(UIAlertAction(title: title, style: .default) { _ in editor.stepFontSize(delta) })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    func presentColorMenu() {
        guard let editor else { return }
        let sheet = UIAlertController(title: "글자 색", message: "선택한 글에 적용합니다", preferredStyle: .actionSheet)
        let colors: [(String, String)] = [("검정", "#000000"), ("빨강", "#C00000"), ("파랑", "#0070C0"),
                                          ("초록", "#00B050"), ("주황", "#ED7D31"), ("회색", "#7F7F7F")]
        for (title, hex) in colors {
            sheet.addAction(UIAlertAction(title: title, style: .default) { _ in editor.setTextColor(hex) })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    // MARK: 글꼴

    /// 글꼴 — 문서에 등록된 한글 글꼴 + 앱에 든 글꼴. 고른 글에 입힌다.
    func presentFontMenu() {
        guard let editor else { return }
        editor.loadFonts { [weak self] docFonts in
            guard let self, self.editor === editor else { return }
            var names = docFonts
            for bundled in ["나눔명조", "Pretendard"] where !names.contains(bundled) { names.append(bundled) }
            let sheet = UIAlertController(title: "글꼴", message: "선택한 글에 적용합니다 (문서 글꼴 \(docFonts.count)개)",
                                          preferredStyle: .actionSheet)
            for (index, name) in names.prefix(40).enumerated() {
                sheet.addAction(UIAlertAction(title: name, style: .default) { _ in
                    DiagLog.info(.input, "font menu", detail: "index=\(index)/\(names.count) name=\(name)")
                    editor.setFont(name)
                })
            }
            sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
            self.present(sheet, animated: true)
        }
    }

    // MARK: 누름틀

    /// 리본 '누름틀' — 캐럿이 누름틀 안이면 그 값을 넣고, 아니면 목록을 보인다.
    func fillFieldAtCaret() {
        guard let editor else { return }
        editor.fieldAtCaret { [weak self] field in
            guard let self, self.editor === editor else { return }
            if let field { self.presentFieldValue(field) } else { self.presentFieldList() }
        }
    }

    /// 문서의 누름틀 목록 — 골라서 값을 넣는다(서식 문서 채우기).
    func presentFieldList() {
        guard let editor else { return }
        editor.loadFields { [weak self] fields in
            guard let self, self.editor === editor else { return }
            guard !fields.isEmpty else {
                self.editNote = "이 문서에는 누름틀이 없습니다"
                self.updateStatus()
                return
            }
            let sheet = UIAlertController(title: "누름틀 \(fields.count)개", message: "골라서 값을 넣습니다",
                                          preferredStyle: .actionSheet)
            for field in fields.prefix(60) {
                let label = field.name.isEmpty ? field.guide : field.name
                let shown = field.value.isEmpty ? "(비어 있음)" : field.value
                sheet.addAction(UIAlertAction(title: "\(label) — \(shown)", style: .default) { [weak self] _ in
                    self?.presentFieldValue(field)
                })
            }
            sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
            self.present(sheet, animated: true)
        }
    }

    func presentFieldValue(_ field: RhwpFieldEntry) {
        guard let editor else { return }
        let title = field.name.isEmpty ? "누름틀" : field.name
        let alert = UIAlertController(title: title, message: field.guide.isEmpty ? nil : "안내: \(field.guide)",
                                      preferredStyle: .alert)
        alert.addTextField { $0.text = field.value; $0.placeholder = field.guide }
        alert.addAction(UIAlertAction(title: "넣기", style: .default) { [weak alert] _ in
            let value = alert?.textFields?.first?.text ?? ""
            DiagLog.info(.input, "field value", detail: "fieldId=\(field.fieldId) length=\(value.count)")
            editor.setFieldValue(field.fieldId, value)
        })
        alert.addAction(UIAlertAction(title: "비우기", style: .destructive) { _ in
            editor.setFieldValue(field.fieldId, "")
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(alert, animated: true)
    }

    /// 캐럿 자리에 누름틀을 새로 넣는다(안내문 필수, 이름은 골라서).
    func presentInsertField() {
        guard let editor else { return }
        guard caretController?.hasCaret == true else {
            editNote = "누름틀을 넣을 자리를 먼저 누르십시오"
            updateStatus()
            return
        }
        let alert = UIAlertController(title: "누름틀 넣기", message: "안내문은 빈 누름틀에 보이는 글입니다",
                                      preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "안내문 (예: 이름을 넣으십시오)" }
        alert.addTextField { $0.placeholder = "누름틀 이름 (없어도 됨)" }
        alert.addAction(UIAlertAction(title: "넣기", style: .default) { [weak alert, weak self] _ in
            let guide = alert?.textFields?.first?.text ?? ""
            let name = alert?.textFields?.dropFirst().first?.text ?? ""
            guard !guide.isEmpty else {
                self?.editNote = "안내문을 넣으십시오"
                self?.updateStatus()
                return
            }
            editor.insertField(guide: guide, name: name)
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: 문단 모양

    func paragraphSheet(_ title: String,
                                _ items: [(String, (DocumentEditor) -> Void)]) {
        guard let editor else { return }
        let sheet = UIAlertController(title: title, message: "고른 문단(없으면 캐럿이 있는 문단)에 적용합니다",
                                      preferredStyle: .actionSheet)
        for (index, (name, run)) in items.enumerated() {
            sheet.addAction(UIAlertAction(title: name, style: .default) { _ in
                DiagLog.info(.input, "paragraph menu",
                             detail: "menu=\(title) index=\(index)/\(items.count) action=\(name)")
                run(editor)
            })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    func presentLineSpacingMenu() {
        paragraphSheet("줄 간격", [100, 130, 160, 180, 200, 250, 300].map { v in
            (v == 160 ? "\(v)% (기본)" : "\(v)%", { $0.setLineSpacing(v) })
        })
    }

    func presentMarginMenu() {
        paragraphSheet("왼쪽 여백", [
            ("늘리기 (+10pt)", { $0.stepMargin(1) }),
            ("줄이기 (−10pt)", { $0.stepMargin(-1) }),
        ])
    }

    func presentIndentMenu() {
        paragraphSheet("첫 줄", [
            ("들여쓰기 (+10pt)", { $0.stepIndent(1) }),
            ("내어쓰기 (−10pt)", { $0.stepIndent(-1) }),
            ("없애기", { $0.stepIndent(0) }),
        ])
    }

    /// 오른쪽 클릭 메뉴의 "문단 모양…" — 정렬·줄 간격·여백·첫 줄·글머리표·번호를 한곳에.
    func presentParagraphMenu() {
        paragraphSheet("문단 모양", [
            ("왼쪽 정렬", { $0.align("left") }), ("가운데 정렬", { $0.align("center") }),
            ("오른쪽 정렬", { $0.align("right") }), ("양쪽 정렬", { $0.align("justify") }),
            ("줄 간격…", { [weak self] _ in self?.presentLineSpacingMenu() }),
            ("왼쪽 여백 늘리기", { $0.stepMargin(1) }), ("왼쪽 여백 줄이기", { $0.stepMargin(-1) }),
            ("첫 줄 들여쓰기", { $0.stepIndent(1) }), ("첫 줄 내어쓰기", { $0.stepIndent(-1) }),
            ("첫 줄 모양 없애기", { $0.stepIndent(0) }),
            ("문단 위 간격 +5pt", { $0.stepParaSpacing(before: true, 1) }),
            ("문단 위 간격 −5pt", { $0.stepParaSpacing(before: true, -1) }),
            ("문단 아래 간격 +5pt", { $0.stepParaSpacing(before: false, 1) }),
            ("문단 아래 간격 −5pt", { $0.stepParaSpacing(before: false, -1) }),
            ("글머리표 켜기/끄기", { $0.toggleBullet() }), ("문단 번호 켜기/끄기", { $0.toggleNumbering() }),
            ("자세히(테두리·쪽 나눔·개요)…", { [weak self] _ in self?.presentParaForm() }), ("탭 설정…", { [weak self] _ in self?.presentTabForm() }),
        ])
    }

    // MARK: 표

    /// 캐럿이 표 칸 안에 있는가.
    var caretInCell: Bool {
        !(caretController?.currentSelection?.focus.cellPath.isEmpty ?? true)
    }

    /// 표 만들기 — 자주 쓰는 크기 + 직접 입력. 본문 캐럿 자리에 넣고 첫 칸으로 들어간다.
    func presentCreateTableMenu() {
        guard let editor else { return }
        guard isTextEditing, !caretInCell else {
            editNote = caretInCell ? "표 안에 표는 아직 안 됩니다" : "표를 넣을 자리를 먼저 누르십시오"
            updateStatus()
            return
        }
        let sheet = UIAlertController(title: "표 만들기", message: "줄 × 칸", preferredStyle: .actionSheet)
        for (r, c) in [(2, 2), (3, 3), (4, 4), (5, 3), (3, 5), (10, 4)] {
            sheet.addAction(UIAlertAction(title: "\(r) × \(c)", style: .default) { _ in
                editor.table("create", rows: UInt16(r), cols: UInt16(c))
            })
        }
        sheet.addAction(UIAlertAction(title: "직접 입력…", style: .default) { [weak self] _ in
            self?.presentCustomTableSize()
        })
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    func presentCustomTableSize() {
        guard let editor else { return }
        let alert = UIAlertController(title: "표 크기", message: "줄 1~64, 칸 1~32", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "줄 수"; $0.keyboardType = .numberPad }
        alert.addTextField { $0.placeholder = "칸 수"; $0.keyboardType = .numberPad }
        alert.addAction(UIAlertAction(title: "만들기", style: .default) { [weak alert, weak self] _ in
            let r = UInt16(alert?.textFields?.first?.text ?? "") ?? 0
            let c = UInt16(alert?.textFields?.dropFirst().first?.text ?? "") ?? 0
            guard (1...64).contains(r), (1...32).contains(c) else {
                self?.editNote = "줄 1~64, 칸 1~32 로 넣으십시오"
                self?.updateStatus()
                return
            }
            editor.table("create", rows: r, cols: c)
        })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(alert, animated: true)
    }

    func presentTableInsertMenu(rows: Bool) {
        guard let editor else { return }
        guard caretInCell else {
            editNote = "표 칸을 먼저 누르십시오"
            updateStatus()
            return
        }
        let sheet = UIAlertController(title: rows ? "줄 추가" : "칸 추가", message: nil, preferredStyle: .actionSheet)
        if rows {
            sheet.addAction(UIAlertAction(title: "위에", style: .default) { _ in editor.table("insertRowAbove") })
            sheet.addAction(UIAlertAction(title: "아래에", style: .default) { _ in editor.table("insertRowBelow") })
        } else {
            sheet.addAction(UIAlertAction(title: "왼쪽에", style: .default) { _ in editor.table("insertColLeft") })
            sheet.addAction(UIAlertAction(title: "오른쪽에", style: .default) { _ in editor.table("insertColRight") })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    /// 처음 편집을 시작할 때 키보드 설정이 없으면 한 번 권한다(Rob 2026-12-11).
    func offerKeyboardSetupIfNeeded() {
        let key = "keyboard.setupOffered"
        guard KeyboardProfileStore.shared.profile == nil,
              !UserDefaults.standard.bool(forKey: key),
              presentedViewController == nil else { return }
        UserDefaults.standard.set(true, forKey: key)
        let alert = UIAlertController(title: "키보드를 맞춰 둘까요?",
                                      message: "그대로 쓰셔도 됩니다. 단축키나 한/영·한자 키가 다르게 들리면 바꾸고, 저장하기 전에 눌러 볼 수 있습니다.\n(나중에 첫 화면 '키보드 맞추기'에서도 됩니다)",
                                      preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "지금 맞추기", style: .default) { [weak self] _ in
            let setup = KeyboardSetupViewController()
            setup.modalPresentationStyle = .fullScreen
            setup.onFinish = { [weak self] in self?.updateStatus() }
            self?.present(setup, animated: true)
        })
        alert.addAction(UIAlertAction(title: "나중에", style: .cancel))
        present(alert, animated: true)
    }

    /// 표 칸을 여럿 고른 상태인가(F5 칸 블록, 또는 다른 칸까지 끌어 고름).
    private var hasCellBlock: Bool {
        if cellBlockMode, caretInCell { return true }
        guard let s = caretController?.currentSelection, let a = s.anchor.cellPath.last, let f = s.focus.cellPath.last else { return false }
        return a.cell != f.cell
    }

    /// 문서 위 오른쪽 클릭 메뉴(Rob 2026-12-11: 윈도우 방식, 2026-12-29: 누른 자리 옆의 작은 메뉴).
    /// 자주 쓰는 것만 바로 놓고 나머지는 ▸ 로 묶는다. 한 번 더 누르면 같은 자리에 그 묶음이 뜬다.
    func presentContextMenu() {
        guard let editor else {
            popMenu("읽기 전용 문서", nil, [MenuItem("찾아가기…") { [weak self] in self?.presentGoTo() }, MenuItem("문서 정보…") { [weak self] in self?.presentDocumentInfo() }])
            return
        }
        editor.finishComposition()
        let picked = !(caretController?.currentSelection?.isCaret ?? true), block = hasCellBlock
        let canPaste = editor.hasClipboard || (caretInCell && fx.copiedCellsText != nil)
        var items: [MenuItem] = [
            MenuItem("오려 두기", hint: "Ctrl+X", enabled: picked && !block) { [weak self] in self?.copyText(cut: true) },
            MenuItem("복사", hint: "Ctrl+C", enabled: picked || block) { [weak self] in block ? self?.copyCells() : self?.copyText() },
            MenuItem("붙이기", hint: "Ctrl+V", enabled: canPaste) { [weak self] in self?.pasteSmart() },
            MenuItem("모두 고르기", hint: "Ctrl+A") { editor.selectAll() },
            .line,
        ]
        items += [
            MenuItem("글꼴…", enabled: picked) { [weak self] in self?.presentFontMenu() },
            MenuItem("글자 크기…", enabled: picked) { [weak self] in self?.presentFontSizeMenu() },
            MenuItem("글자 색…", enabled: picked) { [weak self] in self?.presentColorMenu() },
            MenuItem("글자 모양 ▸", hint: "Alt+L", enabled: picked) { [weak self] in self?.presentCharMenu() },
            MenuItem("문단 모양 ▸", hint: "Alt+T") { [weak self] in self?.presentParagraphMenu() },
            MenuItem("모양 복사", hint: "Alt+C") { [weak self] in self?.copyFormat() },
            MenuItem("모양 붙이기 ▸", enabled: editor.copiedFormat != nil) { [weak self] in self?.pasteFormat() },
            .line,
        ]
        items += [
            caretInCell ? MenuItem("표 ▸") { [weak self] in self?.presentTableContext() } : MenuItem("표 만들기…") { [weak self] in self?.presentCreateTableMenu() },
            MenuItem("넣기 ▸") { [weak self] in self?.presentInsertContext() },
            MenuItem("메모 넣기…", enabled: picked) { [weak self] in self?.runAction("IN-06") },
            .line,
            MenuItem("찾기·바꾸기…", hint: "Ctrl+F2") { [weak self] in self?.presentFindDialog(replace: true) },
            MenuItem("문서 ▸") { [weak self] in self?.presentDocumentContext() },
            MenuItem("모든 기능…") { [weak self] in self?.presentMoreMenu() },
        ]
        popMenu("", nil, items)
    }

    private func presentTableContext() {
        guard let editor else { return }
        popMenu("표", nil, [
            MenuItem("위에 줄 추가") { editor.table("insertRowAbove") },
            MenuItem("아래에 줄 추가") { editor.table("insertRowBelow") },
            MenuItem("왼쪽에 칸 추가") { editor.table("insertColLeft") },
            MenuItem("오른쪽에 칸 추가") { editor.table("insertColRight") },
            .line,
            MenuItem("줄 지우기") { editor.table("deleteRow") },
            MenuItem("칸 지우기") { editor.table("deleteCol") },
            .line,
            MenuItem("칸 합치기", hint: "끌어서 고른 칸", enabled: hasCellBlock) { editor.table("merge") },
            MenuItem("칸 나누기") { editor.table("split") },
            .line,
            MenuItem("표 기능 모두…") { [weak self] in self?.presentTableMore() },
        ])
    }

    private func presentInsertContext() {
        guard let editor else { return }
        popMenu("넣기", nil, [
            MenuItem("쪽 나누기", hint: "Ctrl+Enter") { editor.insertPageBreak() },
            MenuItem("하이퍼링크…") { [weak self] in self?.runAction("IN-17") },
            MenuItem("그림…") { [weak self] in self?.runAction("OB-01") },
            MenuItem("문자표…") { [weak self] in self?.presentSymbols() },
            MenuItem("각주…") { [weak self] in self?.runAction("PG-14") },
            .line,
            MenuItem("누름틀 채우기…") { [weak self] in self?.fillFieldAtCaret() },
            MenuItem("누름틀 넣기…") { [weak self] in self?.presentInsertField() },
        ])
    }

    private func presentDocumentContext() {
        guard let editor else { return }
        popMenu("문서", nil, [
            MenuItem("되돌리기", hint: "Ctrl+Z", enabled: editor.canUndo) { editor.undo() },
            MenuItem("다시 실행", hint: "Ctrl+Y", enabled: editor.canRedo) { editor.redo() },
            .line,
            MenuItem("저장", hint: "Ctrl+S") { [weak self] in self?.saveDocument() },
            MenuItem("찾아가기…") { [weak self] in self?.presentGoTo() },
            MenuItem("문서 정보…") { [weak self] in self?.presentDocumentInfo() },
            .line,
            MenuItem(editor.koreanMode ? "영문으로 치기" : "한글로 치기") { editor.toggleKorean() },
            MenuItem("편집 끝내기", hint: "Esc") { [weak self] in self?.endTextEditing() },
        ])
    }
}

// MARK: - 마우스 (PointerController 가 준다)

extension DocumentViewerViewController: PopAnchor {
    /// 고른 개체 > 고른 글의 끝 > 캐럿. 키보드·리모컨으로 연 창이 그 옆에 뜬다.
    var popAnchor: CGRect? {
        guard shownPage == page else { return nil }
        let r = fx.selected.last.flatMap { objectViewRect($0.rect) }
            ?? lastSelectionRects.last { $0.page == page }.flatMap { canvas.viewRect(forSelection: $0) }
            ?? lastCaret.flatMap { $0.page == page ? canvas.viewRect(forCaret: $0) : nil }
        let seen = r?.intersection(canvas.bounds)
        return seen.flatMap { $0.isNull || $0.height < 1 ? nil : canvas.convert($0, to: nil) }
    }
}

extension DocumentViewerViewController: PointerContentTarget {
    func canvasPoint(_ windowPoint: CGPoint) -> CGPoint {
        canvas.convert(windowPoint, from: nil)
    }

    func pointerContentContains(_ windowPoint: CGPoint) -> Bool {
        // 펼친 리본은 문서 위에 덮인다 — 그 자리는 문서가 아니라 리본의 것이다.
        if ribbon.bounds.contains(ribbon.convert(windowPoint, from: nil)) { return false }
        if !sidePanel.isHidden, sidePanel.frame.contains(view.convert(windowPoint, from: nil)) { return true }
        return canvas.bounds.contains(canvasPoint(windowPoint))
    }

    func pointerDown(at windowPoint: CGPoint) {
        ribbonMode = false               // 문서를 누르면 문서 모드
        let p = view.convert(windowPoint, from: nil)
        if !sidePanel.isHidden, sidePanel.frame.contains(p) { sidePanel.active = true; sidePanel.tap(view.convert(p, to: sidePanel)); fx.panelPress = true; return }
        sidePanel.active = false
        fx.objectPress = objectPointerDown(canvasPoint(windowPoint))
        if fx.objectPress { return }
        mouseDown(atCanvasPoint: canvasPoint(windowPoint))
    }

    func pointerDrag(to windowPoint: CGPoint) {
        if fx.panelPress { return }
        if fx.objectPress { _ = objectPointerDrag(canvasPoint(windowPoint)); return }
        mouseDragged(toCanvasPoint: canvasPoint(windowPoint))
    }

    func pointerUp(at windowPoint: CGPoint) {
        if fx.panelPress { fx.panelPress = false; return }
        if fx.objectPress { fx.objectPress = false; _ = objectPointerUp(); return }
        mouseUp()
    }

    func pointerWheel(_ notches: Int, at windowPoint: CGPoint) {
        if !sidePanel.isHidden, sidePanel.frame.contains(view.convert(windowPoint, from: nil)) { sidePanel.scroll(CGFloat(-notches) * 56); return }
        // 양수 = 사용자에게서 먼 쪽 = 위로 스크롤.
        canvas.scrollBy(dx: 0, dy: CGFloat(-notches) * 120)
    }

    /// 문서 위 오른쪽 클릭 = 기능 메뉴(Rob 2026-12-11). 윈도우 방식: 고른 글 위면 그대로 두고,
    /// 다른 곳이면 고른 것을 풀고 누른 자리로 캐럿을 옮긴 뒤, 개체 위면 그 개체를 고른 뒤 연다.
    func pointerSecondary(at windowPoint: CGPoint) -> Bool {
        ribbonMode = false
        if !sidePanel.isHidden, sidePanel.frame.contains(view.convert(windowPoint, from: nil)) { pointerDown(at: windowPoint); pointerUp(at: windowPoint); return true }
        let p = canvasPoint(windowPoint)
        if editor != nil, let o = objectHit(p, shift: false) {
            if !fx.selected.contains(where: { $0.isSame(o) }) { select([o]) }
            PopPlace.click(at: windowPoint)
            presentObjectMenu()
            return true
        }
        if !fx.selected.isEmpty { select([]) }
        let kept = shownPage == page && lastSelectionRects.contains { $0.page == page && canvas.viewRect(forSelection: $0)?.insetBy(dx: -2, dy: -2).contains(p) == true }
        guard !kept, let editor, let documentPoint = canvas.documentPoint(from: p) else {
            PopPlace.click(at: windowPoint)
            presentContextMenu()
            return true
        }
        resetBlockKeys()
        editor.pointerWillPlaceCaret()
        caretController?.placeCaret(page: page, documentPoint: documentPoint) { [weak self] in
            guard let self, self.viewIfLoaded?.window != nil else { return }
            PopPlace.click(at: windowPoint)
            self.presentContextMenu()
        }
        return true
    }

    func pointerPan(_ dx: CGFloat) { canvas.scrollBy(dx: dx, dy: 0) }

    /// 리본 위 오른쪽 클릭 = 왼쪽 클릭(Rob 2026-12-11).
    var pointerSecondaryOutsideClicks: Bool { true }
}

// MARK: - 리모컨 (AppApplication 이 포커스 엔진보다 먼저 준다)

extension DocumentViewerViewController: RemotePressTarget {
    /// 리본 모드에서도 메뉴·재생은 가로챈다. 시스템에 넘어가면 메뉴 한 번에 리본만이 아니라 문서까지
    /// 저장을 묻지 않고 닫힌다(시뮬레이터 2026-12-26: mode=document 4ms 뒤 session close).
    func interceptsRemotePress(_ type: UIPress.PressType) -> Bool { !ribbonMode || type == .menu || type == .playPause }

    func remotePressBegan(_ type: UIPress.PressType) {
        if ribbonMode { setRibbonMode(false) } else { documentModePress(type) }
    }
}

// MARK: - 4단계 6차 — 글자 모양 더·모양 복사·찾아가기·문서 정보·저장·내보내기·자동 저장

extension DocumentViewerViewController {

    func presentCharMoreMenu() {
        menuSheet("글자 모양", [
            ("위 첨자 켜기/끄기", { $0.toggle(.superscript) }),
            ("아래 첨자 켜기/끄기", { $0.toggle(.subscriptText) }),
            ("음영 색…", { [weak self] _ in self?.presentShadeMenu() }),
            ("자간 넓게 +1% (Alt+Shift+W)", { $0.stepLetterSpacing(1) }),
            ("자간 좁게 −1% (Alt+Shift+N)", { $0.stepLetterSpacing(-1) }),
            ("자간 넓게 +5%", { $0.stepLetterSpacing(5) }),
            ("자간 좁게 −5%", { $0.stepLetterSpacing(-5) }),
        ], message: "선택한 글에 적용합니다")
    }

    func presentShadeMenu() {
        let colors: [(String, String)] = [("노랑", "#FFFF00"), ("연두", "#C6EFCE"), ("하늘", "#BDD7EE"),
                                          ("분홍", "#F8CBAD"), ("회색", "#D9D9D9"), ("없애기", "#FFFFFF")]
        menuSheet("글자 음영", colors.map { name, hex -> (String, (DocumentEditor) -> Void) in (name, { $0.setShadeColor(hex) }) },
                  message: "선택한 글에 적용합니다")
    }

    func presentSpacingMenu() {
        menuSheet("자간", [-10, -5, 5, 10].map { d -> (String, (DocumentEditor) -> Void) in
            (d > 0 ? "넓게 +\(d)%" : "좁게 \(d)%", { $0.stepLetterSpacing(d) })
        }, message: "선택한 글에 적용합니다(−50~50%)")
    }

    /// 단추 목록 시트(글자 메뉴 공용).
    func menuSheet(_ title: String, _ items: [(String, (DocumentEditor) -> Void)], message: String) {
        guard let editor else { return }
        let sheet = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        for (index, (name, run)) in items.enumerated() {
            sheet.addAction(UIAlertAction(title: name, style: .default) { _ in
                DiagLog.info(.input, "menu", detail: "menu=\(title) index=\(index)/\(items.count) action=\(name)")
                run(editor)
            })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    func copyFormat() {
        editor?.copyFormat { [weak self] ok in
            self?.editNote = ok ? "모양을 복사했습니다 — 붙일 글을 블록으로 고르고 Alt+C" : "캐럿을 먼저 두십시오"
            self?.updateStatus()
        }
    }

    /// 모양 붙이기(ED-18·ED-19·PA-22) — 글자 모양은 고른 글에, 문단 모양은 캐럿 문단에.
    func pasteFormat() {
        guard let editor, editor.copiedFormat != nil else {
            editNote = "먼저 모양을 복사하십시오(Alt+C)"
            updateStatus()
            return
        }
        let hasSelection = caretController?.currentSelection.map { $0.anchor != $0.focus } ?? false
        let sheet = UIAlertController(title: "모양 붙이기",
                                      message: hasSelection ? nil : "글자 모양은 글을 골랐을 때만 붙습니다",
                                      preferredStyle: .actionSheet)
        for (title, char, para) in [("글자·문단 모양 모두", true, true), ("글자 모양만", true, false),
                                    ("문단 모양만", false, true)] {
            sheet.addAction(UIAlertAction(title: title, style: .default) { _ in
                DiagLog.info(.input, "format paste", detail: "char=\(char ? 1 : 0) para=\(para ? 1 : 0) sel=\(hasSelection ? 1 : 0)")
                editor.pasteFormat(char: char, para: para, hasSelection: hasSelection)
            })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    /// 찾아가기(ED-28·PG-38) — 쪽 번호.
    func presentGoTo() {
        let alert = UIAlertController(title: "찾아가기", message: "쪽 1~\(totalPages)", preferredStyle: .alert)
        alert.addTextField { $0.placeholder = "쪽 번호"; $0.keyboardType = .numberPad }
        alert.addAction(UIAlertAction(title: "가기", style: .default) { [weak alert, weak self] _ in
            guard let self else { return }
            let n = UInt32(alert?.textFields?.first?.text ?? "") ?? 0
            guard (1...self.totalPages).contains(n) else {
                self.editNote = "쪽 1~\(self.totalPages) 로 넣으십시오"
                self.updateStatus()
                return
            }
            DiagLog.info(.input, "goto page", detail: "page=\(n)/\(self.totalPages)")
            self.goToPage(n)
        })
        alert.addAction(UIAlertAction(title: "책갈피로…", style: .default) { [weak self] _ in self?.presentBookmarks() })
        alert.addAction(UIAlertAction(title: "마지막 고친 자리로", style: .default) { [weak self] _ in self?.handleFeature("ED-33") })
        alert.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(alert, animated: true)
    }

    /// 문서 정보·통계(FL-10·RV-05·ED-34).
    func presentDocumentInfo() {
        guard let editor else { showDocumentInfo(); return }   // 읽기 전용 문서는 쪽 수 요약만
        let size = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int) ?? 0
        editor.loadStats { [weak self] result in
            guard let self else { return }
            var lines = ["파일: \(self.fileURL.lastPathComponent)",
                         "크기: \(size / 1024)KB · 형식: \(self.documentFormat.rawValue.uppercased())",
                         "위치: " + (self.nasOrigin.map { "NAS \($0.remotePath)" }
                                     ?? self.fileURL.deletingLastPathComponent().lastPathComponent + "/"),
                         "쪽: \(self.totalPages)"]
            if let result {
                let (s, selected) = result
                lines.append("구역 \(s.sections) · 문단 \(s.paragraphs)")
                lines.append("글자 \(s.chars)(빈칸 빼고 \(s.charsNoSpace)) · 낱말 \(s.words)")
                lines.append("표 \(s.tables) · 그림 \(s.pictures) · 수식 \(s.equations)")
                if let selected { lines.append("고른 글: \(selected)자") }
            }
            let alert = UIAlertController(title: "문서 정보", message: lines.joined(separator: "\n"), preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "닫기", style: .cancel))
            self.present(alert, animated: true)
        }
    }

    /// 다른 이름으로 저장(FL-04) — 사본 / 원본 덮어쓰기(FL-13, .bak 남김).
    func presentSaveMenu() {
        let sheet = UIAlertController(title: "저장", message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "사본으로 저장 — \(DocumentSaver.copyName(for: fileURL))",
                                      style: .default) { [weak self] _ in
            self?.saveDocument(mode: .copy)
        })
        if DocumentSaver.canOverwrite(fileURL) {
            sheet.addAction(UIAlertAction(title: "원본 덮어쓰기 (원본은 .bak 로 남김)", style: .destructive) { [weak self] _ in
                self?.saveDocument(mode: .overwrite)
            })
        }
        for (title, id) in [("한글 문서(hwp)로 저장", "FL-03b"), ("HML 로 저장", "FL-04b"), ("암호 걸기·풀기…", "FL-06")] {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in self?.handleFeature(id) })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    /// 저장 검증 보고(FL-22·AP-05)·저장 경로(AP-06)·ZIP 구조(FL-23).
    func presentSaveReport(_ r: DocumentSaver.Report) {
        var lines = ["파일: \(r.localURL.lastPathComponent) (\(r.bytes / 1024)KB, \(r.ms)ms)",
                     "방식: " + (r.mode == .overwrite ? "원본 덮어쓰기" : "사본"),
                     "저장 경로: \(r.pathNote)",
                     "검증: " + (r.verifiedPages.map { "다시 열어 \($0)쪽 — 편집본 \(r.pages)쪽과 같음" } ?? "건너뜀")]
        if let zip = r.zip {
            lines.append("hwpx 구조: 항목 \(zip.entries)개 · mimetype "
                         + (zip.mimetypeFirstStored ? "첫 항목·무압축(정상)" : "규칙 어긋남(한글이 못 열 수 있음)"))
        }
        if let bak = r.backupPath { lines.append("백업: \(bak)") }
        lines.append("앱 안: \(r.localURL.deletingLastPathComponent().lastPathComponent)/")
        if let up = r.uploadedPath { lines.append("NAS: \(up)") }
        if let e = r.uploadError { lines.append("NAS 실패: \(e.localizedDescription)") }
        let alert = UIAlertController(title: "저장 검증 보고", message: lines.joined(separator: "\n"), preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "확인", style: .cancel))
        present(alert, animated: true)
    }

    /// 내보내기(FL-08) — PDF·글.
    func presentExportMenu() {
        guard let session else { return }
        let sheet = UIAlertController(title: "내보내기",
                                      message: nasOrigin == nil ? "앱 안 Export 폴더에 씁니다"
                                                                : "앱 안 Export 폴더와 같은 NAS 폴더에 씁니다",
                                      preferredStyle: .actionSheet)
        for (title, kind) in [("PDF", DocumentExporter.Kind.pdf), ("글(txt)", DocumentExporter.Kind.txt)] {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in
                guard let self else { return }
                self.editor?.finishComposition()
                self.editNote = "내보내는 중…"
                self.updateStatus()
                DocumentExporter(session: session, sourceURL: self.fileURL, nasOrigin: self.nasOrigin)
                    .export(kind, onProgress: { [weak self] done, total in
                        self?.editNote = "내보내는 중 \(done)/\(total)쪽"
                        self?.updateStatus()
                    }, completion: { [weak self] result in
                        guard let self else { return }
                        switch result {
                        case .success(let r):
                            var text = "내보냄 \(r.url.lastPathComponent) · \(r.bytes / 1024)KB"
                            if r.uploadedPath != nil { text += " · NAS 올림" }
                            if r.uploadError != nil { text += " · NAS 올리기 실패" }
                            self.editNote = text
                        case .failure(let error):
                            self.editNote = "내보내기 실패: \(error.localizedDescription)"
                        }
                        self.updateStatus()
                    })
            })
        }
        for (title, id) in [("이 쪽을 그림(PNG)으로", "FL-08.png"), ("모든 쪽을 그림(PNG)으로", "FL-08.pngs"), ("그림 해상도…", "FL-26")] {
            sheet.addAction(UIAlertAction(title: title, style: .default) { [weak self] _ in self?.handleFeature(id) })
        }
        sheet.addAction(UIAlertAction(title: "취소", style: .cancel))
        present(sheet, animated: true)
    }

    // 자동 저장·복구(FL-11·FL-25·TL-06)

    func startAutosave() {
        autosaveTimer?.invalidate()
        autosaveTimer = Timer.scheduledTimer(withTimeInterval: 120, repeats: true) { [weak self] _ in
            self?.autosaveTick()
        }
    }

    func autosaveTick() {
        // 조합 중·저장 중에는 건너뛴다(조합을 억지로 굳히지 않는다).
        guard dirtySinceAutosave, let session, !isSaving, editor?.isComposing != true else { return }
        isSaving = true
        DocumentSaver(session: session, sourceURL: fileURL, password: password, nasOrigin: nil, mode: .autosave)
            .save { [weak self] result in
                guard let self else { return }
                self.isSaving = false
                switch result {
                case .success(let r):
                    self.dirtySinceAutosave = false
                    self.updateStatus(note: "자동 저장 \(r.bytes / 1024)KB")
                case .failure(let error):
                    DiagLog.warn(.storage, "autosave failed", detail: "code=3 error=\(error.localizedDescription)")
                }
            }
    }

    func discardAutosave() {
        guard let url = DocumentSaver.autosaveURL(for: fileURL) else { return }
        try? FileManager.default.removeItem(at: url)
        dirtySinceAutosave = false
    }

    /// 원본보다 새 자동 저장본이 있으면 열지 묻는다.
    func offerAutosaveRestore() {
        guard !autosaveOffered, editor != nil, let auto = DocumentSaver.autosaveURL(for: fileURL),
              fileURL.standardizedFileURL != auto.standardizedFileURL else { return }
        autosaveOffered = true
        let fm = FileManager.default
        // 자동 저장본은 사용자가 저장하면 지워지므로, 남아 있다는 것 자체가 저장하지 않은 편집이 있다는 뜻이다.
        // 수정 시각 비교는 쓰지 않는다 — NAS 문서는 열 때마다 내려받아 로컬 시각이 늘 새로 찍힌다.
        guard let autoDate = (try? fm.attributesOfItem(atPath: auto.path))?[.modificationDate] as? Date else { return }
        DiagLog.info(.storage, "autosave found", detail: "ageSec=\(Int(Date().timeIntervalSince(autoDate)))")
        let alert = UIAlertController(
            title: "자동 저장본이 있습니다",
            message: "저장하지 않고 닫았던 편집이 남아 있습니다.\n자동 저장본을 열면 NAS 출처는 이어지지 않습니다.",
            preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "자동 저장본 열기", style: .default) { [weak self] _ in
            guard let self, let presenter = self.presentingViewController else { return }
            let password = self.password
            self.dismiss(animated: true) {
                presenter.present(DocumentViewerViewController(fileURL: auto, password: password), animated: true)
            }
        })
        alert.addAction(UIAlertAction(title: "지우기", style: .destructive) { [weak self] _ in self?.discardAutosave() })
        alert.addAction(UIAlertAction(title: "그대로 두기", style: .cancel))
        present(alert, animated: true)
    }
}

/// 보기 상태 기억(VW-13) — 문서마다 마지막 쪽. 시스템 환경설정에 작게 둔다(최근 50개).
enum ViewMemory {
    private static let key = "view.memory.pages"

    static func page(for url: URL) -> UInt32? {
        let map = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        return map[url.lastPathComponent].map { UInt32(max(1, $0)) }
    }

    static func remember(page: UInt32, for url: URL) {
        var map = UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:]
        map[url.lastPathComponent] = Int(page)
        if map.count > 50 { map.removeValue(forKey: map.keys.sorted().first!) }
        UserDefaults.standard.set(map, forKey: key)
    }
}
