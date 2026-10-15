import Foundation

/// 비교용으로 축소한 8bit 그레이스케일 프레임.
public struct GrayFrame: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(width > 0 && height > 0, "frame size must be positive")
        precondition(pixels.count == width * height, "pixel count must equal width * height")
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    /// 모든 픽셀이 같은 값인 프레임 (테스트·초기값용).
    public static func filled(width: Int, height: Int, value: UInt8) -> GrayFrame {
        GrayFrame(width: width, height: height, pixels: [UInt8](repeating: value, count: width * height))
    }
}
