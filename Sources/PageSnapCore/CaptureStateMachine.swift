import Foundation

public enum PauseReason: String, Codable, Sendable {
    case focusLost
    case user
}

public enum FinishReason: String, Codable, Sendable {
    case lastPageDetected
    case userStopped
    case limitReached
    case error
    /// 이전 실행에서 남은 캡처를 복구한 경우.
    case recovered
    /// 기존 PDF에서 쪽 이미지를 가져온 경우.
    case imported
}

public enum CaptureState: Equatable, Sendable {
    case idle
    case countdown(resuming: Bool)
    case capturing
    case paused(PauseReason)
    case finished(FinishReason)
    /// 내보내기(PDF·글자 인식·EPUB) 진행 중. 끝나면 같은 완료 사유로 돌아간다.
    case exporting(FinishReason)
}

public enum CaptureEvent: Equatable, Sendable {
    case start
    case countdownDone
    case countdownCancelled
    case focusLost
    case userPause
    case resume
    case lastPageDetected
    case limitReached
    case userStop
    case failure
    case recover
    case importPDF
    case beginExport
    case discard
    /// 내보내기를 마치고 임시 캡처를 정리한다.
    case close
    case exportSucceeded
    case exportFailed
}

/// 캡처 세션의 상태 전이. 허용되지 않는 이벤트는 무시하고 `false`를 돌려준다.
public struct CaptureStateMachine: Sendable, Equatable {
    public private(set) var state: CaptureState

    public init(state: CaptureState = .idle) {
        self.state = state
    }

    @discardableResult
    public mutating func handle(_ event: CaptureEvent) -> Bool {
        guard let next = Self.transition(from: state, on: event) else { return false }
        state = next
        return true
    }

    public static func transition(from state: CaptureState, on event: CaptureEvent) -> CaptureState? {
        switch (state, event) {
        case (.idle, .start):
            return .countdown(resuming: false)
        case (.idle, .recover):
            return .finished(.recovered)
        case (.idle, .importPDF):
            return .finished(.imported)

        case (.countdown, .countdownDone):
            return .capturing
        case (.countdown(resuming: false), .countdownCancelled):
            return .idle
        case (.countdown(resuming: true), .countdownCancelled):
            return .paused(.user)
        case (.countdown(resuming: true), .userStop):
            return .finished(.userStopped)
        case (.countdown(resuming: false), .userStop):
            return .idle

        case (.capturing, .focusLost):
            return .paused(.focusLost)
        case (.capturing, .userPause):
            return .paused(.user)
        case (.capturing, .lastPageDetected):
            return .finished(.lastPageDetected)
        case (.capturing, .limitReached):
            return .finished(.limitReached)
        case (.capturing, .userStop):
            return .finished(.userStopped)
        case (.capturing, .failure):
            return .finished(.error)

        case (.paused, .resume):
            return .countdown(resuming: true)
        case (.paused, .userStop):
            return .finished(.userStopped)

        case (.finished(let reason), .beginExport):
            return .exporting(reason)
        case (.finished, .discard), (.finished, .close):
            return .idle

        case (.exporting(let reason), .exportSucceeded), (.exporting(let reason), .exportFailed):
            return .finished(reason)

        default:
            return nil
        }
    }

    public var isRunning: Bool {
        switch state {
        case .countdown, .capturing, .paused: return true
        default: return false
        }
    }
}
