import Foundation

/// 한자 변환(ED-23). 자료는 `Resources/hanja.txt` — libhangul(BSD 3-Clause, Choe Hwanjin)의 한자·낱말 표에서
/// KS X 1001 한자와 자주 쓰는 낱말만 뽑은 것이다. 처음 쓸 때 한 번 읽는다.
enum Hanja {
    static func isHanja(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3400...0x4DBF).contains(v) || (0x4E00...0x9FFF).contains(v) || (0xF900...0xFAFF).contains(v)
    }

    /// 한 글자의 후보. "可 옳을 가" 처럼 뜻을 붙여 돌려준다(첫 글자가 한자).
    static func candidates(_ syllable: String) -> [String] {
        (table.lists[syllable] ?? []).map { item in
            let mean = item.dropFirst().replacingOccurrences(of: "_", with: " ")
            return mean.isEmpty ? String(item.prefix(1)) : "\(item.prefix(1))  \(mean)"
        }
    }
    /// 낱말 후보. 자주 쓰는 것부터.
    static func words(_ word: String) -> [String] {
        word.count > 1 ? (table.lists[word] ?? []).map(String.init) : []
    }

    /// 한자를 한글로. 낱말 표에 있으면 그대로, 없으면 글자마다(첫 글자는 두음 법칙).
    static func reading(_ text: String) -> String {
        if let r = table.wordReading[text] { return r }
        var out = "", first = true
        for c in text {
            let plain = String(c).precomposedStringWithCompatibilityMapping
            guard let r = table.reading[plain.first ?? c] else { out.append(c); first = !isHanja(c); continue }
            out += first ? initial(r) : r
            first = false
        }
        return out
    }

    private static func initial(_ s: String) -> String {
        guard let v = s.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(v) else { return s }
        let k = v - 0xAC00, cho = k / 588, jung = (k % 588) / 28, jong = k % 28
        let soft: Set<UInt32> = [2, 3, 6, 7, 12, 17, 20]
        let next: UInt32
        if cho == 5 { next = soft.contains(jung) ? 11 : 2 }
        else if cho == 2, [6, 12, 17, 20].contains(jung) { next = 11 }
        else { return s }
        return UnicodeScalar(0xAC00 + next * 588 + jung * 28 + jong).map { String(Character($0)) } ?? s
    }

    private struct Table {
        var lists: [String: [Substring]] = [:]
        var reading: [Character: String] = [:]
        var wordReading: [String: String] = [:]
    }
    private static let table: Table = {
        let started = Date()
        var t = Table()
        guard let url = Bundle.main.url(forResource: "hanja", withExtension: "txt"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else {
            DiagLog.error(.edit, "hanja table missing", detail: "code=1")
            return t
        }
        for line in raw.split(separator: "\n") where !line.hasPrefix("#") {
            let parts = line.split(separator: " ")
            guard let key = parts.first else { continue }
            let word = String(key), list = Array(parts.dropFirst())
            t.lists[word] = list
            if word.count == 1 {
                // 같은 한자가 여러 음에 있으면 두음이 아닌 본음을 쓴다(理 = 리).
                for item in list where t.reading[item.first!] == nil || initial(word) != word { t.reading[item.first!] = word }
            } else {
                for item in list where t.wordReading[String(item)] == nil { t.wordReading[String(item)] = word }
            }
        }
        DiagLog.info(.edit, "hanja table", detail: "words=\(t.lists.count) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
        return t
    }()
}
