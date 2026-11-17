import AppKit
import CoreGraphics
import ImageIO
import PageSnapCore
import UniformTypeIdentifiers

extension GrayFrame {
    /// CGImage를 폭 `maxWidth` 이하의 8bit 그레이스케일로 축소한다.
    init?(cgImage: CGImage, maxWidth: Int = 256) {
        let scale = min(1.0, Double(maxWidth) / Double(cgImage.width))
        let w = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let h = max(1, Int((Double(cgImage.height) * scale).rounded()))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: w,
                space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        self.init(width: w, height: h, pixels: pixels)
    }
}

extension CGImage {
    /// 정규화 영역(좌상단 원점, 0~1)을 잘라 낸다. CGImage 자르기도 좌상단 원점 픽셀 좌표를 쓴다.
    func cropped(to region: PageSnapCore.NormalizedRect) -> CGImage? {
        let r = region.pixelRect(width: width, height: height)
        return cropping(to: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
    }
}

enum ImageIOError: LocalizedError {
    case cannotCreateDestination
    case cannotWrite(URL)
    case cannotRead(URL)

    var errorDescription: String? {
        switch self {
        case .cannotCreateDestination: return "이미지 인코더를 만들 수 없습니다."
        case .cannotWrite(let url): return "이미지를 저장할 수 없습니다: \(url.lastPathComponent)"
        case .cannotRead(let url): return "이미지를 읽을 수 없습니다: \(url.lastPathComponent)"
        }
    }
}

enum ImageCodec {
    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw ImageIOError.cannotCreateDestination
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw ImageIOError.cannotWrite(url) }
    }

    static func readImage(at url: URL) throws -> CGImage {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw ImageIOError.cannotRead(url)
        }
        return image
    }

    /// JPEG로 메모리 인코딩한다.
    static func jpegData(_ image: CGImage, quality: Double) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw ImageIOError.cannotCreateDestination
        }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(dest, image, options)
        guard CGImageDestinationFinalize(dest) else { throw ImageIOError.cannotCreateDestination }
        return data as Data
    }

    /// 썸네일용 NSImage (긴 변 `maxPixel` 이하).
    static func thumbnail(at url: URL, maxPixel: Int = 400) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}
