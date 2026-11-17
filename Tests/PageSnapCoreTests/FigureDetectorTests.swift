import XCTest
@testable import PageSnapCore

/// 합성 프레임(400×560, 흰 배경)으로 그림 영역 감지를 검증한다. 글자 줄은 상자 안을 어두운 띠로 채워 흉내 낸다.
/// 감지 기준값은 임시값이라 여기서는 "글자만 있는 쪽은 0개, 테두리 있는 그림·표는 1개" 같은 큰 방향만 확인한다.
final class FigureDetectorTests: XCTestCase {
    private let W = 400, H = 560

    /// 본문 줄 상자 (좌상단 원점, 0~1). 높이 0.025 = 14px
    private func line(x: Double = 0.1, y: Double, w: Double = 0.8, h: Double = 0.025) -> NormalizedRect {
        NormalizedRect(x: x, y: y, width: w, height: h)
    }

    private struct Canvas {
        var px: [UInt8]
        let w: Int, h: Int
        init(w: Int, h: Int) { self.w = w; self.h = h; px = [UInt8](repeating: 255, count: w * h) }
        mutating func fill(x0: Int, y0: Int, x1: Int, y1: Int, value: UInt8 = 20) {
            for y in max(0, y0)..<min(h, y1) { for x in max(0, x0)..<min(w, x1) { px[y * w + x] = value } }
        }
        mutating func stroke(x0: Int, y0: Int, x1: Int, y1: Int, thickness: Int = 2) {
            fill(x0: x0, y0: y0, x1: x1, y1: y0 + thickness)
            fill(x0: x0, y0: y1 - thickness, x1: x1, y1: y1)
            fill(x0: x0, y0: y0, x1: x0 + thickness, y1: y1)
            fill(x0: x1 - thickness, y0: y0, x1: x1, y1: y1)
        }
        var frame: GrayFrame { GrayFrame(width: w, height: h, pixels: px) }
    }

    /// 줄 상자 안을 어두운 띠로 채워 글자를 흉내 낸다.
    private func drawText(_ canvas: inout Canvas, _ lines: [NormalizedRect]) {
        for l in lines {
            canvas.fill(x0: Int(l.x * Double(W)) + 1, y0: Int(l.y * Double(H)) + 3,
                        x1: Int(l.maxX * Double(W)) - 1, y1: Int(l.maxY * Double(H)) - 3)
        }
    }

    private var bodyLines: [NormalizedRect] { [0.10, 0.14, 0.18, 0.76, 0.80, 0.84].map { line(y: $0) } }

    func testTextOnlyPageHasNoRegions() {
        var c = Canvas(w: W, h: H)
        drawText(&c, bodyLines)
        let result = FigureDetector.analyze(frame: c.frame, lines: bodyLines)
        XCTAssertTrue(result.regions.isEmpty)
        XCTAssertEqual(result.residualInkRatio, 0, accuracy: 0.0005)
        XCTAssertGreaterThan(result.inkRatio, 0.05)
    }

    func testBorderedFigureIsDetected() {
        var c = Canvas(w: W, h: H)
        drawText(&c, bodyLines)
        // 테두리 + 안의 막대 (x 80..320, y 190..400)
        c.stroke(x0: 80, y0: 190, x1: 320, y1: 400)
        c.fill(x0: 120, y0: 300, x1: 160, y1: 396)
        c.fill(x0: 200, y0: 250, x1: 240, y1: 396)
        let regions = FigureDetector.detect(frame: c.frame, lines: bodyLines)
        XCTAssertEqual(regions.count, 1)
        let r = regions[0]
        XCTAssertLessThanOrEqual(r.x, 80.0 / Double(W))
        XCTAssertLessThanOrEqual(r.y, 190.0 / Double(H))
        XCTAssertGreaterThanOrEqual(r.maxX, 320.0 / Double(W))
        XCTAssertGreaterThanOrEqual(r.maxY, 400.0 / Double(H))
        // 둘레 여백은 조금만 (본문 줄에 닿지 않는다)
        XCTAssertGreaterThan(r.y, bodyLines[2].maxY)
        XCTAssertLessThan(r.maxY, bodyLines[3].y)
    }

