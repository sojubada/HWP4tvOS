import Foundation

/// 문서 형식. **확장자가 아니라 파일 머리글로** 판정한다(설계 2.1절).
///
/// 0단계 왕복 시험에서 `.hwp` 확장자를 가진 HWP 3.0 파일이 실제로 있었고(`SO-SUEOP.hwp`),
/// 그것을 hwp5 로 오판해 저장하면 글자를 잃는다(15건 전멸, 176자 → 94자).
public enum HwpDocumentFormat: String, Equatable, Sendable {
    case hwpx
    case hwp5
    case hwp3
    case hml
    case unknown

    /// HWP 3.0 은 **영구** 읽기 전용이다. 단계와 무관하다.
    public var isPermanentlyReadOnly: Bool { self == .hwp3 }

    /// 원본 형식 그대로 저장할 수 있는가.
    /// - Parameter enableBinaryHwpSave: hwp5·hml 저장은 6단계에 열린다.
    public func allowsDirectSave(enableBinaryHwpSave: Bool) -> Bool {
        switch self {
        case .hwpx:            return true
        case .hwp5, .hml:      return enableBinaryHwpSave
        case .hwp3, .unknown:  return false
        }
    }

    /// 엔진에 보낼 저장 형식. HWP 3.0·hml 은 hwpx 로만 피난한다.
    public var engineSaveFormat: RhwpSaveFormat {
        switch self {
        case .hwp5: return .hwp
        default:    return .hwpx
        }
    }

    public var readOnlyBannerText: String? {
        switch self {
        case .hwp3:    return "읽기 전용 — 고치려면 hwpx 사본으로 저장하십시오"
        case .unknown: return "알 수 없는 문서 형식"
        default:       return nil
        }
    }
}

public enum HwpFormatDetector {
    private static let cfbMagic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    private static let zipMagic: [UInt8] = [0x50, 0x4B, 0x03, 0x04]
    private static let hwp3Prefix = Array("HWP Document File V3".utf8)

    /// 앞 512바이트만 본다. 더 읽을 이유가 없고, 큰 문서를 `mmap` 해 두고 쓰기 때문이다.
    public static func detect(data: Data) -> HwpDocumentFormat {
        guard !data.isEmpty else { return .unknown }
        let bytes = [UInt8](data.prefix(min(data.count, 512)))

        // ① HWP 3.0 — 가장 먼저 본다. 이것을 놓치면 글자를 잃는다.
        if bytes.count >= hwp3Prefix.count,
           Array(bytes.prefix(hwp3Prefix.count)) == hwp3Prefix {
            return .hwp3
        }

        // ② HWP 5.0 — OLE2 복합 문서
        if bytes.count >= cfbMagic.count,
           Array(bytes.prefix(cfbMagic.count)) == cfbMagic {
            return .hwp5
        }

        // ③ HWPX — ZIP. hwpx 는 mimetype 이 첫 항목·무압축이어야 하므로 앞부분에 나타난다.
        //    ZIP 이지만 hwpx 가 아닐 수도 있어 mimetype 을 확인하고, 없으면 unknown 으로 둔다.
        //    (여기서 hwpx 라고 단정하면 docx·xlsx 를 열려다 엔진에서 깨진다.)
        if bytes.count >= zipMagic.count,
           Array(bytes.prefix(zipMagic.count)) == zipMagic {
            if let ascii = String(bytes: bytes, encoding: .isoLatin1),
               ascii.contains("hwp+zip") || ascii.contains("Contents/") || ascii.contains("mimetype") {
                return .hwpx
            }
            return .unknown
        }

        // ④ HML — XML
        if let text = String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("<?xml") || trimmed.hasPrefix("<HWPML"), trimmed.contains("HWPML") {
                return .hml
            }
        }

        return .unknown
    }
}
