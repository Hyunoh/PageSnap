import Foundation
import PageSnapCore

/// 재구성한 책을 EPUB 파일로 저장한다.
/// 본문은 텍스트로, 이미지로 지정한 쪽·표지·쪽에서 잘라 낸 그림은 Kindle 해상도의 이미지로 넣는다.
enum EPUBExporter {
    /// - Parameters:
    ///   - frames: 캡처 번호 → 원본 이미지 파일
    ///   - coverPage: 표지로 쓸 캡처 번호 (보통 포함 범위의 첫 쪽)
    ///   - progress: (처리한 이미지 수, 전체) — 백그라운드에서 호출된다.
    /// - Returns: 저장한 파일 크기(바이트)
    static func export(
        document: BookDocument,
        frames: [Int: URL],
        coverPage: Int?,
        profile: KindleProfile,
        output: URL,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> Int64 {
        try await Task.detached(priority: .userInitiated) {
            let imagePages = Array(Set(document.blocks.filter { $0.kind == .image }.map(\.page))).sorted()
            var targets = imagePages
            if let coverPage, !imagePages.contains(coverPage) { targets.append(coverPage) }

            // 쪽에서 잘라 낼 그림 (쪽별로 묶어 같은 원본은 한 번만 읽는다)
            let figureBlocks = document.blocks.filter { $0.kind == .figure && $0.region != nil }
            let figuresByPage = Dictionary(grouping: figureBlocks, by: \.page)
            let imageTargets = Set(targets)
            let pagesToRead = imageTargets.union(figuresByPage.keys).sorted()
            let total = targets.count + figureBlocks.count + 1

            var images: [Int: Data] = [:]
            var figures: [FigureKey: Data] = [:]
            var done = 0
            for page in pagesToRead {
                try Task.checkCancellation()
                guard let url = frames[page] else { continue }
                try autoreleasepool {
                    let source = try ImageCodec.readImage(at: url)
                    if imageTargets.contains(page) {
                        images[page] = try KindleImageProcessor.process(source, profile: profile).jpeg
                        done += 1
                        progress(done, total)
                    }
                    for block in figuresByPage[page] ?? [] {
                        guard let key = block.figureKey, let region = block.region,
                              let crop = source.cropped(to: region) else { continue }
                        figures[key] = try KindleImageProcessor.processFigure(crop, profile: profile).jpeg
                        done += 1
                        progress(done, total)
                    }
                }
            }

            let cover = coverPage.flatMap { page in images[page].map { EPUBBuilder.Image(page: page, data: $0) } }
            let builder = EPUBBuilder(document: document, images: images, cover: cover, figures: figures)
            let data = try builder.archive()
            try data.write(to: output, options: .atomic)
            progress(total, total)
            return Int64(data.count)
        }.value
    }
}
