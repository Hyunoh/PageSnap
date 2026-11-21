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
        // 2단계 G2: 작은 장 번호는 공백이 아니라 줄바꿈으로 붙인다 (EPUB h2에서 원본처럼 따로 줄이 된다. 목차는 oneLine으로 한 줄)
        XCTAssertEqual(blocks.first?.text, "1장\n출항 준비")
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

/// 실제 session-20261117-205438(「AI 버블이 만드는 부채의 종말」 23쪽)에서 찾은 문단 나눔 규칙.
/// 본문 왼쪽 0.058, 오른쪽 끝 0.862(양쪽 맞춤), 첫 줄 들여쓰기 x≈0.106(약 1.6글자), 줄 높이 0.0255.
final class ParagraphBreakRealCaseTests: XCTestCase {
    private let h = 0.0255
    private let right = 0.8626

    /// 오른쪽 끝(0.8626)에서 `gap`(쪽 너비 비율)만큼 비게 끝나는 줄. 너비는 글자 수에 맞춰 정한다.
    private func line(_ text: String, x: Double = 0.058, y: Double, gap: Double = 0) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: right - gap - x, height: h), confidence: 0.95)
    }

    /// 줄이 짧게 끝나는 경우: 너비를 글자 수에 맞춘다 (너비로 글자 크기를 재므로 어긋나면 제목으로 읽힌다)
    private func short(_ text: String, x: Double = 0.058, y: Double) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: TextReconstructorTests.naturalWidth(text, h: h), height: h), confidence: 0.95)
    }

    /// 글자 수를 맞춘 본문 줄 문자열
    private func chars(_ n: Int, end: String = "") -> String { String(repeating: "가", count: n) + end }

    private func page(_ lines: [OCRLine]) -> OCRPage {
        OCRPage(index: 1, lines: lines, pixelWidth: 1000, pixelHeight: 1400)
    }

    /// 앞쪽 일반 본문 줄 (왼쪽 여백·오른쪽 끝 기준을 세운다)
    private func body(from y: Double = 0.10) -> [OCRLine] {
        [line(chars(27, end: "아"), y: y), line(chars(27, end: "다"), y: y + 0.041), line(chars(10, end: "다."), y: y + 0.082, gap: 0.5)]
    }

    func testIndentedFirstLineThenBodyIsOneParagraph() {
        // 실제 2쪽 "문제는 낙관의 존재가 … 방식이었 / 다. 자산 가격의…": 첫 줄만 들여 쓰고 꽉 찬 줄 뒤에 본문이 이어진다.
        // 이전에는 블록 인용이 끝난 것으로 보아 갈리고 뒷부분은 listItem이 되었다
        let y0 = 0.30
        let p = page(body() + [
            line(chars(24, end: "이었"), x: 0.106, y: y0),
            line("다. " + chars(24), y: y0 + 0.041),
            line(chars(20, end: "다."), y: y0 + 0.082, gap: 0.2)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .paragraph])
        XCTAssertTrue(a.blocks[1].style.indented)
        XCTAssertTrue(a.blocks[1].text.hasPrefix(chars(24, end: "이었") + "다. "), a.blocks[1].text)
    }

    func testIndentedFirstLineEndingShortStillSplits() {
        // 오른쪽이 빈 한 줄(인용 출처 등)은 지금처럼 블록 인용이 끝난 것으로 본다
        let y0 = 0.30
        let p = page(body() + [
            line(chars(12, end: "다"), x: 0.106, y: y0, gap: 0.3),
            line(chars(27, end: "다"), y: y0 + 0.041),
            line(chars(10, end: "다."), y: y0 + 0.082, gap: 0.5)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.count, 3)
    }

    func testFullIndentedFirstLineFollowedByEndedSentenceJoinsNext() {
        // 실제 2쪽 "문제는 그 확신이 … 점이다. / 가격 상승의 연료는 …": 들여 쓴 첫 줄이 꽉 차 있으면 문장이 끝났어도
        // 다음 줄(왼쪽 여백에서 시작)과 한 문단이다. 원본에서도 한 문단이다.
        let y0 = 0.30
        let p = page(body() + [
            line(chars(24, end: "점이다."), x: 0.106, y: y0),
            line(chars(20, end: "다."), y: y0 + 0.041, gap: 0.2)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.count, 2)
        XCTAssertTrue(a.blocks[1].text.contains("점이다. "), a.blocks[1].text)
    }

    func testConsecutiveIndentedShortParagraphsStaySeparate() {
        // 실제 6쪽 "위기의 원인은 …" 이하(모두 x≈0.188, 문장으로 끝나고 오른쪽이 조금 빔): 각각 별개 문단
        let y0 = 0.30
        let x = 0.188
        let p = page(body() + [
            line(chars(20, end: "다."), x: x, y: y0, gap: 0.03),
            line(chars(19, end: "다."), x: x, y: y0 + 0.041, gap: 0.05),
            line(chars(19, end: "다."), x: x, y: y0 + 0.082, gap: 0.04),
            line(chars(18, end: "다."), x: x, y: y0 + 0.123, gap: 0.07)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .paragraph, .paragraph, .paragraph, .paragraph])
    }

    func testIndentedParagraphEndingWithSmallGapStartsNewParagraph() {
        // 실제 7쪽 "그러나 자산 가격은 … 있다."(x 0.100, rightGap≈0.019 → 쪽 너비 비율로 0.015) 뒤 "지금은 금본위제가 …"(x 0.096)
        let y0 = 0.30
        let p = page(body() + [
            line(chars(23, end: "있다."), x: 0.100, y: y0, gap: 0.015),
            line(chars(24, end: "다") , x: 0.096, y: y0 + 0.041),
            line(chars(20, end: "다."), y: y0 + 0.082, gap: 0.2)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.count, 3)
    }

    func testNarrowedBlockquoteIsNotSplitBySentenceEnd() {
        // 오른쪽을 좁힌 인용문 오탐 방지: 묶음의 가장 오른쪽 끝보다 0.012 넘게 짧지 않으면 문장이 끝나도 쪼개지 않는다
        let y0 = 0.30
        let x = 0.2
        let p = page(body() + [
            line(chars(18, end: "고"), x: x, y: y0, gap: 0.06),
            line(chars(18, end: "다."), x: x, y: y0 + 0.041, gap: 0.06),
            line(chars(18, end: "다."), x: x, y: y0 + 0.082, gap: 0.06)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.count, 2)
        XCTAssertEqual(a.blocks[1].kind, .blockquote)
    }

    func testHangingDialogueIsOneParagraph() {
        // 실제 5쪽 `할머니: "1930년대 … 새 신발 한 짝`(x 0.096, 꽉 참, 문장 안 끝남) 다음 `을 사줄 수 있는 …`(x 0.192)은 같은 문단.
        // 이전에는 들여쓰기가 늘어 새 문단·blockquote로 쪼개졌다. 첫 줄이 덜 들여 쓰였으므로 내어쓰기로 기록한다
        let y0 = 0.30
        let p = page(body() + [
            line("할머니: " + chars(22, end: "한 짝"), x: 0.096, y: y0),
            line("을 " + chars(20), x: 0.192, y: y0 + 0.041),
            line(chars(20, end: "다"), x: 0.192, y: y0 + 0.082),
            short(chars(6, end: "다.\""), x: 0.192, y: y0 + 0.123)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .paragraph])
        let dialogue = a.blocks[1]
        XCTAssertFalse(dialogue.style.indented)
        XCTAssertEqual(dialogue.style.hangingIndent, (0.192 - 0.096) / (0.0255 * 1.4 * 1.17), accuracy: 1.5)
        XCTAssertGreaterThan(dialogue.style.hangingIndent, 2.5)
        XCTAssertGreaterThan(dialogue.style.inset, 0)
        XCTAssertTrue(dialogue.text.hasSuffix("다.\""))
    }

    func testHangingDialogueMidWordBreakIsJoined() {
        // 실제 6쪽 `손자: "신발공장이 … 생산하 / 면 되잖아요."`
        let y0 = 0.30
        let p = page(body() + [
            line("손자: " + chars(22, end: "생산하"), x: 0.185, y: y0),
            short("면 되잖아요.\"", x: 0.285, y: y0 + 0.041)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.count, 2)
        XCTAssertTrue(a.blocks[1].text.hasSuffix("생산하면 되잖아요.\""), a.blocks[1].text)
    }

    func testIndentGrowthAfterEndedFullLineStillStartsNewParagraph() {
        // 내어쓰기 예외는 문장이 안 끝난 꽉 찬 줄에만: 문장이 끝난 줄 뒤에 들여 쓴 줄은 새 문단이다 (기존 동작)
        let y0 = 0.30
        let p = page(body() + [
            line(chars(27, end: "다."), y: y0),
            line(chars(24, end: "다"), x: 0.106, y: y0 + 0.041),
            line(chars(10, end: "다."), y: y0 + 0.082, gap: 0.4)
        ])
        let a = TextReconstructor().analyze([p])[0]
        XCTAssertEqual(a.blocks.count, 3)
    }

    // MARK: 꼬리글

    func testFooterOnSameRowAsPageNumberIsRemovedEvenWhenReadingsDiffer() {
        // 실제 10쪽: 꼬리글 "제3장 | 1929년, …"는 쪽 번호 "031"과 같은 줄(y=0.962)이다. 장마다 달라서 반복 판정이 못 잡던 줄
        let lines = body() + [
            OCRLine(text: "1920년대 후반 신용 증가로 거품 발생", box: NormalizedRect(x: 0.135, y: 0.028, width: 0.462, height: 0.023), confidence: 0.95),
            OCRLine(text: "제3 | 1929년, 레버리지의 정점과 통화 수축의 참사", box: NormalizedRect(x: 0.146, y: 0.962, width: 0.392, height: 0.0153), confidence: 0.95),
            OCRLine(text: "031", box: NormalizedRect(x: 0.896, y: 0.962, width: 0.050, height: 0.0153), confidence: 0.95)
        ]
        let a = TextReconstructor().analyze([page(lines)])[0]
        let roles = Dictionary(uniqueKeysWithValues: a.lines.map { ($0.text, $0.role) })
        XCTAssertFalse(a.blocks.contains { $0.text.contains("제3") || $0.text.contains("031") })
        XCTAssertTrue(roles.values.contains(.runningHeader) || roles.values.contains(.pageNumber))
        // 2쪽 맨 위 소제목(y=0.028)은 쪽 번호와 같은 줄이 아니므로 지우면 안 된다
        XCTAssertTrue(a.blocks.contains { $0.text == "1920년대 후반 신용 증가로 거품 발생" })
    }

    func testMarginLineNotOnPageNumberRowIsKept() {
        // 쪽 번호가 있어도 다른 높이의 여백 줄(y 차이가 높이 절반 이상)은 그대로 둔다
        let lines = body() + [
            OCRLine(text: "아래쪽 참고 줄입니다", box: NormalizedRect(x: 0.1, y: 0.92, width: 0.3, height: 0.0153), confidence: 0.95),
            OCRLine(text: "031", box: NormalizedRect(x: 0.896, y: 0.962, width: 0.050, height: 0.0153), confidence: 0.95)
        ]
        let a = TextReconstructor().analyze([page(lines)])[0]
        XCTAssertTrue(a.blocks.contains { $0.text.contains("아래쪽 참고 줄입니다") })
    }
}

/// 2단계 F·G: 소제목, 장식 기호, 조각 색, 장 번호 띠. 좌표는 실제 session-20261117-205438 실측값을 따른다.
final class SubheadingAndChapterTests: XCTestCase {
    private let h = 0.0255
    private let purple = ColorRGB(r: 0x80, g: 0x66, b: 0xa8)
    private let right = 0.8626

    private func full(_ text: String, x: Double = 0.058, y: Double) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: right - x, height: h), confidence: 0.95)
    }

    private func natural(_ text: String, x: Double, y: Double, color: ColorRGB? = nil) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: TextReconstructorTests.naturalWidth(text, h: h), height: h),
                confidence: 0.95, color: color)
    }

    private func chars(_ n: Int, end: String = "") -> String { String(repeating: "가", count: n) + end }

    private func body(from y: Double = 0.10) -> [OCRLine] {
        [full(chars(27, end: "아"), y: y), full(chars(27, end: "다"), y: y + 0.041), natural(chars(10, end: "다."), x: 0.058, y: y + 0.082)]
    }

    private func page(_ lines: [OCRLine], index: Int = 1) -> OCRPage {
        OCRPage(index: index, lines: lines, pixelWidth: 1000, pixelHeight: 1400)
    }

    func testColoredSingleLineAfterParagraphGapBecomesSubheading() {
        // 실제 6쪽 "대공황의 교훈"(#7c62a5): 본문과 같은 크기, 색, 혼자 한 줄, 앞과 간격이 크다
        let lines = body() + [
            natural("대공황의 교훈", x: 0.146, y: 0.30, color: purple),
            full(chars(27, end: "아"), y: 0.37), natural(chars(10, end: "다."), x: 0.058, y: 0.411)
        ]
        // 장 제목(큰 글씨)이 있는 쪽을 함께 넣어, 본문 크기 소제목은 3단계·장 제목은 2단계가 되는 것도 본다
        let chapter = page([natural("1929년, 레버리지의 정점", x: 0.1, y: 0.10)].map { var l = $0; l.box.height = 0.045; l.box.width *= 1.7; return l } + body(from: 0.3), index: 2)
        let results = TextReconstructor().analyze([page(lines), chapter])
        let a = results[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .heading, .paragraph])
        XCTAssertEqual(a.blocks[1].text, "대공황의 교훈")
        XCTAssertEqual(a.blocks[1].headingLevel, 3)
        XCTAssertEqual(results[1].blocks.first { $0.kind == .heading }?.headingLevel, 2)
    }

    func testColoredFirstLineOfPageIsSubheading() {
        // 실제 2쪽 맨 위 "1920년대 후반 신용 증가로 거품 발생"
        let lines = [natural("1920년대 후반 신용 증가로 거품 발생", x: 0.135, y: 0.028, color: purple)] + body(from: 0.105)
        let a = TextReconstructor().analyze([page(lines)])[0]
        XCTAssertEqual(a.blocks.first?.kind, .heading)
    }

    func testColoredLineEndingSentenceOrInsideParagraphIsNotSubheading() {
        // 문장으로 끝나는 색 줄, 문단 중간(간격 없음)의 색 줄은 소제목이 아니다
        let sentence = body() + [natural("색이 있는 문장이다.", x: 0.058, y: 0.30, color: purple)]
        XCTAssertFalse(TextReconstructor().analyze([page(sentence)])[0].blocks.contains { $0.kind == .heading })
        let inside = [full(chars(27, end: "아"), y: 0.10), natural("강조 낱말", x: 0.058, y: 0.141, color: purple),
                      full(chars(27, end: "다"), y: 0.182), natural(chars(10, end: "다."), x: 0.058, y: 0.223)]
        XCTAssertFalse(TextReconstructor().analyze([page(inside)])[0].blocks.contains { $0.kind == .heading })
    }

    func testDecorationPlusUnderSubheadingIsRemoved() {
        // 실제 6쪽: 소제목 "대공황의 교훈" 밑줄 끝 `+`(x≈0.904, 소제목 바로 아래). 지우고 장면 전환 블록으로 남기지 않는다
        let lines = body() + [
            natural("대공황의 교훈", x: 0.146, y: 0.30, color: purple),
            OCRLine(text: "+", box: NormalizedRect(x: 0.904, y: 0.324, width: 0.046, height: 0.028), confidence: 0.9, color: purple),
            full(chars(27, end: "아"), y: 0.40), natural(chars(10, end: "다."), x: 0.058, y: 0.441)
        ]
        let a = TextReconstructor().analyze([page(lines)])[0]
        XCTAssertEqual(a.blocks.map(\.kind), [.paragraph, .heading, .paragraph])
        XCTAssertTrue(a.lines.contains { $0.role == .decoration && $0.text == "+" })
    }

    func testDashSceneBreakUnderPlainBodyIsKept() {
        // 소제목이 아닌(색 없는) 줄 아래의 `-`는 진짜 장면 전환이므로 지우지 않는다
        let lines = body() + [
            OCRLine(text: "-", box: NormalizedRect(x: 0.819, y: 0.15, width: 0.03, height: 0.02), confidence: 0.9),
            full(chars(27, end: "아"), y: 0.25)
        ]
        let a = TextReconstructor().analyze([page(lines)])[0]
        XCTAssertFalse(a.lines.contains { $0.role == .decoration })
    }

    func testMergedLineColorNeedsMajorityOfCharacters() {
        // 실제 6쪽: 보라색 이름표 "할머니:" 조각 때문에 대사 줄 전체가 보라색이 되던 문제
        let label = OCRLine(text: "할머니:", box: NormalizedRect(x: 0.188, y: 0.066, width: 0.073, height: 0.0204), confidence: 0.9, color: purple)
        let speech = OCRLine(text: "\"왜냐하면 아무도 신발을 살 돈이 없었기 때문이지.\"", box: NormalizedRect(x: 0.265, y: 0.064, width: 0.546, height: 0.023), confidence: 0.9)
        XCTAssertNil(TextReconstructor.mergeFragments([label, speech]).first?.color)
        let colored = OCRLine(text: "색이 있는 긴 줄의 글자", box: NormalizedRect(x: 0.265, y: 0.064, width: 0.5, height: 0.023), confidence: 0.9, color: purple)
        XCTAssertNotNil(TextReconstructor.mergeFragments([label, colored]).first?.color)
    }

    func testChapterLabelCandidateAndAcceptance() {
        // 실제 1·8·15쪽 장 번호 띠: 쪽 전체 판독 "제장장" "제잠" "제장" "제레장"
        for text in ["제장장", "제잠", "제장", "제레장", " 제장장 "] { XCTAssertTrue(ChapterLabel.isRereadCandidate(text), text) }
        // 숫자가 읽혔거나 6자를 넘는 줄(꼬리글)은 후보가 아니다
        for text in ["제3장", "제3 | 1929년, 레버리지의 정점", "제목", "본문입니다", "제장장장장장장"] {
            if text == "제목" { continue }  // 숫자 없는 2글자라 후보다 (받아들임 단계에서 걸러진다)
            XCTAssertFalse(ChapterLabel.isRereadCandidate(text), text)
        }
        XCTAssertEqual(ChapterLabel.accepted("제3장"), "제3장")
        XCTAssertEqual(ChapterLabel.accepted("제 4 장"), "제4장")
        XCTAssertEqual(ChapterLabel.accepted("제12부"), "제12부")
        XCTAssertNil(ChapterLabel.accepted("제장장"))
        XCTAssertNil(ChapterLabel.accepted("제잠"))
        XCTAssertNil(ChapterLabel.accepted("제3 | 꼬리글"))
        XCTAssertNil(ChapterLabel.accepted("제목"))
    }

    func testChapterHeadingJoinsNumberWithNewlineAndCentersRelaxed() {
        // 실제 8쪽: 장 번호 "제4장" + 제목 두 줄(x 0.200 w 0.689 → 양쪽 여백 약 0.07: 가운데). EPUB h2는 줄바꿈, 목차는 한 줄
        let big = 0.04
        let lines = [
            OCRLine(text: "제4장", box: NormalizedRect(x: 0.5, y: 0.020, width: 0.075, height: 0.0306), confidence: 0.9),
            OCRLine(text: "2000년, 인터넷은 살아남았지만", box: NormalizedRect(x: 0.114, y: 0.102, width: 0.689, height: big), confidence: 0.9),
            OCRLine(text: "투자자는 사라졌다", box: NormalizedRect(x: 0.2953, y: 0.148, width: 0.33, height: big), confidence: 0.9)
        ] + body(from: 0.3)
        let a = TextReconstructor().analyze([page(lines)])[0]
        let heading = a.blocks.first { $0.kind == .heading }
        XCTAssertEqual(heading?.text, "제4장\n2000년, 인터넷은 살아남았지만\n투자자는 사라졌다")
        XCTAssertEqual(heading?.style.alignment, .center)
        // 장 번호 줄이 큰 글씨로 읽혀 제목 묶음에 들어와도 연 구분("\n\n")이 아니라 줄바꿈 하나로 잇는다 (실제 raw-agent2 1·8·15쪽)
        let wide = [OCRLine(text: "제4장", box: NormalizedRect(x: 0.5, y: 0.020, width: 0.1, height: 0.0306), confidence: 0.9)] + Array(lines.dropFirst())
        XCTAssertEqual(TextReconstructor().analyze([page(wide)])[0].blocks.first { $0.kind == .heading }?.text,
                       "제4장\n2000년, 인터넷은 살아남았지만\n투자자는 사라졌다")
        XCTAssertEqual(BookDocument.oneLine(heading?.text ?? ""), "제4장 2000년, 인터넷은 살아남았지만 투자자는 사라졌다")
    }
}

