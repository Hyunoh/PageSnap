import XCTest
@testable import PageSnapCore

/// 그림 영역에 딸린 캡션 흡수 (`FigureCaptions`·`TextReconstructor.extendFigureRegions`).
///
/// 기하는 실제 캡처 session-20261117-080955 (535×824px 쪽, 책 줄 높이 0.0218)의 5·7·18·22쪽에서 잰 값이다.
/// 그림 영역은 감지 결과(캡션 흡수 전), 캡션 상자는 인식 결과 그대로다. 본문·채움 줄만 `naturalWidth`로 너비를 맞췄다.
final class FigureCaptionTests: XCTestCase {
    private let lh = 0.0218

    private func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> NormalizedRect {
        NormalizedRect(x: x, y: y, width: w, height: h)
    }

    /// 실측 상자를 그대로 쓰는 줄
    private func R(_ text: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double) -> OCRLine {
        OCRLine(text: text, box: box(x, y, w, h), confidence: 0.95)
    }

    /// 본문 크기 줄 (너비는 글자 수에 맞춘다)
    private func B(_ text: String, x: Double = 0.06, y: Double, h: Double = 0.0218) -> OCRLine {
        OCRLine(text: text, box: box(x, y, TextReconstructorTests.naturalWidth(text, h: h), h), confidence: 0.95)
    }

    private func page(_ index: Int, _ lines: [OCRLine], figures: [NormalizedRect] = []) -> OCRPage {
        OCRPage(index: index, lines: lines, pixelWidth: 535, pixelHeight: 824, figures: figures)
    }

    private let sentence = "항구의 새벽은 언제나 소금 냄새로 시작되었다 선창에 매어 둔 배들이 낮게 삐걱거렸다."

    /// 책 줄 높이를 0.0218로 고정하는 본문 쪽 (줄 20개가 다수를 차지해 중앙값이 된다). 머리글 후보로도 쓴다.
    private func bodyPage(index: Int = 1, header: String? = nil) -> OCRPage {
        var lines = (0..<20).map { B(sentence, y: 0.08 + Double($0) * 0.04) }
        if let header { lines.append(B(header, x: 0.55, y: 0.966, h: 0.0146)) }
        return page(index, lines)
    }

    private func analyze(_ figurePage: OCRPage, header: String? = nil) -> PageAnalysis {
        TextReconstructor().analyze([bodyPage(header: header), figurePage])[1]
    }

    // MARK: 22쪽: 그래프 아래 출처 줄

    func testPage22SourceLineAbsorbedAndBodyKept() {
        let region = box(0.046, 0.050, 0.822, 0.401)
        let p = page(2, [
            R("951 95.7 961 967 971 977 981", 0.1231, 0.4005, 0.7203, 0.0121),     // 그림 안 축 눈금
            R("자료: 블룸버그", 0.0633, 0.4561, 0.1121, 0.0149),                    // 크기 0.68, 간격 0.24
            B(sentence, y: 0.5267, h: 0.0243),                                      // 본문 (크기 1.11)
            B(sentence, y: 0.5600, h: 0.0243)
        ], figures: [region])
        let a = analyze(p)
        XCTAssertEqual(a.figures.count, 1)
        XCTAssertEqual(a.figures[0].maxY, 0.4561 + 0.0149, accuracy: 1e-9)
        XCTAssertEqual(a.figures[0].y, region.y)
        XCTAssertEqual(a.lines.filter { $0.role == .figureText }.map(\.text), ["951 95.7 961 967 971 977 981", "자료: 블룸버그"])
        XCTAssertEqual(a.blocks.map(\.kind), [.figure, .paragraph])
        XCTAssertEqual(a.charCount, (sentence + sentence).filter { !$0.isWhitespace }.count)
        XCTAssertFalse(a.blocks.contains { $0.text.contains("블룸버그") })
    }

    // MARK: 5쪽: 단계 이름 여러 줄 → 그 뒤 출처 줄 (연쇄)

