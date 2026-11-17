import Foundation

extension NormalizedRect {
    /// 가로 `width`·세로 `height` 픽셀 이미지 위의 픽셀 사각형 (좌상단 원점). 바깥으로 나가지 않게 자르고 1픽셀 이상을 보장한다.
    public func pixelRect(width: Int, height: Int) -> PixelRect {
        let x0 = min(max(0, Int((x * Double(width)).rounded(.down))), max(0, width - 1))
        let y0 = min(max(0, Int((y * Double(height)).rounded(.down))), max(0, height - 1))
        let x1 = min(width, max(x0 + 1, Int((maxX * Double(width)).rounded(.up))))
        let y1 = min(height, max(y0 + 1, Int((maxY * Double(height)).rounded(.up))))
        return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// 사각형의 중심이 이 사각형 안에 드는지 (경계 포함).
    public func containsCenter(of other: NormalizedRect) -> Bool {
        let cx = other.x + other.width / 2, cy = other.midY
        return cx >= x && cx <= maxX && cy >= y && cy <= maxY
    }
}

/// 쪽 이미지에서 그림·도식·표·그래프 영역을 찾는다 (LLM·네트워크 없이 픽셀만 본다).
///
/// 단서: Vision이 준 글자 줄 상자를 잉크에서 지우면 글자가 아닌 것(그림·표 선·도형)만 남는다.
/// 남은 잉크를 가까운 것끼리 묶어 사각형으로 만들고, 영역 안에 든 글자 줄(그래프 축 이름, 표 칸 글자)은
/// 영역에 흡수해 본문에서 뺀다.
///
/// 알려진 한계 (실제 캡처로 더 확인할 것):
/// - 음영 상자: 밝기 차 13 정도의 옅은 음영 상자(실측 4쪽 주석 상자)는 그림으로 잡히지 않고 본문으로 남는다.
///   `tolerance`(26)를 넘는 짙은 음영 상자 안의 본문은 그림으로 잡힐 수 있다.
/// - 제목 띠: 그림 위의 연보라 제목 띠(밝기 차 39)는 영역에 포함된다 (실측 1·2·4·7쪽).
/// - 어두운 뷰어 여백 등 배경 판정이 틀리면 쪽 전체가 한 영역이 된다 (`maxPageRatio`가 일부만 막는다). 실측 표본에는 없었다.
/// - 축 눈금·축 이름이 테두리 밖에 붙은 그래프, 선 없는 표·3선 표, 사진은 실측 표본(7쪽 한 권)에 없어 미확인이다.
///
/// 기준값: `tolerance`·`mergeGap`·`minThickness`·`inkTolerance`는 실제 캡처로 쟀다. 표본은 「AI 버블이 만드는 부채의
/// 종말」 한 권 7쪽(978×1532px, 한 쪽 보기)뿐이라 오탐 0은 아직 확정이 아니다. 나머지 값은 실측하지 않은 임시값이다.
public enum FigureDetector {
    public struct Options: Sendable, Equatable {
        // 아래 길이 기준은 모두 "본문 줄 높이" 배수다. "실측"이 적힌 값만 실제 캡처로 쟀고, 나머지는 임시값이다.

