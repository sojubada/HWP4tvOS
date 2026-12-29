import UIKit

/// 열려 있는 문서들(FL-15). 세션은 문서마다 하나, 엔진 스레드는 함께 쓴다.
enum OpenDocuments {
    static var list: [DocumentViewerViewController] = []
    /// 메모리 때문에 넷까지.
    static let limit = 4
    static func add(_ v: DocumentViewerViewController) { if !list.contains(where: { $0 === v }) { list.append(v) } }
    static func remove(_ v: DocumentViewerViewController) { list.removeAll { $0 === v } }
}

/// 파일·보기·도구 — FL·VW·TL.
extension DocumentViewerViewController {

    /// 파일 하나를 고른다 — 기기 안 또는 NAS.
    func pickFile(_ exts: [String], _ title: String, _ done: @escaping (URL) -> Void) {
        let allowed = Set(exts)
        present(UIAlertController.pick(title, message: exts.joined(separator: " · "), ["기기 안에서", "NAS 에서"]) { [weak self] i in
            let root: UIViewController = i == 0 ? LocalDocsViewController(allowed: allowed, onPick: done) : NasBrowserViewController(allowed: allowed, onPick: done)
            self?.present(UINavigationController(rootViewController: root), animated: true)
        }, animated: true)
    }

    // MARK: 여러 문서

    func openAnother(_ url: URL, password: String? = nil, nasOrigin: NasOrigin? = nil) {
        if let same = OpenDocuments.list.first(where: { $0.fileURL == url }) { switchTo(same); return }
        guard OpenDocuments.list.count < OpenDocuments.limit else { say("문서는 \(OpenDocuments.limit)개까지 함께 엽니다 — 하나를 닫으십시오"); return }
        switchTo(DocumentViewerViewController(fileURL: url, password: password, nasOrigin: nasOrigin))
    }

    func switchTo(_ next: DocumentViewerViewController) {
        guard next !== self, let presenter = presentingViewController else { return }
        editor?.finishComposition()
        fx.isSwitching = true
        DiagLog.info(.ui, "document switch", detail: "open=\(OpenDocuments.list.count)")
        dismiss(animated: false) { presenter.present(next, animated: false) }
    }

    func stepDocument(_ step: Int) {
        let l = OpenDocuments.list
        guard l.count > 1, let i = l.firstIndex(where: { $0 === self }) else { say("함께 연 문서가 없습니다 — 파일 › 문서 전환에서 더 여십시오"); return }
        switchTo(l[(i + step + l.count) % l.count])
    }

    func presentDocuments() {
        let l = OpenDocuments.list
        present(FormSheet("열린 문서", sections: [
            FormSection("\(l.count)개", l.map { v in .run(v.fileURL.lastPathComponent, (v === self ? "지금 문서" : "\(v.totalPages)쪽") + (v.dirtySinceSave ? " · 저장 안 함" : "")) { [weak self] _ in self?.switchTo(v) } }),
            FormSection("더 열기", [.run("다른 문서 열기…") { [weak self] _ in self?.pickFile(["hwp", "hwpx", "hml"], "열 문서") { [weak self] in self?.openAnother($0) } },
                                 .run("암호 걸린 문서 열기…") { [weak self] _ in self?.pickFile(["hwp", "hwpx"], "열 문서") { [weak self] url in
                                     self?.present(UIAlertController.ask("문서 암호", [("암호", "")], secure: true) { [weak self] in self?.openAnother(url, password: $0[0]) }, animated: true)
                                 } },
                                 .run("새 문서") { [weak self] _ in self?.newDocument() }]),
        ]), animated: true)
    }

    /// 쓰지 않은 이름.
    static func freshURL(_ folder: String, _ stem: String, _ ext: String) -> URL? {
        guard let dir = try? DocumentSaver.cachesSubdirectory(folder) else { return nil }
        var url = dir.appendingPathComponent("\(stem).\(ext)"), n = 2
        while FileManager.default.fileExists(atPath: url.path) { url = dir.appendingPathComponent("\(stem) \(n).\(ext)"); n += 1 }
        return url
    }

    /// 새 문서(FL-16)·글 가져오기(FL-07).
    func newDocument(text: String = "", name: String = "새 문서") {
        guard let editor, let url = Self.freshURL("Saved", name, "hwpx") else { return }
        editor.ask("blank", ["file": url.path, "format": "hwpx", "text": text]) { [weak self] a in if a != nil { self?.openAnother(url) } }
    }
    func newFromTemplate() {
        pickFile(["hwp", "hwpx"], "양식 문서") { [weak self] url in
            guard let self, let to = Self.freshURL("Saved", url.deletingPathExtension().lastPathComponent + " 새 문서", url.pathExtension.lowercased()) else { return }
            do { try FileManager.default.copyItem(at: url, to: to); self.openAnother(to) } catch { self.say("양식을 복사하지 못했습니다: \(error.localizedDescription)") }
        }
    }

