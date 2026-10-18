import Foundation

/// 정규화 좌표(0~1) 사각형. 좌상단 원점.
public struct NormalizedRect: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var midY: Double { y + height / 2 }
}

/// 글자 인식으로 얻은 한 줄.
public struct OCRLine: Codable, Hashable, Sendable {
    public var text: String
    public var box: NormalizedRect
    /// 0~1
    public var confidence: Double
    /// 글자색이 뚜렷한 색일 때만 (검정·회색이면 nil)
    public var color: RGBColor?

    public init(text: String, box: NormalizedRect, confidence: Double, color: RGBColor? = nil) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.color = color
    }
}

/// 한 쪽(캡처 한 장)의 인식 결과.
public struct OCRPage: Codable, Hashable, Sendable {
    /// 캡처 번호 (1부터)
    public var index: Int
    public var lines: [OCRLine]
    /// 원본 이미지 크기. 가로·세로 정규화 좌표를 같은 단위로 비교할 때 쓴다.
    public var pixelWidth: Int
    public var pixelHeight: Int

    public init(index: Int, lines: [OCRLine], pixelWidth: Int, pixelHeight: Int) {
        self.index = index
        self.lines = lines
        self.pixelWidth = max(1, pixelWidth)
        self.pixelHeight = max(1, pixelHeight)
    }

    /// 세로 길이 1을 가로 정규화 단위로 바꾸는 비율 (높이 / 너비).
    public var heightToWidth: Double { Double(pixelHeight) / Double(pixelWidth) }
}
