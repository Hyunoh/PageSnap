import Foundation

/// 인식된 줄의 역할.
public enum LineRole: String, Sendable, Equatable {
    case body
    /// 본문보다 큰 글씨 (제목 후보)
    case heading
    /// 큰 글씨 여러 줄로 된 제사·인용문
    case quote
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
    public var color: RGBColor?
}

/// 원문 조판에서 감지한 블록 종류.
public enum PageBlockKind: String, Sendable, Equatable {
    case heading
    case paragraph
    /// 큰 글씨 여러 줄의 제사·인용문 (줄바꿈·연 유지, 목차 제외)
    case epigraph
    /// 왼쪽이 통째로 들여 쓰인 인용 단락
    case blockquote
    /// 장면 전환 기호 (*, ⁂, ◆ …)
    case scene
    /// 쪽 아래 작은 글씨 각주
    case footnote
    /// 목록 항목 (•, 1., ①, 가. …)
    case listItem
}

/// 한 쪽 안에서 재구성한 블록.
public struct PageBlock: Sendable, Equatable {
    public var kind: PageBlockKind
    /// 줄바꿈을 유지할 곳은 `\n`, 연(빈 줄)은 `\n\n`
    public var text: String
    public var style: BlockStyle
    /// 제목 단계: 2 = 장, 3 = 절
    public var headingLevel: Int
    /// 앞 쪽 마지막 문단에 이어 붙는다.
    public var continuesFromPrevious = false
    /// 다음 쪽 첫 문단이 여기에 이어 붙는다.
    public var continuesToNext = false
    /// 제목 단계를 정할 때 쓰는 글자 높이
    var measure: Double = 0

