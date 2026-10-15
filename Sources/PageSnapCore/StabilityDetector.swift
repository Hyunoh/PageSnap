import Foundation

/// 연속으로 들어오는 샘플 프레임을 보고 화면이 멈췄는지 판정한다.
///
/// 직전 샘플과 "같은 화면"인 경우가 `requiredStableSamples`회 연속되면 안정으로 본다.
public struct StabilityDetector: Sendable {
    public let requiredStableSamples: Int
    public let comparator: FrameComparator
    public private(set) var stableCount = 0
    public private(set) var lastDiff: FrameDiffResult?
    private var previous: GrayFrame?

    public init(requiredStableSamples: Int = 2, comparator: FrameComparator = FrameComparator()) {
        self.requiredStableSamples = max(1, requiredStableSamples)
        self.comparator = comparator
    }

    /// 새 샘플을 넣고, 안정 상태에 도달했으면 `true`를 돌려준다.
    @discardableResult
    public mutating func feed(_ frame: GrayFrame) -> Bool {
        defer { previous = frame }
        guard let previous else {
            lastDiff = nil
            stableCount = 0
            return false
        }
        let diff = comparator.compare(previous, frame)
        lastDiff = diff
        stableCount = comparator.isSame(diff) ? stableCount + 1 : 0
        return stableCount >= requiredStableSamples
    }

    public var isStable: Bool { stableCount >= requiredStableSamples }

    public mutating func reset() {
        previous = nil
        lastDiff = nil
        stableCount = 0
    }
}