    func testRuledTableIsDetectedAndCellTextAbsorbed() {
        var c = Canvas(w: W, h: H)
        drawText(&c, bodyLines)
        // 3열×4행 괘선 표 (x 60..340, y 200..368), 칸 글자는 줄 상자로 넘긴다
        var cells: [NormalizedRect] = []
        for r in 0...4 { c.fill(x0: 60, y0: 200 + r * 42, x1: 340, y1: 202 + r * 42) }
        for k in 0...3 { c.fill(x0: 60 + k * 93, y0: 200, x1: 62 + k * 93, y1: 368) }
        for r in 0..<4 {
            for k in 0..<3 {
                let box = line(x: (70 + Double(k) * 93) / Double(W), y: (212 + Double(r) * 42) / Double(H), w: 60.0 / Double(W))
                cells.append(box)
                c.fill(x0: Int(box.x * Double(W)), y0: Int(box.y * Double(H)) + 3, x1: Int(box.maxX * Double(W)), y1: Int(box.maxY * Double(H)) - 3)
            }
        }
        let lines = bodyLines + cells
        let regions = FigureDetector.detect(frame: c.frame, lines: lines)
        XCTAssertEqual(regions.count, 1)
        for cell in cells { XCTAssertTrue(regions[0].containsCenter(of: cell)) }
        for body in bodyLines { XCTAssertFalse(regions[0].containsCenter(of: body)) }
    }

    func testThinDecorativeRuleIsIgnored() {
        var c = Canvas(w: W, h: H)
        drawText(&c, bodyLines)
        c.fill(x0: 40, y0: 120, x1: 360, y1: 122)       // 본문 사이 가는 가로 장식 선
        c.fill(x0: 20, y0: 300, x1: 22, y1: 450)         // 가는 세로 선
        let result = FigureDetector.analyze(frame: c.frame, lines: bodyLines)
        XCTAssertTrue(result.regions.isEmpty)
        XCTAssertGreaterThan(result.residualInkRatio, 0)  // 잉크는 남았지만 영역으로 치지 않는다
    }

    func testTextLineInsideRegionIsAbsorbedAndWidensIt() {
        var c = Canvas(w: W, h: H)
        drawText(&c, bodyLines)
        c.stroke(x0: 80, y0: 200, x1: 300, y1: 380)
        // 그래프 축 이름: 테두리 오른쪽으로 삐져나오지만 중심은 영역 안
        let axis = line(x: 250.0 / Double(W), y: 300.0 / Double(H), w: 100.0 / Double(W))
        c.fill(x0: 250, y0: 303, x1: 350, y1: 311)
        let regions = FigureDetector.detect(frame: c.frame, lines: bodyLines + [axis])
        XCTAssertEqual(regions.count, 1)
        XCTAssertGreaterThanOrEqual(regions[0].maxX, axis.maxX)
        XCTAssertTrue(regions[0].containsCenter(of: axis))
    }

    func testBodyLinesBesideFigureAreNotSwallowed() {
        var c = Canvas(w: W, h: H)
        // 왼쪽에 그림, 오른쪽에 같은 높이의 본문 줄 (글이 그림을 감싸는 조판)
        let beside = [0.30, 0.34, 0.38, 0.42, 0.46].map { line(x: 0.58, y: $0, w: 0.34) }
        drawText(&c, beside)
        c.stroke(x0: 40, y0: 160, x1: 210, y1: 300)
        c.fill(x0: 70, y0: 200, x1: 120, y1: 296)
        let regions = FigureDetector.detect(frame: c.frame, lines: beside)
        XCTAssertEqual(regions.count, 1)
        XCTAssertLessThan(regions[0].maxX, 0.58)
        for l in beside { XCTAssertFalse(regions[0].containsCenter(of: l)) }
    }

    func testTwoSeparateFiguresStaySeparate() {
        var c = Canvas(w: W, h: H)
        drawText(&c, bodyLines)
        c.stroke(x0: 80, y0: 200, x1: 320, y1: 270)
        c.stroke(x0: 80, y0: 330, x1: 320, y1: 400)
        let regions = FigureDetector.detect(frame: c.frame, lines: bodyLines)
        XCTAssertEqual(regions.count, 2)
        XCTAssertLessThan(regions[0].maxY, regions[1].y)
    }

    func testWholePageInkIsTreatedAsBackgroundMistake() {
        // 쪽 가운데만 어두운 사진 같은 큰 덩어리가 쪽 대부분을 덮으면 그림이 아니라 오판으로 버린다
        var c = Canvas(w: W, h: H)
        c.fill(x0: 8, y0: 8, x1: W - 8, y1: H - 8)
        let regions = FigureDetector.detect(frame: c.frame, lines: [])
        XCTAssertTrue(regions.isEmpty)
    }

    func testTinyFrameAndNoLines() {
        XCTAssertTrue(FigureDetector.detect(frame: .filled(width: 4, height: 4, value: 255), lines: []).isEmpty)
        var c = Canvas(w: W, h: H)
        c.stroke(x0: 100, y0: 100, x1: 300, y1: 300)  // 줄이 없으면 프레임 높이의 2%를 줄 높이로 쓴다
        XCTAssertEqual(FigureDetector.detect(frame: c.frame, lines: []).count, 1)
    }

