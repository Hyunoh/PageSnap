import Foundation

public enum BookBlockKind: String, Sendable, Equatable {
    case heading
    case paragraph
    case epigraph
    case blockquote
    case scene
    case footnote
    case listItem
    /// 쪽 전체를 이미지로 넣는다.
    case image
    /// 쪽의 그림·표 영역만 잘라 넣는다 (`BookBlock.region`).
    case figure

    init(_ kind: PageBlockKind) {
        switch kind {
        case .heading: self = .heading
        case .paragraph: self = .paragraph
        case .epigraph: self = .epigraph
        case .blockquote: self = .blockquote
        case .scene: self = .scene
        case .footnote: self = .footnote
        case .listItem: self = .listItem
        case .figure: self = .figure
        }
    }
}

/// 책 속 그림 하나를 가리키는 키: 캡처 번호 + 그 쪽 안에서의 순번(1부터).
public struct FigureKey: Hashable, Sendable {
    public var page: Int
    public var index: Int

    public init(page: Int, index: Int) {
        self.page = page
        self.index = index
    }
}

public struct BookBlock: Sendable, Equatable {
    public var kind: BookBlockKind
    public var text: String
    /// 이 블록이 시작된 캡처 번호
    public var page: Int
    public var style: BlockStyle
    /// 제목 단계: 2 = 장, 3 = 절
    public var headingLevel: Int
    /// 그림 블록의 원본 영역 (좌상단 원점, 0~1)
    public var region: NormalizedRect?
    /// 그림 블록의 쪽 안 순번 (1부터). 그림이 아니면 0.
    public var figureIndex: Int

    public init(kind: BookBlockKind, text: String, page: Int, style: BlockStyle = .plain, headingLevel: Int = 2,
                region: NormalizedRect? = nil, figureIndex: Int = 0) {
        self.kind = kind
        self.text = text
        self.page = page
        self.style = style
        self.headingLevel = headingLevel
        self.region = region
        self.figureIndex = figureIndex
    }

    public var figureKey: FigureKey? { kind == .figure ? FigureKey(page: page, index: figureIndex) : nil }
}

public struct BookChapter: Sendable, Equatable {
    public var title: String
    public var blocks: [BookBlock]
}

/// EPUB으로 만들 책 전체.
public struct BookDocument: Sendable, Equatable {
    public var title: String
    public var author: String
    public var blocks: [BookBlock]
    /// 본문 문단 첫 줄 들여쓰기 폭 (em). 원본 첫 줄 들여쓰기의 책 전체 중앙값을 0.5 단위로 반올림해 1~3으로 제한한다. 잴 문단이 없으면 1.
    public var indentEm: Double

    public init(title: String, author: String, blocks: [BookBlock], indentEm: Double = 1) {
        self.title = title
        self.author = author
        self.blocks = blocks
        self.indentEm = indentEm
    }

    /// 들여쓰기 측정값들의 중앙값을 0.5 단위로 반올림, 1~3em으로 제한. 값이 없으면 1.
    public static func indentWidth(from values: [Double]) -> Double {
        let sorted = values.filter { $0 > 0 }.sorted()
        guard !sorted.isEmpty else { return 1 }
        let mid = sorted.count / 2
        let median = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2
        return min(3, max(1, (median * 2).rounded() / 2))
    }