    public init(kind: PageBlockKind, text: String, style: BlockStyle = .plain, headingLevel: Int = 2,
                continuesFromPrevious: Bool = false, continuesToNext: Bool = false) {
        self.kind = kind
        self.text = text
        self.style = style
        self.headingLevel = headingLevel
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
}

/// OCR 결과(줄의 위치·크기·색)를 책 구조로 재구성한다. LLM 없이 조판 규칙만으로 판단한다.
///
/// 감지하는 편집 기법: 첫 줄 들여쓰기, 문단 사이 빈 줄, 의도적 줄바꿈, 가운데·오른쪽 정렬, 블록 인용,
/// 제사(큰 글씨 인용문), 제목 2단계, 작은 글씨, 각주, 목록, 장면 전환 기호, 강조색.
public struct TextReconstructor: Sendable {
    public struct Options: Sendable, Equatable {
        /// 쪽 위·아래에서 머리글·쪽 번호를 찾는 영역 비율
        public var marginZone = 0.10
        /// 이 비율 이상의 쪽에서 반복되면 머리글로 본다
        public var repeatRatio = 0.3
        /// 본문 줄 높이 대비 이 배수 이상이면 큰 글씨(제목·제사)
        public var headingScale = 1.35
        public var maxHeadingLength = 40
        /// 큰 글씨가 이 줄 수 이상 이어지면 제목이 아니라 인용문
        public var epigraphMinLines = 3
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
                             role: marginRole(line, repeatedKeys: repeatedKeys) ?? .body, color: line.color)
            }
        }
        let metrics = Metrics(pages: roled)

        var result: [PageAnalysis] = []
        for (page, lines) in zip(merged, roled) {
            result.append(analyzePage(page, lines: lines, metrics: metrics))
        }
        assignHeadingLevels(&result)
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
                confidence: confidence,
                color: parts.first { $0.color != nil }?.color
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
        // 장식 기호만 있는 줄(장면 전환)은 지우지 않는다
        if Self.isSceneBreakText(line.text) { return nil }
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

        /// 이 이상이면 새 문단
        var paragraphGap: Double { lineGap + 0.6 * lineHeight }
        /// 이 이상이면 빈 줄(문단 사이 여백)
        var blankLineGap: Double { lineGap + 1.5 * lineHeight }
    }

    static func percentile(_ values: [Double], _ p: Double) -> Double? {
        guard !values.isEmpty else { return nil }
        let s = values.sorted()
        let i = min(s.count - 1, max(0, Int((Double(s.count - 1) * p).rounded())))
        return s[i]
    }

    // MARK: 줄 특징

    /// 쪽 안에서 본 한 줄의 조판 특징.
    struct LineInfo {
        let line: AnalyzedLine
        /// 본문 왼쪽 여백에서 들여 쓴 정도 (글자 수, em)
        let indent: Double
        /// 본문 너비 대비 왼쪽·오른쪽 빈 공간 비율
        let leftGap: Double
        let rightGap: Double
        /// 본문 줄 높이 대비 이 줄 높이
        let size: Double
        /// 앞 줄과의 빈 공간 (쪽 첫 줄이면 nil)
        let gapBefore: Double?

        var text: String { line.text }
        var centered: Bool { leftGap > 0.08 && rightGap > 0.08 && abs(leftGap - rightGap) < 0.05 }
        var rightAligned: Bool { rightGap < 0.03 && leftGap > 0.3 }
        var isShort: Bool { rightGap > 0.12 }
        var isScene: Bool { TextReconstructor.isSceneBreakText(line.text) }
        var hasListMarker: Bool { TextReconstructor.hasListMarker(line.text) }
        var sizeClass: SizeClass { size <= 0.75 ? .smaller : (size <= 0.88 ? .small : .normal) }
    }

    static let sceneCharacters = CharacterSet(charactersIn: "*＊⁂◆◇○●■□~～·・…※—-=•◎☆★ ")

    static func isSceneBreakText(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 9 else { return false }
        return t.unicodeScalars.allSatisfy { sceneCharacters.contains($0) }
    }

    static func hasListMarker(_ text: String) -> Bool {
        let pattern = #"^\s*([•▪◦‣●○■□▶►✓✔]\s*|[-–]\s+|\d{1,2}[.)]\s+|\(\d{1,2}\)\s*|[①-⑳]\s*|[가-하][.)]\s+)"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    static func hasFootnoteMarker(_ text: String) -> Bool {
        let pattern = #"^\s*(\d{1,2}\)|\*{1,3}|주\s?\d{1,2}[.)]?|\[\d{1,2}\]|[¹²³⁴⁵⁶⁷⁸⁹])"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    static let openingQuotes: Set<Character> = ["“", "\"", "「", "『", "‘", "'", "《", "〈"]

    // MARK: 쪽 재구성

    private func analyzePage(_ page: OCRPage, lines input: [AnalyzedLine], metrics: Metrics) -> PageAnalysis {
        var lines = input
        // 큰 글씨 줄
        for i in lines.indices where lines[i].role == .body {
            if lines[i].box.height >= options.headingScale * metrics.lineHeight,
               lines[i].text.count <= options.maxHeadingLength {
                lines[i].role = .heading
            }
        }
        // 큰 글씨가 여러 줄 이어지거나 따옴표로 시작하면 제사·인용문
        var content = lines.enumerated().filter { !$0.element.role.isRemoved }.map(\.offset)
        var run: [Int] = []
        func closeRun() {
            if run.count >= options.epigraphMinLines
                || (lines[run.first ?? 0].text.first.map { Self.openingQuotes.contains($0) } ?? false) {
                for i in run { lines[i].role = .quote }
            }
            run = []
        }
        for i in content {
            if lines[i].role == .heading { run.append(i) } else if !run.isEmpty { closeRun() }
        }
        if !run.isEmpty { closeRun() }

        // 본문 기준선: 보통 크기 본문 줄의 왼쪽 여백·오른쪽 끝
        content = lines.indices.filter { !lines[$0].role.isRemoved }
        let normal = content.map { lines[$0] }.filter {
            $0.role == .body && $0.box.height > 0.88 * metrics.lineHeight && $0.box.height < options.headingScale * metrics.lineHeight
        }
        let reference = normal.isEmpty ? content.map { lines[$0] } : normal
        let leftMargin = Self.percentile(reference.map(\.box.x), 0.1) ?? 0
        let rightEdge = Self.percentile(reference.map(\.box.maxX), 0.9) ?? 1
        let textWidth = max(rightEdge - leftMargin, 0.01)
        let em = metrics.lineHeight * page.heightToWidth  // 1글자 너비 (가로 정규화 단위)

        var infos: [LineInfo] = []
        var previousBottom: Double?
        for i in content {
            let l = lines[i]
            infos.append(LineInfo(
                line: l,
                indent: max(0, l.box.x - leftMargin) / max(em, 0.0001),
                leftGap: max(0, l.box.x - leftMargin) / textWidth,
                rightGap: max(0, rightEdge - l.box.maxX) / textWidth,
                size: l.box.height / metrics.lineHeight,
                gapBefore: previousBottom.map { l.box.y - $0 }
            ))
            previousBottom = l.box.maxY
        }

        // 블록 만들기
        var blocks: [PageBlock] = []
        var i = 0
        while i < infos.count {
            let role = infos[i].line.role
            if role == .heading || role == .quote {
                var group: [LineInfo] = []
                while i < infos.count, infos[i].line.role == role { group.append(infos[i]); i += 1 }
                if role == .quote {
                    blocks.append(epigraphBlock(group, metrics: metrics))
                } else {
                    appendHeading(group, to: &blocks, metrics: metrics)
                }
                continue
            }
            var group: [LineInfo] = [infos[i]]
            i += 1
            while i < infos.count, infos[i].line.role == .body, !startsNewBlock(infos[i], after: group, metrics: metrics) {
                group.append(infos[i])
                i += 1
            }
            blocks.append(bodyBlock(group, metrics: metrics))
        }

        let contentLines = content.map { lines[$0] }
        let charCount = contentLines.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
        let totalChars = input.reduce(0) { $0 + $1.text.count }
        let meanConfidence = input.isEmpty ? 0
            : input.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) } / Double(max(totalChars, 1))

        return PageAnalysis(
            index: page.index,
            lines: lines,
            blocks: blocks,
            charCount: charCount,
            meanConfidence: meanConfidence,
            imageSuggestion: imageSuggestion(content: contentLines, charCount: charCount, confidence: meanConfidence)
        )
    }

    /// 앞 블록에 이어 붙이지 않고 새 블록을 시작할지.
    private func startsNewBlock(_ cur: LineInfo, after group: [LineInfo], metrics: Metrics) -> Bool {
        guard let prev = group.last, let first = group.first else { return true }
        if prev.isScene || cur.isScene { return true }
        if cur.hasListMarker { return true }
        if let gap = cur.gapBefore, gap > metrics.paragraphGap { return true }
        if prev.sizeClass != cur.sizeClass { return true }
        if prev.centered != cur.centered || prev.rightAligned != cur.rightAligned { return true }
        let inListItem = first.hasListMarker
        // 들여쓰기가 늘어나면 새 문단(첫 줄 들여쓰기) 또는 블록 인용의 시작. 목록 항목의 내어쓰기 줄은 예외
        if !inListItem, cur.indent - prev.indent >= 0.5 { return true }
        // 블록 인용이 끝남
        if group.allSatisfy({ $0.indent >= 1.5 }), cur.indent < 1.2 { return true }
        // 짧게 끝나며 문장이 끝난 줄 다음은 새 문단 (가운데 정렬 블록은 줄마다 짧으므로 예외)
        if prev.isShort, !prev.centered, Self.endsSentence(prev.text) { return true }
        return false
    }

    private func bodyBlock(_ group: [LineInfo], metrics: Metrics) -> PageBlock {
        let first = group[0]
        let alignment: BlockAlignment = group.allSatisfy(\.centered) ? .center
            : (group.allSatisfy(\.rightAligned) ? .end : .start)

        var kind: PageBlockKind = .paragraph
        if group.allSatisfy(\.isScene) {
            kind = .scene
        } else if first.sizeClass != .normal, Self.hasFootnoteMarker(first.text), first.line.box.y > 0.55 {
            kind = .footnote
        } else if first.hasListMarker {
            kind = .listItem
        } else if group.count >= 2, alignment == .start, group.allSatisfy({ $0.indent >= 1.5 }) {
            kind = .blockquote
        }

        // 줄 잇기: 짧게 끊었고 문장이 끝나지 않은 줄은 줄바꿈 유지, 가운데·오른쪽 정렬은 줄마다 유지
        var text = first.text
        for (prev, cur) in zip(group, group.dropFirst()) {
            if alignment != .start || (prev.rightGap > 0.2 && !Self.endsSentence(prev.text)) {
                text += "\n" + cur.text
            } else {
                text = Self.join(text, cur.text)
            }
        }

        let baseIndent = group.count > 1 ? group.dropFirst().map(\.indent).min()! : (kind == .blockquote ? 1.5 : 0)
        let indented = alignment == .start && kind != .scene && first.indent - baseIndent >= 0.7

        var style = BlockStyle(
            indented: indented,
            spaceBefore: (first.gapBefore ?? 0) > metrics.blankLineGap,
            alignment: alignment,
            size: Self.sizeClass(of: group),
            color: Self.dominantColor(group)
        )
        if kind == .scene { style.alignment = .center }
        return PageBlock(kind: kind, text: text, style: style)
    }

    private func epigraphBlock(_ group: [LineInfo], metrics: Metrics) -> PageBlock {
        // 줄바꿈 유지, 줄 사이가 넓으면 연 구분
        let quoteHeight = Metrics.median(group.map(\.line.box.height)) ?? metrics.lineHeight
        var text = group[0].text
        for cur in group.dropFirst() {
            let stanzaBreak = (cur.gapBefore ?? 0) > metrics.lineGap + 0.6 * quoteHeight
            text += (stanzaBreak ? "\n\n" : "\n") + cur.text
        }
        let style = BlockStyle(
            indented: false,
            spaceBefore: (group[0].gapBefore ?? 0) > metrics.blankLineGap,
            alignment: group.allSatisfy(\.centered) ? .center : .start,
            size: .normal,
            color: Self.dominantColor(group)
        )
        return PageBlock(kind: .epigraph, text: text, style: style)
    }

    private func appendHeading(_ group: [LineInfo], to blocks: inout [PageBlock], metrics: Metrics) {
        var text = group.map(\.text).joined(separator: " ")
        // "1장" 같은 작은 장 번호가 쪽 맨 앞에 따로 있으면 제목에 합친다
        if blocks.count == 1, blocks[0].kind == .paragraph, blocks[0].text.count <= 12,
           !blocks[0].text.contains("\n"), !Self.endsSentence(blocks[0].text) {
            text = blocks[0].text + " " + text
            blocks.removeAll()
        }
        var block = PageBlock(kind: .heading, text: text, style: BlockStyle(
            indented: false,
            spaceBefore: false,
            alignment: group.allSatisfy(\.centered) ? .center : .start,
            size: .normal,
            color: Self.dominantColor(group)
        ))
        block.measure = group.map(\.line.box.height).max() ?? metrics.lineHeight
        blocks.append(block)
    }

    static func sizeClass(of group: [LineInfo]) -> SizeClass {
        let size = Metrics.median(group.map(\.size)) ?? 1
        return size <= 0.75 ? .smaller : (size <= 0.88 ? .small : .normal)
    }

    /// 줄 절반 이상이 비슷한 강조색이면 그 색.
    static func dominantColor(_ group: [LineInfo]) -> RGBColor? {
        let colors = group.compactMap(\.line.color)
        guard let first = colors.first, colors.count * 2 >= group.count else { return nil }
        let similar = colors.filter { $0.distance(to: first) < 60 }
        return similar.count * 2 >= group.count ? first : nil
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

    // MARK: 제목 단계

    /// 책 전체에서 가장 큰 제목 크기의 88% 이상은 장(2), 그보다 작으면 절(3).
    private func assignHeadingLevels(_ pages: inout [PageAnalysis]) {
        let heights = pages.flatMap { $0.blocks.filter { $0.kind == .heading }.map(\.measure) }
        guard let maxHeight = heights.max(), maxHeight > 0 else { return }
        for p in pages.indices {
            for b in pages[p].blocks.indices where pages[p].blocks[b].kind == .heading {
                pages[p].blocks[b].headingLevel = pages[p].blocks[b].measure >= 0.88 * maxHeight ? 2 : 3
            }
        }
    }

    // MARK: 쪽 경계

    private func linkAcrossPages(_ pages: inout [PageAnalysis]) {
        guard pages.count > 1 else { return }
        for i in 1..<pages.count {
            let prev = pages[i - 1]
            guard pages[i].index == prev.index + 1,
                  let first = pages[i].blocks.first, first.kind == .paragraph,
                  !first.style.indented, first.style.alignment == .start,
                  let last = prev.blocks.last, last.kind == .paragraph, last.style.alignment == .start,
                  !Self.endsSentence(last.text) else { continue }
            pages[i].blocks[0].continuesFromPrevious = true
            pages[i - 1].blocks[prev.blocks.count - 1].continuesToNext = true
        }
    }

    // MARK: 문자열 규칙

    static let sentenceEnders: Set<Character> = [".", "?", "!", "…", "。", "\"", "”", "’", "'", "」", "』", ")", "]", "»", ":", "》"]

    /// 문장이 끝났는지 (종결 부호로 끝나는지).
    public static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return true }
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