    func testPixelRect() {
        let r = NormalizedRect(x: 0.1, y: 0.2, width: 0.5, height: 0.25).pixelRect(width: 200, height: 400)
        XCTAssertEqual(r, PixelRect(x: 20, y: 80, width: 100, height: 100))
        // 바깥으로 나간 영역은 잘라 낸다
        let clipped = NormalizedRect(x: 0.9, y: 0.9, width: 0.5, height: 0.5).pixelRect(width: 100, height: 100)
        XCTAssertEqual(clipped, PixelRect(x: 90, y: 90, width: 10, height: 10))
    }
}

/// 실제 캡처 「AI 버블이 만드는 부채의 종말」 1~7쪽(978×1532px, 줄 높이 39px)에서 잰 치수로 만든 회귀 테스트.
/// 밝기: 배경 255, 제목 띠 216(차 39), 보라 상자 93(차 162), 4쪽 주석 음영 상자 242(차 13).
final class FigureDetectorRealCaptureTests: XCTestCase {
    private let W = 978, H = 1532, lineH = 39.0
    private var lineHeight: Double { lineH / Double(H) }

    private struct Canvas {
        var px: [UInt8]
        let w: Int, h: Int
        init(w: Int, h: Int) { self.w = w; self.h = h; px = [UInt8](repeating: 255, count: w * h) }
        mutating func fill(x0: Int, y0: Int, x1: Int, y1: Int, value: UInt8) {
            for y in max(0, y0)..<min(h, y1) { for x in max(0, x0)..<min(w, x1) { px[y * w + x] = value } }
        }
        var frame: GrayFrame { GrayFrame(width: w, height: h, pixels: px) }
    }

    /// 픽셀 사각형 → 정규화 줄 상자
    private func box(x: Int, y: Int, w: Int, h: Int) -> NormalizedRect {
        NormalizedRect(x: Double(x) / Double(W), y: Double(y) / Double(H), width: Double(w) / Double(W), height: Double(h) / Double(H))
    }

    /// 본문 줄: 상자 안을 어두운 띠로 채워 글자를 흉내 낸다 (높이 39px).
    private func bodyLine(_ c: inout Canvas, y: Int) -> NormalizedRect {
        c.fill(x0: 70, y0: y + 6, x1: 910, y1: y + 33, value: 20)
        return box(x: 66, y: y, w: 850, h: 39)
    }

    func testTitleUnderlineWithPlusMarkIsNotFigure() {
        // 실제 캡처 「AI 버블이 만드는 부채의 종말」 1쪽: 두께 2px 제목 밑줄 + 오른쪽 끝 38px `+` 표시
        var c = Canvas(w: W, h: H)
        var lines = [box(x: 66, y: 4, w: 300, h: 36)]
        c.fill(x0: 70, y0: 10, x1: 360, y1: 34, value: 20)             // 제목 글자
        c.fill(x0: 66, y0: 66, x1: 946, y1: 68, value: 100)            // 밑줄 (밝기는 보라색 선)
        c.fill(x0: 927, y0: 48, x1: 929, y1: 86, value: 100)           // `+` 세로 (잉크 높이 38px)
        c.fill(x0: 909, y0: 66, x1: 947, y1: 68, value: 100)
        for k in 0..<4 { lines.append(bodyLine(&c, y: 134 + k * 68)) }
        XCTAssertTrue(FigureDetector.detect(frame: c.frame, lines: lines, lineHeight: lineHeight).isEmpty)
    }

    /// 7쪽식 도식: 제목 띠 + 49px 아래 상자 두 줄 (가로 간격 58px, 줄 사이 28px). 띠·상자 안 글자와 화살표 글자 상자 포함.
    private func flowchartFrame(_ c: inout Canvas, top: Int) -> [NormalizedRect] {
        var lines: [NormalizedRect] = []
        c.fill(x0: 66, y0: top, x1: 946, y1: top + 68, value: 216)             // 연보라 제목 띠
        lines.append(box(x: 424, y: top + 16, w: 168, h: 36))                    // 띠 제목
        let rowTop = top + 68 + 49
        for row in 0..<2 {
            let y = rowTop + row * (100 + 28)
            for k in 0..<3 {
                let x = 66 + k * (242 + 58) + (row == 1 ? 150 : 0)
                if row == 1 && k == 2 { continue }
                c.fill(x0: x, y0: y, x1: x + 242, y1: y + 100, value: 93)
                lines.append(box(x: x + 50, y: y + 30, w: 140, h: 30))           // 상자 글자
                lines.append(box(x: x + 50, y: y + 62, w: 100, h: 30))
                if k < 2 && !(row == 1 && k == 1) { lines.append(box(x: x + 242 + 12, y: y + 30, w: 34, h: 39)) }  // 화살표 `>`
            }
        }
        return lines
    }

