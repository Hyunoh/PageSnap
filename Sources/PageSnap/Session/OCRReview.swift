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
        BookDocument.assemble(title: title, author: author, pages: pages, imagePages: imagePages)
    }

    var selected: PageAnalysis? {
        pages.first { $0.index == selectedPage }
    }

    var suggestedCount: Int { pages.filter(\.suggestsImage).count }

    var chapterTitles: [String] {
        document.chapters().map(\.title)
    }

    var coverPage: Int? { pages.first?.index }

    func isImage(_ page: Int) -> Bool { imagePages.contains(page) }

    func setImage(_ page: Int, _ on: Bool) {
        if on { imagePages.insert(page) } else { imagePages.remove(page) }
    }
}
