import CoreGraphics
import Foundation
import PageSnapCore

enum PDFBuildError: LocalizedError {
    case noPages
    case cannotCreateContext(URL)

    var errorDescription: String? {
        switch self {
        case .noPages: return "PDF에 넣을 페이지가 없습니다."
        case .cannotCreateContext(let url): return "PDF 파일을 만들 수 없습니다: \(url.path)"
        }
    }
}

/// 캡처 이미지를 페이지 단위로 PDF에 기록한다. 페이지마다 메모리를 해제하므로 수백 장도 메모리 사용량이 일정하다.
enum PDFBuilder {
    /// Kindle PDF의 기준 해상도. 화면 픽셀을 이 dpi로 보고 페이지 크기(pt)를 정한다.
    static let kindleDPI = 300.0

    /// 원본 PDF.
    /// - Parameters:
    ///   - scale: 캡처 디스플레이의 backingScaleFactor. 페이지 크기(pt) = 픽셀 / scale.
    ///   - progress: (완료 페이지 수, 전체) — 백그라운드 스레드에서 호출된다.
    static func build(
        frames: [URL],
        output: URL,
        quality: PDFQuality,
        scale: Double,
        title: String,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws {
        let pageScale = scale > 0 ? scale : 1
        try await write(frames: frames, output: output, title: title, progress: progress) { url, ctx in
            let source = try ImageCodec.readImage(at: url)
            let pageImage = try PDFBuilder.jpegBacked(source, quality: quality.jpegQuality)
            var box = CGRect(x: 0, y: 0, width: Double(source.width) / pageScale, height: Double(source.height) / pageScale)
            ctx.beginPage(mediaBox: &box)
            ctx.interpolationQuality = .high
            ctx.draw(pageImage, in: box)
            ctx.endPage()
        }
    }

    /// Kindle 최적화 PDF: 모든 쪽이 Kindle 화면 비율의 같은 크기이고, 이미지는 여백을 자르고 화면 해상도에 맞춘 흑백(또는 컬러)이다.
    static func buildKindle(
        frames: [URL],
        output: URL,
        profile: KindleProfile,
        title: String,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws {
        let pageWidth = Double(profile.width) / kindleDPI * 72
        let pageHeight = Double(profile.height) / kindleDPI * 72
        try await write(frames: frames, output: output, title: title, progress: progress) { url, ctx in
            let source = try ImageCodec.readImage(at: url)
            let processed = try KindleImageProcessor.process(source, profile: profile)
            let image = PDFBuilder.cgImage(fromJPEG: processed.jpeg) ?? processed.image
            var box = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
            ctx.beginPage(mediaBox: &box)
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(box)
            // 비율을 유지한 채 가운데 배치
            let k = min(pageWidth / Double(image.width), pageHeight / Double(image.height))
            let w = Double(image.width) * k, h = Double(image.height) * k
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: (pageWidth - w) / 2, y: (pageHeight - h) / 2, width: w, height: h))
            ctx.endPage()
        }
    }

    private static func write(
        frames: [URL],
        output: URL,
        title: String,
        progress: @escaping @Sendable (Int, Int) -> Void,
        drawPage: @escaping @Sendable (URL, CGContext) throws -> Void
    ) async throws {
        guard !frames.isEmpty else { throw PDFBuildError.noPages }
        try await Task.detached(priority: .userInitiated) {
            var defaultBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            let info = [
                kCGPDFContextTitle: title,
                kCGPDFContextCreator: "PageSnap"
            ] as CFDictionary
            guard let ctx = CGContext(output as CFURL, mediaBox: &defaultBox, info) else {
                throw PDFBuildError.cannotCreateContext(output)
            }
            do {
                for (index, url) in frames.enumerated() {
                    try Task.checkCancellation()
                    try autoreleasepool {
                        try drawPage(url, ctx)
                    }
                    progress(index + 1, frames.count)
                }
                ctx.closePDF()
            } catch {
                ctx.closePDF()
                try? FileManager.default.removeItem(at: output)
                throw error
            }
        }.value
    }

    /// JPEG 데이터로 만든 CGImage는 PDF에 재인코딩 없이(DCT 그대로) 들어간다.
    static func cgImage(fromJPEG data: Data) -> CGImage? {
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    private static func jpegBacked(_ source: CGImage, quality: Double?) throws -> CGImage {
        guard let quality else { return source }
        return cgImage(fromJPEG: try ImageCodec.jpegData(source, quality: quality)) ?? source
    }

    /// 앞쪽 최대 3장을 실제로 만들어 본 평균 크기 × 장수로 예상 용량(바이트)을 구한다.
    static func estimateSize(frames: [URL], format: OutputFormat, quality: PDFQuality, profile: KindleProfile) async -> Int64? {
        guard !frames.isEmpty, format != .textEPUB else { return nil }
        let samples = Array(frames.prefix(3))
        return await Task.detached(priority: .utility) { () -> Int64? in
            var total: Int64 = 0
            for url in samples {
                guard let image = try? ImageCodec.readImage(at: url) else { return nil }
                switch format {
                case .kindlePDF:
                    guard let out = try? KindleImageProcessor.process(image, profile: profile) else { return nil }
                    total += Int64(out.jpeg.count)
                case .originalPDF:
                    if let q = quality.jpegQuality {
                        guard let data = try? ImageCodec.jpegData(image, quality: q) else { return nil }
                        total += Int64(data.count)
                    } else {
                        total += (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
                    }
                case .textEPUB:
                    return nil
                }
            }
            return total / Int64(samples.count) * Int64(frames.count)
        }.value
    }

    /// 평균 Kindle 이미지 크기 (EPUB 용량 추정용).
    static func averageKindleImageSize(frames: [URL], profile: KindleProfile) async -> Int64? {
        await estimateSize(frames: Array(frames.prefix(3)), format: .kindlePDF, quality: .high, profile: profile)
            .map { $0 / Int64(min(3, max(frames.count, 1))) }
    }
}