    func testPage5StageLabelsThenSourceLineAbsorbedInChain() {
        let region = box(0.136, 0.050, 0.812, 0.392)
        let labels = [
            R("사이클 초기", 0.1977, 0.4417, 0.0896, 0.0146), R("단계 (2)", 0.2126, 0.4587, 0.0597, 0.0121),
            R("거품 (2)", 0.3321, 0.4417, 0.0746, 0.0146), R("정점 (3)", 0.4290, 0.4415, 0.0637, 0.0150),
            R("불황 (4)", 0.5448, 0.4417, 0.0597, 0.0146), R("아름다운", 0.6679, 0.4417, 0.0672, 0.0146),
            R("디레버리징 (5)", 0.6493, 0.4587, 0.1045, 0.0121), R("통화정책의 비대칭성/", 0.7762, 0.4417, 0.1605, 0.0146),
            R("정상화 (6)/(7)", 0.8023, 0.4587, 0.1045, 0.0121)
        ]
        let source = R("자료: Ray Dalio, Big Debt Crises", 0.1492, 0.5146, 0.5411, 0.0170)   // 마지막 단계 이름 아래 간격 2.0
        let p = page(2, [R("-60 -48", 0.1865, 0.3956, 0.0858, 0.0121)] + labels + [source]
                     + [B("이제 단계별 특징을 살펴보자.", y: 0.58)], figures: [region])
        let a = analyze(p)
        XCTAssertEqual(a.figures.count, 1)
        XCTAssertEqual(a.figures[0].maxY, 0.5146 + 0.0170, accuracy: 1e-9)
        XCTAssertEqual(a.figureTextLineCount, 1 + labels.count + 1)
        XCTAssertEqual(a.blocks.map(\.kind), [.figure, .paragraph])
        XCTAssertEqual(a.blocks[1].text, "이제 단계별 특징을 살펴보자.")
    }

    // MARK: 7쪽: 회전한 표의 출처 줄이 영역 오른쪽에 붙음

    func testPage7RotatedSourceLineOnTheRightAbsorbed() {
        let region = box(0.136, 0.050, 0.730, 0.862)
        let rotated = R("자료: Ray Dalio, Big Debt Crises", 0.8769, 0.5510, 0.0261, 0.3495)   // 크기 0.78, 가로 간격 0.33
        let p = page(2, [R("Yes", 0.5, 0.30, 0.03, 0.012), R("No", 0.6, 0.40, 0.02, 0.012), rotated], figures: [region])
        XCTAssertEqual(FigureCaptions.glyphSize(of: rotated.box, page: p, lineHeight: lh), 0.78, accuracy: 0.01)
        let a = analyze(p)
        XCTAssertEqual(a.figures[0].maxX, rotated.box.maxX, accuracy: 1e-9)
        XCTAssertEqual(a.figures[0].y, region.y)
        XCTAssertEqual(a.figures[0].height, region.height, accuracy: 1e-9)
        XCTAssertEqual(a.figureTextLineCount, 3)
        XCTAssertEqual(a.blocks.map(\.kind), [.figure])
        XCTAssertEqual(a.charCount, 0)
        XCTAssertNil(a.imageSuggestion)   // 본문 글자가 없어도 그림 쪽이라 이미지 권고도, 신뢰도 0 오판도 없다
    }

    // MARK: 18쪽: 그래프 둘, 각자 출처 줄. 쪽 번호·머리글은 끌려가지 않음

