import XCTest
@testable import PageSnapCore

final class TitleCorrectionTests: XCTestCase {
    private let refs = ["독서의 기술", "고명환"]

    func testFixesLookalikeSyllablesFromTitle() {
        // 표지 장식 글꼴: 서 → 설 (받침만 다름)
        XCTAssertEqual(TitleCorrection.correct("독설의 기술", references: refs), "독서의 기술")
        // 줄바꿈·띄어쓰기는 원문 그대로 두고 글자만 고친다
        XCTAssertEqual(TitleCorrection.correct("독설의\n기술", references: refs), "독서의\n기술")
        XCTAssertEqual(TitleCorrection.correct("『독설의 기술』을 읽고", references: refs), "『독서의 기술』을 읽고")
        XCTAssertEqual(TitleCorrection.correct("지은이 고멍환", references: refs), "지은이 고명환")
    }

    /// 실제 표지: 장식 배치라 "독설의" / "기" / "술"이 따로 인식됨
    func testStandaloneTitleWordOnItsOwnLine() {
        XCTAssertEqual(TitleCorrection.correct("독설의", references: refs), "독서의")
        XCTAssertEqual(TitleCorrection.correct("독설의\n기술", references: refs), "독서의\n기술")
        // 본문 줄 속의 낱말은 건드리지 않는다
        XCTAssertEqual(TitleCorrection.correct("그는 독설의 대가였다", references: refs), "그는 독설의 대가였다")
    }

    func testLeavesDifferentWordsAlone() {
        // "기술" / "기쁨": 술↔쁨은 자모가 모두 달라 다른 낱말
        XCTAssertEqual(TitleCorrection.correct("독서의 기쁨을 안다", references: refs), "독서의 기쁨을 안다")
        XCTAssertEqual(TitleCorrection.correct("독서의 기술", references: refs), "독서의 기술")
        XCTAssertEqual(TitleCorrection.correct("평범한 문장이다", references: refs), "평범한 문장이다")
        // 짧은 기준은 쓰지 않는다
        XCTAssertEqual(TitleCorrection.correct("나는 간다", references: ["나"]), "나는 간다")
    }

    func testMismatchLimit() {
        // 6자 미만은 1자까지만 (두 글자가 다르면 다른 말로 본다)
        XCTAssertEqual(TitleCorrection.correct("고멍한", references: ["고명환"]), "고멍한")
        XCTAssertEqual(TitleCorrection.correct("독설의 기숟", references: ["독서의 기술"]), "독설의 기숟")
        // 6자 이상은 2자까지 (을→울, 읽→일)
        XCTAssertEqual(TitleCorrection.correct("하루라도 책울 일지", references: ["하루라도 책을 읽지"]), "하루라도 책을 읽지")
    }

    func testJamoDistance() {
        XCTAssertEqual(TitleCorrection.jamoDistance("서", "설"), 1)
        XCTAssertEqual(TitleCorrection.jamoDistance("루", "뤼"), 1)
        XCTAssertEqual(TitleCorrection.jamoDistance("술", "쁨"), 3)
        XCTAssertNil(TitleCorrection.jamoDistance("A", "서"))
    }

    func testAssembleAppliesCorrectionAndChapterTitles() {
        let page = PageAnalysis(index: 1, lines: [], blocks: [PageBlock(kind: .heading, text: "독설의\n기술")],
                                charCount: 5, meanConfidence: 1, imageSuggestion: nil)
        let doc = BookDocument.assemble(title: "독서의 기술", author: "", pages: [page], imagePages: [])
        XCTAssertEqual(doc.blocks[0].text, "독서의\n기술")
        XCTAssertEqual(doc.chapters().map(\.title), ["독서의 기술"])
    }

    /// 미리보기에서 뺀 쪽(빈 쪽, 로딩 화면, 마지막 안내 화면)은 EPUB에 들어가지 않는다
    func testAssembleSkipsExcludedPages() {
        func page(_ i: Int, _ text: String) -> PageAnalysis {
            PageAnalysis(index: i, lines: [], blocks: [PageBlock(kind: .paragraph, text: text)], charCount: text.count,
                         meanConfidence: 1, imageSuggestion: nil)
        }
        let pages = [page(1, "첫 쪽"), page(2, ""), page(3, "셋째 쪽"), page(4, "마지막 페이지입니다")]
        let doc = BookDocument.assemble(title: "t", author: "", pages: pages, imagePages: [2], excludedPages: [2, 4])
        XCTAssertEqual(doc.blocks.map(\.page), [1, 3])
        XCTAssertFalse(doc.blocks.contains { $0.kind == .image })
    }
}
