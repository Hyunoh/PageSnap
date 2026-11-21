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
        var lines = try readLines(image: padded ?? original, margin: padded == nil ? 0 : margin, original: original)
        // 원본 그대로 한 번 더 읽어, 두 판독이 다른 낱말만 문맥 없이 다시 읽어 고른다 ("루순" / "뤼순")
        if arbitrationEnabled, let padded {
            try Task.checkCancellation()
            let second = try readLines(image: original, margin: 0, original: original)
            lines = arbitrate(lines, with: second, image: padded)
        }
        lines = rereadChapterLabels(lines, original: original)
        lines = rereadYearDots(lines, original: original)
        lines = recoverListMarkers(lines, original: original)
        lines = measureStrokes(lines, original: original)
        // 그림 영역은 여기서 찾지 않는다: 줄 높이 기준을 책 전체로 잡으려면 모든 쪽 인식이 끝나야 한다 (`detectFigures`)
        return OCRPage(index: index, lines: lines.map(\.ocrLine), pixelWidth: original.width, pixelHeight: original.height)
    }

    /// 그림 영역 감지 (기본 꺼짐: 일부 값만 실측했고 표본이 7쪽뿐이라 오탐 0이 확정될 때까지 환경변수 PAGESNAP_FIGURES=1일 때만 켠다)
    static var figureDetectionEnabled: Bool { ProcessInfo.processInfo.environment["PAGESNAP_FIGURES"] == "1" }

    /// 책 전체 글자 줄 상자 높이의 중앙값 (쪽 높이 대비 비율). 줄이 하나도 없으면 nil.
    /// 쪽마다 구하면 그림 속 작은 글자 때문에 30~41px로 흔들려 같은 간격이 쪽마다 다르게 판정된다.
    static func bookLineHeight(_ pages: [OCRPage]) -> Double? {
        FigureCaptions.bookLineHeight(pages)
    }

    /// 쪽 하나의 그림 영역 감지 (도구도 같은 함수를 쓴다).
    static func figureResult(image: CGImage, page: OCRPage, lineHeight: Double?) -> FigureDetector.Result? {
        guard let frame = GrayFrame(cgImage: image, maxWidth: figureFrameWidth) else { return nil }
        return FigureDetector.analyze(frame: frame, lines: page.lines.map(\.box), lineHeight: lineHeight)
    }

    /// 모든 쪽 인식이 끝난 뒤, 책 전체 줄 높이를 기준으로 쪽마다 그림 영역과 낮은 기준 잉크 덩어리를 채운다.
    /// 원본 PNG를 다시 읽는다. 쪽마다 취소를 확인한다.
    static func detectFigures(in pages: [OCRPage], urls: [Int: URL]) throws -> [OCRPage] {
        let lineHeight = bookLineHeight(pages)
        return try pages.map { page in
            try Task.checkCancellation()
            guard let url = urls[page.index], let image = try? ImageCodec.readImage(at: url),
                  let result = figureResult(image: image, page: page, lineHeight: lineHeight) else { return page }
            var p = page
            p.figures = result.regions
            p.inkRegions = result.inkRegions
            return p
        }
    }

    /// 그림 영역을 찾을 때 쓰는 줄인 프레임의 폭 (도구의 --figures도 같은 값을 쓴다)
    static let figureFrameWidth = 1000

    /// 두 번 읽기 (진단용으로 환경변수 PAGESNAP_NO_ARBITRATION=1이면 끈다)
    static var arbitrationEnabled: Bool { ProcessInfo.processInfo.environment["PAGESNAP_NO_ARBITRATION"] == nil }

    /// 판독 한 줄: 보정까지 마친 글자, 원래 인식 후보(글자 위치 계산용), 읽은 이미지 기준 상자
    struct ReadLine {
        var ocrLine: OCRLine
        let candidate: VNRecognizedText
        /// `ocrLine.text`를 만들 때 원래 후보에 적용한 보정
        let fixes: [(range: Range<String.Index>, text: String)]
    }

    static func readLines(image: CGImage, margin: Int, original: CGImage) throws -> [ReadLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = languages
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try handler.perform([request])

        let PW = Double(image.width), PH = Double(image.height)
        let W = Double(original.width), H = Double(original.height), m = Double(margin)
        return (request.results ?? []).compactMap { observation in
            let candidates = observation.topCandidates(10)
            guard let candidate = candidates.first else { return nil }
            let b = observation.boundingBox  // 읽은 이미지 기준 정규화, 좌하단 원점
            let fixes = hanjaReplacements(candidate: candidate, image: image)
                + missingGlyphInsertions(candidate: candidate, alternatives: Array(candidates.dropFirst()), image: image)
                + misreadReplacements(candidate: candidate, image: image)
            // 영문 글자를 뺀 한글 구간으로 잰 글자 크기 (영문이 섞인 줄만). 작은 영문 괄호가 줄 전체 크기를 작게 만드는 것을 막는다
            var runEm: Double?
            if let range = KoreanRun.longestRun(in: candidate.string),
               let units = TextReconstructor.textUnits(String(candidate.string[range])),
               let part = try? candidate.boundingBox(for: range) {
                runEm = part.boundingBox.width * PW / units / H
            }
            let line = OCRLine(
                text: HanjaSupport.apply(fixes, to: candidate.string),
                box: PageSnapCore.NormalizedRect(x: (Double(b.minX) * PW - m) / W, y: ((1 - Double(b.maxY)) * PH - m) / H,
                                    width: Double(b.width) * PW / W, height: Double(b.height) * PH / H),
                confidence: Double(candidate.confidence),
                color: inkColor(image, normalized: b),
                runEm: runEm
            )
            return ReadLine(ocrLine: line, candidate: candidate, fixes: fixes)
        }
    }

    // MARK: - 연도 가운데점

    /// "1929·2000·2008"을 "19292000•2008"처럼 붙여 읽은 줄을 줄 상자째 잘라 언어 보정을 끄고 ko-KR로 다시 읽는다 (`YearDots`).
    /// 언어 보정을 켜면 결과가 매번 달라 쓸 수 없다. 1배에서 받아들일 수 없으면 2배로 한 번 더 읽는다.
    static func rereadYearDots(_ lines: [ReadLine], original: CGImage) -> [ReadLine] {
        lines.map { line in
            guard YearDots.isCandidate(line.ocrLine.text) else { return line }
            let b = line.ocrLine.box
            let box = CGRect(x: b.x, y: 1 - b.maxY, width: b.width, height: b.height)
            for scale in [1, 2] as [CGFloat] {
                guard let crop = cropForRecognition(original, normalized: box, padX: 0.3, forceScale: scale) else { continue }
                for text in recognizeCandidates(crop, languages: ["ko-KR"], count: 3, languageCorrection: false) {
                    if let fixed = YearDots.accepted(original: line.ocrLine.text, reread: text) {
                        var l = line
                        l.ocrLine.text = fixed
                        return l
                    }
                }
            }
            return line
        }
    }

    // MARK: - 빠진 목록 기호

    /// 같은 쪽 목록 기호 줄들과 높이가 비슷하고 조금 오른쪽에서 시작하는 기호 없는 줄은 기호가 빠졌을 수 있다.
    /// 기호 줄의 왼쪽 끝부터 넓게 잘라 다시 읽고, "같은 계열 기호 + 원래 글자"일 때만 기호를 붙인다 (`MarkerRecovery`).
    static func recoverListMarkers(_ lines: [ReadLine], original: CGImage) -> [ReadLine] {
        var result = lines
        let candidates = MarkerRecovery.candidates(lines: lines.map(\.ocrLine), heightToWidth: Double(original.height) / Double(original.width))
        for c in candidates {
            let b = lines[c.index].ocrLine.box
            let box = CGRect(x: c.cropLeft, y: 1 - b.maxY, width: b.maxX - c.cropLeft, height: b.height)
            guard let crop = cropForRecognition(original, normalized: box, padX: 0) else { continue }
            for text in recognizeCandidates(crop, languages: languages, count: 3) {
                if let fixed = MarkerRecovery.accepted(original: lines[c.index].ocrLine.text, reread: text, families: c.families) {
                    result[c.index].ocrLine.text = fixed
                    // 줄 왼쪽 끝을 기호 자리까지 넓힌다 (같은 목록의 다른 줄과 들여쓰기가 같아지게)
                    result[c.index].ocrLine.box.width += b.x - c.markerLeft
                    result[c.index].ocrLine.box.x = c.markerLeft
                    break
                }
            }
        }
        return result
    }

    // MARK: - 획 굵기

    /// 줄마다 원본 이미지에서 획 굵기를 잰다 (`StrokeMeter`).
    static func measureStrokes(_ lines: [ReadLine], original: CGImage) -> [ReadLine] {
        let w = original.width, h = original.height
        var gray = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &gray, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return lines }
        ctx.draw(original, in: CGRect(x: 0, y: 0, width: w, height: h))
        return lines.map { line in
            var l = line
            let b = line.ocrLine.box
            l.ocrLine.stroke = StrokeMeter.strokeWidth(
                gray: gray, width: w, height: h,
                x0: Int((b.x * Double(w)).rounded(.down)), y0: Int((b.y * Double(h)).rounded(.down)),
                x1: Int((b.maxX * Double(w)).rounded(.up)), y1: Int((b.maxY * Double(h)).rounded(.up)))
            return l
        }
    }

    // MARK: - 장 번호 띠

    /// 장 번호 띠("제장장" 등으로 잘못 읽힌 짧은 줄)의 상자만 잘라 다시 읽고, "제3장" 꼴일 때만 바꾼다 (`ChapterLabel`).
    static func rereadChapterLabels(_ lines: [ReadLine], original: CGImage) -> [ReadLine] {
        lines.map { line in
            guard ChapterLabel.isRereadCandidate(line.ocrLine.text) else { return line }
            let b = line.ocrLine.box
            // 줄 상자는 좌상단 원점, 자르기는 좌하단 원점
            let box = CGRect(x: b.x, y: 1 - b.maxY, width: b.width, height: b.height)
            for padX in [0.3, 0.6] as [CGFloat] {
                guard let crop = cropForRecognition(original, normalized: box, padX: padX) else { continue }
                for candidate in recognizeCandidates(crop, languages: languages, count: 3) {
                    if let label = ChapterLabel.accepted(candidate) {
                        var fixed = line
                        fixed.ocrLine.text = label
                        return fixed
                    }
                }
            }
            return line
        }
    }

    // MARK: - 두 판독 비교

    /// 같은 줄을 찾아, 두 판독이 다른 낱말만 잘라 문맥 없이 다시 읽고 더 가까운 쪽으로 바꾼다.
    /// - Parameter image: `primary`를 읽은 이미지 (낱말 위치는 `primary` 후보 기준)
    static func arbitrate(_ primary: [ReadLine], with secondary: [ReadLine], image: CGImage) -> [ReadLine] {
        primary.map { line in
            guard let other = secondary.max(by: { overlap($0.ocrLine.box, line.ocrLine.box) < overlap($1.ocrLine.box, line.ocrLine.box) }),
                  overlap(other.ocrLine.box, line.ocrLine.box) > 0.5,
                  other.ocrLine.text != line.ocrLine.text else { return line }
            var replacements: [(range: Range<String.Index>, text: String)] = []
            let text = line.ocrLine.text
            for wordDiff in ReadingArbiter.wordDiffs(primary: text, alternate: other.ocrLine.text) {
                guard let diff = ReadingArbiter.core(of: wordDiff) else { continue }
                // 한자는 한국어 모델로 판정할 수 없다 (한자 보정이 따로 맡는다)
                if (diff.primary + diff.alternate).unicodeScalars.contains(where: HanjaSupport.isIdeograph) { continue }
                guard let box = rawBox(of: diff, in: line),
                      let crop = cropForRecognition(image, normalized: box, padX: 0.3),
                      let reread = recognizeCandidates(crop, languages: languages, count: 1).first,
                      ReadingArbiter.prefersAlternate(reread: reread, primary: diff.primary, alternate: diff.alternate)
                else { continue }
                let lower = text.index(text.startIndex, offsetBy: diff.primaryRange.lowerBound)
                let upper = text.index(text.startIndex, offsetBy: diff.primaryRange.upperBound)
                replacements.append((range: lower..<upper, text: diff.alternate))
            }
            guard !replacements.isEmpty else { return line }
            var fixed = line
            fixed.ocrLine.text = HanjaSupport.apply(replacements, to: text)
            return fixed
        }
    }

    /// 낱말의 원래 후보 기준 위치. 보정(한자·빠진 글자)으로 글자 수가 달라졌으므로 그만큼 위치를 되돌려 찾고,
    /// 보정으로 바뀐 글자가 낱말 안에 있으면 원래 후보에서 찾을 수 없어 nil.
    private static func rawBox(of diff: ReadingArbiter.WordDiff, in line: ReadLine) -> CGRect? {
        let raw = line.candidate.string
        var shift = 0  // 보정 결과 글자 수 - 원래 글자 수 (낱말 앞쪽 보정만)
        var finalCursor = 0
        for fix in line.fixes.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
            let rawStart = raw.distance(from: raw.startIndex, to: fix.range.lowerBound)
            let rawLength = raw.distance(from: fix.range.lowerBound, to: fix.range.upperBound)
            let finalStart = rawStart + shift
            finalCursor = finalStart + fix.text.count
            if finalCursor <= diff.primaryRange.lowerBound {
                shift += fix.text.count - rawLength
            } else if finalStart < diff.primaryRange.upperBound {
                return nil
            }
        }
        let start = diff.primaryRange.lowerBound - shift
        guard start >= 0, start + diff.primary.count <= raw.count else { return nil }
        let lower = raw.index(raw.startIndex, offsetBy: start)
        let upper = raw.index(lower, offsetBy: diff.primary.count)
        guard raw[lower..<upper] == diff.primary else { return nil }
        return (try? line.candidate.boundingBox(for: lower..<upper))?.boundingBox
    }

    /// 두 상자가 겹치는 정도 (작은 쪽 면적 대비)
    private static func overlap(_ a: PageSnapCore.NormalizedRect, _ b: PageSnapCore.NormalizedRect) -> Double {
        let w: Double = min(a.maxX, b.maxX) - max(a.x, b.x)
        let h: Double = min(a.maxY, b.maxY) - max(a.y, b.y)
        guard w > 0, h > 0 else { return 0 }
        let smaller: Double = min(a.width * a.height, b.width * b.height)
        return w * h / max(smaller, 1e-9)
    }

    /// 인식용 여백: 이미지 폭의 1.5% (본문 글자 하나보다 조금 큼). 실제 캡처로 20~120px을 비교해 가장 안정적인 값.
    static let marginRatio = 0.015

    /// 둘레에 여백을 붙인 이미지. 여백 색은 네 모서리 픽셀의 평균(배경색)이다.
    /// (쪽 전체 확대는 쓰지 않는다: Vision이 내부에서 정해진 크기로 다시 줄여 처리하므로 0.5~2배 모두 처리 시간이 같고
    ///  정보가 늘지 않는다. 결과가 흔들릴 뿐이라 "뤼"가 읽히는 대신 한자·괄호가 깨지는 곳이 생긴다)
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
        recognizeCandidates(image, languages: ["ko-KR"], count: count)
    }

    private static func recognizeCandidates(_ image: CGImage, languages: [String], count: Int, languageCorrection: Bool = true) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = languageCorrection
        request.recognitionLanguages = languages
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
    private static func cropForRecognition(_ image: CGImage, normalized b: CGRect, padX: CGFloat, forceScale: CGFloat? = nil) -> CGImage? {
        let W = CGFloat(image.width), H = CGFloat(image.height)
        var rect = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
        rect = rect.insetBy(dx: -rect.height * padX, dy: -rect.height * 0.3)
            .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        guard rect.width >= 4, rect.height >= 4, let cropped = image.cropping(to: rect) else { return nil }

        let scale: CGFloat = forceScale ?? (rect.height < 80 ? 2 : 1)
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
            let sorted = results.sorted { $0.index < $1.index }
            // 기준값 실측이 끝날 때까지 기본 꺼짐 (PAGESNAP_FIGURES=1일 때만)
            guard figureDetectionEnabled else { return sorted }
            return try detectFigures(in: sorted, urls: Dictionary(uniqueKeysWithValues: items.map { ($0.index, $0.url) }))
        }
    }
}