/// 3단계 H·I: 낱말 가운데 줄바꿈 잇기와 들여쓰기 폭. 사례는 실제 session-20261117-205438(「AI 버블이 만드는 부채의 종말」)에서 가져왔다.
final class WordJoinTests: XCTestCase {
    private let h = 0.0255

    private func full(_ text: String, y: Double, x: Double = 0.058) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: 0.8626 - x, height: h), confidence: 0.95)
    }

    private func short(_ text: String, y: Double, x: Double = 0.058) -> OCRLine {
        OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: TextReconstructorTests.naturalWidth(text, h: h), height: h), confidence: 0.95)
    }

    /// 책 어휘를 만드는 줄: 안쪽 낱말에 레버리지는·가격의·증폭시켰다, 띄어 쓴 이웃 쌍 "자산 가격의"가 있다
    private func vocabLines(from y: Double) -> [OCRLine] {
        [full("그러나 레버리지는 수익을 증폭시켰다 가격의 흐름은 완만했다 결국", y: y),
         full("또한 자산 가격의 상승은 컸고 투자자는 환상이 아니었던 것처럼 믿었다 이후", y: y + 0.041)]
    }

    private func page(_ lines: [OCRLine], index: Int = 1) -> OCRPage {
        OCRPage(index: index, lines: lines, pixelWidth: 1000, pixelHeight: 1400)
    }

    func testMidWordBreakJoinsWhenBookHasTheWord() {
        // 실제 2쪽 "10배 레버 / 리지와 유사한 구조다": 책 어디엔가 "레버리지는"이 있으니 공백 없이 붙는다
        let lines = vocabLines(from: 0.10) + [
            full("이는 10배 레버", y: 0.20), short("리지와 유사한 구조다.", y: 0.241),
            full("이 가격 상승은 모두 하나의 환상이", y: 0.34), short("아니었던 시기를 보여 준다.", y: 0.381),
            full("투자자들은 오래 쌓인 자산", y: 0.48), short("가격을 믿었다.", y: 0.521)
        ]
        let blocks = TextReconstructor().analyze([page(lines)])[0].blocks.map(\.text)
        XCTAssertTrue(blocks.contains { $0.contains("레버리지와 유사한") }, "\(blocks)")
        // 붙이지 않는 예: "환상이 / 아니었던", "자산 / 가격을"(띄어 쓴 쌍 "자산 가격의"가 책에 있다)
        XCTAssertTrue(blocks.contains { $0.contains("환상이 아니었던") }, "\(blocks)")
        XCTAssertTrue(blocks.contains { $0.contains("자산 가격을") }, "\(blocks)")
    }

    func testJoinVocabularyUnit() {
        let v = JoinVocabulary(lines: ["처음 가격의 레버리지는 증폭시켰다 끝", "앞 자산 가격의 상승 뒤"])
        XCTAssertTrue(v.joins("10배 레버", "리지와 유사한"))      // 레버리지는
        XCTAssertTrue(v.joins("그것은 가", "격의 하락이다"))      // 가격의
        XCTAssertFalse(v.joins("모두 자산", "가격을 올렸다"))     // 띄어 쓴 쌍 "자산 가격의"
        XCTAssertFalse(v.joins("하나의 환상이", "아니었던"))      // 어휘에 없음
        XCTAssertFalse(v.joins("1929", "가격"))                   // 앞이 한글로 끝나지 않음
        // 줄 첫·끝 낱말은 잘린 조각일 수 있어 어휘에 넣지 않는다 ("처음", "끝")
        XCTAssertFalse(JoinVocabulary(lines: ["레버리지는 수익을 증폭"]).joins("10배 레버", "리지와"))
    }

    func testPageBoundaryJoinsMidWordButNotAcrossFigure() {
        // 실제 13→14쪽 "위기는 레버 / 리지와 신용": 쪽 경계에서도 같은 판정으로 공백 없이 붙는다
        let p1 = page(vocabLines(from: 0.10) + [full("위기는 레버", y: 0.20)], index: 1)
        let p2 = page([short("리지와 신용이 얽혔다.", y: 0.10)], index: 2)
        let analyses = TextReconstructor().analyze([p1, p2])
        XCTAssertTrue(analyses[1].blocks[0].joinsWithoutSpace)
        let doc = BookDocument.assemble(title: "t", author: "", pages: analyses, imagePages: [])
        XCTAssertTrue(doc.blocks.contains { $0.text.contains("위기는 레버리지와 신용이 얽혔다.") }, "\(doc.blocks.map(\.text))")
        // 꽉 차지 않았으면 붙이지 않는다
        let q1 = page(vocabLines(from: 0.10) + [short("위기는 레버", y: 0.20)], index: 1)
        let analyses2 = TextReconstructor().analyze([q1, p2])
        XCTAssertFalse(analyses2[1].blocks[0].joinsWithoutSpace)
    }

    func testIndentWidthIsRoundedMedianClampedToOneToThree() {
        // 실제 책: 67문단 중앙값 1.57(1.28~1.71) → 1.5em
        XCTAssertEqual(BookDocument.indentWidth(from: [1.28, 1.5, 1.57, 1.6, 1.71]), 1.5)
        XCTAssertEqual(BookDocument.indentWidth(from: []), 1)
        XCTAssertEqual(BookDocument.indentWidth(from: [0.7, 0.8]), 1)
        XCTAssertEqual(BookDocument.indentWidth(from: [4.2, 5]), 3)
    }

    func testEPUBCSSUsesMeasuredIndentAndHangingInlineWins() {
        var doc = BookDocument(title: "t", author: "", blocks: [BookBlock(kind: .paragraph, text: "본문", page: 1)], indentEm: 1.5)
        let css = String(data: EPUBBuilder(document: doc, images: [:], cover: nil).entries().first { $0.path == "OEBPS/style.css" }!.data, encoding: .utf8)!
        XCTAssertTrue(css.contains("p { margin: 0; text-indent: 1.5em;"), css)
        doc.indentEm = 1
        let css1 = String(data: EPUBBuilder(document: doc, images: [:], cover: nil).entries().first { $0.path == "OEBPS/style.css" }!.data, encoding: .utf8)!
        XCTAssertTrue(css1.contains("p { margin: 0; text-indent: 1em;"), css1)
        // 내어쓰기 문단의 inline text-indent가 기본값을 덮어쓴다 (inline 스타일이 CSS 규칙보다 우선)
        let hanging = EPUBBuilder.render(BookBlock(kind: .paragraph, text: "할머니: 대화", page: 1,
                                                    style: BlockStyle(indented: false, hangingIndent: 3.4)), sectionID: "s")
        XCTAssertTrue(hanging.contains(#"style="padding-left: 3.4em; text-indent: -3.4em""#), hanging)
    }
}

/// 4단계: 획 굵기, 한글 구간 글자 크기, 빠진 목록 기호, 굵은 소제목. 사례는 실제 session-20261120-232140(46쪽)에서 가져왔다.
final class BoldAndMarkerTests: XCTestCase {
    private let h = 0.0255
    private let right = 0.8626

    private func line(_ text: String, x: Double = 0.058, y: Double, stroke: Double? = 1.68, color: ColorRGB? = nil,
                      natural: Bool = false, runEm: Double? = nil) -> OCRLine {
        let w = natural ? TextReconstructorTests.naturalWidth(text, h: h) : right - x
        return OCRLine(text: text, box: NormalizedRect(x: x, y: y, width: w, height: h), confidence: 0.95,
                       color: color, stroke: stroke, runEm: runEm)
    }

    private func chars(_ n: Int, end: String = "") -> String { String(repeating: "가", count: n) + end }

    private func body(from y: Double = 0.10) -> [OCRLine] {
        [line(chars(27, end: "아"), y: y), line(chars(27, end: "다"), y: y + 0.041),
         line(chars(10, end: "다."), y: y + 0.082, natural: true)]
    }

    private func page(_ lines: [OCRLine]) -> OCRPage { OCRPage(index: 1, lines: lines, pixelWidth: 1000, pixelHeight: 1400) }

    func testStrokeMeterMeasuresThicknessOnWhiteAndDarkBackgrounds() {
        // 폭 2px와 4px 세로 막대: 굵기가 그대로 나온다. 어두운 배경의 흰 글자도 같다
        func image(bar: Int, dark: Bool) -> [UInt8] {
            var g = [UInt8](repeating: dark ? 20 : 250, count: 100 * 40)
            for y in 5..<35 { for k in 0..<8 { let x = 10 + k * 10; for d in 0..<bar { g[y * 100 + x + d] = dark ? 240 : 10 } } }
            return g
        }
        let thin = StrokeMeter.strokeWidth(gray: image(bar: 2, dark: false), width: 100, height: 40, x0: 5, y0: 5, x1: 95, y1: 35)!
        let thick = StrokeMeter.strokeWidth(gray: image(bar: 4, dark: false), width: 100, height: 40, x0: 5, y0: 5, x1: 95, y1: 35)!
        let reversed = StrokeMeter.strokeWidth(gray: image(bar: 4, dark: true), width: 100, height: 40, x0: 5, y0: 5, x1: 95, y1: 35)!
        XCTAssertEqual(thin, 2, accuracy: 0.3)
        XCTAssertEqual(thick, 4, accuracy: 0.5)
        XCTAssertEqual(reversed, thick, accuracy: 0.1)
        // 대비가 없는 상자는 재지 않는다
        XCTAssertNil(StrokeMeter.strokeWidth(gray: [UInt8](repeating: 200, count: 4000), width: 100, height: 40, x0: 5, y0: 5, x1: 95, y1: 35))
    }

    func testBoldThresholdMatchesMeasuredGap() {
        // 실측: 본문 중앙값 1.68, 90% 1.75 이하, 굵은 줄은 2.46 이상, 1.89~2.46에는 줄이 없다 → 1.35배(2.27)
        XCTAssertFalse(StrokeMeter.isBold(stroke: 1.88, reference: 1.68))  // 6쪽 각주(작은 고딕 보통 굵기)
        XCTAssertFalse(StrokeMeter.isBold(stroke: 1.75, reference: 1.68))
        XCTAssertTrue(StrokeMeter.isBold(stroke: 2.46, reference: 1.68))
        XCTAssertFalse(StrokeMeter.isBold(stroke: nil, reference: 1.68))
        XCTAssertFalse(StrokeMeter.isBold(stroke: 3, reference: nil))
    }

    func testKoreanRunSkipsLatinLetters() {
        // 실제 3쪽 "(global savings glut)"가 낀 줄과 22쪽 "• 제로금리 정책(ZIRP)"
        let a = "이른바 '글로벌 저축 과잉(global savings glut)'은 미국 금융시장의"
        XCTAssertEqual(KoreanRun.longestRun(in: a).map { String(a[$0]) }, "이른바 '글로벌 저축 과잉")  // 영문 괄호 앞 구간이 뒤 구간보다 길다
        let b = "• 제로금리 정책(ZIRP)"
        XCTAssertEqual(KoreanRun.longestRun(in: b).map { String(b[$0]) }, "제로금리 정책")
        XCTAssertNil(KoreanRun.longestRun(in: "순수한 한글 줄입니다 영문 없음"))   // 영문이 없으면 줄 전체로 잰다
        XCTAssertNil(KoreanRun.longestRun(in: "그림 (Fig) 1"))                      // 한글 5자 미만
    }

    func testRunEmKeepsLineNormalSizeDespiteSmallLatinParenthesis() {
        // 실제 3쪽: 영문 괄호가 낀 줄은 전체 폭으로 재면 0.91배라 small이었다. 한글 구간 크기(runEm)를 쓰면 normal
        let normalEm = (0.8626 - 0.058) / (TextReconstructor.textUnits(chars(27, end: "아")) ?? 28) * (1000.0 / 1400.0)
        let latin = "이른바 글로벌 저축 과잉(global savings glut)은 미국 금융시장의 레버리지"
        let withRun = body() + [line(latin, y: 0.30, runEm: normalEm), line(chars(10, end: "다."), y: 0.341, natural: true)]
        let blocks = TextReconstructor().analyze([page(withRun)])[0].blocks
        XCTAssertTrue(blocks.allSatisfy { $0.style.size == .normal }, "\(blocks.map(\.style.size))")
    }

    func testBoldBlackSingleLineIsLevel4HeadingNotSmall() {
        // 실제 15쪽 "1929년: 개인 투자자의 레버리지": 굵은 고딕이라 본문보다 작게 재졌다. 소제목(h4, 목차 제외)이고 small이 아니다
        let lines = body() + [
            line("1929년: 개인 투자자의 레버리지", x: 0.058, y: 0.30, stroke: 2.6, natural: true),
            line(chars(27, end: "아"), y: 0.37), line(chars(10, end: "다."), y: 0.411, natural: true)
        ]
        let blocks = TextReconstructor().analyze([page(lines)])[0].blocks
        XCTAssertEqual(blocks.map(\.kind), [.paragraph, .heading, .paragraph])
        XCTAssertEqual(blocks[1].headingLevel, 4)
        XCTAssertEqual(blocks[1].style.size, .normal)
    }

    func testBoldColoredLineIsLevel3AndListMarkerBoldItemIsLevel4() {
        let purple = ColorRGB(r: 0x71, g: 0x54, b: 0x9d)
        // 실제 10쪽 색 소제목 "1929·2000·2008: 위기의 성격 차이" (굵고 작게 재져 2단계 규칙에서 빠졌었다)
        let colored = body() + [line("1929·2000·2008: 위기의 성격 차이", y: 0.30, stroke: 2.5, color: purple, natural: true),
                                line(chars(27, end: "아"), y: 0.37), line(chars(10, end: "다."), y: 0.411, natural: true)]
        // 장 제목(큰 글씨)이 있는 쪽을 함께 넣어야 본문 크기 소제목이 3단계로 남는다 (2단계와 구별하는 기준이 책 안 최대 제목 크기)
        var chapterLine = line("1929년, 레버리지의 정점", x: 0.1, y: 0.10, stroke: 2.5, natural: true)
        chapterLine.box.height = 0.045; chapterLine.box.width *= 1.7
        let chapter = OCRPage(index: 2, lines: [chapterLine] + body(from: 0.3), pixelWidth: 1000, pixelHeight: 1400)
        XCTAssertEqual(TextReconstructor().analyze([page(colored), chapter])[0].blocks[1].headingLevel, 3)
        // 실제 4쪽 "① 헤지 금융(Hedge Finance)": ")"로 끝나도 목록 기호가 있어도 굵으면 항목 제목 h4 (listItem보다 우선)
        let item = body() + [line("① 헤지 금융(Hedge Finance)", y: 0.30, stroke: 2.5, natural: true),
                             line(chars(27, end: "아"), y: 0.37), line(chars(10, end: "다."), y: 0.411, natural: true)]
        let blocks = TextReconstructor().analyze([page(item)])[0].blocks
        XCTAssertEqual(blocks[1].kind, .heading)
        XCTAssertEqual(blocks[1].headingLevel, 4)
    }

    func testBoldCenteredLineIsBoldParagraphNotHeading() {
        // 실제 37쪽 가운데 수식 "실질금리 = 명목금리 - 인플레이션율": 소제목이 아니라 굵은 보통 크기 문단
        let text = "실질금리 = 명목금리 - 인플레이션율"
        let w = TextReconstructorTests.naturalWidth(text, h: h)
        let eq = OCRLine(text: text, box: NormalizedRect(x: (0.058 + right - w) / 2, y: 0.30, width: w, height: h), confidence: 0.95, stroke: 2.5)
        let blocks = TextReconstructor().analyze([page(body() + [eq] + body(from: 0.37))])[0].blocks
        XCTAssertFalse(blocks.contains { $0.kind == .heading })
        XCTAssertTrue(blocks.contains { $0.text == text && $0.style.bold })
    }

    func testBoldQuotedSentenceIsNotHeading() {
        // 실제 14쪽 `"이번에는 다르다."`(y 0.423, x 0.107, w 0.225, h 0.0259, #8167a7): 굵기가 기준을 넘어도 문장이라 소제목이 아니다
        let q = OCRLine(text: "\"이번에는 다르다.\"", box: NormalizedRect(x: 0.107, y: 0.423, width: 0.225, height: 0.0259), confidence: 0.95,
                        color: ColorRGB(r: 0x81, g: 0x67, b: 0xa7), stroke: 2.6)
        let blocks = TextReconstructor().analyze([page(body() + [q] + body(from: 0.50))])[0].blocks
        XCTAssertFalse(blocks.contains { $0.kind == .heading })
        XCTAssertTrue(TextReconstructor.isBoldHeadingText("① 헤지 금융(Hedge Finance)"))
        XCTAssertFalse(TextReconstructor.isBoldHeadingText("그는 말했다.”"))
        XCTAssertFalse(TextReconstructor.isBoldHeadingText("“이번에는 다르다"))
    }

    func testThinSmallLineStaysSmallWhenNotBold() {
        // 6쪽 각주 "* CDO는 …"는 획 굵기 1.88(굵음 기준 2.27 미만)이라 그대로 작은 글씨
        let tiny = OCRLine(text: "* CDO는 Collateralized Debt Obligations 즉 담보부 채무증권이다 여러 개의",
                           box: NormalizedRect(x: 0.096, y: 0.70, width: 0.72, height: 0.0179), confidence: 0.95, stroke: 1.88)
        let blocks = TextReconstructor().analyze([page(body() + [tiny])])[0].blocks
        XCTAssertTrue(blocks.contains { $0.style.size != .normal })
    }

    func testMarkerRecoveryRealPage4() {
        // 실제 4쪽: ①(x 0.107) ③(x 0.109) 줄은 기호가 있고 ② 줄은 Vision이 기호를 빠뜨려 x 0.140에서 시작한다
        let lines = [
            OCRLine(text: "① 헤지 금융(Hedge Finance)", box: NormalizedRect(x: 0.107, y: 0.181, width: 0.33, height: 0.0182), confidence: 0.9),
            OCRLine(text: "차입자가 현금흐름으로 원금과 이자를 모두 상환 가능.", box: NormalizedRect(x: 0.107, y: 0.224, width: 0.62, height: 0.0230), confidence: 0.9),
            OCRLine(text: "투기 금융(Speculative Finance)", box: NormalizedRect(x: 0.140, y: 0.346, width: 0.36, height: 0.0195), confidence: 0.9),
            OCRLine(text: "③ 폰지 금융(Ponzi Finance)", box: NormalizedRect(x: 0.109, y: 0.635, width: 0.31, height: 0.0181), confidence: 0.9)
        ]
        let c = MarkerRecovery.candidates(lines: lines, heightToWidth: 1610.0 / 1084.0)
        XCTAssertEqual(c.map(\.index), [2])      // 높이 0.0230인 본문 줄(1)은 높이가 달라 후보가 아니다
        XCTAssertEqual(c[0].markerLeft, 0.107, accuracy: 0.0001)
        XCTAssertLessThan(c[0].cropLeft, 0.107)
        XCTAssertEqual(c[0].families, [.circled])
        // 같은 계열 기호 + 원래 글자일 때만 받아들인다
        XCTAssertEqual(MarkerRecovery.accepted(original: "투기 금융(Speculative Finance)", reread: "② 투기 금융(Speculative Finance)", families: c[0].families),
                       "② 투기 금융(Speculative Finance)")
        XCTAssertEqual(MarkerRecovery.accepted(original: "투기 금융(Speculative Finance)", reread: "②투기 금융 (Speculative Finance)", families: c[0].families),
                       "② 투기 금융(Speculative Finance)")
        XCTAssertNil(MarkerRecovery.accepted(original: "투기 금융(Speculative Finance)", reread: "• 투기 금융(Speculative Finance)", families: c[0].families))  // 다른 계열
        XCTAssertNil(MarkerRecovery.accepted(original: "투기 금융(Speculative Finance)", reread: "② 투기 금융(Speculation)", families: c[0].families))     // 글자가 다름
        XCTAssertNil(MarkerRecovery.accepted(original: "투기 금융(Speculative Finance)", reread: "투기 금융(Speculative Finance)", families: c[0].families)) // 기호 없음
        // 기호 줄이 없는 쪽은 후보가 없다
        XCTAssertTrue(MarkerRecovery.candidates(lines: Array(lines[1...2]), heightToWidth: 1.485).isEmpty)
    }
}

/// 5단계: 연도 가운데점 다시 읽기 판정, 받침 낱말 잇기. 사례는 실제 session-20261120-232140에서 가져왔다.
final class YearDotsAndFinalJoinTests: XCTestCase {
    func testYearDotsCandidates() {
        // 실제 10쪽·12쪽·꼬리글: Vision이 가운데점을 빠뜨리거나 "•"로 읽은 줄
        for t in ["19292000•2008: 위기의 성격 차이", "1929•20002008: 세 번의 붕괴", "192920002008", "1929•2000•2008"] {
            XCTAssertTrue(YearDots.isCandidate(t), t)
        }
        // 일반 숫자는 후보가 아니다 (소수점, 큰 금액, 연도 하나, 범위 밖 8자리)
        for t in ["성장률 2.5%", "2007년 8,907억 달러", "1929년 10월", "12345678", "1929·2000·2008"] {
            XCTAssertFalse(YearDots.isCandidate(t), t)
        }
    }

    func testYearDotsAcceptsOnlySameDigitsAndLetters() {
        let original = "19292000•2008: 위기의 성격 차이"
        // 실험 결과: 1배 "1929.2000•2008", 2배 "1929•2000•2008"
        XCTAssertEqual(YearDots.accepted(original: original, reread: "1929.2000•2008: 위기의 성격 차이"), "1929·2000·2008: 위기의 성격 차이")
        XCTAssertEqual(YearDots.accepted(original: original, reread: "1929•2000•2008: 위기의 성격 차이"), "1929·2000·2008: 위기의 성격 차이")
        XCTAssertEqual(YearDots.accepted(original: "192920002008", reread: "1929•2000•2008"), "1929·2000·2008")
        // 숫자가 달라지거나 글자가 달라지면 받아들이지 않는다
        XCTAssertNil(YearDots.accepted(original: original, reread: "1929•2000•2009: 위기의 성격 차이"))
        XCTAssertNil(YearDots.accepted(original: original, reread: "1929•2000•2008: 위기의 성질 차이"))
        // 다시 읽어도 연도가 붙어 있으면 나아진 것이 없다
        XCTAssertNil(YearDots.accepted(original: original, reread: "19292000•2008: 위기의 성격 차이"))
        // 원래 줄의 소수점은 연도 쌍이 아니므로 건드리지 않는다
        XCTAssertEqual(YearDots.accepted(original: "1929•2000 성장률 2.5%", reread: "1929•2000 성장률 2.5%"), "1929·2000 성장률 2.5%")
    }

    func testFinalSyllableRuleJoins() {
        let v = JoinVocabulary.empty
        // ㅆ받침과 '으'로 끝나는 줄 끝 조각은 낱말 중간이다 (실제 "낮췄 / 던", "공격적으 / 로", "있 / 지만")
        XCTAssertTrue(v.joins("금리를 낮췄", "던 금리를 정상화하는"))
        XCTAssertTrue(v.joins("금리를 공격적으", "로 낮추지 못했고"))
        XCTAssertTrue(v.joins("그럴 수 있", "지만 가격은"))
        // 안 붙음: 그 밖의 끝 음절, 다음 줄이 한글이 아님
        XCTAssertFalse(v.joins("달러를 빌린", "사람은 명목상"))
        XCTAssertFalse(v.joins("계약이 있", "1929년"))
    }

    func testFinalSyllableRuleOnlyWhenLineIsFullAndAcrossPages() {
        let h = 0.0255
        func full(_ t: String, y: Double) -> OCRLine { OCRLine(text: t, box: NormalizedRect(x: 0.058, y: y, width: 0.8046, height: h), confidence: 0.95) }
        func short(_ t: String, y: Double) -> OCRLine { OCRLine(text: t, box: NormalizedRect(x: 0.058, y: y, width: TextReconstructorTests.naturalWidth(t, h: h), height: h), confidence: 0.95) }
        // 쪽 안: 꽉 찬 줄 끝 "낮췄" + "던"
        let p = OCRPage(index: 1, lines: [full("그 해 연준은 금리를 크게 올렸다가 위기 대응으로 낮췄", y: 0.10), short("던 금리를 다시 올리는 과정이었다.", y: 0.141),
                                           full("위기는 다르지만 구조는 반복되었고 시장은 크게 흔들릴 수 있", y: 0.24), short("지만 결국 달랐다.", y: 0.281)],
                        pixelWidth: 1000, pixelHeight: 1400)
        let text = TextReconstructor().analyze([p])[0].blocks.map(\.text).joined(separator: "|")
        XCTAssertTrue(text.contains("낮췄던 금리"), text)
        XCTAssertTrue(text.contains("있지만 결국"), text)
        // 쪽 경계
        let p1 = OCRPage(index: 1, lines: [full("연준은 금리를 낮추지 못했고 유동성 공급도 결국 공격적으", y: 0.10)], pixelWidth: 1000, pixelHeight: 1400)
        let p2 = OCRPage(index: 2, lines: [short("로 낮추지 못했다.", y: 0.10)], pixelWidth: 1000, pixelHeight: 1400)
        let a = TextReconstructor().analyze([p1, p2])
        XCTAssertTrue(a[1].blocks[0].joinsWithoutSpace)
        let doc = BookDocument.assemble(title: "t", author: "", pages: a, imagePages: [])
        XCTAssertTrue(doc.blocks.contains { $0.text.contains("공격적으로 낮추지") }, "\(doc.blocks.map(\.text))")
        // 앞 줄이 꽉 차지 않았으면 붙이지 않는다
        let q1 = OCRPage(index: 1, lines: [full("연준은 금리를 낮추지 못했고 유동성 공급도 결국 제한적이었고", y: 0.10), short("연준은 금리를 공격적으", y: 0.141)], pixelWidth: 1000, pixelHeight: 1400)
        XCTAssertFalse(TextReconstructor().analyze([q1, p2])[1].blocks[0].joinsWithoutSpace)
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
