import CoreGraphics
import Foundation
import PageSnapCore
import Vision

/// macOS 내장 Vision 문자 인식. 네트워크·LLM을 쓰지 않고 이 Mac에서만 처리한다.
enum TextRecognizer {
    static let languages = ["ko-KR", "en-US"]
    /// 한자 다시 읽기용 (한국어 책의 한자는 번체에 가깝다)
    static let hanjaLanguages = ["zh-Hant", "zh-Hans"]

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
            let candidates = observation.topCandidates(10)
            guard let candidate = candidates.first else { return nil }
            let b = observation.boundingBox  // 정규화, 좌하단 원점
            let fixes = hanjaReplacements(candidate: candidate, image: image)
                + missingGlyphInsertions(candidate: candidate, alternatives: Array(candidates.dropFirst()), image: image)
            return OCRLine(
                text: HanjaSupport.apply(fixes, to: candidate.string),
                box: NormalizedRect(x: Double(b.minX), y: Double(1 - b.maxY), width: Double(b.width), height: Double(b.height)),
                confidence: Double(candidate.confidence),
                color: inkColor(image, normalized: b)
            )
        }
        return OCRPage(index: index, lines: lines, pixelWidth: image.width, pixelHeight: image.height)
    }

    // MARK: - 글자색

    /// 줄 영역의 글자 픽셀 평균색. 검정·회색 글자면 nil (강조색만 EPUB에 옮긴다).
    static func inkColor(_ image: CGImage, normalized b: CGRect) -> ColorRGB? {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        let rect = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
            .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard rect.width >= 4, rect.height >= 4, let crop = image.cropping(to: rect) else { return nil }
        let k = min(1, 240 / rect.width)
        let w = max(1, Int(rect.width * k)), h = max(1, Int(rect.height * k))
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        return InkColor.estimate(rgba: pixels, width: w, height: h)
    }

    // MARK: - 한자 보정

    /// 한국어 모델은 한자를 읽지 못한다. 괄호 안의 짧은 구간(한자 병기 위치)을 잘라 한자 모델로 다시 읽고,
    /// 결과가 대부분 한자이면 바꿔 넣는다.
    static func hanjaReplacements(candidate: VNRecognizedText, image: CGImage) -> [(range: Range<String.Index>, text: String)] {
        let text = candidate.string
        let ranges = HanjaSupport.parentheticalRanges(in: text)
        guard !ranges.isEmpty else { return [] }

        var replacements: [(range: Range<String.Index>, text: String)] = []
        for range in ranges {
            guard let box = (try? candidate.boundingBox(for: range))?.boundingBox,
                  let reread = rereadHanja(image, normalized: box),
                  HanjaSupport.shouldReplace(original: String(text[range]), candidate: reread) else { continue }
            replacements.append((range: range, text: reread))
        }
        return replacements
    }

    // MARK: - 빠진 글자 복구

    /// 한국어 모델이 드문 글자("뤼순"의 "뤼" 등)를 건너뛰면 옆 글자 상자가 두 글자 폭이 된다.
    /// 그런 글자를 찾아 다른 인식 후보 → 그 자리를 다시 읽은 결과 순으로 빠진 글자를 찾아 끼워 넣는다.
    static func missingGlyphInsertions(candidate: VNRecognizedText, alternatives: [VNRecognizedText],
                                       image: CGImage) -> [(range: Range<String.Index>, text: String)] {
        let text = candidate.string
        var glyphs: [(offset: Int, char: Character, previous: Character?, width: Double)] = []
        for (offset, index) in zip(0..., text.indices) where MissingGlyph.isHangulSyllable(text[index]) {
            if let box = (try? candidate.boundingBox(for: index..<text.index(after: index)))?.boundingBox {
                let previous = index > text.startIndex ? text[text.index(before: index)] : nil
                glyphs.append((offset, text[index], previous, Double(box.width)))
            }
        }
        var insertions: [(range: Range<String.Index>, text: String)] = []
        for offset in MissingGlyph.wideGlyphOffsets(glyphs) {
            let index = text.index(text.startIndex, offsetBy: offset)
            if let x = alternatives.lazy.compactMap({ MissingGlyph.recover(alternative: $0.string, top: text, offset: offset) }).first {
                insertions.append((range: index..<index, text: x))
                continue
            }
            let next = text.index(after: index)
            guard let box = (try? candidate.boundingBox(for: index..<next))?.boundingBox,
                  let crop = cropForRecognition(image, normalized: box, padX: 0.3),
                  let reread = recognizeKorean(crop),
                  let found = MissingGlyph.recover(reread: reread, char: text[index],
                                                   previous: index > text.startIndex ? text[text.index(before: index)] : nil,
                                                   next: next < text.endIndex ? text[next] : nil) else { continue }
            let at = found.side == .before ? index : next
            insertions.append((range: at..<at, text: found.text))
        }
        return insertions
    }

    private static func recognizeKorean(_ image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ko-KR"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// 깨진 글자의 위치는 부정확하므로 좌우로 넉넉히 잘라 괄호까지 함께 읽고, 괄호 사이만 꺼낸다.
    /// 괄호가 양쪽 다 읽힌 결과를 우선하고, 없으면 좁게 자른 결과를 쓴다.
    private static func rereadHanja(_ image: CGImage, normalized box: CGRect) -> String? {
        var fallback: String?
        for padX in [1.0, 2.0, 0.3] as [CGFloat] {
            guard let crop = cropForRecognition(image, normalized: box, padX: padX),
                  let raw = recognizeHanja(crop),
                  let extracted = HanjaSupport.extractReread(raw) else { continue }
            if extracted.enclosed { return extracted.text }
            if fallback == nil || padX < 1 { fallback = extracted.text }
        }
        return fallback
    }

    /// 구간 둘레에 여백을 두고 잘라 낸다 (가로 여백 = 글자 높이 × padX). 작은 조각은 2배로 키워 인식률을 높인다.
    private static func cropForRecognition(_ image: CGImage, normalized b: CGRect, padX: CGFloat) -> CGImage? {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        var rect = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
        rect = rect.insetBy(dx: -rect.height * padX, dy: -rect.height * 0.3)
            .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard rect.width >= 4, rect.height >= 4, let cropped = image.cropping(to: rect) else { return nil }

        let scale: CGFloat = rect.height < 80 ? 2 : 1
        let margin = rect.height * scale * 0.5
        let w = Int(rect.width * scale + margin * 2), h = Int(rect.height * scale + margin * 2)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return cropped }
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(x: margin, y: margin, width: rect.width * scale, height: rect.height * scale))
        return ctx.makeImage() ?? cropped
    }

    private static func recognizeHanja(_ image: CGImage) -> String? {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = hanjaLanguages
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        return text.isEmpty ? nil : text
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
