import Foundation

/// 8bit RGB 색.
public struct ColorRGB: Codable, Hashable, Sendable {
    public var r: UInt8
    public var g: UInt8
    public var b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public var hex: String { String(format: "#%02x%02x%02x", r, g, b) }

    /// 회색 계열이 아닌 뚜렷한 색인지 (강조색 판별)
    public var isChromatic: Bool {
        let values = [Int(r), Int(g), Int(b)]
        return values.max()! - values.min()! >= 45
    }

    public func distance(to other: ColorRGB) -> Double {
        let dr = Double(r) - Double(other.r), dg = Double(g) - Double(other.g), db = Double(b) - Double(other.b)
        return (dr * dr + dg * dg + db * db).squareRoot()
    }
}

/// 글자 영역의 픽셀에서 글자(잉크) 색을 추정한다.
public enum InkColor {
    /// - Parameter rgba: RGBA 8bit 픽셀 (width × height × 4)
    /// - Returns: 뚜렷한 색이면 그 색, 검정·회색 글자면 nil
    public static func estimate(rgba: [UInt8], width: Int, height: Int) -> ColorRGB? {
        let count = width * height
        guard count > 0, rgba.count >= count * 4 else { return nil }
        var luma = [Int](repeating: 0, count: count)
        for i in 0..<count {
            luma[i] = (Int(rgba[i * 4]) * 299 + Int(rgba[i * 4 + 1]) * 587 + Int(rgba[i * 4 + 2]) * 114) / 1000
        }
        // 배경 밝기 = 밝은 쪽 90번째 백분위
        let background = luma.sorted()[min(count - 1, count * 9 / 10)]
        var sum = (r: 0, g: 0, b: 0), n = 0
        for i in 0..<count where luma[i] < background - 60 {
            sum.r += Int(rgba[i * 4])
            sum.g += Int(rgba[i * 4 + 1])
            sum.b += Int(rgba[i * 4 + 2])
            n += 1
        }
        // 글자 픽셀이 너무 적으면 판단하지 않는다
        guard n >= max(8, count / 200) else { return nil }
        let color = ColorRGB(r: UInt8(sum.r / n), g: UInt8(sum.g / n), b: UInt8(sum.b / n))
        return color.isChromatic ? color : nil
    }
}

public enum BlockAlignment: String, Sendable, Equatable {
    case start
    case center
    case end
}

public enum SizeClass: String, Sendable, Equatable {
    case normal
    case small
    case smaller
}

/// 원문 조판에서 감지한 편집 효과. EPUB에서 같은 효과의 CSS로 재현한다.
public struct BlockStyle: Sendable, Equatable {
    /// 첫 줄 들여쓰기
    public var indented: Bool
    /// 앞에 빈 줄 수준의 넓은 간격
    public var spaceBefore: Bool
    public var alignment: BlockAlignment
    public var size: SizeClass
    /// 강조색 (검정·회색이면 nil)
    public var color: ColorRGB?
    /// 블록 전체를 오른쪽으로 들여 쓴 정도 (본문 너비 비율, 0~0.3). 출처·인용 줄처럼 왼쪽이 통째로 빈 블록.
    public var inset: Double
    /// 내어쓰기 폭 (em, 나머지 줄 들여쓰기 − 첫 줄 들여쓰기). 대화문처럼 첫 줄이 나머지 줄보다 덜 들여 쓰인 문단. 0이면 없음.
    public var hangingIndent: Double
    /// 굵은 글씨 문단 (획 굵기로 알아본다)
    public var bold: Bool

    public init(indented: Bool = true, spaceBefore: Bool = false, alignment: BlockAlignment = .start,
                size: SizeClass = .normal, color: ColorRGB? = nil, inset: Double = 0,
                hangingIndent: Double = 0, bold: Bool = false) {
        self.indented = indented
        self.spaceBefore = spaceBefore
        self.alignment = alignment
        self.size = size
        self.color = color
        self.inset = inset
        self.hangingIndent = hangingIndent
        self.bold = bold
    }

    public static let plain = BlockStyle()
}
