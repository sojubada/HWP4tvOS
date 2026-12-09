// ⚠️ 2026-12-09 — 쪽 렌더에는 **쓰이지 않습니다.**
// 엔진이 애플TV 에서 RGBA 프레임을 주지 않습니다(계약서 9절). 래스터 경로가 열릴 때를
// 위해 파일은 남기지만, 파이프라인에서는 떼어냅니다. 단위 시험은 계약 해석을 지키는
// 용도로 계속 돌립니다.
import UIKit

public enum RenderDecodeError: Error, LocalizedError {
    case emptyBuffer
    case invalidDimensions(width: Int, height: Int)
    case strideTooSmall(stride: Int, minimum: Int)
    case bufferTooSmall(actual: Int, required: Int)
    case unexpectedPixelFormat(String)
    case unexpectedColorSpace(String)
    case imageCreationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyBuffer:
            return "렌더 버퍼가 비었습니다"
        case let .invalidDimensions(w, h):
            return "렌더 크기가 이상합니다 \(w)x\(h)"
        case let .strideTooSmall(stride, minimum):
            return "stride \(stride) 가 최소 \(minimum) 보다 작습니다"
        case let .bufferTooSmall(actual, required):
            return "버퍼 \(actual)바이트가 필요한 \(required)바이트보다 작습니다"
        case let .unexpectedPixelFormat(format):
            return "모르는 픽셀 모양입니다: \(format)"
        case let .unexpectedColorSpace(space):
            return "모르는 색 공간입니다: \(space)"
        case let .imageCreationFailed(reason):
            return "그림을 만들지 못했습니다: \(reason)"
        }
    }
}

/// 엔진 프레임 버퍼 → `UIImage`.
///
/// **계약을 그대로 따른다**(계약서 6절). 상류는 늘
/// `pixelFormat: "rgba8Premultiplied"` · `colorSpace: "srgb"` 를 돌려주고,
/// 줄 간격은 `width * 4` 가 아니라 **`stride`** 다.
///
/// 그래서 여기에는 PNG·PDF·SVG 분기가 없다. 그런 것이 오면 **조용히 추측하지 않고 던진다** —
/// 계약이 바뀐 것이므로 계약서를 다시 읽어야 한다. 모르는 모양을 그려 보려다
/// 기울어진 그림을 내놓는 것보다, 멈추고 숫자를 보여 주는 편이 싸다.
public enum RenderBufferDecoder {
    /// 상류가 알리는 값. 이것 말고는 받지 않는다.
    public static let expectedPixelFormat = "rgba8Premultiplied"
    public static let expectedColorSpace = "srgb"

    public static func decode(pixels: Data, frame: RhwpFrame) throws -> UIImage {
        guard !pixels.isEmpty else { throw RenderDecodeError.emptyBuffer }
        guard frame.pixelFormat == expectedPixelFormat else {
            throw RenderDecodeError.unexpectedPixelFormat(frame.pixelFormat)
        }
        guard frame.colorSpace == expectedColorSpace else {
            throw RenderDecodeError.unexpectedColorSpace(frame.colorSpace)
        }
        guard frame.width > 0, frame.height > 0 else {
            throw RenderDecodeError.invalidDimensions(width: frame.width, height: frame.height)
        }

        let minimumStride = frame.width * 4
        guard frame.stride >= minimumStride else {
            throw RenderDecodeError.strideTooSmall(stride: frame.stride, minimum: minimumStride)
        }
        let required = frame.stride * frame.height
        guard pixels.count >= required else {
            throw RenderDecodeError.bufferTooSmall(actual: pixels.count, required: required)
        }

        // RGBA8 프리멀티플라이드, 위에서 아래로. bytesPerRow 는 반드시 stride 다.
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let provider = CGDataProvider(data: pixels as CFData),
              let image = CGImage(width: frame.width,
                                  height: frame.height,
                                  bitsPerComponent: 8,
                                  bitsPerPixel: 32,
                                  bytesPerRow: frame.stride,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: info,
                                  provider: provider,
                                  decode: nil,
                                  shouldInterpolate: true,
                                  intent: .defaultIntent)
        else {
            throw RenderDecodeError.imageCreationFailed(
                "CGImage \(frame.width)x\(frame.height) stride=\(frame.stride)")
        }
        return UIImage(cgImage: image)
    }

    /// 이 프레임이 메모리에서 차지하는 바이트. 캐시 예산 계산에 쓴다.
    public static func byteCost(of frame: RhwpFrame) -> Int {
        max(1, frame.stride * frame.height)
    }
}
