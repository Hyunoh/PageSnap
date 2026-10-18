import XCTest
@testable import PageSnapCore

/// 합성 OCR 결과(1000×1400 px 쪽)로 재구성 규칙을 검증한다.
/// 본문 줄: 높이 0.025, 줄 간격 0.04 → 줄 사이 빈 공간 0.015.
final class TextReconstructorTests: XCTestCase {
    private func L(_ text: String, x: Double = 0.1, y: Double, w: Double? = nil, h: Double = 0.025, c: Double = 0.95) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: w ?? Self.naturalWidth(text, h: h), height: h), confidence: c)
    }

    /// 너비를 주지 않으면 글자 수에 맞는 자연스러운 너비 (본문 한 줄 ≈ 0.8)
    static func naturalWidth(_ text: String, h: Double) -> Double {
        (TextReconstructor.textUnits(text) ?? Double(text.count) * 0.5) * h * 0.835 * 1.4
    }

    private func page(_ index: Int, _ lines: [OCRLine]) -> OCRPage {
        OCRPage(index: index, lines: lines, pixelWidth: 1000, pixelHeight: 1400)
    }

    private let longA = "항구의 새벽은 언제나 소금 냄새로 시작되었다 선창에 매어 둔"
    private let longB = "배들이 낮게 삐걱거리는 소리를 들으며 그는 오래된 해도를"

    func testParagraphsSplitByIndentAndShortLine() {
        let p = page(1, [
            L(longA, x: 0.14, y: 0.15, w: 0.76),
            L("다시 펼쳤다.", y: 0.19),
            L(longB, x: 0.14, y: 0.23, w: 0.76),
            L("기록했다.", y: 0.27)
        ])
        let result = TextReconstructor().analyze([p])
        XCTAssertEqual(result[0].blocks.map(\.kind), [.paragraph, .paragraph])
        XCTAssertEqual(result[0].blocks[0].text, longA + " 다시 펼쳤다.")
        XCTAssertEqual(result[0].blocks[1].text, longB + " 기록했다.")
        XCTAssertNil(result[0].imageSuggestion)
    }

    func testLargeGapStartsNewParagraph() {
        let p = page(1, [
            L(longA, y: 0.15),
            L(longB, y: 0.19),
            L(longA, y: 0.30),   // 큰 빈 공간 뒤 (들여쓰기 없는 문단)
            L(longB, y: 0.34)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.count, 2)
    }

    func testRunningHeaderAndPageNumberRemoved() {
        let pages = (1...3).map { n in
            page(n, [
                L("바다를 건너는 법   1장 출항 준비", x: 0.1, y: 0.03, h: 0.015),
                L(longA, x: 0.14, y: 0.15, w: 0.76),
                L(longB + ".", y: 0.19),
                L("\(n)", x: 0.48, y: 0.95, h: 0.015)
            ])
        }
        let result = TextReconstructor().analyze(pages)
        for analysis in result {
            XCTAssertEqual(analysis.lines.first?.role, .runningHeader)
            XCTAssertEqual(analysis.lines.last?.role, .pageNumber)
            XCTAssertEqual(analysis.blocks.count, 1)
            XCTAssertFalse(analysis.blocks[0].text.contains("출항 준비"))
        }
    }

    func testPageNumberPatterns() {
        XCTAssertTrue(TextReconstructor.isPageNumber("12"))
        XCTAssertTrue(TextReconstructor.isPageNumber("- 12 -"))
        XCTAssertTrue(TextReconstructor.isPageNumber("12 / 300"))
        XCTAssertTrue(TextReconstructor.isPageNumber("12쪽"))
        XCTAssertFalse(TextReconstructor.isPageNumber("1장"))
        XCTAssertFalse(TextReconstructor.isPageNumber("2026년"))
    }

    func testChapterLabelMergesWithHeading() {
        let p = page(5, [
            L("1장", y: 0.15, h: 0.02),
            L("출항 준비", y: 0.20, h: 0.04),
            L(longA, x: 0.14, y: 0.30, w: 0.76),
            L(longB, y: 0.34),
            L("끝났다.", y: 0.38)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.first?.kind, .heading)
        XCTAssertEqual(blocks.first?.text, "1장 출항 준비")
        XCTAssertEqual(blocks.count, 2)
        XCTAssertEqual(blocks[1].kind, .paragraph)
    }

    func testSentenceContinuesAcrossPages() {
        let p1 = page(3, [
            L(longA, x: 0.14, y: 0.15, w: 0.76),
            L("낡은 선을 천천히 따라가며", y: 0.19)
        ])
        let p2 = page(4, [
            L("다음 기항지까지 남은 거리를 셈해 보았다.", y: 0.15),
            L(longB, x: 0.14, y: 0.19, w: 0.76),
            L("적었다.", y: 0.23)
        ])
        let result = TextReconstructor().analyze([p1, p2])
        XCTAssertTrue(result[0].blocks.last!.continuesToNext)
        XCTAssertTrue(result[1].blocks[0].continuesFromPrevious)

        let doc = BookDocument.assemble(title: "t", author: "", pages: result, imagePages: [])
        XCTAssertEqual(doc.blocks[0].text, longA + " 낡은 선을 천천히 따라가며 다음 기항지까지 남은 거리를 셈해 보았다.")
        XCTAssertEqual(doc.blocks[0].page, 3)
        XCTAssertEqual(doc.blocks.count, 2)
    }

    func testNoContinuationAfterSentenceEnd() {
        let p1 = page(1, [L(longA, x: 0.14, y: 0.15, w: 0.76), L("끝났다.", y: 0.19)])
        let p2 = page(2, [L(longB, y: 0.15), L("적었다.", y: 0.19)])
        let result = TextReconstructor().analyze([p1, p2])
        XCTAssertFalse(result[1].blocks[0].continuesFromPrevious)
    }

    func testImagePageSuggestions() {
        let cover = page(1, [L("ESSAY 바다를 건너는 법", y: 0.4)])
        let empty = page(2, [])
        let lowConfidence = page(3, [L(longA, y: 0.15, c: 0.3), L(longB, y: 0.19, c: 0.3)])
        let figure = page(4, [
            L(longA, y: 0.15), L(longB, y: 0.19),
            L(longA, y: 0.70), L(longB, y: 0.74)
        ])
        let result = TextReconstructor().analyze([cover, empty, lowConfidence, figure])
        XCTAssertNotNil(result[0].imageSuggestion)
        XCTAssertEqual(result[1].imageSuggestion, "인식된 글자 없음")
        XCTAssertNotNil(result[2].imageSuggestion)
        XCTAssertEqual(result[3].imageSuggestion, "그림이 쪽의 큰 부분을 차지함")
    }

    func testFragmentsOnSameLineAreMerged() {
        let merged = TextReconstructor.mergeFragments([
            L("둘째", x: 0.5, y: 0.2),
            L("첫째", x: 0.1, y: 0.201),
            L("다음 줄", x: 0.1, y: 0.3)
        ])
        XCTAssertEqual(merged.map(\.text), ["첫째 둘째", "다음 줄"])
    }

    func testJoin() {
        XCTAssertEqual(TextReconstructor.join("가나", "다라"), "가나 다라")
        XCTAssertEqual(TextReconstructor.join("infor-", "mation"), "information")
        XCTAssertEqual(TextReconstructor.join("e-", "Book"), "e- Book")
        XCTAssertEqual(TextReconstructor.join("", "다라"), "다라")
    }

    func testImageOverrideInAssemble() {
        let result = TextReconstructor().analyze([
            page(1, [L(longA, y: 0.15), L(longB + ".", y: 0.19)]),
            page(2, [L(longA, y: 0.15), L(longB + ".", y: 0.19)])
        ])
        let doc = BookDocument.assemble(title: "t", author: "a", pages: result, imagePages: [1])
        XCTAssertEqual(doc.blocks.first?.kind, .image)
        XCTAssertEqual(doc.blocks.first?.page, 1)
        XCTAssertEqual(doc.blocks.last?.kind, .paragraph)
    }
}

final class BookDocumentTests: XCTestCase {
    func testChaptersSplitAtHeadings() {
        let doc = BookDocument(title: "t", author: "", blocks: [
            BookBlock(kind: .image, text: "", page: 1),
            BookBlock(kind: .heading, text: "1장", page: 2),
            BookBlock(kind: .paragraph, text: "a", page: 2),
            BookBlock(kind: .heading, text: "2장", page: 5),
            BookBlock(kind: .paragraph, text: "b", page: 5)
        ])
        let chapters = doc.chapters()
        XCTAssertEqual(chapters.map(\.title), ["앞부분", "1장", "2장"])
        XCTAssertEqual(chapters[1].blocks.count, 2)
    }

    func testChaptersByPageChunksWithoutHeadings() {
        let blocks = (1...65).map { BookBlock(kind: .paragraph, text: "p\($0)", page: $0) }
        let chapters = BookDocument(title: "t", author: "", blocks: blocks).chapters(pagesPerChunk: 30)
        XCTAssertEqual(chapters.map(\.title), ["1–30쪽", "31–60쪽", "61–65쪽"])
    }
}