        /// 배경 밝기와 이만큼 넘게 다르면 잉크 (`ContentBounds.detect`와 같은 방식).
        /// 실측: 「AI 버블이 만드는 부채의 종말」 1~7쪽에서 배경과의 밝기 차는 그림 제목 띠 39, 4쪽 옅은 음영 주석 상자 13
        /// (본문이라 그림이 되면 안 됨), 보라 상자 162. 둘의 중간인 26으로 정했다 (12로 내리면 음영 상자 본문이 그림이 된다).
        public var tolerance = 26
        /// `residual`의 "낮은 기준" 잉크: 이만큼 넘게 다르면 옅은 것도 잉크로 본다 (빈 공간에 아무것도 없는지 볼 때만 쓴다).
        /// 실측: 배경이 255로 균일(차 0)하고 가장 옅은 요소(주석 음영)가 13이라 그 절반 아래인 6으로 정했다.
        public var inkTolerance = 6
        /// 글자 상자를 잉크에서 지울 때 사방으로 넓히는 폭 (임시값 — 실제 캡처로 재기 전)
        public var eraseMargin = 0.25
        /// 잉크 조각을 한 덩어리로 잇는 간격 (임시값 — 실제 캡처로 재기 전)
        public var connectGap = 0.3
        /// 두 변이 모두 이보다 작은 덩어리는 글자 가장자리 잔여물로 보고 버림 (임시값 — 실제 캡처로 재기 전)
        public var noiseSize = 0.3
        /// 덩어리 사각형을 한 영역으로 병합하는 간격.
        /// 실측: 「AI 버블이 만드는 부채의 종말」 그림 요소 사이 간격 49~58px = 본문 줄 높이 39px의 1.3~1.5배라 2.0으로 정했다
        /// (1.0이면 4쪽 흐름도가 둘로 쪼개지고 제목 띠가 그림에서 빠진다).
        public var mergeGap = 2.0
        /// 긴 변이 이보다 짧은 영역은 버림 — 장식 점·기호 (임시값 — 실제 캡처로 재기 전)
        public var minSize = 2.0
        /// 짧은 변이 이보다 가는 영역은 버림 — 제목 밑줄 같은 장식 선.
        /// 실측: 「AI 버블이 만드는 부채의 종말」 홀수 쪽 제목 밑줄은 오른쪽 `+` 표시까지 잉크 높이 38px = 줄 높이 1.0배,
        /// 가장 낮은 실제 그림(4쪽 흐름도)은 152px = 3.9배라 둘 사이인 2.0으로 정했다.
        public var minThickness = 2.0
        /// 영역 둘레에 남길 여백 (임시값 — 실제 캡처로 재기 전). 다른 글자 줄 쪽으로는 넘지 않는다.
        public var padding = 0.4
        /// 영역이 쪽 넓이의 이 비율을 넘으면 그림이 아니라 배경이 잘못 잡힌 것으로 보고 버림 (임시값 — 실제 캡처로 재기 전)
        public var maxPageRatio = 0.8
        /// 글자 줄이 없을 때 줄 높이로 쓸 프레임 높이 비율 (임시값 — 실제 캡처로 재기 전)
        public var fallbackLineHeight = 0.02

        public init() {}
    }

    public struct Result: Sendable, Equatable {
        /// 그림 영역 (위→아래, 같은 높이면 왼쪽→오른쪽)
        public var regions: [NormalizedRect]
        /// 글자 상자를 지운 뒤 남은 잉크 픽셀이 프레임에서 차지하는 비율 (0~1)
        public var residualInkRatio: Double
        /// 글자 상자를 지우기 전의 전체 잉크 비율 (0~1)
        public var inkRatio: Double
        /// 기준으로 쓴 본문 줄 높이 (프레임 픽셀)
        public var lineHeight: Double
        /// 글자 상자를 지운 뒤 낮은 기준(`inkTolerance`)으로 본 잉크 덩어리 사각형. 잡티만 거르고 그림 영역 안의 것도 포함한다.
        /// 큰 빈 공간 띠에 걸치는 덩어리가 하나도 없으면 그 띠는 정말 빈 여백이다.
        public var inkRegions: [NormalizedRect]
    }

    /// 그림 영역만 필요할 때.
    public static func detect(frame: GrayFrame, lines: [NormalizedRect], lineHeight: Double? = nil,
                              options: Options = Options()) -> [NormalizedRect] {
        analyze(frame: frame, lines: lines, lineHeight: lineHeight, options: options).regions
    }

