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
    public var color: ColorRGB?
    /// 획 굵기 (px, `StrokeMeter`). 굵은 소제목을 알아보는 데 쓴다. 예전 인식 결과에는 없다(nil이면 판정 안 함).
    public var stroke: Double?
    /// 영문 글자를 뺀 가장 긴 한글 구간으로 잰 글자 크기 (쪽 높이 비율). 영문이 섞인 줄에서만 있고, 없으면 줄 전체로 잰다.
    public var runEm: Double?

    public init(text: String, box: NormalizedRect, confidence: Double, color: ColorRGB? = nil,
                stroke: Double? = nil, runEm: Double? = nil) {
        self.text = text
        self.box = box
        self.confidence = confidence
        self.color = color
        self.stroke = stroke
        self.runEm = runEm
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
    /// 그림·도식·표·그래프 영역 (위→아래). 예전에 저장한 인식 결과에는 없다.
    public var figures: [NormalizedRect]
    /// 그림 영역 감지가 돌았을 때만: 글자 상자를 지운 뒤 낮은 기준으로 본 잉크 덩어리 (그림 영역 안 것 포함).
    /// 감지를 안 돌렸으면 nil. 큰 빈 공간에 잉크가 전혀 없는지(정말 빈 여백인지) 판정하는 데 쓴다.
    public var inkRegions: [NormalizedRect]?

    public init(index: Int, lines: [OCRLine], pixelWidth: Int, pixelHeight: Int, figures: [NormalizedRect] = [],
                inkRegions: [NormalizedRect]? = nil) {
        self.index = index
        self.lines = lines
        self.pixelWidth = max(1, pixelWidth)
        self.pixelHeight = max(1, pixelHeight)
        self.figures = figures
        self.inkRegions = inkRegions
    }

    private enum CodingKeys: String, CodingKey {
        case index, lines, pixelWidth, pixelHeight, figures, inkRegions
    }

    /// `figures` 키가 없는 예전 `--cache` JSON도 읽는다.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        lines = try c.decode([OCRLine].self, forKey: .lines)
        pixelWidth = try c.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try c.decode(Int.self, forKey: .pixelHeight)
        figures = try c.decodeIfPresent([NormalizedRect].self, forKey: .figures) ?? []
        inkRegions = try c.decodeIfPresent([NormalizedRect].self, forKey: .inkRegions)
    }

    /// 세로 길이 1을 가로 정규화 단위로 바꾸는 비율 (높이 / 너비).
    public var heightToWidth: Double { Double(pixelHeight) / Double(pixelWidth) }
}
