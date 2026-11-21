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
    /// 그림·표 영역 안의 글자 (그래프 축 이름, 표 칸 글자). 본문에서는 빼고 그림 이미지에만 남는다.
    case figureText
    /// 소제목 밑줄 끝의 `+`·`-` 같은 장식 기호 (지움)
    case decoration

    /// 쪽 번호·반복 머리글·장식처럼 지운 줄. 그림 안 글자는 지운 것이 아니라 그림에 속한 것이라 포함하지 않는다.
    public var isRemoved: Bool { self == .runningHeader || self == .pageNumber || self == .decoration }
    public var isFigureText: Bool { self == .figureText }
}

public struct AnalyzedLine: Sendable, Equatable {
    public var text: String
    public var box: NormalizedRect
    public var confidence: Double
    public var role: LineRole
    public var color: ColorRGB?
    /// 추정 글자 크기 (1em, 쪽 높이 비율). 한글은 줄 너비 ÷ 글자 수, 그 밖에는 상자 높이로 추정한다.
    public var em: Double = 0
    /// 획 굵기 (px). 없으면 굵음을 판정하지 않는다.
    public var stroke: Double? = nil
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
    /// 원본에서 잘라 넣을 그림·도식·표·그래프 (`PageBlock.region`)
    case figure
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
    /// 마지막 줄이 오른쪽 끝까지 차 있다 (쪽 경계에서 낱말이 잘렸는지 판정하는 데 쓴다)
    public var endsFull = false
    /// 앞 쪽 마지막 문단에 이어 붙일 때 공백 없이 붙인다 (낱말 가운데서 쪽이 넘어감)
    public var joinsWithoutSpace = false
    /// 첫 줄 들여쓰기 (em, 들여 쓴 문단만). 책 전체 중앙값으로 EPUB 들여쓰기 폭을 정한다.
    public var indentEm: Double = 0
    /// 그림 블록의 원본 영역 (좌상단 원점, 0~1). 그림이 아니면 nil.
    public var region: NormalizedRect?
    /// 제목 단계를 정할 때 쓰는 글자 높이
    var measure: Double = 0
    /// 쪽 안에서 이 블록이 시작한 세로 위치 (쪽 높이 비율). 그림 블록을 끼워 넣을 자리를 찾는 데 쓴다.
    var top: Double = 0

    public init(kind: PageBlockKind, text: String, style: BlockStyle = .plain, headingLevel: Int = 2,
                continuesFromPrevious: Bool = false, continuesToNext: Bool = false, region: NormalizedRect? = nil) {
        self.kind = kind
        self.text = text
        self.style = style
        self.headingLevel = headingLevel
        self.continuesFromPrevious = continuesFromPrevious
        self.continuesToNext = continuesToNext
        self.region = region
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

    /// 찾은 그림 영역 (블록에서 뽑는다, 위→아래)
    public var figures: [NormalizedRect] { blocks.compactMap(\.region) }
    /// 그림 영역 안에 들어 본문에서 빠진 글자 줄 수
    public var figureTextLineCount: Int { lines.filter { $0.role.isFigureText }.count }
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
        /// 본문 글자 크기 대비 이 배수 이상이면 큰 글씨(제목·제사)
        public var headingScale = 1.3
        public var maxHeadingLength = 40
        /// 큰 글씨가 이 줄 수 이상 이어지면 제목이 아니라 인용문
        public var epigraphMinLines = 3
        /// 글자가 이보다 적으면 이미지로 넣기를 권한다
        public var minChars = 40
        public var minConfidence = 0.5
        /// 줄 사이 빈 공간이 쪽 높이의 이 비율을 넘으면 그림이 있다고 본다
        public var figureGap = 0.3
        /// 그림 영역에 딸린 캡션으로 볼 글씨 크기의 상한 (책 줄 높이 배수; 상자 높이와 쪽 높이 단위 너비 중 작은 쪽).
        /// 실측: session-20261117-080955 5·7·18·22쪽의 캡션(출처 줄, 그래프 축 아래 단계 이름, 회전된 표 출처)은 0.56~0.78.
        /// 긴 본문 줄은 1.00~1.22지만 "손자:" 같은 짧은 본문 토막은 0.78~0.89(14·15쪽)라 크기만으로는 캡션과 갈리지 않는다.
        /// 그래서 흡수로 넓어진 영역이 캡션이 될 수 없는 줄(큰 글씨·지운 줄)의 중심을 덮으면 그 흡수는 거절한다 (`FigureCaptions.extend`).
        public var captionMaxSize = 0.85
        /// 캡션으로 볼 영역과의 간격 상한 (책 줄 높이 배수). 흡수하면 영역이 넓어지므로 단계 이름 뒤 출처 줄까지 이어서 잰다.
        /// 실측: 필요한 최댓값은 2.0(5쪽 축 이름들을 흡수한 뒤 출처 줄)이고 2.5는 거기에 둔 여유다. 위쪽 한계는 이 캡처로
        /// 검증되지 않았다 (18쪽 쪽 번호·머리글 3.01은 어차피 지운 줄이라 제외되고, 간격 6.0까지 올려도 결과가 같았다 —
        /// 그림에서 5줄 안에 보호되지 않은 작은 글씨가 없다). 머리글·꼬리글·쪽 번호는 간격과 상관없이 따로 제외한다.
        public var captionMaxGap = 2.5

        public init() {}
    }

    public var options: Options

    public init(options: Options = Options()) {
        self.options = options
    }

    // MARK: - 분석

    public func analyze(_ input: [OCRPage]) -> [PageAnalysis] {
        let pages = extendFigureRegions(input)
        // 그림 영역 안 글자 줄은 조각 합치기 전에 갈라 둔다. 밖의 줄만 지금 파이프라인을 탄다.
        let splits = pages.map { Self.splitFigureLines($0) }
        let outside = splits.map(\.outside)
        let sized = outside.map { Self.mergeSizedFragments($0) }
        let merged = zip(outside, sized).map { page, lines -> OCRPage in
            var p = page
            p.lines = lines.map(\.line)
            return p
        }
        let calibration = Self.emCalibration(sized.flatMap { $0 })
        let repeatedKeys = repeatedMarginKeys(merged)
        let roled = zip(zip(merged, outside), sized).map { pair, lines in
            let (page, rawPage) = pair
            // 쪽 번호와 같은 줄의 조각은 한 줄로 합쳐지므로 쪽 번호는 합치기 전 조각(rawPage)에서 찾는다
            let marginRoles = marginRoles(for: page.lines, rows: rawPage.lines, repeatedKeys: repeatedKeys)
            return lines.enumerated().map { index, item -> AnalyzedLine in
                let line = item.line
                return AnalyzedLine(text: line.text, box: line.box, confidence: line.confidence,
                                    role: marginRoles[index] ?? .body, color: line.color,
                                    em: item.widthEm ?? line.box.height * calibration, stroke: line.stroke)
            }
        }
        let metrics = Metrics(pages: roled)

        var result: [PageAnalysis] = []
        for (index, (page, lines)) in zip(merged, roled).enumerated() {
            result.append(analyzePage(page, lines: lines, figureLines: splits[index].inside, metrics: metrics))
        }
        assignHeadingLevels(&result)
        linkAcrossPages(&result, vocabulary: metrics.vocabulary)
        return result
    }

