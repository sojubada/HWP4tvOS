import UIKit

/// 지금 도는 인쇄 하나. 쪽을 다 만든 뒤에는 문서를 닫아도 이어진다.
enum PrintCenter {
    static var current: DocumentPrinter?
    static var status = ""
}

/// 인쇄 창(FL-29)이 들고 있는 것 — 찾은 프린터, 고른 프린터, 그 프린터가 되는 것.
private final class PrintPanel {
    let finder = PrinterFinder()
    var typed: FoundPrinter?
    var chosen: FoundPrinter?
    var client: IppClient?
    var info: PrinterInfo?
    var note = ""
    var asked = 0
    var redraw: DispatchWorkItem?
}

extension DocumentViewerViewController {

    func presentPrint() {
        if PrintCenter.current != nil {
            present(FormSheet("인쇄 중", message: PrintCenter.status, sections: [FormSection("", [.run("인쇄 취소") { _ in PrintCenter.current?.cancel() }])]), animated: true)
            return
        }
        guard session != nil else { return }
        editor?.finishComposition()
        let panel = PrintPanel(), saved = FeatureStore.printOptions
        var values: [String: Any] = ["range": "all", "pages": "", "copies": 1, "sides": "one", "color": true, "media": "", "fit": false, "high": false]
        for k in ["sides", "color", "fit", "high"] { if let v = saved[k] { values[k] = v } }
        let sheet = FormSheet("인쇄", message: "Ctrl+Enter 로 인쇄 · \(totalPages)쪽", sections: printSections(panel), values: values) { [weak self] _, s in self?.startPrint(panel, s) }
        sheet.applyTitle = "인쇄"
        sheet.onClose = {
            panel.finder.stop()
            DispatchQueue.main.async { if PrintCenter.current == nil { panel.client?.finish() } }     // 인쇄하지 않고 닫았다
        }
        sheet.onChange = { s, key in if key == "pages", !s.string("pages").isEmpty, s.string("range") != "some" { s.set("range", "some") } }
        let refresh: () -> Void = { [weak self, weak sheet] in
            guard let self, let sheet else { return }
            sheet.replace(sections: self.printSections(panel, sheet))
        }
        panel.finder.onChange = { [weak self] in
            // 지난번에 쓴 프린터의 주소가 바뀌었을 수 있다 — 새로 찾은 주소로 다시 묻는다.
            if let c = panel.chosen, let now = panel.finder.printers.first(where: { $0.name == c.name }), now != c, panel.info == nil { self?.choosePrinter(now, panel, refresh) }
            if panel.chosen == nil, panel.finder.printers.count == 1 { self?.choosePrinter(panel.finder.printers[0], panel, refresh) }
            // 프린터 하나가 여러 번에 나눠 알려 온다 — 모아서 한 번만 다시 그린다.
            panel.redraw?.cancel()
            let work = DispatchWorkItem(block: refresh)
            panel.redraw = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
        panel.finder.start()
        if let name = FeatureStore.printerName {
            let list = FeatureStore.printerURIs.compactMap { PrinterAddress(uri: $0) }
            if !list.isEmpty {
                let last = FoundPrinter(name: name, secure: list.first { $0.uri.hasPrefix("ipps") }, plain: list.first { !$0.uri.hasPrefix("ipps") })
                panel.typed = last
                choosePrinter(last, panel, refresh)
            }
        }
        // 못 찾으면 까닭을 알려 준다.
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak sheet] in if sheet?.presentingViewController != nil, panel.finder.printers.isEmpty { refresh() } }
        present(sheet, animated: true)
    }

    private func printSections(_ panel: PrintPanel, _ sheet: FormSheet? = nil) -> [FormSection] {
        var list = panel.finder.printers
        if let t = panel.typed, !list.contains(where: { $0.name == t.name }) { list.append(t) }
        var rows: [FormRow] = list.map { p in
            let on = p.name == panel.chosen?.name
            return .run((on ? "✓ " : "") + p.name, on ? panel.note : p.note, closes: false) { [weak self] s in
                self?.choosePrinter(p, panel) { [weak self, weak s] in if let self, let s { s.replace(sections: self.printSections(panel, s)) } }
            }
        }
        if list.isEmpty { rows.append(.info("프린터를 찾는 중…", "애플TV 와 같은 네트워크")) }
        rows.append(.run("주소로 추가…", "예: 192.168.0.20", closes: false) { [weak self] s in
            s.present(UIAlertController.ask("프린터 주소", message: "프린터의 IP 주소. AirPrint(IPP) 를 켠 프린터여야 합니다", [("192.168.0.20", "")]) { [weak self, weak s] t in
                guard let self, let s else { return }
                guard let a = PrinterAddress.typed(t[0]) else { self.say("주소를 읽을 수 없습니다"); return }
                let secure = a.uri.hasPrefix("ipps"), name = t[0].trimmingCharacters(in: .whitespaces)
                // 방식을 적지 않았으면 암호화한 연결부터 해 본다(그것만 받는 프린터가 있다).
                let p = FoundPrinter(name: name, secure: secure ? a : name.contains("://") ? nil : PrinterAddress(uri: "ipps" + a.uri.dropFirst(3)), plain: secure ? nil : a)
                panel.typed = p
                self.choosePrinter(p, panel) { [weak self, weak s] in if let self, let s { s.replace(sections: self.printSections(panel, s)) } }
            }, animated: true)
        })
        let info = panel.info
        var how: [FormRow] = [.number("copies", "부수", .plain, 1...99)]
        if info?.canDuplex ?? true { how.append(.choice("sides", "양면", [("한 면", "one"), ("양면 — 긴 쪽 넘김", "long"), ("양면 — 짧은 쪽 넘김", "short")])) }
        if info?.canColor ?? true { how.append(.toggle("color", "컬러")) }
        var papers: [(String, Any)] = [("문서 용지대로", "")]
        var seen: Set<String> = []
        for m in info?.media ?? [] { if let n = m.known, seen.insert(n).inserted { papers.append((n, m.keyword)) } }
        how.append(.choice("media", "용지", papers))
        how += [.toggle("fit", "인쇄 영역에 맞추기(끄면 실제 크기)"), .toggle("high", "곱게(느림)")]
        return [FormSection("프린터", rows),
                FormSection("인쇄할 쪽", [.choice("range", "범위", [("모두(\(totalPages)쪽)", "all"), ("지금 쪽(\(page)쪽)", "now"), ("직접 정하기", "some")]), .text("pages", "직접 정한 쪽", "1-3, 5")]),
                FormSection("방법", how)]
    }

    /// 주소를 차례로 물어 되는 것을 쓴다(ipps → ipp).
    private func choosePrinter(_ p: FoundPrinter, _ panel: PrintPanel, _ done: @escaping () -> Void) {
        panel.chosen = p
        panel.info = nil
        panel.client?.finish()
        panel.client = nil
        panel.note = "확인하는 중…"
        panel.asked += 1
        let turn = panel.asked, started = Date()
        done()
        func ask(_ i: Int, _ last: Error?) {
            guard i < p.addresses.count else {
                panel.note = last.map(PrintError.text) ?? "연결할 수 없습니다"
                DiagLog.warn(.storage, "printer info", detail: "ok=0 tries=\(i) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                done()
                return
            }
            let client = IppClient(p.addresses[i])
            client.info { r in
                DispatchQueue.main.async {
                    guard panel.asked == turn else { client.finish(); return }
                    switch r {
                    case .failure(let e):
                        client.finish()
                        // 컴퓨터 자체에 닿지 못했으면 같은 곳의 다른 방식도 마찬가지다.
                        let away = [.timedOut, .cannotFindHost, .cannotConnectToHost].contains((e as? URLError)?.code)
                        let same = i + 1 < p.addresses.count && p.addresses[i + 1].url.host == p.addresses[i].url.host && p.addresses[i + 1].url.port == p.addresses[i].url.port
                        ask(away && same ? p.addresses.count : i + 1, e)
                    case .success(let info):
                        guard info.output != nil else { client.finish(); ask(p.addresses.count, PrintError.noFormat(info.formats.joined(separator: ", "))); return }
                        panel.client = client
                        panel.info = info
                        let why = PrinterInfo.explain(info.reasons)
                        panel.note = !why.isEmpty ? why : info.accepting ? "준비됨" : "작업을 받지 않는 중"
                        DiagLog.info(.storage, "printer info", detail: "ok=1 secure=\(p.addresses[i].uri.hasPrefix("ipps") ? 1 : 0) format=\(info.output?.mime ?? "") dpi=\(info.dpi(high: false)) color=\(info.canColor ? 1 : 0) duplex=\(info.canDuplex ? 1 : 0) media=\(info.media.count) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
                        done()
                    }
                }
            }
        }
        ask(0, nil)
    }

    private func startPrint(_ panel: PrintPanel, _ s: FormSheet) {
        guard let printer = panel.chosen else { say("인쇄하지 않았습니다 — 프린터를 고르십시오"); return }
        guard let client = panel.client, let info = panel.info else { say("인쇄하지 않았습니다 — \(printer.name): \(panel.note)"); return }
        guard PrintCenter.current == nil, let session else { say(PrintError.busy.localizedDescription); return }
        let pages: [UInt32]
        switch s.string("range") {
        case "now": pages = [page]
        case "some":
            guard let p = PrintRange.parse(s.string("pages"), total: Int(totalPages)) else { say("인쇄하지 않았습니다 — 쪽을 '1-3, 5' 처럼 1~\(totalPages) 안에서 적으십시오"); return }
            pages = p.map { UInt32($0) }
        default: pages = Array(1...max(1, totalPages))
        }
        var set = PrintSettings()
        set.copies = max(1, Int(s.number("copies")))
        set.sides = !info.canDuplex ? .one : ["long": .longEdge, "short": .shortEdge][s.string("sides")] ?? .one
        set.color = s.flag("color") && info.canColor
        set.highQuality = s.flag("high")
        set.fit = s.flag("fit")
        set.media = s.string("media").isEmpty ? nil : s.string("media")
        FeatureStore.printOptions = ["sides": s.string("sides"), "color": s.flag("color"), "fit": s.flag("fit"), "high": s.flag("high")]
        FeatureStore.printerName = printer.name
        FeatureStore.printerURIs = printer.addresses.map(\.uri)

        let job = DocumentPrinter(client: client, info: info, settings: set, jobName: fileURL.deletingPathExtension().lastPathComponent)
        PrintCenter.current = job
        let tell: (String) -> Void = { [weak self] text in PrintCenter.status = text; self?.say(text) }
        job.onStatus = tell
        tell("인쇄 준비 중…")
        // 조판 부호·문단 기호는 종이에 찍지 않는다. 다 그린 뒤 화면 표시를 되돌린다.
        let marked = fx.showCodes || fx.showMarks || fx.showBorders
        let go = {
            job.run(pages: pages, load: { page, give in
                RhwpEngineThread.shared.perform({ () throws -> Data in
                    let one = try session.request(.renderPagePdf(page: page, scale: 1, fontPaths: BundledFonts.paths), as: RhwpPdfPage.self)
                    return try session.takeBuffer(one.buffer, byteLength: one.byteLength)
                }, completion: give)
            }, { [weak self] r in
                PrintCenter.current = nil
                if marked { self?.applyMarks() }
                switch r {
                case .success(let r):
                    DiagLog.info(.storage, "print done", detail: "pages=\(r.pages) copies=\(set.copies) bytes=\(r.bytes) watched=\(r.watched ? 1 : 0) ms=\(r.ms)")
                    tell("\(printer.name) — \(r.pages)쪽" + (set.copies > 1 ? " × \(set.copies)부" : "") + (r.watched ? " 인쇄 끝" : " 보냄"))
                case .failure(let e):
                    DiagLog.warn(.storage, "print fail", detail: "code=\((e as NSError).code)")
                    tell(e.localizedDescription == PrintError.canceled.localizedDescription ? e.localizedDescription : "인쇄 실패: \(PrintError.text(e))")
                }
            })
        }
        if marked, let editor { editor.setMarks(paragraph: false, codes: false, borders: false, go) } else { go() }
    }
}
