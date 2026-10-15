import Foundation

/// 두 프레임의 차이 측정 결과.
public struct FrameDiffResult: Sendable, Equatable {
    /// 픽셀 절대 차이의 평균을 255로 나눈 값 (0.0 ~ 1.0).
    public let meanDifference: Double
    /// 차이가 `pixelDelta` 이상인 픽셀의 비율 (0.0 ~ 1.0).
    public let changedRatio: Double

    public init(meanDifference: Double, changedRatio: Double) {
        self.meanDifference = meanDifference
        self.changedRatio = changedRatio
    }

    /// 크기가 달라 비교할 수 없는 경우.
    public static let incomparable = FrameDiffResult(meanDifference: 1, changedRatio: 1)
}

/// 프레임이 "같은 화면"인지 판정한다.
///
/// 평균 차이만 보면 커서 깜빡임이나 작은 애니메이션 같은 국소 변화에도 민감해지므로,
/// 크게 바뀐 픽셀의 비율(`changedRatio`)을 함께 본다.
public struct FrameComparator: Sendable, Equatable, Codable {
    public var meanThreshold: Double
    public var changedRatioThreshold: Double
    public var pixelDelta: UInt8

    public init(meanThreshold: Double = 0.005, changedRatioThreshold: Double = 0.002, pixelDelta: UInt8 = 16) {
        self.meanThreshold = meanThreshold
        self.changedRatioThreshold = changedRatioThreshold
        self.pixelDelta = pixelDelta
    }

    public func compare(_ a: GrayFrame, _ b: GrayFrame) -> FrameDiffResult {
        guard a.width == b.width, a.height == b.height else { return .incomparable }
        let count = a.pixels.count
        var total = 0
        var changed = 0
        let delta = Int(pixelDelta)
        a.pixels.withUnsafeBufferPointer { pa in
            b.pixels.withUnsafeBufferPointer { pb in
                for i in 0..<count {
                    let d = abs(Int(pa[i]) - Int(pb[i]))
                    total += d
                    if d >= delta { changed += 1 }
                }
            }
        }
        return FrameDiffResult(
            meanDifference: Double(total) / Double(count) / 255.0,
            changedRatio: Double(changed) / Double(count)
        )
    }

    public func isSame(_ result: FrameDiffResult) -> Bool {
        result.meanDifference < meanThreshold && result.changedRatio < changedRatioThreshold
    }

    public func isSame(_ a: GrayFrame, _ b: GrayFrame) -> Bool {
        isSame(compare(a, b))
    }
}