    // MARK: 그림 영역 안 줄

    /// 그림 영역을 캡션(영역에 붙은 작은 글씨)까지 넓힌다. 넓어진 영역이 이후 모든 곳(그림 블록, EPUB 잘라내기,
    /// 미리보기, 검증 도구)의 유일한 기준이다. 머리글·꼬리글 판정이 필요해서(쪽 번호를 끌어들이면 안 된다) 역할을 가리는
    /// 이 재구성기에서 하고, 그림이 없는 책은 입력을 그대로 돌려준다.
    func extendFigureRegions(_ pages: [OCRPage]) -> [OCRPage] {
        guard pages.contains(where: { !$0.figures.isEmpty }),
              let lineHeight = FigureCaptions.bookLineHeight(pages) else { return pages }
        // 머리글 후보는 원래 영역 밖의 줄로 센다 (넓히기 전 상태의 `analyze`와 같은 기준)
        let outside = pages.map { Self.splitFigureLines($0).outside }
        let repeatedKeys = repeatedMarginKeys(outside.map { page in
            var p = page
            p.lines = Self.mergeFragments(page.lines)
            return p
        })
        return pages.map { page in
            guard !page.figures.isEmpty else { return page }
            let roles = marginRoles(for: page.lines, rows: page.lines, repeatedKeys: repeatedKeys)
            let protected = Set(page.lines.indices.filter { roles[$0] != nil })
            let extended = FigureCaptions.extend(page: page, lineHeight: lineHeight, protected: protected,
                                                 maxSize: options.captionMaxSize, maxGap: options.captionMaxGap)
            guard !extended.absorbed.isEmpty else { return page }
            var p = page
            p.figures = extended.figures
            return p
        }
    }

    /// 줄 상자 중심이 그림 영역 안이면 안, 아니면 밖. 그림 영역이 없으면 쪽을 그대로 돌려준다.
    static func splitFigureLines(_ page: OCRPage) -> (outside: OCRPage, inside: [AnalyzedLine]) {
        guard !page.figures.isEmpty else { return (page, []) }
        var outsideLines: [OCRLine] = [], insideLines: [OCRLine] = []
        for line in page.lines {
            if page.figures.contains(where: { $0.containsCenter(of: line.box) }) {
                insideLines.append(line)
            } else {
                outsideLines.append(line)
            }
        }
        var outside = page
        outside.lines = outsideLines
        let inside = insideLines
            .map { line -> AnalyzedLine in
                var l = line
                l.text = l.text.trimmingCharacters(in: .whitespacesAndNewlines)
                return AnalyzedLine(text: l.text, box: l.box, confidence: l.confidence, role: .figureText, color: l.color)
            }
            .filter { !$0.text.isEmpty }
            .sorted { ($0.box.midY, $0.box.x) < ($1.box.midY, $1.box.x) }
        return (outside, inside)
    }

    // MARK: 줄 조각 합치기

    /// 같은 높이에 있는 조각(한 줄이 여러 개로 인식된 경우)을 한 줄로 합치고 위→아래로 정렬한다.
    static func mergeFragments(_ lines: [OCRLine]) -> [OCRLine] {
        groupFragments(lines).map { mergeGroup($0) }
    }

    /// 조각을 합치면서 글자 폭으로 잰 글자 크기도 함께 구한다. 조각 사이 빈 공간은 크기 계산에서 뺀다.
    static func mergeSizedFragments(_ page: OCRPage) -> [(line: OCRLine, widthEm: Double?)] {
        groupFragments(page.lines).map { group in
            let ems = group.map { widthEm($0, page: page) }
            guard !ems.contains(where: { $0 == nil }) else { return (mergeGroup(group), nil) }
            // 조각마다 글자 수 가중 평균
            // (한글 구간으로 잰 줄은 영문이 많아 `textUnits`가 nil일 수 있다 → 글자 수로 가중)
            let units = group.map { textUnits($0.text) ?? Double($0.text.count) }
            let total = units.reduce(0, +)
            let em = total > 0 ? zip(ems, units).reduce(0.0) { $0 + $1.0! * $1.1 } / total : nil
            return (mergeGroup(group), em)
        }
    }

    // MARK: 글자 크기

    /// 줄의 글자 폭 합 (1em 단위). 한글·한자·가나·전각 문자가 대부분인 줄만 잴 수 있다 (고정 폭이라 정확함).
    public static func textUnits(_ text: String) -> Double? {
        var total = 0.0, wide = 0
        for s in text.unicodeScalars {
            switch s.value {
            case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F, 0x3040...0x30FF,
                 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xF900...0xFAFF, 0xFF01...0xFF60, 0x3000...0x303F:
                total += 1
                wide += 1
            case 0x20: total += 0.3
            case 0x30...0x39: total += 0.55
            case 0x41...0x5A: total += 0.65
            case 0x61...0x7A: total += 0.5
            case 0x2026, 0x2014, 0x2015: total += 1
            default: total += 0.35  // 문장부호, 따옴표, 괄호
            }
        }
        guard wide >= 1, Double(wide) >= 0.6 * total else { return nil }
        return total
    }

    /// 줄 너비 ÷ 글자 폭 합으로 잰 글자 크기 (쪽 높이 비율). 상자 높이와 동떨어지면 nil.
    static func widthEm(_ line: OCRLine, page: OCRPage) -> Double? {
        // 영문이 섞인 줄은 인식 단계에서 영문 글자를 뺀 한글 구간으로 잰 크기(`runEm`)를 쓴다. 작게 조판된 영문 괄호가 줄 전체
        // 크기를 0.91배로 만들어 "작은 글씨"로 오판되는 것을 막는다 (실제 session-20261120-232140 3·31쪽). 상자 높이 대비
        // 범위 검사는 그대로 둔다 (한글 구간이 잘못 재진 경우를 거른다).
        if let run = line.runEm {
            let ratio = run / max(line.box.height, 0.0001)
            return (0.45...1.3).contains(ratio) ? run : nil
        }
        guard let units = textUnits(line.text) else { return nil }
        let em = line.box.width * Double(page.pixelWidth) / units / Double(page.pixelHeight)
        let ratio = em / max(line.box.height, 0.0001)
        return (0.45...1.3).contains(ratio) ? em : nil
    }

