import Foundation
import PageSnapCore

/// 재구성한 책을 EPUB 파일로 저장한다.
/// 본문은 텍스트로, 이미지로 지정한 쪽과 표지는 Kindle 해상도의 이미지로 넣는다.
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

            var images: [Int: Data] = [:]
            for (i, page) in targets.enumerated() {
                try Task.checkCancellation()
                guard let url = frames[page] else { continue }
                try autoreleasepool {
                    let source = try ImageCodec.readImage(at: url)
                    images[page] = try KindleImageProcessor.process(source, profile: profile).jpeg
                }
                progress(i + 1, targets.count + 1)
            }

            let cover = coverPage.flatMap { page in images[page].map { EPUBBuilder.Image(page: page, data: $0) } }
            let builder = EPUBBuilder(document: document, images: images, cover: cover)
            let data = try builder.archive()
            try data.write(to: output, options: .atomic)
            progress(targets.count + 1, targets.count + 1)
            return Int64(data.count)
        }.value
    }
}