    func testFlowchartWithTitleBandIsOneRegionIncludingBandAndArrows() {
        // 실제 캡처 「AI 버블이 만드는 부채의 종말」 7쪽: 제목 띠 + 보라 상자 흐름도 (띠 아래 49px, 상자 간격 58px, 줄 사이 28px)
        var c = Canvas(w: W, h: H)
        let chart = flowchartFrame(&c, top: 100)
        var lines = chart
        let before = bodyLine(&c, y: 20)                     // 그림 위·아래 본문
        let after = bodyLine(&c, y: 520)
        lines += [before, after]
        let regions = FigureDetector.detect(frame: c.frame, lines: lines, lineHeight: lineHeight)
        XCTAssertEqual(regions.count, 1)
        for line in chart { XCTAssertTrue(regions[0].containsCenter(of: line), "그림 안 글자 줄이 영역 밖: \(line)") }
        XCTAssertGreaterThanOrEqual(100.0 / Double(H), regions[0].y)        // 제목 띠가 영역 안
        XCTAssertFalse(regions[0].containsCenter(of: before))
        XCTAssertFalse(regions[0].containsCenter(of: after))
    }

    func testFlowchartRowWithWideGapsIsNotSplit() {
        // 실제 캡처 「AI 버블이 만드는 부채의 종말」 4쪽 아래: 한 줄로 늘어선 상자 4개(간격 54px), 화살표는 글자 상자로 지워짐
        var c = Canvas(w: W, h: H)
        var lines: [NormalizedRect] = []
        for k in 0..<4 {
            let x = 66 + k * (190 + 54)
            c.fill(x0: x, y0: 1100, x1: x + 190, y1: 1252, value: 93)
            lines.append(box(x: x + 40, y: 1160, w: 110, h: 30))
            if k < 3 { lines.append(box(x: x + 190 + 8, y: 1160, w: 38, h: 39)) }
        }
        XCTAssertEqual(FigureDetector.detect(frame: c.frame, lines: lines, lineHeight: lineHeight).count, 1)
        // 옛 임시값(병합 간격 1.0배 = 39px)이면 54px 간격에서 쪼개진다는 것이 실측에서 확인된 문제였다
        var old = FigureDetector.Options()
        old.mergeGap = 1.0
        XCTAssertGreaterThan(FigureDetector.detect(frame: c.frame, lines: [], lineHeight: lineHeight, options: old).count, 1)
    }

    func testPaleShadedNoteBoxIsNotFigureAndBodyStays() {
        // 실제 캡처 「AI 버블이 만드는 부채의 종말」 4쪽 위: 밝기 242(배경과 차 13) 음영 주석 상자 안의 본문은 그림이 아니다
        var c = Canvas(w: W, h: H)
        c.fill(x0: 166, y0: 0, x1: 978, y1: 580, value: 242)
        var lines: [NormalizedRect] = []
        for k in 0..<8 { lines.append(bodyLine(&c, y: 30 + k * 68)) }
        let result = FigureDetector.analyze(frame: c.frame, lines: lines, lineHeight: lineHeight)
        XCTAssertTrue(result.regions.isEmpty)
        // 낮은 기준(6)에서는 옅은 음영도 잉크 덩어리로 보인다
        XCTAssertFalse(result.inkRegions.isEmpty)
    }

    func testGivenLineHeightOverridesPerPageMedian() {
        // 그림 속 작은 글자(20px)뿐인 쪽: 쪽별 중앙값을 쓰면 병합 간격이 40px로 줄어 띠(49px 아래 상자)가 떨어져 둘이 된다.
        // 책 전체 줄 높이(39px)를 넘기면 78px이라 하나로 묶인다
        var c = Canvas(w: W, h: H)
        c.fill(x0: 66, y0: 400, x1: 946, y1: 468, value: 216)
        c.fill(x0: 66, y0: 517, x1: 308, y1: 617, value: 93)
        let small = [box(x: 70, y: 1200, w: 200, h: 20), box(x: 70, y: 1230, w: 200, h: 20), box(x: 70, y: 1260, w: 200, h: 20)]
        XCTAssertEqual(FigureDetector.detect(frame: c.frame, lines: small).count, 2)
        XCTAssertEqual(FigureDetector.detect(frame: c.frame, lines: small, lineHeight: lineHeight).count, 1)
    }
}