    /// UTF-8 · UTF-16 · CP949 순서로 읽는다.
    static func readText(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url), data.count < 32 * 1024 * 1024 else { return nil }
        let cp949 = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.dosKorean.rawValue)))
        let utf16 = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF])
        let text = (utf16 ? String(data: data, encoding: .utf16) : nil) ?? String(data: data, encoding: .utf8) ?? String(data: data, encoding: cp949)
        return text?.replacingOccurrences(of: "\u{FEFF}", with: "").replacingOccurrences(of: "\r\n", with: "\n")
    }
    func importText() {
        pickFile(["txt", "csv", "md"], "가져올 글 파일") { [weak self] url in
            guard let self, let text = Self.readText(url) else { self?.say("글을 읽지 못했습니다"); return }
            self.present(UIAlertController.pick("글 가져오기", message: "\(text.count)자", ["새 문서로", "지금 캐럿 자리에"]) { [weak self] i in
                guard let self else { return }
                if i == 0 { self.newDocument(text: text, name: url.deletingPathExtension().lastPathComponent) } else if self.needCaret() { self.editor?.pasteText(text) }
            }, animated: true)
        }
    }

    // MARK: 저장 형식

    /// hwp·hml·암호 저장(FL-03b·04b·06). 쓴 뒤 다시 열어 문단·글자 수를 맞춰 보고, 다르면 쓰지 않는다.
    func saveAs(_ format: String, password: String = "") {
        guard let editor else { return }
        // 엔진은 HML 로 연 문서만 HML 로 쓴다(다른 형식에서 바꾸면 모양이 빠진다).
        if format == "hml", fileURL.pathExtension.lowercased() != "hml" { say("HML 저장은 HML 로 연 문서만 됩니다 — hwpx 나 hwp 로 저장하십시오"); return }
        var stem = fileURL.deletingPathExtension().lastPathComponent
        if !stem.hasSuffix(" (편집)") { stem += " (편집)" }
        guard let dir = try? DocumentSaver.savedDirectory() else { return }
        let url = dir.appendingPathComponent("\(stem).\(format)")
        let started = Date()
        editor.finishComposition()
        say("\(format.uppercased())로 저장하는 중…")
        editor.ask("export", ["file": url.path, "format": format, "password": password]) { [weak self] a in
            guard let self, let a else { return }
            let ms = Int(Date().timeIntervalSince(started) * 1000), pages = a["pages"].int ?? 0, after = a["pagesAfter"].int ?? 0
            DiagLog.info(.storage, "save as", detail: "format=\(format) locked=\(password.isEmpty ? 0 : 1) bytes=\(a["bytes"].int ?? 0) pages=\(pages) after=\(after) ms=\(ms)")
            self.dirtySinceSave = false
            var text = "저장됨 \(url.lastPathComponent) · \((a["bytes"].int ?? 0) / 1024)KB · 문단 \(a["paragraphs"].int ?? 0) · 글자 \(a["characters"].int ?? 0) 확인"
            if pages != after { text += " · 쪽 수 \(pages)→\(after)" }
            self.say(text)
            guard let origin = self.nasOrigin else { return }
            let remote = ((origin.remotePath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(url.lastPathComponent)
            let client = WebDAVClient(server: origin.server)
            client.upload(localPath: url.path, toRemotePath: remote) { [weak self] r in
                _ = client
                if case .success = r { self?.say(text + " · NAS 올림") } else { self?.say(text + " · NAS 올리기 실패(앱 안에는 있음)") }
            }
        }
    }
    func presentPassword() {
        present(UIAlertController.pick("문서 암호", ["암호를 걸어 저장", "암호 없이 저장(해제)"]) { [weak self] i in
            let format = self?.fileURL.pathExtension.lowercased() == "hwp" ? "hwp" : "hwpx"
            if i == 1 { self?.saveAs(format); return }
            self?.present(UIAlertController.ask("암호 걸기", message: "5자 이상. 잊으면 열 수 없습니다", [("암호", ""), ("한 번 더", "")], secure: true) { [weak self] t in
                guard t[0] == t[1], t[0].count >= 5 else { self?.say("암호가 서로 다르거나 5자보다 짧습니다"); return }
                self?.saveAs(format, password: t[0])
            }, animated: true)
        }, animated: true)
    }

    // MARK: 내보내기

    /// 쪽 그림(PNG)으로. 해상도는 FL-26 설정.
    func exportImages(all: Bool) {
        guard let session else { return }
        let dpi = FeatureStore.exportDPI, pages = all ? Array(1...totalPages) : [page]
        let stem = fileURL.deletingPathExtension().lastPathComponent
        guard let dir = try? DocumentSaver.cachesSubdirectory("Export") else { return }
        let started = Date()
        var bytes = 0
        func next(_ i: Int) {
            guard i < pages.count else {
                DiagLog.info(.storage, "export png", detail: "pages=\(pages.count) dpi=\(dpi) bytes=\(bytes) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                say("PNG \(pages.count)쪽 내보냄 · \(dpi)dpi · \(bytes / 1024)KB")
                return
            }
            say("PNG 내보내는 중 \(i + 1)/\(pages.count)")
            RhwpEngineThread.shared.perform({ () throws -> Int in
                try autoreleasepool {
                    let one = try session.request(.renderPagePdf(page: pages[i], scale: 1, fontPaths: BundledFonts.paths), as: RhwpPdfPage.self)
                    let data = try session.takeBuffer(one.buffer, byteLength: one.byteLength)
                    guard let p = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(p), let first = doc.page(at: 1) else { throw CocoaError(.fileReadCorruptFile) }
                    let box = first.getBoxRect(.mediaBox), k = CGFloat(dpi) / 96     // 쪽 PDF 의 단위는 96dpi 점이다
                    let size = CGSize(width: (box.width * k).rounded(), height: (box.height * k).rounded())
                    let format = UIGraphicsImageRendererFormat()
                    format.scale = 1
                    format.opaque = true
                    let png = UIGraphicsImageRenderer(size: size, format: format).pngData { c in
                        UIColor.white.setFill()
                        c.fill(CGRect(origin: .zero, size: size))
                        c.cgContext.translateBy(x: 0, y: size.height)
                        c.cgContext.scaleBy(x: k, y: -k)
                        c.cgContext.drawPDFPage(first)
                    }
                    try png.write(to: dir.appendingPathComponent(String(format: "%@-%03d.png", stem, pages[i])), options: .atomic)
                    return png.count
                }
            }, completion: { [weak self] r in
                switch r {
                case .success(let n): bytes += n; next(i + 1)
                case .failure(let e): self?.say("내보내기 실패: \(e.localizedDescription)")
                }
            })
        }
        next(0)
    }
    func presentExportQuality() {
        let list = [96, 150, 200, 300]
        present(UIAlertController.pick("내보내기 해상도", message: "지금 \(FeatureStore.exportDPI)dpi (PNG 쪽 그림에 씁니다. PDF 는 해상도와 상관없이 선명합니다)", list.map { "\($0)dpi" }) { [weak self] in
            FeatureStore.exportDPI = list[$0]
            self?.say("내보내기 해상도 \(list[$0])dpi")
        }, animated: true)
    }

    // MARK: 병합(TL-07)

    /// CSV(따옴표·줄바꿈 포함) 또는 JSON 배열을 [열 이름: 값] 목록으로.
    static func records(_ text: String, json: Bool) -> [[String: String]] {
        if json { return JSONValue(text: text).array.map { $0.object.mapValues { JSONValue($0).text } } }
        var rows: [[String]] = [], row: [String] = [], cell = "", quoted = false
        var it = Array(text)[...]
        while let c = it.popFirst() {
            if quoted {
                if c == "\"" { if it.first == "\"" { cell.append("\""); it.removeFirst() } else { quoted = false } } else { cell.append(c) }
            } else if c == "\"" { quoted = true } else if c == "," { row.append(cell); cell = "" }
            else if c == "\n" { row.append(cell); rows.append(row); row = []; cell = "" } else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        guard let head = rows.first else { return [] }
        return rows.dropFirst().filter { $0.contains { !$0.isEmpty } }.map { r in
            Dictionary(zip(head.map { $0.trimmingCharacters(in: .whitespaces) }, r), uniquingKeysWith: { a, _ in a })
        }
    }

    func presentMerge() {
        guard let editor else { return }
        pickFile(["csv", "json"], "병합할 자료(첫 줄 = 누름틀 이름)") { [weak self] url in
            guard let self, let text = Self.readText(url) else { return }
            let list = Self.records(text, json: url.pathExtension.lowercased() == "json")
            guard let head = list.first, !list.isEmpty else { self.say("자료가 없습니다"); return }
            self.present(UIAlertController.pick("병합 \(list.count)건", message: "열: \(head.keys.sorted().joined(separator: ", "))", ["hwpx 로 만들기", "hwp 로 만들기", "첫 자료만 지금 문서에 넣기"]) { [weak self] k in
                if k == 2 { editor.op("fields", ["values": head], quiet: true) { a in self?.say("누름틀 \(a?["count"].int ?? 0)곳에 넣었습니다") }; return }
                guard let self, let dir = try? DocumentSaver.cachesSubdirectory("Export") else { return }
                let format = k == 0 ? "hwpx" : "hwp", stem = self.fileURL.deletingPathExtension().lastPathComponent, started = Date()
                var filled = 0
                func next(_ i: Int) {
                    guard i < list.count else {
                        DiagLog.info(.storage, "merge", detail: "count=\(list.count) filled=\(filled) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                        self.say("병합 \(list.count)건 만듦(누름틀 \(filled)곳) — 기기 안 문서 '내보낸 것'에 있습니다")
                        return
                    }
                    self.say("병합 중 \(i + 1)/\(list.count)")
                    editor.ask("merge", ["values": list[i], "file": dir.appendingPathComponent(String(format: "%@-%03d.%@", stem, i + 1, format)).path, "format": format]) { a in
                        guard let a else { return }
                        filled += a["count"].int ?? 0
                        next(i + 1)
                    }
                }
                next(0)
            }, animated: true)
        }
    }

    // MARK: 보기

    func presentRuler() {
        present(FormSheet("눈금자·격자", sections: [FormSection("보기", [.toggle("ruler", "눈금자"), .toggle("grid", "격자"), .toggle("guides", "용지 여백 안내선"), .toggle("breaks", "쪽 나눔 흔적"), .toggle("shade", "개체·누름틀 음영")]),
                                                 FormSection("개체 끌기", [.toggle("snap", "격자에 맞추기"), .number("mm", "격자 간격", .init(suffix: "mm", perUnit: 1, digits: 1), 1...50, step: 0.5)])],
                          values: ["ruler": fx.showRuler, "grid": fx.showGrid, "guides": fx.showGuides, "breaks": fx.showBreaks, "shade": fx.showShade, "snap": FeatureStore.snap, "mm": FeatureStore.gridMM]) { [weak self] _, s in
            guard let self else { return }
            self.fx.showRuler = s.flag("ruler"); self.fx.showGrid = s.flag("grid"); self.fx.showGuides = s.flag("guides")
            self.fx.showBreaks = s.flag("breaks"); self.fx.showShade = s.flag("shade")
            FeatureStore.snap = s.flag("snap"); FeatureStore.gridMM = s.number("mm")
            self.toggle("VW-03", on: self.fx.showRuler || self.fx.showGrid)
            self.reloadOverlayData()
            self.refreshRibbon()
        }, animated: true)
    }

    func applyMarks() {
        toggle("VW-01", on: fx.showCodes)
        toggle("VW-02", on: fx.showMarks || fx.showBorders)
        editor?.setMarks(paragraph: fx.showMarks || fx.showCodes, codes: fx.showCodes, borders: fx.showBorders) { [weak self] in
            self?.pipeline?.cache.clearAll()
            self?.rerenderCurrentPage()
        }
        refreshRibbon()
    }

    static let markKinds: [(String, String)] = [("tab", "탭"), ("page", "쪽 나눔"), ("column", "단 나눔"), ("section", "구역 나눔"), ("note", "각주·미주"), ("bookmark", "책갈피"), ("field", "누름틀·링크"), ("object", "개체")]
    func presentMarkKinds() {
        present(FormSheet("부호 종류별 표시", sections: [FormSection("쪽 위에 표시할 부호", Self.markKinds.map { .toggle($0.0, $0.1) })],
                          values: Dictionary(uniqueKeysWithValues: Self.markKinds.map { ($0.0, fx.markKinds.contains($0.0)) })) { [weak self] _, s in
            self?.fx.markKinds = Set(Self.markKinds.map(\.0).filter { s.flag($0) })
            self?.reloadOverlayData()
        }, animated: true)
    }

    func presentStatusItems() {
        let all = [("page", "쪽"), ("format", "형식"), ("memory", "메모리"), ("cell", "칸 주소"), ("mode", "조작 안내")]
        present(FormSheet("상태줄 항목", sections: [FormSection("", all.map { .toggle($0.0, $0.1) })], values: Dictionary(uniqueKeysWithValues: all.map { ($0.0, FeatureStore.statusItems.contains($0.0)) })) { [weak self] _, s in
            FeatureStore.statusItems = Set(all.map(\.0).filter { s.flag($0) })
            self?.updateStatus()
        }, animated: true)
    }

    // MARK: 겹 그림

    /// 쪽을 바꾸거나 고친 뒤 눈금자·메모·부호 자리를 다시 읽는다(켠 것만).
    func scheduleOverlayReload() {
        guard fx.showRuler || fx.showGuides || fx.showBreaks || fx.showShade || !fx.markKinds.isEmpty else { return }
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(reloadOverlayNow), object: nil)
        perform(#selector(reloadOverlayNow), with: nil, afterDelay: 0.25)
    }
    @objc private func reloadOverlayNow() { reloadOverlayData() }

    func reloadOverlayData() {
        guard let editor else { refreshOverlays(); return }
        if (fx.showRuler || fx.showGuides), isTextEditing {
            editor.ask("page", scope: .caret) { [weak self] a in self?.fx.pageInfo = a; self?.refreshOverlays() }
            if fx.showRuler { editor.loadParaProperties { [weak self] a in self?.fx.paraInfo = a; self?.refreshOverlays() } }
        }
        if FeatureStore.showMemos, fx.memosKnown != false {
            editor.ask("memos") { [weak self] a in
                guard let self else { return }
                let list = (a?.array ?? []).filter { $0["parentId"].isNull }
                self.fx.memosKnown = !list.isEmpty
                guard !list.isEmpty else { self.fx.memoRects = []; self.refreshOverlays(); return }
                editor.loadRects(list.compactMap(Self.memoRange)) { [weak self] in self?.fx.memoRects = $0; self?.refreshOverlays() }
            }
        } else { fx.memoRects = [] }
        fx.markSpots = []
        for kind in fx.markKinds.union(fx.showShade ? ["field"] : []) {
            editor.ask("marks", ["kind": kind]) { [weak self] a in
                editor.loadSpots((a?.array ?? []).prefix(500).compactMap { $0["at"].position }) { [weak self] in self?.fx.markSpots += $0; self?.refreshOverlays() }
            }
        }
        if fx.showBreaks {
            editor.ask("marks", ["kind": "page"]) { [weak self] a in
                editor.loadSpots((a?.array ?? []).compactMap { $0["at"].position }) { [weak self] in self?.fx.breakSpots = $0; self?.refreshOverlays() }
            }
        } else { fx.breakSpots = [] }
        refreshOverlays()
    }

    func refreshOverlays() { drawFeatureOverlay() }

    func drawFeatureOverlay() {
        guard shownPage == page, let shown = canvas.currentPage else { featureOverlay.shapes = []; return }
        var out: [FeatureOverlayView.Shape] = []
        let full = CGRect(origin: .zero, size: shown.pageSizePt)
        guard let sheet = objectViewRect(full), sheet.width > 0 else { featureOverlay.shapes = []; return }
        let k = sheet.width / full.width, mm = CGFloat(FormUnit.mm.perUnit) / PageObject.unit
        let blue = UIColor(red: 0.15, green: 0.45, blue: 0.95, alpha: 1)
        func view(_ b: RhwpBounds) -> CGRect? { objectViewRect(CGRect(x: b.x, y: b.y, width: b.width, height: b.height)) }
        if fx.showShade {
            for o in fx.objects { if let r = objectViewRect(o.rect) { out.append(.fill(r, blue.withAlphaComponent(0.10))) } }
        }
        if fx.showGrid {
            let step = CGFloat(FeatureStore.gridMM) * mm * k
            if step > 4 {
                for x in stride(from: sheet.minX, through: sheet.maxX, by: step) { out.append(.line(CGPoint(x: x, y: sheet.minY), CGPoint(x: x, y: sheet.maxY), UIColor(white: 0.5, alpha: 0.25), 1)) }
                for y in stride(from: sheet.minY, through: sheet.maxY, by: step) { out.append(.line(CGPoint(x: sheet.minX, y: y), CGPoint(x: sheet.maxX, y: y), UIColor(white: 0.5, alpha: 0.25), 1)) }
            }
        }
        let info = fx.pageInfo?["page"]
        func m(_ key: String) -> CGFloat { CGFloat(info?["margin\(key)"].number ?? 0) / PageObject.unit * k }
        if fx.showGuides, info != nil {
            let body = CGRect(x: sheet.minX + m("Left") + m("Gutter"), y: sheet.minY + m("Top") + m("Header"), width: sheet.width - m("Left") - m("Right") - m("Gutter"), height: sheet.height - m("Top") - m("Bottom") - m("Header") - m("Footer"))
            out.append(.stroke(body, UIColor.systemRed.withAlphaComponent(0.6), 2, dashed: true))
        }
        if fx.showRuler {
            let top = canvas.bounds.minY
            out.append(.fill(CGRect(x: 0, y: top, width: canvas.bounds.width, height: 26), UIColor(white: 0.95, alpha: 0.95)))
            out.append(.fill(CGRect(x: 0, y: top, width: 26, height: canvas.bounds.height), UIColor(white: 0.95, alpha: 0.95)))
            for i in 0...Int(full.width / mm) {
                let x = sheet.minX + CGFloat(i) * mm * k, big = i % 10 == 0
                guard big || (i % 5 == 0) else { continue }
                out.append(.line(CGPoint(x: x, y: top + (big ? 12 : 19)), CGPoint(x: x, y: top + 26), .darkGray, 1))
                if big { out.append(.text("\(i / 10)", CGPoint(x: x + 2, y: top), .darkGray, 12)) }
            }
            for i in 0...Int(full.height / mm) {
                let y = sheet.minY + CGFloat(i) * mm * k, big = i % 10 == 0
                guard big || (i % 5 == 0) else { continue }
                out.append(.line(CGPoint(x: big ? 12 : 19, y: y), CGPoint(x: 26, y: y), .darkGray, 1))
                if big { out.append(.text("\(i / 10)", CGPoint(x: 1, y: y), .darkGray, 12)) }
            }
            if info != nil {
                let left = sheet.minX + m("Left") + m("Gutter")
                let para = CGFloat(fx.paraInfo?["marginLeft"].number ?? 0) * k, first = CGFloat(fx.paraInfo?["indent"].number ?? 0) * k
                out.append(.text("▲", CGPoint(x: left + para - 6, y: top + 12), blue, 12))
                out.append(.text("▼", CGPoint(x: left + para + first - 6, y: top), blue, 12))
                out.append(.text("▲", CGPoint(x: sheet.maxX - m("Right") - CGFloat(fx.paraInfo?["marginRight"].number ?? 0) * k - 6, y: top + 12), blue, 12))
            }
        }
        for r in fx.memoRects where r.page == page {
            guard let v = view(r.bounds) else { continue }
            out.append(.fill(v, UIColor.systemYellow.withAlphaComponent(0.35)))
            out.append(.text("💬", CGPoint(x: v.maxX - 4, y: v.minY - 16), .black, 18))
        }
        if fx.showChanges {
            for r in fx.changeRects where r.page == page {
                guard let v = view(r.bounds) else { continue }
                out.append(.fill(v, UIColor.systemGreen.withAlphaComponent(0.18)))
                out.append(.line(CGPoint(x: sheet.minX + 14, y: v.minY), CGPoint(x: sheet.minX + 14, y: v.maxY), .systemRed, 3))
            }
        }
        for s in fx.markSpots where s.page == page {
            if let v = canvas.viewRect(forCaret: s) { out.append(.stroke(CGRect(x: v.minX - 4, y: v.minY, width: 8, height: v.height), .systemOrange, 2, dashed: false)) }
        }
        for s in fx.breakSpots where s.page == page {
            if let v = canvas.viewRect(forCaret: s) {
                out.append(.line(CGPoint(x: sheet.minX, y: v.minY - 4), CGPoint(x: sheet.maxX, y: v.minY - 4), blue, 1))
                out.append(.text("쪽 나눔", CGPoint(x: sheet.maxX - 70, y: v.minY - 22), blue, 14))
            }
        }
        for o in fx.selected {
            var rect = o.rect
            if let d = fx.drag, let h = d.handle, fx.selected.count == 1 { rect = dragged(rect, h, d.delta) } else if let d = fx.drag, !o.locked, !o.inline { rect = rect.offsetBy(dx: d.delta.x, dy: d.delta.y) }
            guard let r = objectViewRect(rect) else { continue }
            out.append(.stroke(r, o.locked ? .systemRed : blue, 3, dashed: o.locked))
            if fx.selected.count == 1, !o.locked { for h in handleRects(r) { out.append(.fill(h, .white)); out.append(.stroke(h, blue, 2, dashed: false)) } }
        }
        if let b = fx.marquee, let r = objectViewRect(CGRect(x: min(b.start.x, b.end.x), y: min(b.start.y, b.end.y), width: abs(b.end.x - b.start.x), height: abs(b.end.y - b.start.y))) { out.append(.stroke(r, blue, 2, dashed: true)) }
        if fx.drawPoints.count > 1 {
            let pts = fx.drawPoints.compactMap { p in objectViewRect(CGRect(origin: p, size: CGSize(width: 0.01, height: 0.01)))?.origin }
            if fx.drawKind == "curve" || fx.drawKind == "polygon" || fx.drawKind == "line" || fx.drawKind?.hasPrefix("connector") == true {
                let l = fx.drawKind == "curve" || fx.drawKind == "polygon" ? pts : [pts[0], pts[pts.count - 1]]
                for i in 1..<l.count { out.append(.line(l[i - 1], l[i], blue, 3)) }
            } else { out.append(.stroke(CGRect(x: min(pts[0].x, pts.last!.x), y: min(pts[0].y, pts.last!.y), width: abs(pts.last!.x - pts[0].x), height: abs(pts.last!.y - pts[0].y)), blue, 3, dashed: false)) }
        }
        featureOverlay.shapes = out
    }

    // MARK: 글자판·단축키

    func presentKeyboardMenu() {
        let l = HangulLayout.allCases
        present(FormSheet("글자판", message: "지금: \(HangulLayout.current.name)", sections: [
            FormSection("한글 글자판", l.map { k in .run(k.name, k == HangulLayout.current ? "✓" : "") { [weak self] _ in
                self?.editor?.finishComposition()
                HangulLayout.current = k
                self?.say("한글 글자판: \(k.name)")
            } }),
            FormSection("설정", [.run("사용자 글자판 만들기…") { [weak self] _ in self?.presentCustomLayout() },
                               .run("단축키(Ctrl·⌘)·한/영 키 맞추기…") { [weak self] _ in self?.present(UINavigationController(rootViewController: KeyboardSetupViewController()), animated: true) }]),
        ]), animated: true)
    }
    /// 사용자 글자판(TL-10) — 두벌식에서 바꿀 자리만 적는다.
    func presentCustomLayout() {
        let keys = "qwertyuiopasdfghjklzxcvbnmQWERTYUIOPASDFGHJKLZXCVBNM".map(String.init)
        var v: [String: Any] = [:]
        for k in keys { v[k] = HangulLayout.customKeys[k] ?? "" }
        present(FormSheet("사용자 글자판", message: "비우면 두벌식 그대로입니다. 자모 하나(ㄱ·ㅏ) 또는 넣을 글을 적으십시오", sections: [
            FormSection("그냥 누름", keys.prefix(26).map { .text($0, $0.uppercased()) }), FormSection("Shift 와 함께", keys.suffix(26).map { .text($0, "Shift+\($0)") }),
            FormSection("", [.run("모두 지우기") { _ in HangulLayout.customKeys = [:] }]),
        ], values: v) { [weak self] _, s in
            HangulLayout.customKeys = Dictionary(uniqueKeysWithValues: keys.compactMap { k in s.string(k).isEmpty ? nil : (k, s.string(k)) })
            self?.editor?.finishComposition()
            HangulLayout.current = .custom
            self?.say("사용자 글자판을 씁니다(\(HangulLayout.customKeys.count)자리)")
        }, animated: true)
    }

    static func keySignature(_ code: Int, _ m: UIKeyModifierFlags) -> String {
        (m.contains(.control) ? "Ctrl+" : "") + (m.contains(.alternate) ? "Alt+" : "") + (m.contains(.shift) ? "Shift+" : "") + (m.contains(.command) ? "⌘+" : "")
            + (LatinKeyMap.latin(code: code, shift: false)?.uppercased() ?? "키\(code)")
    }
    /// 사용자 단축키(TL-02).
    func presentUserKeys() {
        let used = FeatureStore.userKeys
        let sections = RibbonTab.allCases.map { tab in
            FormSection(tab.title, RibbonCatalog.items(for: tab).filter { !$0.isDeferredOrOutOfScope }.map { item in
                .run(item.title, used.first { $0.value == item.actionID }?.key ?? "") { [weak self] _ in
                    self?.present(KeyCaptureViewController(title: item.title) { [weak self] key in
                        var keys = FeatureStore.userKeys.filter { $0.value != item.actionID }
                        if let key { keys[key] = item.actionID }
                        FeatureStore.userKeys = keys
                        self?.say(key.map { "\($0) = \(item.title)" } ?? "\(item.title) 단축키를 지웠습니다")
                    }, animated: true)
                }
            })
        }
        present(FormSheet("사용자 단축키", message: "기능을 고르고 새 키를 누르십시오. 기본 단축키보다 먼저 듣습니다", sections: sections), animated: true)
    }

    func presentSettings() {
        present(FormSheet("환경 설정", sections: [FormSection("", [("글자판", "TL-01"), ("사용자 단축키", "TL-02"), ("빠른 교정", "TL-03"), ("상태줄 항목", "VW-21"), ("눈금자·격자·안내선", "VW-03"), ("부호 종류별 표시", "VW-22"), ("내보내기 해상도", "FL-26"), ("메모 작성자", "IN-23"), ("한글 2024 호환", "TL-09"), ("진단", "AP-01")]
            .map { x in .run(x.0) { [weak self] _ in self?.runAction(x.1) } })]), animated: true)
    }

    func fileFeature(_ id: String) -> Bool {
        switch id {
        case "FL-15": presentDocuments()
        case "FL-15.next": stepDocument(1)
        case "FL-15.prev": stepDocument(-1)
        case "FL-16": newDocument()
        case "FL-18": newFromTemplate()
        case "FL-03b": saveAs("hwp")
        case "FL-04b": saveAs("hml")
        case "FL-06": presentPassword()
        case "FL-07": importText()
        case "FL-26": presentExportQuality()
        case "FL-08.png": exportImages(all: false)
        case "FL-08.pngs": exportImages(all: true)
        case "VW-01": fx.showCodes.toggle(); applyMarks()
        case "VW-02":
            let on = !(fx.showMarks || fx.showBorders)
            fx.showMarks = on; fx.showBorders = on
            applyMarks()
        case "VW-03", "VW-20", "PG-21g": presentRuler()
        case "VW-07": setPanel(fx.panelTab == nil ? 0 : nil)
        case "VW-08", "VW-15": setPanel(fx.panelTab == 1 ? nil : 1)
        case "VW-14": setPanel(0)
        case "VW-16": setPanel(2)
        case "VW-17": setPanel(3)
        case "VW-18": setPanel(4)
        case "VW-19": setPanel(5)
        case "VW-21": presentStatusItems()
        case "VW-22": presentMarkKinds()
        case "VW-23": fx.showShade.toggle(); say("개체·누름틀 음영: " + (fx.showShade ? "켬" : "끔")); reloadOverlayData()
        case "TL-01", "ED-31": presentKeyboardMenu()
        case "TL-10": presentCustomLayout()
        case "TL-02": presentUserKeys()
        case "TL-05": presentSettings()
        case "TL-07": presentMerge()
        case "TL-09":
            present(UIAlertController.pick("저장 호환", ["한글 2024 방식", "이전 버전 방식"]) { [weak self] i in self?.editor?.op("compat", ["on": i == 0], quiet: true, note: i == 0 ? "한글 2024 방식으로 저장합니다" : "이전 버전 방식으로 저장합니다") }, animated: true)
        case "ED-33":
            if let at = fx.lastEdit ?? FeatureStore.lastEdit(fileURL) { editor?.go(to: at) } else { say("이 문서에서 고친 자리가 아직 없습니다") }
        case "PG-19.twoPage": say("두 쪽 보기는 아직 없습니다")
        case "TL-04": say("글꼴 꾸러미는 아직 없습니다")
        default: return false
        }
        return true
    }

    /// 5~7단계 기능 하나를 부른다. 모르는 번호면 false.
    @discardableResult
    func handleFeature(_ id: String) -> Bool {
        DiagLog.info(.ui, "feature", detail: "id=\(id)")
        if id.hasPrefix("MORE.") { presentMoreMenu(String(id.dropFirst(5))); return true }
        return fileFeature(id) || textFeature(id) || tableFeature(id) || objectFeature(id) || pageFeature(id) || reviewFeature(id)
    }

    func presentSymbols() {
        let picker = SymbolPicker()
        picker.modalPresentationStyle = .overFullScreen
        picker.onPick = { [weak self] in self?.editor?.insert($0) }
        present(picker, animated: true)
    }

    func textFeature(_ id: String) -> Bool {
        switch id {
        case "CH-07", "CH-08", "CH-09", "CH-14", "CH-15", "CH-16": charQuick(id)
        case "CH-17": if needCaret() { editor?.op("clearFormat", note: "글자 모양을 바탕으로 되돌렸습니다") }
        case "CH-22", "CH-23": presentCharForm(section: 1)
        case "CH-20", "CH-21", "CH-30": presentCharForm(section: id == "CH-21" ? 7 : 3)
        case "CH-24", "CH-28", "CH-29", "CH-35", "CH-36": presentCharForm()
        case "CH-34": presentStyles()
        case "CH-18", "ED-case": presentRecase()
        case "CH-31", "CH-32", "CH-33": presentLangForm()
        case "PA-02", "PA-10", "PA-11", "PA-12", "PA-16", "PA-19", "PA-20.up", "PA-20.down", "PA-25", "PA-26", "PA-28", "PA-29": paraQuick(id)
        case "PA-13", "PA-14", "PA-15", "PA-27", "PA-30": presentParaForm()
        case "PA-08": presentParaForm(section: 3)
        case "PA-09": presentParaForm(section: 7)
        case "PA-07", "PA-tab": presentTabForm()
        case "PA-20": stepLevel(1)
        case "ST-01", "ST-07", "ST-11": presentStyles()
        case "ST-02", "ST-04", "ST-05", "ST-06", "ST-10", "ST-12": presentStyles(manage: true)
        case "ST-03": presentNewStyle()
        case "ST-09": editor?.op("styleApply", ["id": 0], note: "바탕글로 바꿨습니다")
        case "ED-15": presentRegexFind()
        case "ED-16": presentFormatFind()
        case "ED-17": presentMarkFind()
        case "ED-21.line": editor?.delete(.line)
        case "ED-21.para": deleteParagraph()
        case "ED-23": presentHanja()
        case "ED-23.all": convertAllHanja()
        case "ED-24": presentOverlap()
        case "ED-25": presentGlossary()
        case "ED-26": presentRuby()
        case "ED-27": presentBlockCalc()
        case "ED-32": presentCorrections()
        case "ED-case": presentRecase()
        case "ED-20": if hasTextSelected { editor?.deleteForward() } else { say("지울 글을 먼저 고르십시오") }
        default: return false
        }
        return true
    }

    func deleteParagraph() {
        guard needCaret(), let editor else { return }
        editor.jump(.paraStart, extend: false)
        editor.jump(.paraDown, extend: true)
        editor.deleteForward()
    }
}

/// 키 하나를 받아 이름으로 돌려준다(TL-02).
final class KeyCaptureViewController: UIViewController, KeyCommandTarget {
    private let done: (String?) -> Void
    private let label = UILabel()
    init(title: String, done: @escaping (String?) -> Void) {
        self.done = done
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        label.text = "'\(title)' 에 쓸 키를 누르십시오\n\nCtrl·Alt·⌘ 와 함께 (Esc=그만두기 · Del=단축키 지우기)"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) 는 쓰지 않습니다") }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(white: 0, alpha: 0.8)
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .white
        label.font = .systemFont(ofSize: 36, weight: .semibold)
        label.frame = view.bounds
        label.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(label)
    }
    func handleKey(code: Int, modifiers: UIKeyModifierFlags) -> Bool {
        if KeyboardProfile.isModifierCode(code) { return true }
        if code == HIDKey.escape { dismiss(animated: true); return true }
        let clear = code == HIDKey.deleteForward || code == HIDKey.backspace
        let isFunction = (58...69).contains(code)
        guard clear || isFunction || !modifiers.intersection([.control, .alternate, .command]).isEmpty else {
            label.text = "글자 키만으로는 쓸 수 없습니다 — Ctrl·Alt·⌘ 와 함께 누르십시오"
            return true
        }
        let key = clear ? nil : DocumentViewerViewController.keySignature(code, modifiers)
        dismiss(animated: true) { [done] in done(key) }
        return true
    }
}
