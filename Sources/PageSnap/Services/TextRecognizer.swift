import CoreGraphics
import Foundation
import PageSnapCore
import Vision

/// macOS 내장 Vision 문자 인식. 네트워크·LLM을 쓰지 않고 이 Mac에서만 처리한다.
enum TextRecognizer {
    static let languages = ["ko-KR", "en-US"]

    static func recognize(url: URL, index: Int) throws -> OCRPage {
        try Task.checkCancellation()
        let image = try ImageCodec.readImage(at: url)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let lines: [OCRLine] = (request.results ?? []).compactMap { observation in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let b = observation.boundingBox  // 정규화, 좌하단 원점
            return OCRLine(
                text: candidate.string,
                box: NormalizedRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height)),
                confidence: Double(candidate.confidence)
            )
        }
        return OCRPage(index: index, lines: lines, pixelWidth: image.width, pixelHeight: image.height)
    }

    /// 여러 쪽을 동시에 2쪽씩 인식한다. 결과는 쪽 순서대로 돌려준다.
    /// - Parameter progress: (완료 쪽 수, 전체) — 백그라운드에서 호출된다.
    static func recognizeAll(
        _ items: [(index: Int, url: URL)],
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws -> [OCRPage] {
        let total = items.count
        let concurrency = 2
        return try await withThrowingTaskGroup(of: OCRPage.self) { group in
            var next = 0
            var done = 0
            var results: [OCRPage] = []
            results.reserveCapacity(total)

            while next < min(concurrency, total) {
                let item = items[next]
                group.addTask { try TextRecognizer.recognize(url: item.url, index: item.index) }
                next += 1
            }
            while let page = try await group.next() {
                results.append(page)
                done += 1
                progress(done, total)
                try Task.checkCancellation()
                if next < total {
                    let item = items[next]
                    group.addTask { try TextRecognizer.recognize(url: item.url, index: item.index) }
                    next += 1
                }
            }
            return results.sorted { $0.index < $1.index }
        }
    }
}
