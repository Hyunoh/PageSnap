import Foundation

/// 픽셀 단위 사각형 (좌상단 원점).
public struct PixelRect: Sendable, Equatable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// 다른 해상도로 비례 변환한다.
    public func scaled(by k: Double) -> PixelRect {
        PixelRect(
            x: Int((Double(x) * k).rounded(.down)),
            y: Int((Double(y) * k).rounded(.down)),
            width: Int((Double(width) * k).rounded(.up)),
            height: Int((Double(height) * k).rounded(.up))
        )
    }
}

/// 쪽 이미지에서 여백을 뺀 내용 영역을 찾는다 (Kindle 화면을 글자로 채우기 위해).
public enum ContentBounds {
    /// - Parameters:
    ///   - frame: 축소한 그레이스케일 프레임
    ///   - tolerance: 배경 밝기와 이만큼 다르면 내용으로 본다
    ///   - padding: 찾은 영역 둘레에 남길 여백 (긴 변 대비 비율)
    /// - Returns: 내용 영역. 내용이 없거나 거의 전체가 내용이면 nil (자르지 않음)
    public static func detect(in frame: GrayFrame, tolerance: Int = 40, padding: Double = 0.02) -> PixelRect? {
        let w = frame.width, h = frame.height
        guard w >= 8, h >= 8 else { return nil }
        let px = frame.pixels
        let background = Int(borderMedian(frame))

        // 행·열마다 내용 픽셀 수
        var rowCounts = [Int](repeating: 0, count: h)
        var colCounts = [Int](repeating: 0, count: w)
        for y in 0..<h {
            let row = y * w
            for x in 0..<w where abs(Int(px[row + x]) - background) > tolerance {
                rowCounts[y] += 1
                colCounts[x] += 1
            }
        }
        // 잡티(한두 점)는 무시
        let minRow = max(1, w / 400)
        let minCol = max(1, h / 400)
        guard let top = rowCounts.firstIndex(where: { $0 >= minRow }),
              let bottom = rowCounts.lastIndex(where: { $0 >= minRow }),
              let left = colCounts.firstIndex(where: { $0 >= minCol }),
              let right = colCounts.lastIndex(where: { $0 >= minCol }) else { return nil }

        let pad = Int((Double(max(w, h)) * padding).rounded())
        let x0 = max(0, left - pad), y0 = max(0, top - pad)
        let x1 = min(w, right + 1 + pad), y1 = min(h, bottom + 1 + pad)
        let rect = PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        // 거의 자를 것이 없으면 원본 그대로
        if rect.width * rect.height >= w * h * 97 / 100 { return nil }
        return rect
    }

    /// 테두리 픽셀 밝기의 중앙값 = 배경색.
    static func borderMedian(_ frame: GrayFrame) -> UInt8 {
        let w = frame.width, h = frame.height
        var values: [UInt8] = []
        values.reserveCapacity(2 * (w + h))
        for x in 0..<w {
            values.append(frame.pixels[x])
            values.append(frame.pixels[(h - 1) * w + x])
        }
        for y in 0..<h {
            values.append(frame.pixels[y * w])
            values.append(frame.pixels[y * w + w - 1])
        }
        values.sort()
        return values[values.count / 2]
    }
}
