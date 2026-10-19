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
        let original = try ImageCodec.readImage(at: url)
        // 캡처 영역이 글자에 딱 붙으면 경계에 닿은 줄 끝 글자를 잘못 읽는다("것과" → "것고", "말이" → "말0").
        // 둘레에 배경색 여백을 붙여 인식하고, 좌표는 원본 기준으로 되돌린다.
        let margin = max(24, Int((Double(original.width) * marginRatio).rounded()))
        let padded = paddedForRecognition(original, margin: margin)
        let image = padded ?? original
        let m = Double(padded == nil ? 0 : margin)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let PW = Double(image.width), PH = Double(image.height)
        let W = Double(original.width), H = Double(original.height)
        let lines: [OCRLine] = (request.results ?? []).compactMap { observation in
            let candidates = observation.topCandidates(10)
            guard let candidate = candidates.first else { return nil }
            let b = observation.boundingBox  // 여백 붙인 이미지 기준 정규화, 좌하단 원점
            let fixes = hanjaReplacements(candidate: candidate, image: image)
                + missingGlyphInsertions(candidate: candidate, alternatives: Array(candidates.dropFirst()), image: image)
                + misreadReplacements(candidate: candidate, image: image)
            return OCRLine(
                text: HanjaSupport.apply(fixes, to: candidate.string),
                box: NormalizedRect(x: (Double(b.minX) * PW - m) / W, y: ((1 - Double(b.maxY)) * PH - m) / H,
                                    width: Double(b.width) * PW / W, height: Double(b.height) * PH / H),
                confidence: Double(candidate.confidence),
                color: inkColor(image, normalized: b)
            )
        }
        return OCRPage(index: index, lines: lines, pixelWidth: original.width, pixelHeight: original.height)
    }

    /// 인식용 여백: 이미지 폭의 1.5% (본문 글자 하나보다 조금 큼). 실제 캡처로 20~120px을 비교해 가장 안정적인 값.
    static let marginRatio = 0.015

    /// 둘레에 여백을 붙인 이미지. 여백 색은 네 모서리 픽셀의 평균(배경색)이다.
    /// (쪽 전체 1.5배 확대도 비교했으나 "뤼"는 읽혀도 한자·괄호가 더 깨져 쓰지 않는다)
    static func paddedForRecognition(_ image: CGImage, margin: Int) -> CGImage? {
        let w = image.width + margin * 2, h = image.height + margin * 2
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(backgroundColor(of: image))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.draw(image, in: CGRect(x: margin, y: margin, width: image.width, height: image.height))
        return ctx.makeImage()
    }

    private static func backgroundColor(of image: CGImage) -> CGColor {
        let s = 4
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: image.width - s, y: 0),
                       CGPoint(x: 0, y: image.height - s), CGPoint(x: image.width - s, y: image.height - s)]
        var sum = (r: 0, g: 0, b: 0), n = 0
        var pixel = [UInt8](repeating: 0, count: 4)
        for c in corners {
            guard let crop = image.cropping(to: CGRect(origin: c, size: CGSize(width: s, height: s))) else { continue }
            let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
                ctx.interpolationQuality = .medium
                ctx.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return true
            }
            guard drawn else { continue }
            sum.r += Int(pixel[0]); sum.g += Int(pixel[1]); sum.b += Int(pixel[2]); n += 1
        }
        guard n > 0 else { return CGColor(gray: 1, alpha: 1) }
        return CGColor(srgbRed: CGFloat(sum.r / n) / 255, green: CGFloat(sum.g / n) / 255, blue: CGFloat(sum.b / n) / 255, alpha: 1)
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
                  let found = recognizeKoreanCandidates(crop).lazy.compactMap({
                      MissingGlyph.recover(reread: $0, char: text[index],
                                           previous: index > text.startIndex ? text[text.index(before: index)] : nil,
                                           next: next < text.endIndex ? text[next] : nil)
                  }).first else { continue }
            let at = found.side == .before ? index : next
            insertions.append((range: at..<at, text: found.text))
        }
        return insertions
    }

    /// 한글 낱말 안에 홀로 끼어든 숫자·영문("말이" → "말0")을 그 자리만 한국어 모델로 다시 읽어 바꾼다.
    static func misreadReplacements(candidate: VNRecognizedText, image: CGImage) -> [(range: Range<String.Index>, text: String)] {
        let text = candidate.string
        var result: [(range: Range<String.Index>, text: String)] = []
        for offset in MissingGlyph.misreadOffsets(in: text) {
            let index = text.index(text.startIndex, offsetBy: offset)
            let range = index..<text.index(after: index)
            guard let box = (try? candidate.boundingBox(for: range))?.boundingBox else { continue }
            let previous = text[text.index(before: index)]
            // 좁게 자르면 앞 글자가 반만 들어가 다른 글자로 읽힐 수 있어("힘이" → "일이"), 실패하면 넓게 다시 읽는다
            let fixed = ([0.3, 1.0] as [CGFloat]).lazy
                .compactMap { cropForRecognition(image, normalized: box, padX: $0) }
                .compactMap { recognizeKoreanCandidates($0).lazy.compactMap { MissingGlyph.replacement(reread: $0, previous: previous) }.first }
                .first
            guard let fixed else { continue }
            result.append((range: range, text: String(fixed)))
        }
        return result
    }

    /// 잘라 낸 조각 하나를 한국어 모델로 읽은 후보들 (1순위가 옆 글자 조각을 잘못 읽는 경우가 있어 몇 개를 본다)
    private static func recognizeKoreanCandidates(_ image: CGImage, count: Int = 3) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["ko-KR"]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return [] }
        // 조각이 여러 덩어리로 읽히면("|", "힘이") 덩어리마다 같은 순위의 후보를 이어 붙인다
        let observations = (request.results ?? []).sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            .map { $0.topCandidates(count).map(\.string) }.filter { !$0.isEmpty }
        guard !observations.isEmpty else { return [] }
        let ranks = observations.map(\.count).max() ?? 0
        return (0..<ranks).map { rank in observations.map { $0[min(rank, $0.count - 1)] }.joined(separator: " ") }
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
