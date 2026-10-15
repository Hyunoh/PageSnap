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
        guard !frames.isEmpty else { throw PDFBuildError.noPages }
        let pageScale = scale > 0 ? scale : 1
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
                        let source = try ImageCodec.readImage(at: url)
                        let pageImage = try Self.pageImage(from: source, quality: quality)
                        var box = CGRect(
                            x: 0, y: 0,
                            width: Double(source.width) / pageScale,
                            height: Double(source.height) / pageScale
                        )
                        ctx.beginPage(mediaBox: &box)
                        ctx.interpolationQuality = .high
                        ctx.draw(pageImage, in: box)
                        ctx.endPage()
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

    /// JPEG 모드는 JPEG 데이터로 만든 CGImage를 그려 PDF에 DCT 그대로 임베드되게 한다.
    private static func pageImage(from source: CGImage, quality: PDFQuality) throws -> CGImage {
        guard let q = quality.jpegQuality else { return source }
        let data = try ImageCodec.jpegData(source, quality: q)
        guard let provider = CGDataProvider(data: data as CFData),
              let jpeg = CGImage(jpegDataProviderSource: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return source
        }
        return jpeg
    }

    /// 앞쪽 최대 3장을 실제로 인코딩해 평균 크기 × 장수로 예상 용량(바이트)을 구한다.
    static func estimateSize(frames: [URL], quality: PDFQuality) async -> Int64? {
        guard !frames.isEmpty else { return nil }
        let samples = Array(frames.prefix(3))
        return await Task.detached(priority: .utility) { () -> Int64? in
            var total: Int64 = 0
            for url in samples {
                if let q = quality.jpegQuality {
                    guard let image = try? ImageCodec.readImage(at: url),
                          let data = try? ImageCodec.jpegData(image, quality: q) else { return nil }
                    total += Int64(data.count)
                } else {
                    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
                    total += size
                }
            }
            return total / Int64(samples.count) * Int64(frames.count)
        }.value
    }
}
