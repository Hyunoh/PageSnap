import Foundation

/// 인식된 줄의 역할.
public enum LineRole: String, Sendable, Equatable {
    case body
    case heading
    /// 쪽마다 반복되는 머리글·꼬리글 (지움)
    case runningHeader
    /// 쪽 번호 (지움)
    case pageNumber

    public var isRemoved: Bool { self == .runningHeader || self == .pageNumber }
}

public struct AnalyzedLine: Sendable, Equatable {
    public var text: String
    public var box: NormalizedRect
    public var confidence: Double
    public var role: LineRole
}

public enum PageBlockKind: String, Sendable, Equatable {
    case heading
    case paragraph
}

/// 한 쪽 안에서 재구성한 제목 또는 문단.
public struct PageBlock: Sendable, Equatable {
    public var kind: PageBlockKind
    public var text: String
    /// 앞 쪽 마지막 문단에 이어 붙는다.
    public var continuesFromPrevious = false
    /// 다음 쪽 첫 문단이 여기에 이어 붙는다.
    public var continuesToNext = false

    public init(kind: PageBlockKind, text: String, continuesFromPrevious: Bool = false, continuesToNext: Bool = false) {
        self.kind = kind
        self.text = text
        self.continuesFromPrevious = continuesFromPrevious
        self.continuesToNext = continuesToNext
    }
}

/// 쪽별 재구성 결과 (미리보기에 그대로 보여 준다).
public struct PageAnalysis: Sendable, Equatable {
    public var index: Int
    /// 위에서 아래 순서의 모든 줄 (지운 줄 포함)
    public var lines: [AnalyzedLine]
    public var blocks: [PageBlock]
    /// 본문·제목 글자 수 (공백 제외)
    public var charCount: Int
    public var meanConfidence: Double
    /// 이미지로 넣기를 권하는 이유. nil이면 텍스트로 충분하다.
    public var imageSuggestion: String?

    public var suggestsImage: Bool { imageSuggestion != nil }
    /// 첫 문단이 들여쓰기로 시작하는지 (쪽 경계 이어 붙이기 판단용)
    var firstParagraphIndented = true
}

/// OCR 결과(줄과 위치)를 책 구조(제목·문단)로 재구성한다. LLM 없이 위치와 크기만으로 판단한다.
public struct TextReconstructor: Sendable {
    public struct Options: Sendable, Equatable {
        /// 쪽 위·아래에서 머리글·쪽 번호를 찾는 영역 비율
        public var marginZone = 0.10
        /// 이 비율 이상의 쪽에서 반복되면 머리글로 본다
        public var repeatRatio = 0.3
        /// 본문 줄 높이 대비 이 배수 이상이면 제목 후보
        public var headingScale = 1.35
        public var maxHeadingLength = 40
        /// 글자가 이보다 적으면 이미지로 넣기를 권한다
        public var minChars = 40
        public var minConfidence = 0.5
        /// 줄 사이 빈 공간이 쪽 높이의 이 비율을 넘으면 그림이 있다고 본다
        public var figureGap = 0.3

        public init() {}
    }

    public var options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    // MARK: - 분석

    public func analyze(_ pages: [OCRPage]) -> [PageAnalysis] {
        let merged = pages.map { page -> OCRPage in
            var p = page
            p.lines = Self.mergeFragments(page.lines)
            return p
        }
        let repeatedKeys = repeatedMarginKeys(merged)
        let roled = merged.map { page in
            page.lines.map { line -> AnalyzedLine in
                AnalyzedLine(text: line.text, box: line.box, confidence: line.confidence,
                             role: marginRole(line, repeatedKeys: repeatedKeys) ?? .body)
            }
        }
        let metrics = Metrics(pages: roled)

        var result: [PageAnalysis] = []
        for (page, lines) in zip(merged, roled) {
            result.append(analyzePage(page, lines: lines, metrics: metrics))
        }
        linkAcrossPages(&result)
        return result
    }

    // MARK: 줄 조각 합치기

