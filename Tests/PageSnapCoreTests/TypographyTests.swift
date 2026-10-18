import XCTest
@testable import PageSnapCore

/// 원문 조판(편집 기법)을 감지해 EPUB에 옮기는지 확인한다. 합성 쪽: 1000×1400 px, 본문 줄 높이 0.025.
final class TypographyTests: XCTestCase {
    private func L(_ text: String, x: Double = 0.1, y: Double, w: Double = 0.8, h: Double = 0.025,
                   color: RGBColor? = nil) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: w, height: h), confidence: 0.95, color: color)
    }

    private func page(_ index: Int, _ lines: [OCRLine]) -> OCRPage {
        OCRPage(index: index, lines: lines, pixelWidth: 1000, pixelHeight: 1400)
    }

    private let longA = "항구의 새벽은 언제나 소금 냄새로 시작되었다 선창에 매어 둔"
    private let longB = "배들이 낮게 삐걱거리는 소리를 들으며 그는 오래된 해도를"

    /// 사용자 캡처(안중근 인용) 구성: 큰 글씨 4줄 인용문 + 출처 + 빈 줄 + 들여쓰기 없는 본문
    func testEpigraphIsNotHeadingAndKeepsLineBreaks() {
        let p = page(13, [
            L("“하루라도", x: 0.2, y: 0.12, w: 0.2, h: 0.04),
            L("책을 읽지 않으면", x: 0.2, y: 0.18, w: 0.3, h: 0.04),
            L("입안에", x: 0.2, y: 0.30, w: 0.12, h: 0.04),
            L("가시가 돋는다”", x: 0.2, y: 0.36, w: 0.25, h: 0.04),
            L("하루라도 책을 읽지 않으면 입안에 가시가 돋는다(一日不讀書 口中生荊棘).", x: 0.2, y: 0.50, w: 0.5),
            L("_안중근", x: 0.19, y: 0.54, w: 0.06),
            L(longA, y: 0.66),
            L(longB, y: 0.70),
            L("끝이었다.", y: 0.74, w: 0.3)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.epigraph, .paragraph, .paragraph, .paragraph])
        XCTAssertEqual(blocks[0].text, "“하루라도\n책을 읽지 않으면\n\n입안에\n가시가 돋는다”")
        XCTAssertTrue(blocks[1].style.spaceBefore)
        XCTAssertEqual(blocks[2].text, "_안중근")
        XCTAssertTrue(blocks[3].style.spaceBefore)
        XCTAssertFalse(blocks[3].style.indented)
        XCTAssertEqual(blocks[3].text, longA + " " + longB + " 끝이었다.")

        let doc = BookDocument.assemble(title: "t", author: "", pages: TextReconstructor().analyze([p]), imagePages: [])
        XCTAssertEqual(doc.headingCount, 0)
    }

    func testShortLinesKeepIntentionalBreaks() {
        let p = page(1, [
            L(longA, x: 0.14, y: 0.15, w: 0.76),
            L(longB + ".", y: 0.19, w: 0.5),
            L("바다는 멀고", y: 0.23, w: 0.25),
            L("길은 길었다", y: 0.27, w: 0.25),
            L("그래도 갔다.", y: 0.31, w: 0.25),
            L(longA, x: 0.14, y: 0.35, w: 0.76),
            L(longB, y: 0.39)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[1].text, "바다는 멀고\n길은 길었다\n그래도 갔다.")
        XCTAssertTrue(blocks[0].style.indented)
        XCTAssertFalse(blocks[1].style.indented)
    }

    func testSceneBreakCenterAndRightAlignment() {
        let p = page(1, [
            L(longA, y: 0.15),
            L(longB + ".", y: 0.19, w: 0.6),
            L("* * *", x: 0.45, y: 0.27, w: 0.1),
            L("바다 위의 노래", x: 0.38, y: 0.35, w: 0.24),
            L("— 한서윤", x: 0.7, y: 0.45, w: 0.2),
            L(longA, x: 0.14, y: 0.55, w: 0.76),
            L(longB + ".", y: 0.59, w: 0.6)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .scene, .paragraph, .paragraph, .paragraph])
        XCTAssertEqual(blocks[2].style.alignment, .center)
        XCTAssertEqual(blocks[3].style.alignment, .end)
        XCTAssertTrue(blocks[4].style.indented)
    }

    func testBlockquoteListAndFootnote() {
        let p = page(1, [
            L(longA, x: 0.14, y: 0.15, w: 0.76),
            L(longB + ".", y: 0.19, w: 0.5),
            L("인용한 문장의 첫 줄이 여기에 길게 이어진다", x: 0.16, y: 0.25, w: 0.66),
            L("인용한 문장의 둘째 줄.", x: 0.16, y: 0.29, w: 0.4),
            L("• 첫째 항목입니다", y: 0.35, w: 0.4),
            L("• 둘째 항목입니다", y: 0.39, w: 0.4),
            L(longA, x: 0.14, y: 0.45, w: 0.76),
            L(longB + ".", y: 0.49, w: 0.5),
            L("1) 각주 설명 문장입니다.", y: 0.85, w: 0.5, h: 0.02)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .blockquote, .listItem, .listItem, .paragraph, .footnote])
        XCTAssertEqual(blocks[1].text, "인용한 문장의 첫 줄이 여기에 길게 이어진다 인용한 문장의 둘째 줄.")
        XCTAssertEqual(blocks[5].style.size, .small)
    }

    func testHeadingLevelsAndColor() {
        let red = RGBColor(r: 180, g: 20, b: 30)
        let pages = [
            page(1, [
                L("1장 출항 준비", y: 0.15, w: 0.4, h: 0.045),
                L(longA, x: 0.14, y: 0.25, w: 0.76), L(longB, y: 0.29), L("끝.", y: 0.33, w: 0.1)
            ]),
            page(2, [
                L("항구에서", y: 0.15, w: 0.2, h: 0.035),
                L(longA, x: 0.14, y: 0.25, w: 0.76, color: red), L(longB, y: 0.29, color: red), L("끝.", y: 0.33, w: 0.1)
            ])
        ]
        let result = TextReconstructor().analyze(pages)
        XCTAssertEqual(result[0].blocks[0].kind, .heading)
        XCTAssertEqual(result[0].blocks[0].headingLevel, 2)
        XCTAssertEqual(result[1].blocks[0].kind, .heading)
        XCTAssertEqual(result[1].blocks[0].headingLevel, 3)
        XCTAssertEqual(result[1].blocks[1].style.color, red)
        XCTAssertNil(result[0].blocks[1].style.color)

        let doc = BookDocument.assemble(title: "t", author: "", pages: result, imagePages: [])
        XCTAssertEqual(doc.chapters().map(\.title), ["1장 출항 준비"])
    }

    func testInkColorEstimate() {
        var red = [UInt8](repeating: 255, count: 10 * 10 * 4)
        for i in 0..<30 { red[i * 4] = 200; red[i * 4 + 1] = 30; red[i * 4 + 2] = 30 }
        XCTAssertEqual(InkColor.estimate(rgba: red, width: 10, height: 10), RGBColor(r: 200, g: 30, b: 30))

        var black = [UInt8](repeating: 255, count: 10 * 10 * 4)
        for i in 0..<30 { black[i * 4] = 20; black[i * 4 + 1] = 20; black[i * 4 + 2] = 20 }
        XCTAssertNil(InkColor.estimate(rgba: black, width: 10, height: 10))
    }

    func testEPUBRendersEditorialStyles() {
        let red = RGBColor(r: 180, g: 20, b: 30)
        let doc = BookDocument(title: "t", author: "", blocks: [
            BookBlock(kind: .heading, text: "1장", page: 1),
            BookBlock(kind: .epigraph, text: "“하루라도\n책을 읽지 않으면\n\n입안에”", page: 1, style: BlockStyle(indented: false)),
            BookBlock(kind: .paragraph, text: "빈 줄 뒤 들여쓰기 없는 문단", page: 1, style: BlockStyle(indented: false, spaceBefore: true)),
            BookBlock(kind: .paragraph, text: "바다는 멀고\n길은 길었다", page: 1, style: BlockStyle(color: red)),
            BookBlock(kind: .scene, text: "* * *", page: 1, style: BlockStyle(indented: false, alignment: .center)),
            BookBlock(kind: .paragraph, text: "가운데", page: 1, style: BlockStyle(indented: false, alignment: .center)),
            BookBlock(kind: .paragraph, text: "— 한서윤", page: 1, style: BlockStyle(indented: false, alignment: .end)),
            BookBlock(kind: .heading, text: "항구에서", page: 2, headingLevel: 3),
            BookBlock(kind: .blockquote, text: "인용 단락", page: 2, style: BlockStyle(indented: false)),
            BookBlock(kind: .listItem, text: "• 항목", page: 2),
            BookBlock(kind: .footnote, text: "1) 각주", page: 2, style: BlockStyle(size: .small))
        ])
        let entries = EPUBBuilder(document: doc, images: [:], cover: nil).entries()
        let chapter = String(decoding: entries.first { $0.path == "OEBPS/chapter-001.xhtml" }!.data, as: UTF8.self)
        XCTAssertTrue(chapter.contains(#"<blockquote class="epigraph"><p>“하루라도<br/>책을 읽지 않으면</p><p>입안에”</p></blockquote>"#))
        XCTAssertTrue(chapter.contains(#"<p class="noindent space">빈 줄 뒤 들여쓰기 없는 문단</p>"#))
        XCTAssertTrue(chapter.contains(#"<p style="color: #b4141e">바다는 멀고<br/>길은 길었다</p>"#))
        XCTAssertTrue(chapter.contains(#"<p class="scene">* * *</p>"#))
        XCTAssertTrue(chapter.contains(#"<p class="center">가운데</p>"#))
        XCTAssertTrue(chapter.contains(#"<p class="right">— 한서윤</p>"#))
        XCTAssertTrue(chapter.contains(#"<h3 id="sec-1-1">항구에서</h3>"#))
        XCTAssertTrue(chapter.contains(#"<blockquote><p class="noindent">인용 단락</p></blockquote>"#))
        XCTAssertTrue(chapter.contains(#"<p class="list">• 항목</p>"#))
        XCTAssertTrue(chapter.contains(#"<div class="footnote"><p>1) 각주</p></div>"#))
        let nav = String(decoding: entries.first { $0.path == "OEBPS/nav.xhtml" }!.data, as: UTF8.self)
        XCTAssertTrue(nav.contains("chapter-001.xhtml#sec-1-1"))
        for entry in entries where [".xhtml", ".opf", ".ncx", ".xml"].contains(where: { entry.path.hasSuffix($0) }) {
            XCTAssertTrue(XMLParser(data: entry.data).parse(), entry.path)
        }
    }
}
