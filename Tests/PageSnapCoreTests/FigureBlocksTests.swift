import XCTest
@testable import PageSnapCore

/// 그림 영역이 있는 쪽의 재구성·책 조립·EPUB 출력을 합성 데이터로 검증한다 (1000×1400 px 쪽).
/// 본문 줄: 높이 0.025, 줄 간격 0.04. 줄 너비는 `naturalWidth`로 글자 수에 맞춘다.
final class FigureBlocksTests: XCTestCase {
    private func L(_ text: String, x: Double = 0.1, y: Double, h: Double = 0.025) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: TextReconstructorTests.naturalWidth(text, h: h), height: h),
                confidence: 0.95)
    }

    private func page(_ index: Int, _ lines: [OCRLine], figures: [NormalizedRect] = []) -> OCRPage {
        OCRPage(index: index, lines: lines, pixelWidth: 1000, pixelHeight: 1400, figures: figures)
    }

    private func figure(y: Double, h: Double, x: Double = 0.1, w: Double = 0.8) -> NormalizedRect {
        NormalizedRect(x: x, y: y, width: w, height: h)
    }

    private let longA = "항구의 새벽은 언제나 소금 냄새로 시작되었다 선창에 매어 둔"
    private let longB = "배들이 낮게 삐걱거리는 소리를 들으며 그는 오래된 해도를 다시 펼쳤다."

    /// 문단 · 그림(안에 글자 두 줄) · 문단
    private func figurePage(withRegion: Bool) -> OCRPage {
        let region = figure(y: 0.30, h: 0.26)
        return page(1, [
            L(longA, y: 0.10), L(longB, y: 0.14),
            L("판매량(권)", x: 0.2, y: 0.34), L("1월 2월 3월", x: 0.3, y: 0.50),   // 그림 안 글자
            L(longA, y: 0.62), L(longB, y: 0.66)
        ], figures: withRegion ? [region] : [])
    }

    func testFigureBlockBetweenParagraphsAndInsideLinesExcluded() {
        let a = TextReconstructor().analyze([figurePage(withRegion: true)])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .figure, .paragraph])
        XCTAssertEqual(a.blocks[1].region, figure(y: 0.30, h: 0.26))
        XCTAssertEqual(a.figures.count, 1)
        XCTAssertFalse(a.blocks.contains { $0.text.contains("판매량") || $0.text.contains("1월") })
        // 영역 안 글자는 .figureText로 y 순서에 남고, 지운 줄(제거됨)로는 치지 않는다
        XCTAssertEqual(a.lines.map(\.role), [.body, .body, .figureText, .figureText, .body, .body])
        XCTAssertEqual(a.figureTextLineCount, 2)
        XCTAssertTrue(a.lines.allSatisfy { !$0.role.isRemoved })
        // 글자 수에서도 빠진다
        let expected = (longA + longB + longA + longB).filter { !$0.isWhitespace }.count
        XCTAssertEqual(a.charCount, expected)
    }

    func testRegionExplainsGapSoNoWholePageImageSuggestion() {
        // 줄 사이 빈 공간 0.455 (쪽 높이의 30% 초과). 영역을 못 찾았으면 지금처럼 권고가 남고,
        // 영역(높이 0.26)이 빈 공간을 설명하면 남는 공간이 0.195라 권고가 사라진다
        let lines = [L(longA, y: 0.10), L(longB, y: 0.14), L(longA, y: 0.62), L(longB, y: 0.66)]
        let without = TextReconstructor().analyze([page(1, lines)])[0]
        XCTAssertEqual(without.imageSuggestion, "그림이 쪽의 큰 부분을 차지함")
        XCTAssertTrue(without.figures.isEmpty)
        let with = TextReconstructor().analyze([page(1, lines, figures: [figure(y: 0.30, h: 0.26)])])[0]
        XCTAssertNil(with.imageSuggestion)
        XCTAssertEqual(with.blocks.map(\.kind), [.paragraph, .figure, .paragraph])
    }

    func testPageWithoutFiguresIsUnchanged() {
        let p = figurePage(withRegion: false)
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertFalse(a.blocks.contains { $0.kind == .figure })
        XCTAssertEqual(a.lines.count, p.lines.count)
        XCTAssertFalse(a.lines.contains { $0.role == .figureText })
    }

    func testFigureInMiddleOfParagraphKeepsOriginalOrder() {
        // 바꾼 규칙(사용자 요청 "원본과 같은 위치"): 그림이 낀 줄은 항상 새 블록이다. 이전에는 앞 줄이 꽉 차고 문장이 안 끝나면
        // 문단을 그림 너머로 이어 그림이 문단 뒤로 밀렸다. 이제 문단 · 그림 · 문단 순서가 원본과 같다
        let region = figure(y: 0.17, h: 0.145)
        let p = page(1, [
            L(longA, y: 0.10), L(longB.replacingOccurrences(of: ".", with: ""), y: 0.14),
            L(longA, y: 0.32), L(longB, y: 0.36)
        ], figures: [region])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .figure, .paragraph])
        XCTAssertTrue(a.blocks[0].text.hasSuffix(longB.replacingOccurrences(of: ".", with: "")))
        XCTAssertEqual(a.blocks[2].text, longA + " " + longB)
        XCTAssertFalse(a.blocks[2].style.indented)  // 그림 뒤 첫 줄은 들여 쓰이지 않았다 → EPUB에서 noindent
    }

    /// 줄 너비 0.8로 꽉 찬 줄 (오른쪽 끝까지 찬 줄)
    private func full(_ text: String, y: Double, w: Double = 0.8) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: 0.1, y: y, width: w, height: 0.025), confidence: 0.95)
    }

    /// 실제 책처럼 그림 위아래에 여백이 있는 배치: 줄 사이 0.282, 그림 높이 0.252 → 남는 공간 0.030은 평소 줄 간격보다 크다.
    private func marginFigurePage(secondLine: String, secondWidth: Double = 0.8, after: String = "놓고 오래 바라보았다.") -> OCRPage {
        page(1, [
            full(longA, y: 0.10), full(secondLine, y: 0.14, w: secondWidth),
            full(after, y: 0.447), full("다음 문장이 이어진다.", y: 0.487)
        ], figures: [figure(y: 0.18, h: 0.252)])
    }

    func testFigureWithMarginsSplitsEvenWhenSentenceContinues() {
        // (a) 앞 줄이 꽉 차고 문장이 안 끝났어도 그림이 끼면 새 블록 (원본과 같은 위치; 이전에는 문단을 이어 그림이 뒤로 밀렸다)
        let a = TextReconstructor().analyze([marginFigurePage(secondLine: "지도를 다시 펼쳐")])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .figure, .paragraph])
        XCTAssertEqual(a.blocks[0].text, longA + " 지도를 다시 펼쳐")
        XCTAssertEqual(a.blocks[2].text, "놓고 오래 바라보았다. 다음 문장이 이어진다.")
        XCTAssertNil(a.imageSuggestion)
    }

    func testFigureWithMarginsSplitsWhenSentenceEnded() {
        // (b) 앞 문장이 끝났다 → 문단, 그림, 문단. 그림 뒤 블록에는 빈 줄을 붙이지 않는다
        let a = TextReconstructor().analyze([marginFigurePage(secondLine: "지도를 다시 펼쳤다.")])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .figure, .paragraph])
        XCTAssertFalse(a.blocks[2].style.spaceBefore)
    }

    func testFigureWithMarginsSplitsWhenPreviousLineEndsShort() {
        // (c) 앞 줄이 짧게 끝났다 → 잇지 않는다
        let a = TextReconstructor().analyze([marginFigurePage(secondLine: "지도를 펼쳐", secondWidth: 0.3)])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .figure, .paragraph])
    }

    /// 실제 캡처 「AI 버블이 만드는 부채의 종말」 6쪽(장 시작 쪽): 위에 장 제목, 0.49부터 본문, 그 사이는 완전히 빈 흰 공간.
    private func chapterOpeningPage(inkRegions: [NormalizedRect]?) -> OCRPage {
        page(6, [
            L("1장 빅 사이클 이론", y: 0.10),
            L(longA, y: 0.49), L(longB, y: 0.53), L(longA, y: 0.57), L(longB, y: 0.61)
        ]).withInk(inkRegions)
    }

    func testEmptyGapWithNoInkIsNotImageSuggestion() {
        // 감지가 돌았고(빈 배열) 빈 공간 띠에 잉크 덩어리가 없으면 빈 여백이라 쪽 전체 이미지 권고가 없다
        XCTAssertNil(TextReconstructor().analyze([chapterOpeningPage(inkRegions: [])])[0].imageSuggestion)
        // 띠 밖(본문 쪽)의 덩어리만 있어도 마찬가지
        let outside = NormalizedRect(x: 0.1, y: 0.50, width: 0.8, height: 0.02)
        XCTAssertNil(TextReconstructor().analyze([chapterOpeningPage(inkRegions: [outside])])[0].imageSuggestion)
    }

    func testEmptyGapWithoutDetectionKeepsSuggestion() {
        // 감지를 안 돌렸으면(nil) 지금처럼 빈 공간 크기만 본다
        XCTAssertEqual(TextReconstructor().analyze([chapterOpeningPage(inkRegions: nil)])[0].imageSuggestion,
                       "그림이 쪽의 큰 부분을 차지함")
    }

    func testPaleFigureInGapKeepsSuggestion() {
        // 옅은 그림(영역으로는 안 잡힘)이 빈 공간에 걸치면 잉크 덩어리가 있으므로 권고가 남는다
        let pale = NormalizedRect(x: 0.1, y: 0.25, width: 0.8, height: 0.12)
        XCTAssertEqual(TextReconstructor().analyze([chapterOpeningPage(inkRegions: [pale])])[0].imageSuggestion,
                       "그림이 쪽의 큰 부분을 차지함")
    }

    func testOCRPageInkRegionsDecodeAndRoundTrip() throws {
        let old = #"{"index":3,"lines":[],"pixelWidth":1000,"pixelHeight":1400,"figures":[]}"#
        XCTAssertNil(try JSONDecoder().decode(OCRPage.self, from: Data(old.utf8)).inkRegions)
        let p = chapterOpeningPage(inkRegions: [figure(y: 0.3, h: 0.1)])
        XCTAssertEqual(try JSONDecoder().decode([OCRPage].self, from: JSONEncoder().encode([p])), [p])
        let none = chapterOpeningPage(inkRegions: nil)
        XCTAssertNil(try JSONDecoder().decode([OCRPage].self, from: JSONEncoder().encode([none]))[0].inkRegions)
    }

    func testTwoFiguresKeepVerticalOrderAndNumbering() {
        let first = figure(y: 0.22, h: 0.10), second = figure(y: 0.45, h: 0.10)
        let p = page(7, [
            L(longA, y: 0.10), L(longB, y: 0.14),
            L(longA, y: 0.36), L(longB, y: 0.40),
            L(longA, y: 0.60), L(longB, y: 0.64)
        ], figures: [second, first])  // 일부러 거꾸로
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .figure, .paragraph, .figure, .paragraph])
        XCTAssertEqual(a.figures, [first, second])
        let doc = BookDocument.assemble(title: "t", author: "", pages: [a], imagePages: [])
        XCTAssertEqual(doc.figureCount, 2)
        XCTAssertEqual(doc.blocks.compactMap(\.figureKey), [FigureKey(page: 7, index: 1), FigureKey(page: 7, index: 2)])
        // 쪽 전체를 이미지로 넣으면 그림 블록은 없다
        let asImage = BookDocument.assemble(title: "t", author: "", pages: [a], imagePages: [7])
        XCTAssertEqual(asImage.figureCount, 0)
        XCTAssertEqual(asImage.blocks.map(\.kind), [.image])
    }

    func testParagraphAcrossPageBoundaryStaysSeparateWhenFigureBetween() {
        // 3쪽: 문장이 끝나지 않은 문단 + 쪽 끝 그림 / 4쪽: 쪽 처음 그림 + 이어지는 문단
        let p3 = page(3, [
            L(longA, y: 0.10), L("낡은 선을 천천히 따라가며", y: 0.14),
            L("그래프 제목", x: 0.3, y: 0.32)
        ], figures: [figure(y: 0.28, h: 0.2)])
        let p4 = page(4, [
            L("표 머리", x: 0.3, y: 0.08),
            L("다음 기항지까지 남은 거리를 셈해 보았다.", y: 0.32)
        ], figures: [figure(y: 0.05, h: 0.15)])
        let result = TextReconstructor().analyze([p3, p4])
        XCTAssertEqual(result[0].blocks.map(\.kind), [.paragraph, .figure])
        XCTAssertEqual(result[1].blocks.map(\.kind), [.figure, .paragraph])
        XCTAssertTrue(result[0].blocks[0].continuesToNext)
        XCTAssertTrue(result[1].blocks[1].continuesFromPrevious)

        let doc = BookDocument.assemble(title: "t", author: "", pages: result, imagePages: [])
        // 실제 session-20261117-205438 13쪽: 그림이 쪽 맨 위, 그 아래 "급격히 낮아졌다…"가 앞 쪽 끝 문단에서 이어진다.
        // 이어 붙이면 그림이 문단 뒤로 밀려 원본과 달라지므로, 사이에 그림이 있으면 합치지 않고 별도 문단으로 둔다
        XCTAssertEqual(doc.blocks.map(\.kind), [.paragraph, .figure, .figure, .paragraph])
        XCTAssertEqual(doc.blocks[0].text, longA + " 낡은 선을 천천히 따라가며")
        XCTAssertEqual(doc.blocks[1].figureKey, FigureKey(page: 3, index: 1))
        XCTAssertEqual(doc.blocks[2].figureKey, FigureKey(page: 4, index: 1))
        XCTAssertEqual(doc.blocks[3].text, "다음 기항지까지 남은 거리를 셈해 보았다.")
        XCTAssertFalse(doc.blocks[3].style.indented)  // EPUB에서 noindent
    }

    func testFigureAtPageStartDoesNotLinkWhenSentenceEnded() {
        let p1 = page(1, [L(longA, y: 0.10), L(longB, y: 0.14)], figures: [])
        let p2 = page(2, [L("글자", x: 0.3, y: 0.08), L(longA, y: 0.30), L(longB, y: 0.34)], figures: [figure(y: 0.05, h: 0.15)])
        let result = TextReconstructor().analyze([p1, p2])
        XCTAssertFalse(result[1].blocks.contains { $0.continuesFromPrevious })
    }

    func testExcludedPageDropsItsFigures() {
        let a = TextReconstructor().analyze([figurePage(withRegion: true)])
        let doc = BookDocument.assemble(title: "t", author: "", pages: a, imagePages: [], excludedPages: [1])
        XCTAssertEqual(doc.figureCount, 0)
    }

    // MARK: - OCRPage 저장 형식

    func testOCRPageDecodesJSONWithoutFiguresKey() throws {
        let old = #"{"index":3,"lines":[{"text":"안녕","box":{"x":0.1,"y":0.2,"width":0.3,"height":0.02},"confidence":0.9}],"pixelWidth":1000,"pixelHeight":1400}"#
        let decoded = try JSONDecoder().decode(OCRPage.self, from: Data(old.utf8))
        XCTAssertEqual(decoded.index, 3)
        XCTAssertEqual(decoded.lines.count, 1)
        XCTAssertEqual(decoded.figures, [])
    }

    func testOCRPageFiguresRoundTrip() throws {
        let p = page(5, [L(longA, y: 0.1)], figures: [figure(y: 0.3, h: 0.2)])
        let data = try JSONEncoder().encode([p])
        XCTAssertEqual(try JSONDecoder().decode([OCRPage].self, from: data), [p])
    }

    // MARK: - EPUB

    private func epubDocument() -> BookDocument {
        BookDocument(title: "그림 책", author: "저자", blocks: [
            BookBlock(kind: .heading, text: "1장", page: 1),
            BookBlock(kind: .paragraph, text: "앞 문단입니다.", page: 1),
            BookBlock(kind: .figure, text: "", page: 5, region: figure(y: 0.2, h: 0.2), figureIndex: 1),
            BookBlock(kind: .figure, text: "", page: 5, region: figure(y: 0.6, h: 0.2), figureIndex: 2),  // 데이터 없음
            BookBlock(kind: .paragraph, text: "뒤 문단입니다.", page: 5)
        ])
    }

    private func epubEntries(figures: [FigureKey: Data]) -> [ZipEntry] {
        EPUBBuilder(document: epubDocument(), images: [:], cover: nil, figures: figures,
                    identifier: "00000000-0000-0000-0000-000000000002",
                    modified: Date(timeIntervalSince1970: 1_800_000_000)).entries()
    }

    func testEPUBContainsFigureImageManifestAndMarkup() {
        let entries = epubEntries(figures: [FigureKey(page: 5, index: 1): Data([0xFF, 0xD8, 0x05])])
        let paths = Set(entries.map(\.path))
        XCTAssertTrue(paths.contains("OEBPS/images/fig-0005-1.jpg"))
        XCTAssertFalse(paths.contains("OEBPS/images/fig-0005-2.jpg"))  // 데이터가 없는 그림은 건너뛴다

        let opf = String(decoding: entries.first { $0.path == "OEBPS/content.opf" }!.data, as: UTF8.self)
        XCTAssertTrue(opf.contains(#"<item id="fig5-1" href="images/fig-0005-1.jpg" media-type="image/jpeg"/>"#))
        XCTAssertFalse(opf.contains("fig-0005-2"))

        let chapter = String(decoding: entries.first { $0.path == "OEBPS/chapter-001.xhtml" }!.data, as: UTF8.self)
        let img = #"<div class="figure"><img src="images/fig-0005-1.jpg" alt="5쪽 그림"/></div>"#
        XCTAssertTrue(chapter.contains(img))
        // 문단 사이 제자리
        let before = chapter.range(of: "앞 문단입니다.")!.upperBound
        let at = chapter.range(of: img)!.lowerBound
        let after = chapter.range(of: "뒤 문단입니다.")!.lowerBound
        XCTAssertLessThan(before, at)
        XCTAssertLessThan(at, after)

        let css = String(decoding: entries.first { $0.path == "OEBPS/style.css" }!.data, as: UTF8.self)
        XCTAssertTrue(css.contains(".figure {"))
        XCTAssertTrue(css.contains("page-break-inside: avoid"))
        XCTAssertTrue(css.contains(".figure img { max-width: 100%; }"))
    }

    func testEPUBWithFiguresIsWellFormedAndArchives() throws {
        let builder = EPUBBuilder(document: epubDocument(), images: [:], cover: nil,
                                  figures: [FigureKey(page: 5, index: 1): Data([0xFF, 0xD8, 0x05])])
        for entry in builder.entries() where [".xhtml", ".opf", ".ncx"].contains(where: { entry.path.hasSuffix($0) }) {
            let parser = XMLParser(data: entry.data)
            XCTAssertTrue(parser.parse(), "\(entry.path): \(parser.parserError?.localizedDescription ?? "")")
        }
        XCTAssertGreaterThan(try builder.archive().count, 500)
    }

    func testEPUBWithoutFigureDataHasNoFigureStyleOrFiles() {
        let entries = epubEntries(figures: [:])
        XCTAssertFalse(entries.contains { $0.path.contains("fig-") })
        let css = String(decoding: entries.first { $0.path == "OEBPS/style.css" }!.data, as: UTF8.self)
        XCTAssertFalse(css.contains(".figure"))
        let chapter = String(decoding: entries.first { $0.path == "OEBPS/chapter-001.xhtml" }!.data, as: UTF8.self)
        XCTAssertFalse(chapter.contains("class=\"figure\""))
    }
}

private extension OCRPage {
    func withInk(_ regions: [NormalizedRect]?) -> OCRPage {
        var p = self
        p.inkRegions = regions
        return p
    }
}