    /// - Parameters:
    ///   - frame: 쪽 이미지를 줄인 그레이스케일 프레임
    ///   - lines: 글자 줄 상자 (좌상단 원점, 0~1)
    ///   - lineHeight: 본문 줄 높이 (쪽 높이 대비 비율). 책 전체의 중앙값을 넘기면 쪽마다 같은 기준으로 판정한다.
    ///     없으면 이 쪽 글자 상자 높이의 중앙값 (그림 속 작은 글자가 많은 쪽은 기준이 작아져 흔들린다)
    public static func analyze(frame: GrayFrame, lines: [NormalizedRect], lineHeight: Double? = nil,
                               options: Options = Options()) -> Result {
        let w = frame.width, h = frame.height
        guard w >= 8, h >= 8 else {
            return Result(regions: [], residualInkRatio: 0, inkRatio: 0, lineHeight: 0, inkRegions: [])
        }

        // 줄 높이 기준: 받은 값, 없으면 글자 상자 높이의 중앙값
        let heights = lines.map { $0.height * Double(h) }.filter { $0 > 0 }.sorted()
        let given = lineHeight.flatMap { $0 > 0 ? $0 * Double(h) : nil }
        let lineH = max(2.0, given ?? (heights.isEmpty ? options.fallbackLineHeight * Double(h) : heights[heights.count / 2]))

        // (a) 잉크 판정
        let background = Int(ContentBounds.borderMedian(frame))
        var ink = [Bool](repeating: false, count: w * h)
        var inkCount = 0
        frame.pixels.withUnsafeBufferPointer { px in
            for i in 0..<(w * h) where abs(Int(px[i]) - background) > options.tolerance {
                ink[i] = true
                inkCount += 1
            }
        }
        let totalInk = inkCount

        // (b) 글자 줄 상자(조금 넓힌 것)를 지운다
        let margin = lineH * options.eraseMargin
        for box in lines {
            let x0 = max(0, Int((box.x * Double(w) - margin).rounded(.down)))
            let y0 = max(0, Int((box.y * Double(h) - margin).rounded(.down)))
            let x1 = min(w, Int((box.maxX * Double(w) + margin).rounded(.up)))
            let y1 = min(h, Int((box.maxY * Double(h) + margin).rounded(.up)))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 {
                let row = y * w
                for x in x0..<x1 where ink[row + x] {
                    ink[row + x] = false
                    inkCount -= 1
                }
            }
        }
        let inkRegions = lowInkRegions(frame: frame, background: background, lines: lines, lineH: lineH, options: options)
        let total = Double(w * h)
        let residual = Double(inkCount) / total
        let inkRatio = Double(totalInk) / total

        // (c) 남은 잉크를 가까운 것끼리 묶는다
        var boxes = inkComponents(ink: ink, width: w, height: h, lineH: lineH, options: options)
        boxes = boxes.filter { !($0.width < options.noiseSize * lineH && $0.height < options.noiseSize * lineH) }
        boxes = mergeNearby(boxes, gap: options.mergeGap * lineH)

        // (d) 너무 작은 것, 가늘기만 한 선은 버린다
        boxes = boxes.filter {
            max($0.width, $0.height) >= options.minSize * lineH && min($0.width, $0.height) >= options.minThickness * lineH
        }

        // (e) 중심이 영역 안에 든 글자 줄은 흡수해 영역을 넓힌다 (안정될 때까지)
        let lineBoxes = lines.map {
            Box(x0: $0.x * Double(w), y0: $0.y * Double(h), x1: $0.maxX * Double(w), y1: $0.maxY * Double(h))
        }
        var absorbed = Set<Int>()
        var regions = boxes
        var changed = true
        while changed {
            changed = false
            for (i, line) in lineBoxes.enumerated() where !absorbed.contains(i) {
                let cx = (line.x0 + line.x1) / 2, cy = (line.y0 + line.y1) / 2
                if let r = regions.firstIndex(where: { $0.x0 <= cx && cx <= $0.x1 && $0.y0 <= cy && cy <= $0.y1 }) {
                    regions[r] = regions[r].union(line)
                    absorbed.insert(i)
                    changed = true
                }
            }
            // 넓어져서 서로 겹친 영역은 하나로
            var merged = true
            while merged {
                merged = false
                outer: for a in regions.indices {
                    for b in regions.indices where b > a && regions[a].intersects(regions[b]) {
                        regions[a] = regions[a].union(regions[b])
                        regions.remove(at: b)
                        merged = true
                        changed = true
                        break outer
                    }
                }
            }
        }

        // 쪽 거의 전체를 덮는 것은 그림이 아니라 배경 오판으로 본다
        regions = regions.filter { $0.width * $0.height <= options.maxPageRatio * total }

        // (f) 둘레 여백. 영역에 흡수되지 않은 글자 줄 쪽으로는 넘지 않게 자른다
        let pad = options.padding * lineH
        let outsiders = lineBoxes.enumerated().filter { !absorbed.contains($0.offset) }.map(\.element)
        let padded = regions.map { region -> Box in
            var p = Box(x0: max(0, region.x0 - pad), y0: max(0, region.y0 - pad),
                        x1: min(Double(w), region.x1 + pad), y1: min(Double(h), region.y1 + pad))
            for line in outsiders where p.intersects(line) && !region.intersects(line) {
                if line.y1 <= region.y0 {
                    p.y0 = max(p.y0, line.y1)
                } else if line.y0 >= region.y1 {
                    p.y1 = min(p.y1, line.y0)
                } else if line.x1 <= region.x0 {
                    p.x0 = max(p.x0, line.x1)
                } else if line.x0 >= region.x1 {
                    p.x1 = min(p.x1, line.x0)
                }
            }
            return p
        }
        let result = padded
            .map { NormalizedRect(x: $0.x0 / Double(w), y: $0.y0 / Double(h),
                                  width: ($0.x1 - $0.x0) / Double(w), height: ($0.y1 - $0.y0) / Double(h)) }
            .sorted { ($0.y, $0.x) < ($1.y, $1.x) }
        return Result(regions: result, residualInkRatio: residual, inkRatio: inkRatio, lineHeight: lineH, inkRegions: inkRegions)
    }

