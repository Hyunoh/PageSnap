import CoreGraphics
import CoreImage
import Foundation
import PageSnapCore

enum KindleImageError: LocalizedError {
    case renderFailed

    var errorDescription: String? { "Kindle용 이미지를 만들 수 없습니다." }
}

/// 캡처 이미지를 Kindle 화면에 맞게 다듬는다.
/// 여백 제거 → 화면 크기에 비율 맞춤 → 선명도 보정 → (흑백 기기) 대비 보정 → JPEG
enum KindleImageProcessor {
    struct Output {
        let image: CGImage
        let jpeg: Data
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    static func process(_ source: CGImage, profile: KindleProfile, jpegQuality: Double = 0.8, cropMargins: Bool = true) throws -> Output {
        let cropped = cropMargins ? cropToContent(source) : source
        let fit = profile.fittedSize(width: cropped.width, height: cropped.height)
        let resized = try render(cropped, width: fit.width, height: fit.height, color: profile.isColor)
        let sharpened = sharpen(resized) ?? resized
        let final = profile.isColor ? sharpened : (grayWithLevels(sharpened) ?? sharpened)
        let jpeg = try ImageCodec.jpegData(final, quality: jpegQuality)
        return Output(image: final, jpeg: jpeg)
    }

    /// 쪽에서 잘라 낸 그림 하나를 다듬는다. 쪽 이미지와 달리 여백을 자르지 않고, 확대하지 않는다.
    /// 기기 화면(`profile.width`×`profile.height`)보다 클 때만 비율을 유지해 줄인다.
    static func processFigure(_ source: CGImage, profile: KindleProfile, jpegQuality: Double = 0.8) throws -> Output {
        let fits = source.width <= profile.width && source.height <= profile.height
        let size = fits ? (width: source.width, height: source.height)
            : profile.fittedSize(width: source.width, height: source.height)
        let resized = try render(source, width: size.width, height: size.height, color: profile.isColor)
        let sharpened = sharpen(resized) ?? resized
        let final = profile.isColor ? sharpened : (grayWithLevels(sharpened) ?? sharpened)
        let jpeg = try ImageCodec.jpegData(final, quality: jpegQuality)
        return Output(image: final, jpeg: jpeg)
    }

    /// 여백(배경색) 부분을 잘라 낸다. 감지에 실패하면 원본 그대로.
    static func cropToContent(_ source: CGImage) -> CGImage {
        guard let small = GrayFrame(cgImage: source, maxWidth: 400),
              let rect = ContentBounds.detect(in: small) else { return source }
        let k = Double(source.width) / Double(small.width)
        let r = rect.scaled(by: k)
        let x = max(0, r.x), y = max(0, r.y)
        let crop = CGRect(x: x, y: y, width: min(r.width, source.width - x), height: min(r.height, source.height - y))
        guard crop.width >= 16, crop.height >= 16 else { return source }
        return source.cropping(to: crop) ?? source
    }

    private static func render(_ image: CGImage, width: Int, height: Int, color: Bool) throws -> CGImage {
        let space = color ? (CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()) : CGColorSpaceCreateDeviceGray()
        let info = color ? CGImageAlphaInfo.noneSkipLast.rawValue : CGImageAlphaInfo.none.rawValue
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: info) else { throw KindleImageError.renderFailed }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(rect)
        ctx.interpolationQuality = .high
        ctx.draw(image, in: rect)
        guard let out = ctx.makeImage() else { throw KindleImageError.renderFailed }
        return out
    }

    /// 축소로 흐려진 글자 윤곽을 살린다.
    private static func sharpen(_ image: CGImage) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.applyingFilter("CIUnsharpMask", parameters: [
            kCIInputRadiusKey: 1.2,
            kCIInputIntensityKey: 0.6
        ])
        return ciContext.createCGImage(output, from: input.extent)
    }

    /// 흑백으로 바꾸며 레벨을 보정한다: 옅은 회색 배경은 흰색으로, 글자는 더 진하게.
    static func grayWithLevels(_ image: CGImage, black: Double = 25, white: Double = 235) -> CGImage? {
        let w = image.width, h = image.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let base = ctx.data else { return nil }
        let pixels = base.bindMemory(to: UInt8.self, capacity: ctx.bytesPerRow * h)
        var lut = [UInt8](repeating: 0, count: 256)
        for v in 0..<256 {
            let t = (Double(v) - black) / (white - black) * 255
            lut[v] = UInt8(min(255, max(0, t.rounded())))
        }
        for row in 0..<h {
            let start = row * ctx.bytesPerRow
            for x in 0..<w {
                pixels[start + x] = lut[Int(pixels[start + x])]
            }
        }
        return ctx.makeImage()
    }
}