    /// 쪽별 분석 결과를 이어 붙여 책을 만든다. 제목·저자와 한두 글자만 다르게 읽힌 곳은 바로잡는다.
    /// - Parameters:
    ///   - imagePages: 이미지로 넣을 캡처 번호
    ///   - excludedPages: 빼는 캡처 번호 (빈 쪽, 로딩 화면, 마지막 안내 화면 등)
    public static func assemble(title: String, author: String, pages: [PageAnalysis], imagePages: Set<Int>,
                                excludedPages: Set<Int> = []) -> BookDocument {
        let references = TitleCorrection.references(title: title, author: author)
        var blocks: [BookBlock] = []
        var indents: [Double] = []
        for page in pages where !excludedPages.contains(page.index) {
            if imagePages.contains(page.index) {
                blocks.append(BookBlock(kind: .image, text: "", page: page.index))
                continue
            }
            indents += page.blocks.filter { $0.kind == .paragraph && $0.style.indented }.map(\.indentEm)
            var figureNumber = 0
            for block in page.blocks {
                if block.kind == .figure {
                    figureNumber += 1
                    blocks.append(BookBlock(kind: .figure, text: "", page: page.index, region: block.region, figureIndex: figureNumber))
                    continue
                }
                // 쪽 경계에서 끊긴 문단은 앞 문단에 이어 붙이고, 앞 문단의 편집 효과를 유지한다.
                // 앞 문단과 이 블록 사이에 그림이 끼어 있으면(앞 문단이 마지막 블록이 아니면) 합치지 않는다.
                // 합치면 그림이 문단 뒤로 밀려 원본 자리(쪽 맨 위 그림 → 이어지는 문단)와 달라진다.
                // 이어지는 문단은 별도 문단으로 두며 들여 쓰지 않는다 (continuesFromPrevious는 !indented일 때만 선다).
                if block.kind == .paragraph, block.continuesFromPrevious,
                   let at = blocks.indices.last, blocks[at].kind == .paragraph {
                    let next = TitleCorrection.correct(block.text, references: references)
                    blocks[at].text = block.joinsWithoutSpace
                        ? blocks[at].text.trimmingCharacters(in: .whitespaces) + next.trimmingCharacters(in: .whitespaces)
                        : TextReconstructor.join(blocks[at].text, next)
                    continue
                }
                blocks.append(BookBlock(kind: BookBlockKind(block.kind), text: TitleCorrection.correct(block.text, references: references),
                                        page: page.index,
                                        style: block.style, headingLevel: block.headingLevel))
            }
        }
        return BookDocument(title: title, author: author, blocks: blocks, indentEm: indentWidth(from: indents))
    }

    public var headingCount: Int { blocks.filter { $0.kind == .heading }.count }
    public var paragraphCount: Int { blocks.filter { $0.kind == .paragraph }.count }
    /// 잘라 넣을 그림·표 영역 수
    public var figureCount: Int { blocks.filter { $0.kind == .figure }.count }

    /// 여러 줄 제목을 목차용 한 줄로 (줄바꿈·연 구분 → 공백 하나).
    public static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// 장 제목(2단계)마다 장을 나눈다. 절 제목(3단계)은 장 안에 남는다.
    /// 제목이 없으면 `pagesPerChunk`쪽 단위로 나눈다.
    public func chapters(pagesPerChunk: Int = 30) -> [BookChapter] {
        guard !blocks.isEmpty else { return [] }
        var chapters: [BookChapter] = []

        if blocks.contains(where: { $0.kind == .heading && $0.headingLevel <= 2 }) {
            var current = BookChapter(title: "앞부분", blocks: [])
            for block in blocks {
                if block.kind == .heading, block.headingLevel <= 2 {
                    if !current.blocks.isEmpty { chapters.append(current) }
                    current = BookChapter(title: Self.oneLine(block.text), blocks: [block])
                } else {
                    current.blocks.append(block)
                }
            }
            if !current.blocks.isEmpty { chapters.append(current) }
            return chapters
        }

        let chunk = max(1, pagesPerChunk)
        let firstPage = blocks[0].page
        var groups: [Int: [BookBlock]] = [:]
        for block in blocks {
            groups[(block.page - firstPage) / chunk, default: []].append(block)
        }
        for key in groups.keys.sorted() {
            let group = groups[key]!
            let from = group.map(\.page).min()!
            let to = group.map(\.page).max()!
            chapters.append(BookChapter(title: from == to ? "\(from)쪽" : "\(from)–\(to)쪽", blocks: group))
        }
        return chapters
    }
}