    // MARK: - 내부

    /// 낮은 기준으로 본 잉크 덩어리 (글자 상자를 지운 뒤, 잡티만 거른다).
    private static func lowInkRegions(frame: GrayFrame, background: Int, lines: [NormalizedRect], lineH: Double,
                                      options: Options) -> [NormalizedRect] {
        let w = frame.width, h = frame.height
        var ink = [Bool](repeating: false, count: w * h)
        frame.pixels.withUnsafeBufferPointer { px in
            for i in 0..<(w * h) where abs(Int(px[i]) - background) > options.inkTolerance { ink[i] = true }
        }
        let margin = lineH * options.eraseMargin
        for box in lines {
            let x0 = max(0, Int((box.x * Double(w) - margin).rounded(.down)))
            let y0 = max(0, Int((box.y * Double(h) - margin).rounded(.down)))
            let x1 = min(w, Int((box.maxX * Double(w) + margin).rounded(.up)))
            let y1 = min(h, Int((box.maxY * Double(h) + margin).rounded(.up)))
            guard x1 > x0, y1 > y0 else { continue }
            for y in y0..<y1 { for x in x0..<x1 { ink[y * w + x] = false } }
        }
        return inkComponents(ink: ink, width: w, height: h, lineH: lineH, options: options)
            .filter { !($0.width < options.noiseSize * lineH && $0.height < options.noiseSize * lineH) }
            .map { NormalizedRect(x: $0.x0 / Double(w), y: $0.y0 / Double(h), width: $0.width / Double(w), height: $0.height / Double(h)) }
    }

    /// 픽셀 단위 사각형 (x1·y1은 포함하지 않는 끝).
    struct Box: Equatable {
        var x0: Double, y0: Double, x1: Double, y1: Double
        var width: Double { x1 - x0 }
        var height: Double { y1 - y0 }

        func union(_ o: Box) -> Box { Box(x0: min(x0, o.x0), y0: min(y0, o.y0), x1: max(x1, o.x1), y1: max(y1, o.y1)) }

        /// 넓이가 있는 겹침
        func intersects(_ o: Box) -> Bool { x0 < o.x1 && o.x0 < x1 && y0 < o.y1 && o.y0 < y1 }

        /// 두 사각형 사이 가로·세로 간격 (겹치면 0)
        func separation(from o: Box) -> (dx: Double, dy: Double) {
            (max(0, max(x0 - o.x1, o.x0 - x1)), max(0, max(y0 - o.y1, o.y0 - y1)))
        }
    }