    func testPage18TwoFiguresEachAbsorbOwnCaptionAndFooterStays() {
        let r1 = box(0.046, 0.050, 0.822, 0.406), r2 = box(0.046, 0.491, 0.822, 0.386)
        let p = page(2, [
            R("1985", 0.1679, 0.4053, 0.0448, 0.0146),
            R("자료: 미 노동부", 0.0632, 0.4606, 0.1160, 0.0158),                       // 1번 아래 간격 0.21
            R("그림 4-2", 0.2388, 0.5121, 0.4329, 0.0170),
            R("자료: Federal Reserve Economic Data", 0.0634, 0.8859, 0.3023, 0.0146),  // 2번 아래 간격 0.41
            R("038", 0.0634, 0.9660, 0.0485, 0.0146),                                   // 캡션 흡수 뒤 2번 영역과 간격 3.01
            R("제1부 혁명은 언제나 신용과 함께 온다", 0.5597, 0.9660, 0.2948, 0.0146)
        ], figures: [r1, r2])
        let a = analyze(p, header: "제1부 혁명은 언제나 신용과 함께 온다")
        XCTAssertEqual(a.figures.count, 2)
        XCTAssertEqual(a.figures[0].maxY, 0.4606 + 0.0158, accuracy: 1e-9)
        XCTAssertEqual(a.figures[1].maxY, 0.8859 + 0.0146, accuracy: 1e-9)
        XCTAssertEqual(a.figures[0].y, r1.y)
        XCTAssertEqual(a.figures[1].y, r2.y)
        // 같은 높이의 쪽 번호와 머리글은 한 줄로 합쳐져 지운 줄이 된다 (끌려가지 않고, 본문에도 남지 않는다)
        XCTAssertEqual(a.lines.filter { $0.role.isRemoved }.count, 1)
        XCTAssertEqual(a.figureTextLineCount, 2 + 1 + 1)   // 1985, 두 출처 줄, 그림 제목
        XCTAssertEqual(a.blocks.map(\.kind), [.figure, .figure])
        XCTAssertNil(a.imageSuggestion)   // 본문 글자가 모자라도 그림이 둘이면 쪽 전체를 이미지로 권하지 않는다
    }

    // MARK: 쪽 번호·머리글 보호, 본문 크기 줄, 먼 줄

    func testPageNumberNearFigureIsNeverAbsorbed() {
        // 쪽 번호가 영역에 바짝(간격 0.7줄) 붙어도 지운 줄이라 끌려가지 않는다. 보호하지 않으면 캡션 규칙으로는 흡수된다.
        let region = box(0.05, 0.50, 0.80, 0.40)
        let number = R("38", 0.06, 0.915, 0.03, 0.0146)
        let p = page(2, [number, B(sentence, y: 0.3)], figures: [region])
        XCTAssertEqual(FigureCaptions.extend(page: p, lineHeight: lh, protected: [], maxSize: 0.85, maxGap: 2.5).absorbed, [0])
        let a = analyze(p)
        XCTAssertEqual(a.figures, [region])
        XCTAssertEqual(a.lines.first { $0.text == "38" }?.role, .pageNumber)
    }

    func testBodySizeLineJustBelowFigureIsNotAbsorbed() {
        // 본문 크기(1.0줄) 줄이 간격 1.97줄에 있어도 본문이다 (실측: 2쪽 그림 아래 본문 1.97, 위 1.47)
        let region = box(0.046, 0.050, 0.822, 0.300)
        let y = region.maxY + 1.97 * lh
        let a = analyze(page(2, [B(sentence, y: y), B(sentence, y: y + 0.04)], figures: [region]))
        XCTAssertEqual(a.figures, [region])
        XCTAssertEqual(a.figureTextLineCount, 0)
        XCTAssertEqual(a.blocks.map(\.kind), [.figure, .paragraph])
    }

    func testSmallLineBeyondMaxGapIsNotAbsorbed() {
        // 작은 글씨여도 간격 3줄(실측: 캡션이 아닌 가장 가까운 작은 글씨 3.01)이면 본문 쪽 글이다
        let region = box(0.046, 0.050, 0.822, 0.300)
        let small = R("작은 글씨 각주 줄입니다", 0.06, region.maxY + 3.0 * lh, 0.25, 0.0146)
        let a = analyze(page(2, [small], figures: [region]))
        XCTAssertEqual(a.figures, [region])
        XCTAssertEqual(a.figureTextLineCount, 0)
    }

