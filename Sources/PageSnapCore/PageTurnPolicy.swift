import Foundation

/// 넘김 후 안정된 화면을 직전 저장 페이지와 비교한 뒤 무엇을 할지 정한다.
public enum PageTurnDecision: Equatable, Sendable {
    /// 새 페이지 → 저장한다.
    case save
    /// 화면이 그대로 → 키를 다시 보낸다 (n번째 재시도).
    case retry(attempt: Int)
    /// 재시도 후에도 그대로 → 마지막 페이지로 판단하고 종료한다.
    case finish
}

public struct PageTurnPolicy: Sendable, Equatable {
    public var maxRetries: Int

    public init(maxRetries: Int = 2) {
        self.maxRetries = max(0, maxRetries)
    }

    /// - Parameters:
    ///   - sameAsLastSaved: 직전 저장 페이지와 같은 화면인지. 저장된 페이지가 없으면 `false`.
    ///   - retriesSoFar: 현재 페이지에서 이미 수행한 재시도 횟수.
    public func decide(sameAsLastSaved: Bool, retriesSoFar: Int) -> PageTurnDecision {
        guard sameAsLastSaved else { return .save }
        if retriesSoFar < maxRetries { return .retry(attempt: retriesSoFar + 1) }
        return .finish
    }
}