    /// 잉크 픽셀을 칸(줄 높이의 약 1/5) 단위로 줄이고, `connectGap` 안에서 이어진 것끼리 묶어 사각형으로 만든다.
    private static func inkComponents(ink: [Bool], width w: Int, height h: Int, lineH: Double, options: Options) -> [Box] {
        let cell = max(1, Int((lineH * 0.2).rounded()))
        let gw = (w + cell - 1) / cell, gh = (h + cell - 1) / cell
        var cells = [Bool](repeating: false, count: gw * gh)
        for y in 0..<h {
            let row = y * w, cellRow = (y / cell) * gw
            for x in 0..<w where ink[row + x] { cells[cellRow + x / cell] = true }
        }
        // 이웃 칸까지 붙는 정도: 간격이 d칸 이내면 이어진다 (8방향 이웃 + 반지름 d/2 팽창)
        let d = max(1, Int((options.connectGap * lineH / Double(cell)).rounded()))
        let k = d / 2
        let grown = k > 0 ? dilate(cells, width: gw, height: gh, radius: k) : cells

        var label = [Int32](repeating: -1, count: gw * gh)
        var boxes: [Box] = []
        var stack: [Int] = []
        for start in 0..<(gw * gh) where grown[start] && label[start] < 0 {
            let id = Int32(boxes.count)
            var minX = Int.max, minY = Int.max, maxX = -1, maxY = -1
            label[start] = id
            stack.append(start)
            while let cur = stack.popLast() {
                let cx = cur % gw, cy = cur / gw
                if cells[cur] {
                    minX = min(minX, cx); maxX = max(maxX, cx)
                    minY = min(minY, cy); maxY = max(maxY, cy)
                }
                for ny in max(0, cy - 1)...min(gh - 1, cy + 1) {
                    for nx in max(0, cx - 1)...min(gw - 1, cx + 1) {
                        let n = ny * gw + nx
                        if grown[n], label[n] < 0 {
                            label[n] = id
                            stack.append(n)
                        }
                    }
                }
            }
            if maxX >= 0 {
                boxes.append(Box(x0: Double(minX * cell), y0: Double(minY * cell),
                                 x1: Double(min(w, (maxX + 1) * cell)), y1: Double(min(h, (maxY + 1) * cell))))
            } else {
                boxes.append(Box(x0: 0, y0: 0, x1: 0, y1: 0))  // 잉크 칸이 없는 묶음 (나올 수 없지만 번호를 맞춘다)
            }
        }
        return boxes.filter { $0.width > 0 && $0.height > 0 }
    }

    /// 정사각 창(반지름 `radius`)으로 부풀린다 (가로·세로 따로).
    private static func dilate(_ src: [Bool], width w: Int, height h: Int, radius r: Int) -> [Bool] {
        var horizontal = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            let row = y * w
            for x in 0..<w where src[row + x] {
                for nx in max(0, x - r)...min(w - 1, x + r) { horizontal[row + nx] = true }
            }
        }
        var out = [Bool](repeating: false, count: w * h)
        for y in 0..<h {
            for x in 0..<w where horizontal[y * w + x] {
                for ny in max(0, y - r)...min(h - 1, y + r) { out[ny * w + x] = true }
            }
        }
        return out
    }

    /// 가로·세로 간격이 모두 `gap` 이내인 사각형끼리 더 이상 합칠 것이 없을 때까지 합친다.
    private static func mergeNearby(_ input: [Box], gap: Double) -> [Box] {
        var boxes = input
        var changed = true
        while changed {
            changed = false
            var i = 0
            while i < boxes.count {
                var j = i + 1
                while j < boxes.count {
                    let s = boxes[i].separation(from: boxes[j])
                    if s.dx <= gap, s.dy <= gap {
                        boxes[i] = boxes[i].union(boxes[j])
                        boxes.remove(at: j)
                        changed = true
                    } else {
                        j += 1
                    }
                }
                i += 1
            }
        }
        return boxes
    }
}
