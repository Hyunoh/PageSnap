import Foundation

public enum BookBlockKind: String, Sendable, Equatable {
    case heading
    case paragraph
    /// 쪽 전체를 이미지로 넣는다.
    case image
}

public struct BookBlock: Sendable, Equatable {
    public var kind: BookBlockKind
    public var text: String
    /// 이 블록이 시작된 캡처 번호
    public var page: Int

    public init(kind: BookBlockKind, text: String, page: Int) {
        self.kind = kind
        self.text = text
        self.page = page
    }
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

    public init(title: String, author: String, blocks: [BookBlock]) {
        self.title = title
        self.author = author
        self.blocks = blocks
    }

    /// 쪽별 분석 결과를 이어 붙여 책을 만든다.
    /// - Parameter imagePages: 이미지로 넣을 캡처 번호
    public static func assemble(title: String, author: String, pages: [PageAnalysis], imagePages: Set<Int>) -> BookDocument {
        var blocks: [BookBlock] = []
        for page in pages {
            if imagePages.contains(page.index) {
                blocks.append(BookBlock(kind: .image, text: "", page: page.index))
                continue
            }
            for block in page.blocks {
                switch block.kind {
                case .heading:
                    blocks.append(BookBlock(kind: .heading, text: block.text, page: page.index))
                case .paragraph:
                    if block.continuesFromPrevious, let last = blocks.last, last.kind == .paragraph {
                        blocks[blocks.count - 1].text = TextReconstructor.join(last.text, block.text)
                    } else {
                        blocks.append(BookBlock(kind: .paragraph, text: block.text, page: page.index))
                    }
                }
            }
        }
        return BookDocument(title: title, author: author, blocks: blocks)
    }

    public var headingCount: Int { blocks.filter { $0.kind == .heading }.count }
    public var paragraphCount: Int { blocks.filter { $0.kind == .paragraph }.count }

    /// 제목마다 장을 나눈다. 제목이 없으면 `pagesPerChunk`쪽 단위로 나눈다.
    public func chapters(pagesPerChunk: Int = 30) -> [BookChapter] {
        guard !blocks.isEmpty else { return [] }
        var chapters: [BookChapter] = []

        if headingCount > 0 {
            var current = BookChapter(title: "앞부분", blocks: [])
            for block in blocks {
                if block.kind == .heading {
                    if !current.blocks.isEmpty { chapters.append(current) }
                    current = BookChapter(title: block.text, blocks: [block])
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