    func testLineInsideAnotherFigureIsNotPulledIntoNeighbor() {
        // 줄 중심이 다른 그림 안에 있으면 이웃 그림에 붙이지 않는다 (간격 0.4줄로 위 그림에 더 가까운 줄)
        let upper = box(0.05, 0.10, 0.8, 0.20), lower = box(0.05, 0.30 + 0.4 * lh, 0.8, 0.30)
        let inLower = R("그래프 이름", 0.1, lower.y + 0.001, 0.1, 0.0146)
        let a = analyze(page(2, [inLower], figures: [upper, lower]))
        XCTAssertEqual(a.figures, [upper, lower])
        XCTAssertEqual(a.figureTextLineCount, 1)
    }

    func testPagesWithoutFiguresAreUntouched() {
        let pages = [bodyPage(index: 1), page(2, [R("자료: 블룸버그", 0.06, 0.45, 0.11, 0.0149), B(sentence, y: 0.5)])]
        XCTAssertEqual(TextReconstructor().extendFigureRegions(pages), pages)
        XCTAssertEqual(TextReconstructor().analyze(pages)[1].figureTextLineCount, 0)
    }

    func testPageWithoutFigureKeepsOldFewCharsSuggestion() {
        // 그림이 없는 쪽은 예전 그대로: 글자가 적으면 이미지를 권한다
        let a = analyze(page(2, [B("짧은 글", y: 0.3)]))
        XCTAssertEqual(a.imageSuggestion, "글자 3자 · 표지나 그림 쪽으로 보임")
    }

    func testFigurePageStillSuggestsImageWhenConfidenceIsLow() {
        // 그림이 있어도 본문 인식 신뢰도가 낮으면 권고가 남는다
        let region = box(0.046, 0.050, 0.822, 0.300)
        let low = (0..<4).map { i -> OCRLine in
            var l = B(sentence, y: 0.45 + Double(i) * 0.04)
            l.confidence = 0.3
            return l
        }
        let a = analyze(page(2, low, figures: [region]))
        XCTAssertEqual(a.blocks.first?.kind, .figure)
        XCTAssertEqual(a.imageSuggestion, "인식 신뢰도 낮음 (0.30)")
    }

    // MARK: 짧은 본문 토막이 캡션과 같은 크기여도 본문을 삼키지 않는다

    func testSmallBodyTokenNextToBodyLineIsNotAbsorbedWhenItWouldSwallowBody() {
        // 실측 14쪽(session-20261117-080955, 535×824): 대화문 "손자:"(높이 0.0170, 크기 0.78)와 같은 줄의 본문 "왜 그들의…"(크기 1.00).
        // 가상의 그림(y 0.40~0.70) 아래 간격 1.07줄이라 "손자:"만 보면 캡션이지만, 흡수하면 영역이 0.7403까지 넓어져
        // 본문 줄(중심 y 0.7318)을 덮는다. 본문은 본문으로 남아야 한다.
        let region = box(0.046, 0.40, 0.822, 0.30)
        let token = R("손자:", 0.1044, 0.7233, 0.0709, 0.0170)
        let body = R("\"왜 그들의 부모들은 신발을 사주지 않았죠?\"", 0.1865, 0.7209, 0.4590, 0.0218)
        let p = page(2, [
            token, body,
            R("할머니: \"살 수가 없었단다. 돈이 없었지. 대부분의 \"", 0.1007, 0.7597, 0.7538, 0.0218),
            R("문에 직장을 잃었단다.\"", 0.1865, 0.7985, 0.2519, 0.0218)
        ], figures: [region])
        XCTAssertEqual(FigureCaptions.glyphSize(of: token.box, page: p, lineHeight: lh), 0.78, accuracy: 0.01)
        XCTAssertEqual(FigureCaptions.gap(from: token.box, to: region, page: p, lineHeight: lh) ?? 0, 1.07, accuracy: 0.01)
        let a = analyze(p)
        XCTAssertEqual(a.figures, [region])
        XCTAssertEqual(a.figureTextLineCount, 0)
        XCTAssertTrue(a.blocks.contains { $0.text.contains("왜 그들의") })
    }
}
