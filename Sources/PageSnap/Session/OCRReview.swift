import Foundation
import Observation
import PageSnapCore

/// 글자 인식 미리보기 상태: 쪽별 재구성 결과와 사용자가 고른 "이미지로 넣기" 쪽.
@MainActor
@Observable
final class OCRReview {
    let pages: [PageAnalysis]
    /// 캡처 번호 → 원본 이미지
    let frames: [Int: URL]
    /// 인식할 때 적용한 앞/뒤 제외 (바뀌면 다시 인식해야 함)
    let excludeFront: Int
    let excludeBack: Int

    var imagePages: Set<Int>
    /// EPUB에서 빼는 쪽 (빈 쪽, 로딩 화면, 마지막 안내 화면 등)
    var excludedPages: Set<Int> = []
    var selectedPage: Int
    var title: String
    var author: String

    init(pages: [PageAnalysis], frames: [Int: URL], title: String, excludeFront: Int, excludeBack: Int) {
        self.pages = pages
        self.frames = frames
        self.title = title
        self.author = ""
        self.excludeFront = excludeFront
        self.excludeBack = excludeBack
        self.imagePages = Set(pages.filter(\.suggestsImage).map(\.index))
        self.selectedPage = pages.first?.index ?? 1
    }

    var document: BookDocument {
        BookDocument.assemble(title: title, author: author, pages: pages, imagePages: imagePages, excludedPages: excludedPages)
    }

    var selected: PageAnalysis? {
        pages.first { $0.index == selectedPage }
    }

    var suggestedCount: Int { pages.filter(\.suggestsImage).count }

    var chapterTitles: [String] {
        document.chapters().map(\.title)
    }

    /// 표지: 빼지 않은 첫 쪽
    var coverPage: Int? { pages.first { !excludedPages.contains($0.index) }?.index }

    /// 글자가 하나도 인식되지 않은 쪽 (로딩 화면, 빈 쪽 등)
    var blankPages: [Int] { pages.filter { $0.lines.isEmpty }.map(\.index) }

    func isExcluded(_ page: Int) -> Bool { excludedPages.contains(page) }

    func setExcluded(_ page: Int, _ on: Bool) {
        if on { excludedPages.insert(page) } else { excludedPages.remove(page) }
    }

    func excludeBlankPages() {
        excludedPages.formUnion(blankPages)
    }

    /// 목록에 보일 쪽 제목 (제목·저자 보정 적용)
    func headingLabel(_ page: PageAnalysis) -> String? {
        page.blocks.first { $0.kind == .heading }.map {
            BookDocument.oneLine(TitleCorrection.correct($0.text, references: TitleCorrection.references(title: title, author: author)))
        }
    }

    func isImage(_ page: Int) -> Bool { imagePages.contains(page) }

    func setImage(_ page: Int, _ on: Bool) {
        if on { imagePages.insert(page) } else { imagePages.remove(page) }
    }
}