    /// 같은 높이에 있는 조각(한 줄이 여러 개로 인식된 경우)을 한 줄로 합치고 위→아래로 정렬한다.
    static func mergeFragments(_ lines: [OCRLine]) -> [OCRLine] {
        let cleaned = lines
            .map { var l = $0; l.text = l.text.trimmingCharacters(in: .whitespacesAndNewlines); return l }
            .filter { !$0.text.isEmpty }
            .sorted { $0.box.midY < $1.box.midY }
        var groups: [[OCRLine]] = []
        for line in cleaned {
            if let last = groups.last?.last,
               abs(last.box.midY - line.box.midY) < 0.5 * min(last.box.height, line.box.height) {
                groups[groups.count - 1].append(line)
            } else {
                groups.append([line])
            }
        }
        return groups.map { group in
            let parts = group.sorted { $0.box.x < $1.box.x }
            guard parts.count > 1 else { return parts[0] }
            let minX = parts.map(\.box.x).min()!
            let minY = parts.map(\.box.y).min()!
            let maxX = parts.map(\.box.maxX).max()!
            let maxY = parts.map(\.box.maxY).max()!
            let totalChars = parts.reduce(0) { $0 + $1.text.count }
            let confidence = parts.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) } / Double(max(totalChars, 1))
            return OCRLine(
                text: parts.map(\.text).joined(separator: " "),
                box: NormalizedRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
                confidence: confidence
            )
        }
    }

    // MARK: 머리글·쪽 번호

    private func inMarginZone(_ line: OCRLine) -> Bool {
        line.box.midY < options.marginZone || line.box.midY > 1 - options.marginZone
    }

    static func isPageNumber(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        let patterns = [
            #"^[-–—·\s]*\d{1,4}[-–—·\s]*$"#,          // 12, - 12 -, — 12 —
            #"^\d{1,4}\s*/\s*\d{1,4}$"#,              // 12 / 300
            #"^[pP](\.|age)?\s*\d{1,4}$"#,            // p.12, Page 12
            #"^\d{1,4}\s*쪽$"#                         // 12쪽
        ]
        return patterns.contains { t.range(of: $0, options: .regularExpression) != nil }
    }

    /// 숫자·공백·문장부호를 지운 비교용 키.
    static func marginKey(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter { CharacterSet.letters.contains($0) }.map(Character.init))
    }

    private func repeatedMarginKeys(_ pages: [OCRPage]) -> Set<String> {
        var counts: [String: Int] = [:]
        for page in pages {
            let keys = Set(page.lines.filter(inMarginZone).map { Self.marginKey($0.text) }.filter { !$0.isEmpty })
            for key in keys { counts[key, default: 0] += 1 }
        }
        let threshold = max(2, Int((Double(pages.count) * options.repeatRatio).rounded(.up)))
        return Set(counts.filter { $0.value >= threshold }.map(\.key))
    }

    private func marginRole(_ line: OCRLine, repeatedKeys: Set<String>) -> LineRole? {
        guard inMarginZone(line) else { return nil }
        if Self.isPageNumber(line.text) { return .pageNumber }
        let key = Self.marginKey(line.text)
        if key.isEmpty { return .pageNumber }
        if repeatedKeys.contains(key) { return .runningHeader }
        return nil
    }

    // MARK: 책 전체 기준값

    struct Metrics {
        /// 본문 줄 높이 중앙값 (쪽 높이 비율)
        let lineHeight: Double
        /// 같은 문단 안 줄 사이 빈 공간 중앙값
        let lineGap: Double

        init(pages: [[AnalyzedLine]]) {
            let body = pages.map { $0.filter { $0.role == .body } }
            let heights = body.flatMap { $0.map(\.box.height) }
            let h = Self.median(heights) ?? 0.02
            var gaps: [Double] = []
            for lines in body where lines.count > 1 {
                for (a, b) in zip(lines, lines.dropFirst()) {
                    let gap = b.box.y - a.box.maxY
                    if gap > 0, gap < 2.5 * h { gaps.append(gap) }
                }
            }
            lineHeight = h
            lineGap = Self.median(gaps) ?? h * 0.6
        }

        static func median(_ values: [Double]) -> Double? {
            guard !values.isEmpty else { return nil }
            let s = values.sorted()
            return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
        }
    }

    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let i = min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))
        return s[i]
    }

    // MARK: 쪽 재구성

    private func analyzePage(_ page: OCRPage, lines input: [AnalyzedLine], metrics: Metrics) -> PageAnalysis {
        var lines = input
        // 제목: 본문보다 확실히 큰 짧은 줄
        for i in lines.indices where lines[i].role == .body {
            if lines[i].box.height >= options.headingScale * metrics.lineHeight,
               lines[i].text.count <= options.maxHeadingLength {
                lines[i].role = .heading
            }
        }

        let content = lines.filter { !$0.role.isRemoved }
        let bodyLines = content.filter { $0.role == .body }
        let leftMargin = Self.percentile(bodyLines.map(\.box.x), 0.1) ?? 0
        let rightEdge = Self.percentile(bodyLines.map(\.box.maxX), 0.9) ?? 1
        let textWidth = max(rightEdge - leftMargin, 0.01)
        // 1글자(1em) 너비를 가로 정규화 단위로
        let em = metrics.lineHeight * page.heightToWidth

        var blocks: [PageBlock] = []
        var current: String?
        var previous: AnalyzedLine?
        var firstParagraphIndented = true
        var isFirstParagraph = true

        func flush() {
            if let text = current { blocks.append(PageBlock(kind: .paragraph, text: text)) }
            current = nil
        }

        for line in content {
            if line.role == .heading {
                flush()
                if let last = blocks.last, last.kind == .heading, previous?.role == .heading {
                    // 두 줄짜리 제목
                    blocks[blocks.count - 1].text += " " + line.text
                } else if blocks.count == 1, blocks[0].kind == .paragraph, blocks[0].text.count <= 12,
                          !Self.endsSentence(blocks[0].text) {
                    // "1장" 같은 작은 장 번호 + 큰 제목 → 하나의 제목
                    blocks[0] = PageBlock(kind: .heading, text: blocks[0].text + " " + line.text)
                } else {
                    blocks.append(PageBlock(kind: .heading, text: line.text))
                }
                previous = line
                continue
            }

            let indented = line.box.x - leftMargin > 0.7 * em
            var startsParagraph = current == nil
            if let prev = previous, current != nil {
                let gap = line.box.y - prev.box.maxY
                let prevShort = prev.box.maxX < rightEdge - 0.12 * textWidth
                if gap > metrics.lineGap + 0.6 * metrics.lineHeight
                    || indented
                    || (prevShort && Self.endsSentence(prev.text)) {
                    startsParagraph = true
                }
            }
            if startsParagraph {
                flush()
                current = line.text
                if isFirstParagraph {
                    firstParagraphIndented = indented
                    isFirstParagraph = false
                }
            } else {
                current = Self.join(current ?? "", line.text)
            }
            previous = line
        }
        flush()

        let charCount = content.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
        let totalChars = input.reduce(0) { $0 + $1.text.count }
        let meanConfidence = input.isEmpty ? 0
            : input.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) } / Double(max(totalChars, 1))

        var analysis = PageAnalysis(
            index: page.index,
            lines: lines,
            blocks: blocks,
            charCount: charCount,
            meanConfidence: meanConfidence,
            imageSuggestion: imageSuggestion(content: content, charCount: charCount, confidence: meanConfidence)
        )
        analysis.firstParagraphIndented = firstParagraphIndented
        return analysis
    }

    private func imageSuggestion(content: [AnalyzedLine], charCount: Int, confidence: Double) -> String? {
        if content.isEmpty { return "인식된 글자 없음" }
        if charCount < options.minChars { return "글자 \(charCount)자 · 표지나 그림 쪽으로 보임" }
        if confidence < options.minConfidence {
            return "인식 신뢰도 낮음 (\(String(format: "%.2f", confidence)))"
        }
        let largestGap = zip(content, content.dropFirst()).map { $1.box.y - $0.box.maxY }.max() ?? 0
        if largestGap > options.figureGap { return "그림이 쪽의 큰 부분을 차지함" }
        return nil
    }

    // MARK: 쪽 경계

    private func linkAcrossPages(_ pages: inout [PageAnalysis]) {
        guard pages.count > 1 else { return }
        for i in 1..<pages.count {
            let prev = pages[i - 1]
            guard pages[i].index == prev.index + 1,
                  let first = pages[i].blocks.first, first.kind == .paragraph,
                  !pages[i].firstParagraphIndented,
                  let last = prev.blocks.last, last.kind == .paragraph,
                  !Self.endsSentence(last.text) else { continue }
            pages[i].blocks[0].continuesFromPrevious = true
            pages[i - 1].blocks[prev.blocks.count - 1].continuesToNext = true
        }
    }

    // MARK: 문자열 규칙

    static let sentenceEnders: Set<Character> = [".", "?", "!", "…", "。", "\"", "”", "’", "'", "」", "』", ")", "]", "»", ":", "》"]

    /// 문장이 끝났는지 (종결 부호로 끝나는지).
    public static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespaces).last else { return true }
        return sentenceEnders.contains(last)
    }

    /// 줄을 이어 붙인다. 영문 하이픈 줄바꿈은 하이픈을 지우고 붙이고, 그 밖에는 공백으로 잇는다.
    public static func join(_ a: String, _ b: String) -> String {
        let left = a.trimmingCharacters(in: .whitespaces)
        let right = b.trimmingCharacters(in: .whitespaces)
        if left.isEmpty { return right }
        if right.isEmpty { return left }
        if left.hasSuffix("-"), left.count >= 2 {
            let beforeHyphen = left[left.index(left.endIndex, offsetBy: -2)]
            if beforeHyphen.isASCII, beforeHyphen.isLetter, let first = right.first, first.isASCII, first.isLowercase {
                return String(left.dropLast()) + right
            }
        }
        return left + " " + right
    }
}
