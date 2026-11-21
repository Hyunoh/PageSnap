import XCTest
@testable import PageSnapCore

/// 원문 조판(편집 기법)을 감지해 EPUB에 옮기는지 확인한다. 합성 쪽: 1000×1400 px, 본문 줄 높이 0.025.
final class TypographyTests: XCTestCase {
    private func L(_ text: String, x: Double = 0.1, y: Double, w: Double? = nil, h: Double = 0.025,
                   color: ColorRGB? = nil) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: w ?? Self.naturalWidth(text, h: h), height: h), confidence: 0.95, color: color)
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

    /// 사용자 캡처(안중근 인용, 13쪽) 구성: 쪽 맨 위 큰 글씨 4줄(섹션 제목) + 작은 출처 2줄(들여 씀) + 빈 줄 + 본문.
    /// 이 책은 섹션 제목이 모두 이 양식이므로 따옴표로 시작해도 제목으로 보고, 줄바꿈·연 구분을 유지한다.
    func testTopOfPageMultiLineTitleKeepsLineBreaks() {
        let p = page(13, [
            L("“하루라도", x: 0.2, y: 0.12, h: 0.04),
            L("책을 읽지 않으면", x: 0.2, y: 0.18, h: 0.04),
            L("입안에", x: 0.2, y: 0.30, h: 0.04),
            L("가시가 돋는다”", x: 0.2, y: 0.36, h: 0.04),
            L("가시가 돋는다(一日不讀書 口中生荊棘).", x: 0.2, y: 0.50, h: 0.022),
            L("_안중근", x: 0.19, y: 0.54, h: 0.022),
            L(longA, y: 0.66),
            L(longB, y: 0.70),
            L("끝이었다.", y: 0.74)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.heading, .paragraph, .paragraph, .paragraph])
        XCTAssertEqual(blocks[0].text, "“하루라도\n책을 읽지 않으면\n\n입안에\n가시가 돋는다”")
        XCTAssertGreaterThan(blocks[0].style.inset, 0.1)
        // 출처: 작은 글씨, 첫 줄 들여쓰기 대신 블록 전체 여백
        XCTAssertTrue(blocks[1].style.spaceBefore)
        XCTAssertEqual(blocks[1].style.size, .small)
        XCTAssertFalse(blocks[1].style.indented)
        XCTAssertGreaterThan(blocks[1].style.inset, 0.1)
        XCTAssertEqual(blocks[2].text, "_안중근")
        XCTAssertGreaterThan(blocks[2].style.inset, 0.1)
        XCTAssertTrue(blocks[3].style.spaceBefore)
        XCTAssertFalse(blocks[3].style.indented)
        XCTAssertEqual(blocks[3].text, longA + " " + longB + " 끝이었다.")

        let doc = BookDocument.assemble(title: "t", author: "", pages: TextReconstructor().analyze([p]), imagePages: [])
        XCTAssertEqual(doc.chapters().map(\.title), ["“하루라도 책을 읽지 않으면 입안에 가시가 돋는다”"])
        let html = EPUBBuilder.render(doc.blocks[0], sectionID: "s")
        XCTAssertTrue(html.contains("“하루라도<br/>책을 읽지 않으면<br/><br/>입안에"), html)
        XCTAssertTrue(html.contains("margin-left: "), html)
    }

    /// 본문 사이에 끼어 있는 큰 글씨 인용문은 제목이 아니라 인용문(목차 제외)
    func testMidPageQuoteIsEpigraph() {
        let p = page(3, [
            L(longA, x: 0.14, y: 0.10, w: 0.76),
            L("그는 해도를 다시 폈다.", y: 0.14),
            L("“바다는", x: 0.2, y: 0.25, h: 0.04),
            L("기다리지 않는다”", x: 0.2, y: 0.31, h: 0.04),
            L(longA, x: 0.14, y: 0.42, w: 0.76),
            L(longB, y: 0.46)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .epigraph, .paragraph])
        XCTAssertEqual(blocks[1].text, "“바다는\n기다리지 않는다”")
    }

    /// 실제 OCR처럼 상자 높이가 들쭉날쭉해도 글자 폭으로 크기를 재므로 본문 줄을 제목으로 오인하지 않는다
    func testNoisyBoxHeightsUseCharacterWidth() {
        let p = page(15, [
            // 모두 같은 크기의 본문 (너비는 0.025 기준), 상자 높이만 0.022~0.037로 흔들림
            L(longA, y: 0.10, h: 0.025),
            L(longB, y: 0.14, w: Self.naturalWidth(longB, h: 0.025), h: 0.037),
            L("그는 해도를 다시 폈다.", y: 0.18, w: Self.naturalWidth("그는 해도를 다시 폈다.", h: 0.025), h: 0.022),
            L(longA, y: 0.25, w: Self.naturalWidth(longA, h: 0.025), h: 0.028),
            L(longB, y: 0.29, w: Self.naturalWidth(longB, h: 0.025), h: 0.024)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertFalse(blocks.contains { $0.kind == .heading })
        XCTAssertTrue(blocks.allSatisfy { $0.style.size == .normal })
    }

    func testMidWordLineBreakIsJoinedWithoutSpace() {
        XCTAssertTrue(TextReconstructor.isMidWordBreak("배우고 싶은 욕구 자체가 사라지고 도전하", "고 배우고 성장하고"))
        XCTAssertTrue(TextReconstructor.isMidWordBreak("할 수 있다는 것을 안", "다. 하지만 책을"))
        XCTAssertFalse(TextReconstructor.isMidWordBreak("그는 오래된 해도를", "다시 펼쳤다."))
        XCTAssertFalse(TextReconstructor.isMidWordBreak("그는 오래된 해도를.", "고 배우고"))
        XCTAssertFalse(TextReconstructor.isMidWordBreak("모두 모여", "서 있었다."))

        let p = page(14, [
            L("문제는 나로 인해 생긴 것이며 해결도 스스로 할 수 있음을 안", y: 0.10),
            L("다. 하지만 책을 읽지 않는 사람들은 불평과 불만을 쏟아낸다.", y: 0.14),
            L("그래서 가시 돋친 말이 나온다.", y: 0.18)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.paragraph])
        XCTAssertTrue(blocks[0].text.contains("있음을 안다. 하지만"), blocks[0].text)
    }

    func testShortLinesKeepIntentionalBreaks() {
        let p = page(1, [
            L(longA, x: 0.14, y: 0.15, w: 0.76),
            L("그는 해도를 다시 폈다.", y: 0.19),
            L("바다는 멀고", y: 0.23),
            L("길은 길었다", y: 0.27),
            L("그래도 갔다.", y: 0.31),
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
            L(longB + ".", y: 0.19),
            L("* * *", x: 0.463, y: 0.27),
            L("바다 위의 노래", x: 0.418, y: 0.35),
            L("— 한서윤", x: 0.774, y: 0.45),
            L(longA, x: 0.14, y: 0.55, w: 0.76),
            L(longB + ".", y: 0.59)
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
            L(longB + ".", y: 0.19),
            L("인용한 문장의 첫 줄이 여기에 길게 이어진다", x: 0.16, y: 0.25, w: 0.72),
            L("인용한 문장의 둘째 줄.", x: 0.16, y: 0.29),
            L("• 첫째 항목입니다", y: 0.35),
            L("• 둘째 항목입니다", y: 0.39),
            L(longA, x: 0.14, y: 0.45, w: 0.76),
            L(longB + ".", y: 0.49),
            L("1) 각주 설명 문장입니다.", y: 0.85, h: 0.02)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .blockquote, .listItem, .listItem, .paragraph, .footnote])
        XCTAssertEqual(blocks[1].text, "인용한 문장의 첫 줄이 여기에 길게 이어진다 인용한 문장의 둘째 줄.")
        XCTAssertEqual(blocks[5].style.size, .small)
    }

    func testHeadingLevelsAndColor() {
        let red = ColorRGB(r: 180, g: 20, b: 30)
        let pages = [
            page(1, [
                L("1장 출항 준비", y: 0.15, h: 0.045),
                L(longA, x: 0.14, y: 0.25, w: 0.76), L(longB, y: 0.29), L("끝.", y: 0.33)
            ]),
            page(2, [
                L("항구에서", y: 0.15, h: 0.035),
                L(longA, x: 0.14, y: 0.25, w: 0.76, color: red), L(longB, y: 0.29, color: red), L("끝.", y: 0.33)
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
        XCTAssertEqual(InkColor.estimate(rgba: red, width: 10, height: 10), ColorRGB(r: 200, g: 30, b: 30))

        var black = [UInt8](repeating: 255, count: 10 * 10 * 4)
        for i in 0..<30 { black[i * 4] = 20; black[i * 4 + 1] = 20; black[i * 4 + 2] = 20 }
        XCTAssertNil(InkColor.estimate(rgba: black, width: 10, height: 10))
    }

    func testEPUBRendersEditorialStyles() {
        let red = ColorRGB(r: 180, g: 20, b: 30)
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

    /// 실제 43쪽: 본문 속 작은 글씨 괄호가 줄을 넘어가 둘째 줄만 작게 재짐 → 문단을 끊지 않는다
    func testSmallParentheticalWrappingDoesNotSplitParagraph() {
        let first = "항구의 새벽은 언제나 비릿한 소금 냄새로 시작되었다(지금은 계"  // 오른쪽 끝까지 찬 줄
        let p = page(43, [
            L(longA, x: 0.14, y: 0.10, w: 0.76),
            L(first, y: 0.14),
            L("약서에 모든 것을 증빙해놓는다).", y: 0.18, h: 0.021),   // 작은 글씨 줄
            L(longA, x: 0.14, y: 0.25, w: 0.76),
            L(longB, y: 0.29, w: 0.8),
            L("그래서 끝났다.", y: 0.33)
        ])
        let blocks = TextReconstructor().analyze([p])[0].blocks
        XCTAssertEqual(blocks.count, 2, blocks.map(\.text).joined(separator: " | "))
        // (낱말 가운데 줄바꿈 "계 / 약서"는 사전 없이는 가릴 수 없어 띄어쓰기 여부는 검사하지 않는다)
        XCTAssertTrue(blocks[0].text.contains("(지금은 계"), blocks[0].text)
        XCTAssertTrue(blocks[0].text.hasSuffix("약서에 모든 것을 증빙해놓는다)."), blocks[0].text)
        XCTAssertEqual(blocks[0].style.size, .normal)
    }
}

final class HangingIndentRenderTests: XCTestCase {
    func testHangingIndentRendersPaddingAndNegativeTextIndent() {
        // 내어쓰기 대화문 (실제 session-20261117-205438 5쪽): 둘째 줄부터 안쪽으로 들어간 폭이 padding-left, 첫 줄은 그만큼 내민다
        let block = BookBlock(kind: .paragraph, text: "할머니: 대화", page: 5,
                              style: BlockStyle(indented: false, inset: 0.05, hangingIndent: 3.4))
        let html = EPUBBuilder.render(block, sectionID: "s")
        XCTAssertTrue(html.contains("padding-left: 3.4em"), html)
        XCTAssertTrue(html.contains("text-indent: -3.4em"), html)
        XCTAssertTrue(html.contains("margin-left: 5%"), html)
        // 내어쓰기가 없으면 인라인 스타일에 나오지 않는다
        let plain = EPUBBuilder.render(BookBlock(kind: .paragraph, text: "일반", page: 1, style: BlockStyle(indented: false)), sectionID: "s")
        XCTAssertFalse(plain.contains("padding-left"), plain)
        XCTAssertEqual(BlockStyle(), BlockStyle(hangingIndent: 0))
    }
}

final class ChapterHeadingRenderTests: XCTestCase {
    func testChapterHeadingRendersLineBreaksButTocStaysOneLine() {
        // 2단계 G2: 장 번호를 줄바꿈으로 붙인 장 제목은 h2에서 <br/>로 나뉘고, 절 제목(h3)은 목차에 한 줄로 들어간다
        let chapterHeading = BookBlock(kind: .heading, text: "제3장\n1929년, 레버리지의 정점과\n통화 수축의 참사", page: 1, headingLevel: 2)
        let html = EPUBBuilder.render(chapterHeading, sectionID: "s")
        XCTAssertTrue(html.hasPrefix("<h2"), html)
        XCTAssertTrue(html.contains("제3장<br/>1929년, 레버리지의 정점과<br/>통화 수축의 참사"), html)
        XCTAssertEqual(BookDocument.oneLine(chapterHeading.text), "제3장 1929년, 레버리지의 정점과 통화 수축의 참사")
        let doc = BookDocument(title: "t", author: "", blocks: [
            chapterHeading,
            BookBlock(kind: .heading, text: "대공황의 교훈", page: 6, headingLevel: 3)
        ])
        XCTAssertEqual(doc.chapters().map(\.title), ["제3장 1929년, 레버리지의 정점과 통화 수축의 참사"])
        XCTAssertEqual(EPUBBuilder.sections(of: doc.chapters()[0], chapterNumber: 1).map(\.title), ["대공황의 교훈"])
        XCTAssertTrue(EPUBBuilder.render(doc.blocks[1], sectionID: "sec-1-1").hasPrefix(#"<h3 id="sec-1-1""#))
        // 제목 비교(TitleCorrection)는 줄바꿈 때문에 깨지지 않는다
        XCTAssertEqual(TitleCorrection.correct("제3장\n독설의 기술", references: ["독서의 기술"]), "제3장\n독서의 기술")
    }
}

final class Level4HeadingRenderTests: XCTestCase {
    func testLevel4HeadingIsH4AndStaysOutOfToc() {
        // 4단계(굵은 검은 항목 제목)는 h4로 나오고 목차(sections)·절 번호에 들어가지 않는다
        let doc = BookDocument(title: "t", author: "", blocks: [
            BookBlock(kind: .heading, text: "제5장\n2008년", page: 1, headingLevel: 2),
            BookBlock(kind: .heading, text: "저금리 환경", page: 2, headingLevel: 3),
            BookBlock(kind: .heading, text: "① 헤지 금융(Hedge Finance)", page: 4, headingLevel: 4),
            BookBlock(kind: .paragraph, text: "수식", page: 5, style: BlockStyle(indented: false, bold: true))
        ])
        XCTAssertEqual(doc.chapters().count, 1)
        XCTAssertEqual(EPUBBuilder.sections(of: doc.chapters()[0], chapterNumber: 1).map(\.title), ["저금리 환경"])
        XCTAssertTrue(EPUBBuilder.render(doc.blocks[2], sectionID: "x").hasPrefix("<h4>"))
        XCTAssertTrue(EPUBBuilder.render(doc.blocks[3], sectionID: "x").contains(#"class="noindent bold""#))
        let css = String(data: EPUBBuilder(document: doc, images: [:], cover: nil).entries().first { $0.path == "OEBPS/style.css" }!.data, encoding: .utf8)!
        // 화면 줄바꿈은 띄어 쓴 곳에서만 (word-break: keep-all)
        XCTAssertTrue(css.contains("word-break: keep-all"), css)
        XCTAssertTrue(css.contains("h4 {"), css)
        XCTAssertTrue(css.contains(".bold { font-weight: bold; }"), css)
    }
}