    /// 상자 높이 → 글자 크기 환산 비율. 폭으로 잴 수 있는 줄들의 중앙값, 없으면 1 (높이를 그대로 씀).
    static func emCalibration(_ lines: [(line: OCRLine, widthEm: Double?)]) -> Double {
        let ratios = lines.compactMap { item in item.widthEm.map { $0 / max(item.line.box.height, 0.0001) } }
        guard ratios.count >= 3 else { return 1 }
        return Metrics.median(ratios) ?? 1
    }

    private static func groupFragments(_ lines: [OCRLine]) -> [[OCRLine]] {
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
        return groups
    }

    private static func mergeGroup(_ group: [OCRLine]) -> OCRLine {
        let parts = group.sorted { $0.box.x < $1.box.x }
        guard parts.count > 1 else { return parts[0] }
        let minX = parts.map(\.box.x).min()!
        let minY = parts.map(\.box.y).min()!
        let maxX = parts.map(\.box.maxX).max()!
        let maxY = parts.map(\.box.maxY).max()!
        let totalChars = parts.reduce(0) { $0 + $1.text.count }
        let main = parts.max { $0.text.count < $1.text.count }!
        let confidence = parts.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) } / Double(max(totalChars, 1))
        return OCRLine(
            text: parts.map(\.text).joined(separator: " "),
            box: NormalizedRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY),
            confidence: confidence,
            // 색 있는 조각의 글자 수가 과반일 때만 줄 전체에 색을 준다 (실제 6쪽 보라색 이름표 "할머니:" 조각 때문에
            // 대사 줄 전체가 보라색이 되던 문제)
            color: {
                let colored = parts.filter { $0.color != nil }
                guard let first = colored.first,
                      colored.reduce(0, { $0 + $1.text.count }) * 2 > totalChars else { return nil }
                return first.color
            }(),
            stroke: main.stroke,
            runEm: main.runEm
        )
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

    /// 한 쪽의 줄마다 머리글·쪽 번호 역할을 판정한다 (해당 없으면 nil). `analyze`와 `extendFigureRegions`가 같은 판정을 쓴다.
    ///
    /// 줄 하나만 보는 `marginRole`에 더해, 위·아래 여백 영역 안에서 같은 쪽의 쪽 번호 줄과 세로 중심이 거의 같은 줄
    /// (중심 y 차이가 두 상자 높이 중 작은 쪽의 절반 미만)은 머리글·꼬리글로 지운다. 장마다 꼬리글이 다르고
    /// "제3장"이 "제3/제잠/제레장/제장장"으로 갈려 읽혀 반복 판정(30%)에 걸리지 못하는 경우를 잡는다
    /// (실제 session-20261117-205438 10쪽: 쪽 번호 "031"과 같은 줄 y=0.962의 "제3장 | 1929년, …").
    /// 쪽 번호와 같은 줄이 아닌 여백 영역 줄(2쪽 맨 위 소제목, y=0.028)은 지우지 않는다.
    ///
    /// - Parameters:
    ///   - lines: 역할을 정할 줄 (조각을 합친 뒤일 수 있다)
    ///   - rows: 쪽 번호를 찾을 줄. 합치기 전 조각을 넘긴다. 쪽 번호와 같은 줄의 조각은 합쳐질 때 "제3 | … 031"처럼
    ///     쪽 번호가 글자에 섞여 버리기 때문이다 (같은 줄 판정 기준이 `groupFragments`와 같다).
    func marginRoles(for lines: [OCRLine], rows: [OCRLine], repeatedKeys: Set<String>) -> [LineRole?] {
        var roles = lines.map { marginRole($0, repeatedKeys: repeatedKeys) }
        let numbers = rows.filter {
            inMarginZone($0) && !Self.isSceneBreakText($0.text) && Self.isPageNumber($0.text)
        }
        guard !numbers.isEmpty else { return roles }
        for i in lines.indices where roles[i] == nil && inMarginZone(lines[i]) && !Self.isSceneBreakText(lines[i].text) {
            let line = lines[i]
            let onSameRow = numbers.contains { other in
                return abs(line.box.midY - other.box.midY) < min(line.box.height, other.box.height) / 2
            }
            if onSameRow { roles[i] = .runningHeader }
        }
        return roles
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
        /// 본문 글자 크기 중앙값 (1em, 쪽 높이 비율). 글자 크기 비교와 들여쓰기 측정에 쓴다.
        let bodyEm: Double
        /// 책 전체 어휘 (낱말 가운데 줄바꿈 판정)
        var vocabulary = JoinVocabulary.empty
        /// 책 본문 줄 획 굵기 중앙값 (굵은 줄 판정 기준). 획 굵기가 없는 예전 인식 결과면 nil.
        var strokeReference: Double?

        init(pages: [[AnalyzedLine]]) {
            let body = pages.map { $0.filter { $0.role == .body } }
            vocabulary = JoinVocabulary(lines: body.flatMap { $0.map(\.text) })
            strokeReference = Self.median(body.flatMap { $0.compactMap(\.stroke) })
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
            // 글자 수 가중: 글자가 많은 본문 줄이 기준이 되고, 짧은 큰 글씨 줄(제목)에 끌려가지 않는다
            bodyEm = Self.weightedMedian(body.flatMap { $0.filter { $0.em > 0 }.map { ($0.em, Double($0.text.count)) } }) ?? h
        }

        static func weightedMedian(_ items: [(value: Double, weight: Double)]) -> Double? {
            let sorted = items.filter { $0.weight > 0 }.sorted { $0.value < $1.value }
            let total = sorted.reduce(0) { $0 + $1.weight }
            guard total > 0 else { return nil }
            var acc = 0.0
            for item in sorted {
                acc += item.weight
                if acc >= total / 2 { return item.value }
            }
            return sorted.last?.value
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
        /// 앞 줄과의 사이에 그림 영역이 끼어 있다. 이때 빈 공간은 그림 여백일 수 있어 문단 간격으로 읽지 않는다.
        var figureBefore = false
        /// 굵은 글씨 줄 (획 굵기가 책 본문 중앙값의 1.35배 이상). 굵은 줄은 크기가 작아도 "작은 글씨"로 보지 않는다.
        var bold = false

        var text: String { line.text }
        var centered: Bool { leftGap > 0.08 && rightGap > 0.08 && abs(leftGap - rightGap) < 0.05 }
        var rightAligned: Bool { rightGap < 0.03 && leftGap > 0.3 }
        var isShort: Bool { rightGap > 0.12 }
        var isScene: Bool { TextReconstructor.isSceneBreakText(line.text) }
        var hasListMarker: Bool { TextReconstructor.hasListMarker(line.text) }
        var sizeClass: SizeClass { bold ? .normal : TextReconstructor.sizeClass(ofRatio: size) }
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

    private func analyzePage(_ page: OCRPage, lines input: [AnalyzedLine], figureLines: [AnalyzedLine] = [],
                             metrics: Metrics) -> PageAnalysis {
        var lines = input
        // 큰 글씨 줄
        for i in lines.indices where lines[i].role == .body {
            if lines[i].em >= options.headingScale * metrics.bodyEm,
               lines[i].text.count <= options.maxHeadingLength {
                lines[i].role = .heading
            }
        }
        // 쪽 중간의 큰 글씨가 여러 줄 이어지거나 따옴표로 시작하면 제사·인용문.
        // 쪽 맨 위(작은 장 번호 한 줄 뒤까지)의 큰 글씨는 줄 수·따옴표와 상관없이 제목이다 (여러 줄 섹션 제목).
        var content = lines.enumerated().filter { !$0.element.role.isRemoved }.map(\.offset)
        var run: [Int] = []
        func closeRun() {
            let before = content.prefix { $0 < run[0] }
            let atTop = before.isEmpty || (before.count == 1 && lines[before[before.startIndex]].text.count <= 12)
            if !atTop, run.count >= options.epigraphMinLines
                || (lines[run[0]].text.first.map { Self.openingQuotes.contains($0) } ?? false) {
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
            $0.role == .body && $0.em > 0.93 * metrics.bodyEm && $0.em < options.headingScale * metrics.bodyEm
        }
        let reference = normal.isEmpty ? content.map { lines[$0] } : normal
        let leftMargin = Self.percentile(reference.map(\.box.x), 0.1) ?? 0
        let rightEdge = Self.percentile(reference.map(\.box.maxX), 0.9) ?? 1
        let textWidth = max(rightEdge - leftMargin, 0.01)
        let em = metrics.bodyEm * page.heightToWidth  // 1글자 너비 (가로 정규화 단위)

        // 장식 기호: 소제목(색 있는 한 줄) 밑줄 끝에 붙는 `+`·`-` 한두 글자 (실제 session-20261117-205438 6·8·14·22쪽 `+` x≈0.904,
        // 3쪽 `-` x 0.819). 오른쪽 정렬이고 바로 위 줄이 색 있는 짧은 줄이며 본문 줄 높이 1.5배 안이면 지운다.
        // 소제목이 아닌 줄 아래의 `-`(진짜 장면 전환)는 위 줄이 색 없는 본문이라 지우지 않는다.
        // 소제목 판정은 블록을 만든 뒤에 하므로 여기서는 "바로 위의 유채색 짧은 줄"로 본다.
        for (n, i) in content.enumerated() where n > 0 && lines[i].role == .body {
            let l = lines[i]
            let t = l.text.trimmingCharacters(in: .whitespaces)
            guard (1...2).contains(t.count), t.allSatisfy({ "+-–—|＋".contains($0) }) else { continue }
            let leftGap = max(0, l.box.x - leftMargin) / textWidth
            let rightGap = max(0, rightEdge - l.box.maxX) / textWidth
            guard rightGap < 0.03 || leftGap > 0.5 else { continue }
            let above = lines[content[n - 1]]
            guard above.role == .body, above.color?.isChromatic == true, above.text.count <= 40,
                  !Self.endsSentence(above.text),
                  l.box.y - above.box.maxY <= 1.5 * metrics.lineHeight else { continue }
            lines[i].role = .decoration
        }
        content = content.filter { !lines[$0].role.isRemoved }

        // 줄 사이 빈 공간에서는 그 사이에 낀 그림 영역의 높이를 뺀다 (그림이 설명하는 빈 공간은 빈 공간이 아니다)
        let figures = page.figures.sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        func gap(from top: Double, to bottom: Double) -> Double {
            let raw = bottom - top
            guard !figures.isEmpty else { return raw }
            let covered = Self.coveredLength(figures, from: top, to: bottom)
            return covered > 0 ? max(0, raw - covered) : raw
        }
        func figureBetween(_ top: Double, _ bottom: Double) -> Bool {
            !figures.isEmpty && Self.coveredLength(figures, from: top, to: bottom) > 0
        }

        var infos: [LineInfo] = []
        var previousBottom: Double?
        for i in content {
            let l = lines[i]
            var info = LineInfo(
                line: l,
                indent: max(0, l.box.x - leftMargin) / max(em, 0.0001),
                leftGap: max(0, l.box.x - leftMargin) / textWidth,
                rightGap: max(0, rightEdge - l.box.maxX) / textWidth,
                size: l.em / metrics.bodyEm,
                gapBefore: previousBottom.map { gap(from: $0, to: l.box.y) }
            )
            info.bold = StrokeMeter.isBold(stroke: l.stroke, reference: metrics.strokeReference)
            if let top = previousBottom { info.figureBefore = figureBetween(top, l.box.y) }
            infos.append(info)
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
                    var block = epigraphBlock(group, metrics: metrics)
                    block.top = group[0].line.box.y
                    blocks.append(block)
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
            var block = bodyBlock(group, metrics: metrics)
            block.top = group[0].line.box.y
            if let level = subheadingLevel(group, block: block, metrics: metrics) {
                block.kind = .heading
                block.headingLevel = level
                block.style.bold = false  // 제목은 CSS가 굵게 낸다
                block.measure = group[0].line.em
                block.style.indented = false
                block.style.spaceBefore = false
            }
            blocks.append(block)
        }

        // 그림 블록을 세로 위치 순서로 끼워 넣는다. 문단 한가운데에 낀 그림은 그 문단 뒤로 간다
        // (문단은 그림을 건너 이어지고, 그림 뒤에 시작하는 첫 블록 앞에 놓이므로)
        for f in figures {
            var block = PageBlock(kind: .figure, text: "", region: f)
            block.top = f.y
            let at = blocks.firstIndex { $0.kind != .figure && $0.top > f.midY } ?? blocks.count
            blocks.insert(block, at: at)
        }

        let contentLines = content.map { lines[$0] }
        let charCount = contentLines.reduce(0) { $0 + $1.text.filter { !$0.isWhitespace }.count }
        let totalChars = input.reduce(0) { $0 + $1.text.count }
        let meanConfidence = input.isEmpty ? 0
            : input.reduce(0.0) { $0 + $1.confidence * Double($1.text.count) } / Double(max(totalChars, 1))
        let largestGap = infos.compactMap(\.gapBefore).max() ?? 0
        // 가장 큰 빈 공간이 놓인 세로 띠 (앞 줄 아래 ~ 뒤 줄 위)
        var gapBand: (top: Double, bottom: Double)?
        var bestGap = -Double.infinity
        for (a, b) in zip(infos, infos.dropFirst()) {
            if let g = b.gapBefore, g > bestGap {
                bestGap = g
                gapBand = (a.line.box.maxY, b.line.box.y)
            }
        }

        // 그림 안 글자 줄도 위→아래 순서로 `lines`에 넣는다 (본문 줄은 이미 y 순서)
        if !figureLines.isEmpty {
            var all: [AnalyzedLine] = []
            var j = 0
            for line in lines {
                while j < figureLines.count, figureLines[j].box.midY < line.box.midY {
                    all.append(figureLines[j])
                    j += 1
                }
                all.append(line)
            }
            all.append(contentsOf: figureLines[j...])
            lines = all
        }

        return PageAnalysis(
            index: page.index,
            lines: lines,
            blocks: blocks,
            charCount: charCount,
            meanConfidence: meanConfidence,
            imageSuggestion: imageSuggestion(content: contentLines, charCount: charCount, confidence: meanConfidence,
                                             largestGap: largestGap, hasFigure: !figures.isEmpty,
                                             emptyGap: isEmptyBand(gapBand, inkRegions: page.inkRegions, lineHeight: metrics.lineHeight))
        )
    }

    /// 구간 [from, to]와 겹치는 그림 영역들의 세로 길이 합 (겹친 영역은 한 번만 센다).
    static func coveredLength(_ figures: [NormalizedRect], from: Double, to: Double) -> Double {
        guard to > from else { return 0 }
        let spans = figures.compactMap { f -> (Double, Double)? in
            let a = max(f.y, from), b = min(f.maxY, to)
            return b > a ? (a, b) : nil
        }.sorted { $0.0 < $1.0 }
        var total = 0.0
        var current: (Double, Double)?
        for span in spans {
            if let c = current, span.0 <= c.1 {
                current = (c.0, max(c.1, span.1))
            } else {
                if let c = current { total += c.1 - c.0 }
                current = span
            }
        }
        if let c = current { total += c.1 - c.0 }
        return total
    }

    /// 앞 블록에 이어 붙이지 않고 새 블록을 시작할지.
    private func startsNewBlock(_ cur: LineInfo, after group: [LineInfo], metrics: Metrics) -> Bool {
        guard let prev = group.last, let first = group.first else { return true }
        if prev.isScene || cur.isScene { return true }
        if cur.hasListMarker, !Self.isHangulListMarker(cur.text) || prev.isShort || Self.endsSentence(prev.text) {
            return true
        }
        if cur.figureBefore {
            // 사이에 그림이 낀 줄은 항상 새 블록이다. 문단이 그림을 건너 이어지게 두면 그림 블록이 문단 뒤로 밀려
            // 원본과 자리가 달라진다 (사용자 요청 "원본과 같은 위치"로 이전 결정 — 앞 줄이 꽉 차고 문장이 안 끝났으면
            // 같은 문단 — 을 바꿨다). 그림 뒤 블록은 첫 줄이 들여 쓰이지 않았으므로 noindent가 된다.
            return true
        } else if let gap = cur.gapBefore, gap > metrics.paragraphGap {
            return true
        }
        // 글자 크기가 바뀌면 새 문단. 단, 앞 줄이 오른쪽 끝까지 차 있고 문장이 끝나지 않았으면 문장이 이어지는 것이다
        // (본문 속 작은 글씨 괄호 "(지금은 계 / 약서에 …)"가 줄을 넘어가 줄마다 크기가 다르게 재지는 경우)
        let sentenceContinues = prev.rightGap < 0.04 && !Self.endsSentence(prev.text)
        if prev.sizeClass != cur.sizeClass, !sentenceContinues { return true }
        // 굵은 줄과 보통 줄은 서로 다른 블록 (굵은 소제목 바로 아래 본문이 이어져도 소제목이 따로 서게 한다)
        if prev.bold != cur.bold, !sentenceContinues { return true }
        if prev.centered != cur.centered || prev.rightAligned != cur.rightAligned { return true }
        let inListItem = first.hasListMarker
        // 들여쓰기가 늘어나면 새 문단(첫 줄 들여쓰기) 또는 블록 인용의 시작. 목록 항목의 내어쓰기 줄은 예외
        // 단, 앞 줄이 오른쪽 끝까지 차 있고 문장이 끝나지 않았으면 같은 문단의 둘째 줄이다 (내어쓰기 대화문:
        // 실제 session-20261117-205438 5쪽 `할머니: "… 새 신발 한 짝`(x 0.096) 다음 `을 사줄 수 있는 …`(x 0.192))
        if !inListItem, cur.indent - prev.indent >= 0.5, !sentenceContinues { return true }
        // 새 문단 줄이 연달아 오는 들여 쓴 짧은 문단 (실제 6쪽 x≈0.188 다섯 줄, 7쪽 x 0.100 → 0.096): 둘 다 들여 쓰였고,
        // 앞 줄은 문장으로 끝났으며 오른쪽 끝이 조금 비어 있다. 기준 0.012는 양쪽 맞춤으로 꽉 찬 줄의 rightGap이
        // 0~0.005(raw-before 2쪽 본문 줄들 x+w = 0.942~0.946)이고 7쪽의 문단 끝 줄이 0.019인 데서 정했다.
        // 묶음이 둘 이상이면 묶음의 가장 오른쪽 끝보다도 0.012 넘게 짧아야 한다 (오른쪽을 좁힌 인용문 오탐 방지).
        if cur.indent >= 0.7, abs(cur.indent - prev.indent) < 0.5, Self.endsSentence(prev.text),
           prev.rightGap > 0.012,
           group.count < 2 || prev.rightGap - (group.map(\.rightGap).min() ?? 0) > 0.012 { return true }
        // 블록 인용이 끝남. 단 첫 줄 하나뿐인 묶음이 오른쪽 끝까지 차 있으면 블록 인용이 아니라 들여 쓴 문단의 첫 줄이다
        // (이 책의 첫 줄 들여쓰기는 x 0.042, 약 1.58글자라 1.5 기준에 걸린다: 실제 2쪽 "문제는 낙관의 존재가 … 방식이었 / 다.")
        let indentedFirstLineOnly = group.count == 1 && prev.rightGap < 0.04
        if !indentedFirstLineOnly, group.allSatisfy({ $0.indent >= 1.5 }), cur.indent < 1.2 { return true }
        // 짧게 끝나며 문장이 끝난 줄 다음은 새 문단 (가운데 정렬 블록은 줄마다 짧으므로 예외)
        if prev.isShort, !prev.centered, Self.endsSentence(prev.text) { return true }
        return false
    }

    /// 소제목이면 단계(3 = 목차에 들어가는 절, 4 = 목차에 안 넣는 항목 제목), 아니면 nil.
    ///
    /// 공통: 한 줄, 시작 정렬, 40자 이하, 쪽 첫 줄이거나 앞과의 간격이 문단 간격(`paragraphGap`)보다 크거나 바로 앞이 그림.
    /// 위치 기준을 빈 줄(`blankLineGap`)이 아니라 `paragraphGap`으로 한 것은 빈 줄 기준이 이 책에서 경계값이라 흔들리기 때문이다.
    /// - 색이 있는(유채색) 줄: 문장 부호로 끝나지 않는 보통 크기 줄 → 3단계 (실제 session-20261117-205438 2·3·6·8·14·20·22쪽).
    /// - 굵은 줄(획 굵기): 문장(`.?!…`)으로 끝나지 않는 굵은 한 줄. 목록 기호로 시작해도("① 헤지 금융(Hedge Finance)") 소제목이다.
    ///   색이 있으면 3단계, 검은색이면 4단계다 (실제 session-20261120-232140 15~23·38·39쪽 "1929년: …", 4쪽 항목 제목).
    ///   ")"로 끝나는 항목 제목이 있어 굵은 줄의 문장 끝은 `endsSentence`보다 좁게 본다.
    private func subheadingLevel(_ group: [LineInfo], block: PageBlock, metrics: Metrics) -> Int? {
        guard group.count == 1, let first = group.first, block.style.alignment == .start, first.text.count <= 40 else { return nil }
        let chromatic = first.line.color?.isChromatic == true
        if first.bold {
            // 소제목은 본문 왼쪽 여백에서 시작한다 (실제 15~39쪽 제목 leftGap 0~0.05). 왼쪽이 많이 빈 굵은 줄은 가운데에 놓인
            // 수식(37쪽 "실질금리 = 명목금리 - 인플레이션율" leftGap 0.36)이라 굵은 문단으로 둔다.
            guard first.leftGap <= 0.1,
                  block.kind == .paragraph || block.kind == .listItem,
                  Self.isBoldHeadingText(first.text) else { return nil }
        } else {
            guard block.kind == .paragraph, block.style.size == .normal, chromatic, !Self.endsSentence(first.text) else { return nil }
        }
        if !first.figureBefore, let gap = first.gapBefore, gap <= metrics.paragraphGap { return nil }
        return chromatic ? 3 : (first.bold ? 4 : nil)
    }

    /// 굵은 소제목 글자로 쓸 수 있는지: 여는 따옴표로 시작하지 않고, 끝의 닫는 따옴표·괄호류(” ’ " ' 」 』 》)를 벗긴 뒤
    /// `.?!…。`로 끝나지 않아야 한다. 항목 제목 끝의 ")"는 벗기지 않으므로 허용된다.
    /// (실제 session-20261120-232140 14쪽 색 글자 `"이번에는 다르다."` 획 굵기 2.27은 기준 2.42와 6% 차이라 굵게 잡힐 수 있다)
    static func isBoldHeadingText(_ text: String) -> Bool {
        var t = Substring(text.trimmingCharacters(in: .whitespaces))
        guard let first = t.first, !"“\"‘'「『".contains(first) else { return false }
        while let last = t.last, "”’\"'」』》".contains(last) { t = t.dropLast() }
        guard let last = t.last else { return false }
        return !".?!…。".contains(last)
    }

    private func bodyBlock(_ group: [LineInfo], metrics: Metrics) -> PageBlock {
        let first = group[0]
        let alignment: BlockAlignment = group.allSatisfy(\.centered) ? .center
            : (group.allSatisfy(\.rightAligned) ? .end : .start)

        // 내어쓰기: 첫 줄이 나머지 줄보다 덜 들여 쓰인 문단 (대화문 `할머니: "…` 아래 줄들이 한 칸 안으로 들어간다)
        let restIndent = group.count > 1 ? group.dropFirst().map(\.indent).min()! : 0
        let isHanging = group.count > 1 && alignment == .start && !first.hasListMarker && restIndent - first.indent >= 0.7

        var kind: PageBlockKind = .paragraph
        if group.allSatisfy(\.isScene) {
            kind = .scene
        } else if first.sizeClass != .normal, Self.hasFootnoteMarker(first.text), first.line.box.y > 0.55 {
            kind = .footnote
        } else if first.hasListMarker, !(Self.isHangulListMarker(first.text) && first.gapBefore == nil) {
            // "가." 같은 한글 목록 기호는 쪽 첫 줄이면 앞 쪽에서 이어진 "…안 / 다." 일 수 있어 목록으로 보지 않는다
            kind = .listItem
        } else if group.count >= 2, alignment == .start, group.allSatisfy({ $0.indent >= 1.5 }), !isHanging {
            kind = .blockquote
        }

        // 줄 잇기: 짧게 끊었고 문장이 끝나지 않은 줄은 줄바꿈 유지, 가운데·오른쪽 정렬은 줄마다 유지
        var text = first.text
        for (prev, cur) in zip(group, group.dropFirst()) {
            if alignment != .start || (prev.rightGap > 0.2 && !Self.endsSentence(prev.text)) {
                text += "\n" + cur.text
            } else if prev.rightGap < 0.04, Self.isMidWordBreak(prev.text, cur.text) || metrics.vocabulary.joins(prev.text, cur.text) {
                // 글자 단위로 줄을 바꾸는 조판: "도전하 / 고 배우고" → "도전하고 배우고"
                text = text.trimmingCharacters(in: .whitespaces) + cur.text.trimmingCharacters(in: .whitespaces)
            } else {
                text = Self.join(text, cur.text)
            }
        }

        let baseIndent = group.count > 1 ? group.dropFirst().map(\.indent).min()! : (kind == .blockquote ? 1.5 : 0)
        var indented = alignment == .start && kind != .scene && first.indent - baseIndent >= 0.7
        var hangingIndent = 0.0
        if isHanging, kind == .paragraph {
            hangingIndent = restIndent - first.indent
            indented = false
        }
        // 왼쪽이 통째로 빈 블록: 블록 인용, 또는 2글자 이상 들여 쓴 한 줄 (인용문 출처 등)
        var inset = 0.0
        if alignment == .start, kind == .blockquote || (kind == .paragraph && group.count == 1 && first.indent >= 2) {
            inset = Self.insetValue(group)
            if kind == .paragraph { indented = false }
        } else if hangingIndent > 0 {
            // 블록 왼쪽 빈 공간은 첫 줄의 위치 (나머지 줄은 내어쓰기 폭만큼 더 안쪽)
            inset = Self.insetValue([first])
        }

        var style = BlockStyle(
            indented: indented,
            // 그림 바로 뒤의 빈 공간은 그림 여백일 수 있어 빈 줄로 보지 않는다
            spaceBefore: !first.figureBefore && (first.gapBefore ?? 0) > metrics.blankLineGap,
            alignment: alignment,
            size: Self.sizeClass(of: group),
            color: Self.dominantColor(group),
            inset: inset,
            hangingIndent: hangingIndent,
            bold: group.allSatisfy(\.bold)
        )
        if kind == .scene { style.alignment = .center }
        var block = PageBlock(kind: kind, text: text, style: style)
        block.endsFull = (group.last?.rightGap ?? 1) < 0.04
        if kind == .paragraph, indented { block.indentEm = first.indent - baseIndent }
        return block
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
            spaceBefore: !group[0].figureBefore && (group[0].gapBefore ?? 0) > metrics.blankLineGap,
            alignment: group.allSatisfy(\.centered) ? .center : .start,
            size: .normal,
            color: Self.dominantColor(group),
            inset: group.allSatisfy(\.centered) ? 0 : Self.insetValue(group)
        )
        return PageBlock(kind: .epigraph, text: text, style: style)
    }

    private func appendHeading(_ group: [LineInfo], to blocks: inout [PageBlock], metrics: Metrics) {
        // 여러 줄 제목은 원문의 줄바꿈과 연 구분을 그대로 둔다 (목차에는 한 줄로 넣는다)
        let headingHeight = Metrics.median(group.map(\.line.box.height)) ?? metrics.lineHeight
        var text = group[0].text
        for (n, cur) in group.dropFirst().enumerated() {
            // 장 번호 띠("제3장")가 큰 글씨로 읽혀 제목 묶음에 들어온 경우는 연 구분이 아니라 줄바꿈 하나로 잇는다
            // (다시 읽어 숫자가 들어가면 글자 폭이 달라져 본문 크기를 넘는다: 실제 1·8·15쪽)
            let stanzaBreak = !(n == 0 && ChapterLabel.accepted(group[0].text) != nil)
                && (cur.gapBefore ?? 0) > metrics.lineGap + 0.6 * headingHeight
            text += (stanzaBreak ? "\n\n" : "\n") + cur.text
        }
        // "1장" 같은 작은 장 번호가 쪽 맨 앞에 따로 있으면 제목에 합친다
        var top = group[0].line.box.y
        if blocks.count == 1, blocks[0].kind == .paragraph, blocks[0].text.count <= 12,
           !blocks[0].text.contains("\n"), !Self.endsSentence(blocks[0].text) {
            text = blocks[0].text + "\n" + text
            top = min(top, blocks[0].top)
            blocks.removeAll()
        }
        // 제목은 본문보다 가운데 기준을 느슨하게 본다: 양쪽 여백이 0.03을 넘고 차이가 0.03 미만 (실제 8쪽 장 제목
        // "2000년, 인터넷은 살아남았지만" 양쪽 여백 약 0.07은 본문 기준 0.08에 못 미쳐 margin-left 7%로 나왔다).
        // 장 번호 줄은 판정에 넣지 않는다: 어두운 띠의 위치가 제목 줄과 따로 놓여 있어 판정을 흔든다.
        let headingCentered = group.allSatisfy {
            $0.centered || ($0.leftGap > 0.03 && $0.rightGap > 0.03 && abs($0.leftGap - $0.rightGap) < 0.03)
        }
        var block = PageBlock(kind: .heading, text: text, style: BlockStyle(
            indented: false,
            spaceBefore: false,
            alignment: headingCentered ? .center : .start,
            size: .normal,
            color: Self.dominantColor(group),
            inset: headingCentered ? 0 : Self.insetValue(group)
        ))
        block.measure = group.map(\.line.em).max() ?? metrics.bodyEm
        block.top = top
        blocks.append(block)
    }

    /// 문단 글자 크기: 글자 수로 가중한 중앙값 (짧은 끝줄 하나가 문단 전체 크기를 바꾸지 않게)
    static func sizeClass(of group: [LineInfo]) -> SizeClass {
        if group.allSatisfy(\.bold) { return .normal }
        return sizeClass(ofRatio: Metrics.weightedMedian(group.map { ($0.size, Double($0.text.count)) }) ?? 1)
    }

    /// 본문 대비 글자 크기 비율 → 크기 단계
    static func sizeClass(ofRatio size: Double) -> SizeClass {
        size <= 0.78 ? .smaller : (size <= 0.93 ? .small : .normal)
    }

    /// 블록 왼쪽 빈 공간 (본문 너비 비율). 4% 미만은 0, 최대 0.3.
    static func insetValue(_ group: [LineInfo]) -> Double {
        let gap = group.map(\.leftGap).min() ?? 0
        return gap < 0.04 ? 0 : min(gap, 0.3)
    }

    /// 줄 절반 이상이 비슷한 강조색이면 그 색.
    static func dominantColor(_ group: [LineInfo]) -> ColorRGB? {
        let colors = group.compactMap(\.line.color)
        guard let first = colors.first, colors.count * 2 >= group.count else { return nil }
        let similar = colors.filter { $0.distance(to: first) < 60 }
        return similar.count * 2 >= group.count ? first : nil
    }

    /// 가장 큰 빈 공간 띠에 잉크 덩어리가 하나도 걸치지 않는가. 감지가 돌지 않았으면(`inkRegions`가 nil) 판정하지 않는다.
    /// 글자 가장자리 잔여물을 피하려고 띠의 위아래를 줄 높이의 절반씩 줄여서 본다.
    private func isEmptyBand(_ band: (top: Double, bottom: Double)?, inkRegions: [NormalizedRect]?, lineHeight: Double) -> Bool {
        guard let band, let inkRegions else { return false }
        let top = band.top + 0.5 * lineHeight, bottom = band.bottom - 0.5 * lineHeight
        guard bottom > top else { return false }
        return !inkRegions.contains { $0.y < bottom && $0.maxY > top }
    }

    private func imageSuggestion(content: [AnalyzedLine], charCount: Int, confidence: Double, largestGap: Double,
                                 hasFigure: Bool = false, emptyGap: Bool = false) -> String? {
        // 그림 영역을 찾은 쪽은 글자가 적은 게 정상이다 (그림 안 글자는 본문에서 빠진다). 그림 블록으로 나가므로 이 둘은 권하지 않는다.
        if !hasFigure {
            if content.isEmpty { return "인식된 글자 없음" }
            if charCount < options.minChars { return "글자 \(charCount)자 · 표지나 그림 쪽으로 보임" }
        }
        // 그림만 있고 본문 글자가 하나도 없는 쪽은 신뢰도를 잴 글자가 없다 (평균이 0으로 나와 낮다고 오판하지 않게)
        if confidence < options.minConfidence, !(hasFigure && content.isEmpty) {
            return "인식 신뢰도 낮음 (\(String(format: "%.2f", confidence)))"
        }
        // 큰 빈 공간이 정말 빈 여백이면(예: 장 제목 아래 흰 공간) 그림이 아니다
        if largestGap > options.figureGap, !emptyGap { return "그림이 쪽의 큰 부분을 차지함" }
        return nil
    }

    // MARK: 제목 단계

    /// 책 전체에서 가장 큰 제목 크기의 88% 이상은 장(2), 그보다 작으면 절(3).
    /// 기준 크기에서는 이미지로 넣기를 권하는 쪽과, 다른 제목보다 2배 넘게 큰 첫 쪽 글씨(표지)를 뺀다.
    private func assignHeadingLevels(_ pages: inout [PageAnalysis]) {
        func headingSizes(_ page: PageAnalysis) -> [Double] {
            page.blocks.filter { $0.kind == .heading && $0.headingLevel != 4 }.map(\.measure)
        }
        let textPages = pages.filter { !$0.suggestsImage }
        var heights = textPages.flatMap(headingSizes)
        if let first = textPages.first, let firstMax = headingSizes(first).max(),
           let restMax = textPages.dropFirst().flatMap(headingSizes).max(), firstMax > 2 * restMax {
            heights = textPages.dropFirst().flatMap(headingSizes)
        }
        if heights.isEmpty { heights = pages.flatMap(headingSizes) }
        guard let maxHeight = heights.max(), maxHeight > 0 else { return }
        for p in pages.indices {
            // 4단계(굵은 검은 항목 제목)는 크기로 다시 정하지 않는다
            for b in pages[p].blocks.indices where pages[p].blocks[b].kind == .heading && pages[p].blocks[b].headingLevel != 4 {
                pages[p].blocks[b].headingLevel = pages[p].blocks[b].measure >= 0.88 * maxHeight ? 2 : 3
            }
        }
    }

    // MARK: 쪽 경계

    private func linkAcrossPages(_ pages: inout [PageAnalysis], vocabulary: JoinVocabulary) {
        guard pages.count > 1 else { return }
        for i in 1..<pages.count {
            let prev = pages[i - 1]
            // 앞 쪽 끝이나 다음 쪽 처음에 그림 블록이 있으면 그림을 건너뛴 마지막·첫 블록끼리 본다
            guard pages[i].index == prev.index + 1,
                  let firstIndex = pages[i].blocks.firstIndex(where: { $0.kind != .figure }),
                  let lastIndex = prev.blocks.lastIndex(where: { $0.kind != .figure }) else { continue }
            let first = pages[i].blocks[firstIndex], last = prev.blocks[lastIndex]
            guard first.kind == .paragraph,
                  !first.style.indented, first.style.alignment == .start,
                  last.kind == .paragraph, last.style.alignment == .start,
                  !Self.endsSentence(last.text) else { continue }
            pages[i].blocks[firstIndex].continuesFromPrevious = true
            // 앞 쪽 마지막 줄이 꽉 찼고 낱말 가운데서 쪽이 넘어갔으면 공백 없이 붙인다 (줄 안 잇기와 같은 판정)
            pages[i].blocks[firstIndex].joinsWithoutSpace = last.endsFull
                && (Self.isMidWordBreak(last.text, first.text) || vocabulary.joins(last.text, first.text))
            pages[i - 1].blocks[lastIndex].continuesToNext = true
        }
    }

    // MARK: 문자열 규칙

    static let sentenceEnders: Set<Character> = [".", "?", "!", "…", "。", "\"", "”", "’", "'", "」", "』", ")", "]", "»", ":", "》"]

    /// "가." "나)" 같은 한글 목록 기호로 시작하는지 (본문 "…안 / 다."와 헷갈릴 수 있는 기호).
    static func isHangulListMarker(_ text: String) -> Bool {
        text.range(of: #"^\s*[가-하][.)]\s+"#, options: .regularExpression) != nil
    }

    /// 다음 줄 앞에 붙는 조사·어미 (단독 낱말로는 거의 쓰이지 않는 것만)
    static let gluedSyllables: Set<Character> = ["고", "지", "며", "면", "는", "은", "을", "를", "의", "에", "와", "과", "게", "니", "요", "죠", "야", "랑", "께"]

    /// 낱말 가운데서 줄이 바뀌었는지. 앞 줄이 한글로 끝나고, 다음 줄이 1~2글자 뒤 바로 문장부호가 오거나
    /// 조사·어미 한 글자 뒤 띄어쓰기로 시작하면 낱말이 잘린 것으로 본다 ("안 / 다.", "도전하 / 고 배우고").
    public static func isMidWordBreak(_ previous: String, _ next: String) -> Bool {
        guard let last = previous.trimmingCharacters(in: .whitespaces).unicodeScalars.last,
              (0xAC00...0xD7A3).contains(last.value) else { return false }
        let n = next.trimmingCharacters(in: .whitespaces)
        if n.range(of: #"^[가-힣]{1,2}[.,?!…]"#, options: .regularExpression) != nil { return true }
        if n.range(of: #"^[가-힣]\s"#, options: .regularExpression) != nil, let first = n.first {
            return gluedSyllables.contains(first)
        }
        return false
    }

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
