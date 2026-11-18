import Foundation

/// 그림·표 영역에 딸린 작은 글씨(출처 줄, 그래프 축 아래 단계 이름, 회전된 표 출처)를 영역에 흡수한다.
///
/// 그림 감지는 글자 줄 상자의 "중심"이 영역 안인 줄만 흡수하므로, 영역 가장자리 밖에 붙은 캡션은 본문으로 남아
/// 엉킨 문단이 된다. 캡션은 본문보다 확연히 작은 글씨이고 영역에 바짝 붙어 있다는 두 단서로 가려낸다.
/// 순수 함수라 감지(픽셀)와 따로 시험한다. 영역은 캡션을 품을 만큼만 넓어지고(흡수한 줄 상자와의 합집합),
/// 넓어진 영역에 다시 붙은 줄도 이어서 흡수한다 (그래프 아래 단계 이름 → 그 아래 출처 줄).
public enum FigureCaptions {
    /// 책 전체 글자 줄 상자 높이의 중앙값 (쪽 높이 대비 비율). 줄이 하나도 없으면 nil.
    /// 그림 감지(`TextRecognizer.detectFigures`)가 쓰는 "줄 높이"와 같은 값이다.
    public static func bookLineHeight(_ pages: [OCRPage]) -> Double? {
        let heights = pages.flatMap { $0.lines.map(\.box.height) }.filter { $0 > 0 }.sorted()
        return heights.isEmpty ? nil : heights[heights.count / 2]
    }

    /// 줄의 글자 크기 = 상자 높이와 (쪽 높이 단위로 바꾼) 상자 너비 중 작은 쪽. 회전한 글자는 너비가 글자 높이가 된다.
    /// 책 줄 높이의 배수.
    static func glyphSize(of box: NormalizedRect, page: OCRPage, lineHeight: Double) -> Double {
        let widthInPageHeight = box.width * Double(page.pixelWidth) / Double(page.pixelHeight)
        return min(box.height, widthInPageHeight) / lineHeight
    }

    /// 줄과 영역 사이 간격 (책 줄 높이의 배수). 붙어 있지 않으면 nil.
    /// 가로로 겹치면 세로 간격, 아니면서 세로로 겹치면 가로 간격(쪽 높이 단위로 환산). 맞닿거나 겹치면 0.
    static func gap(from box: NormalizedRect, to region: NormalizedRect, page: OCRPage, lineHeight: Double) -> Double? {
        let overlapsX = box.x < region.maxX && region.x < box.maxX
        let overlapsY = box.y < region.maxY && region.y < box.maxY
        if overlapsX {
            return max(0, max(box.y - region.maxY, region.y - box.maxY)) / lineHeight
        }
        if overlapsY {
            let dx = max(0, max(box.x - region.maxX, region.x - box.maxX))
            return dx * Double(page.pixelWidth) / Double(page.pixelHeight) / lineHeight
        }
        return nil
    }

    /// 쪽의 그림 영역을 캡션까지 넓힌다.
    /// - Parameters:
    ///   - page: 원래 그림 영역과 모든 글자 줄을 가진 쪽
    ///   - lineHeight: 책 전체 줄 높이 (쪽 높이 대비)
    ///   - protected: 흡수하면 안 되는 줄 번호 (`page.lines` 기준): 머리글·꼬리글·쪽 번호
    ///   - maxSize: 이 크기(줄 높이 배수) 이하의 글씨만 캡션
    ///   - maxGap: 이 간격(줄 높이 배수) 이내로 붙은 것만 캡션
    /// - Returns: 넓어진 영역(입력과 같은 순서)과 새로 흡수한 줄 번호
    static func extend(page: OCRPage, lineHeight: Double, protected: Set<Int>, maxSize: Double,
                       maxGap: Double) -> (figures: [NormalizedRect], absorbed: Set<Int>) {
        guard !page.figures.isEmpty, lineHeight > 0 else { return (page.figures, []) }
        var regions = page.figures
        var absorbed = Set<Int>()
        // 캡션이 될 수 있는 줄 (보호 줄·큰 글씨·빈 줄은 아니다). 흡수로 넓어진 영역이 캡션이 될 수 없는 줄의 중심을 덮으면
        // 그 줄(본문)이 그림 글자로 바뀌어 본문에서 사라지므로, 그런 흡수는 거절한다.
        let eligible = page.lines.indices.map { i -> Bool in
            let box = page.lines[i].box
            return !protected.contains(i) && box.width > 0 && box.height > 0
                && !page.lines[i].text.trimmingCharacters(in: .whitespaces).isEmpty
                && glyphSize(of: box, page: page, lineHeight: lineHeight) <= maxSize
        }
        // 거절한 (줄, 영역) 쌍. 영역은 커지기만 하므로 한 번 덮은 본문은 계속 덮는다 → 다시 보지 않아도 되고 반복이 끝난다.
        var rejected = Set<[Int]>()
        func grown(_ r: NormalizedRect, with box: NormalizedRect) -> NormalizedRect {
            let x0 = min(r.x, box.x), y0 = min(r.y, box.y)
            return NormalizedRect(x: x0, y: y0, width: max(r.maxX, box.maxX) - x0, height: max(r.maxY, box.maxY) - y0)
        }
        func swallowsBody(line: Int, region r: Int) -> Bool {
            let old = regions[r], new = grown(old, with: page.lines[line].box)
            return page.lines.indices.contains { o in
                o != line && !eligible[o] && !absorbed.contains(o)
                    && new.containsCenter(of: page.lines[o].box) && !old.containsCenter(of: page.lines[o].box)
            }
        }
        while true {
            // 가장 가까운 후보부터 하나씩 흡수하고 다시 본다 (넓어진 영역에 새로 붙는 줄이 생길 수 있다)
            var best: (line: Int, region: Int, gap: Double)?
            for (i, line) in page.lines.enumerated() where !absorbed.contains(i) && !protected.contains(i) {
                let box = line.box
                guard box.width > 0, box.height > 0, !line.text.trimmingCharacters(in: .whitespaces).isEmpty,
                      glyphSize(of: box, page: page, lineHeight: lineHeight) <= maxSize else { continue }
                // 이미 어떤 그림 안에 든 줄은 그림 감지가 흡수했다. 한 그림에 붙이려는 줄이 다른 그림 안에 있으면 건드리지 않는다.
                if regions.contains(where: { $0.containsCenter(of: box) }) { continue }
                for (r, region) in regions.enumerated() {
                    guard let g = gap(from: box, to: region, page: page, lineHeight: lineHeight), g <= maxGap,
                          !rejected.contains([i, r]) else { continue }
                    if swallowsBody(line: i, region: r) { rejected.insert([i, r]); continue }
                    if best == nil || g < best!.gap { best = (i, r, g) }
                }
            }
            guard let pick = best else { break }
            regions[pick.region] = grown(regions[pick.region], with: page.lines[pick.line].box)
            absorbed.insert(pick.line)
        }
        return (regions, absorbed)
    }
}
