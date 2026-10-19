import Foundation

/// 수식키 조합.
public struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let control = KeyModifiers(rawValue: 1 << 0)
    public static let option = KeyModifiers(rawValue: 1 << 1)
    public static let shift = KeyModifiers(rawValue: 1 << 2)
    public static let command = KeyModifiers(rawValue: 1 << 3)

    /// macOS 메뉴 표기 순서(⌃⌥⇧⌘)의 기호 문자열.
    public var symbols: String {
        var s = ""
        if contains(.control) { s += "⌃" }
        if contains(.option) { s += "⌥" }
        if contains(.shift) { s += "⇧" }
        if contains(.command) { s += "⌘" }
        return s
    }
}

/// 가상 키 코드 + 수식키 + 표시 이름.
public struct KeyCombo: Codable, Hashable, Sendable {
    public var keyCode: UInt16
    public var modifiers: KeyModifiers
    public var label: String

    public init(keyCode: UInt16, modifiers: KeyModifiers = [], label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    public var displayString: String { modifiers.symbols + label }

    // macOS 가상 키 코드 (Carbon kVK_*)
    public static let rightArrow = KeyCombo(keyCode: 124, label: "→")
    public static let downArrow = KeyCombo(keyCode: 125, label: "↓")
    public static let space = KeyCombo(keyCode: 49, label: "Space")
    public static let pageDown = KeyCombo(keyCode: 121, label: "Page Down")

    public static let nextPagePresets: [KeyCombo] = [.rightArrow, .downArrow, .space, .pageDown]

    /// 기본 중지 단축키 ⌃⌥⌘S (S = kVK_ANSI_S = 1)
    public static let defaultStopHotKey = KeyCombo(keyCode: 1, modifiers: [.control, .option, .command], label: "S")

    /// 특수 키의 표시 이름. 일반 문자 키는 nil.
    public static func specialKeyLabel(for keyCode: UInt16) -> String? {
        switch keyCode {
        case 123: return "←"
        case 124: return "→"
        case 125: return "↓"
        case 126: return "↑"
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 53: return "Esc"
        case 116: return "Page Up"
        case 121: return "Page Down"
        case 115: return "Home"
        case 119: return "End"
        case 51: return "Delete"
        default: return nil
        }
    }
}

/// 캡처 영역 (디스플레이 기준 포인트 좌표, 좌상단 원점).
public struct CaptureRegion: Codable, Hashable, Sendable {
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

    public var isValid: Bool { width >= 20 && height >= 20 }

    /// 영역 지정을 다시 열 때 띄울 영역: 현재 영역 → 이 디스플레이의 마지막 영역 → 다른 디스플레이의 마지막 영역.
    /// 디스플레이 크기를 벗어나면 안쪽으로 옮기거나 줄인다.
    public static func initialSelection(current: CaptureRegion?, last: [String: CaptureRegion], displayUUID: String,
                                        displaySize: CGSize) -> CaptureRegion? {
        let candidate = [current, last[displayUUID]].compactMap { $0 }.first { $0.isValid }
            ?? last.sorted { $0.key < $1.key }.map(\.value).first { $0.isValid }
        guard var r = candidate, displaySize.width >= 20, displaySize.height >= 20 else { return nil }
        r.width = min(r.width, Double(displaySize.width))
        r.height = min(r.height, Double(displaySize.height))
        r.x = min(max(r.x, 0), Double(displaySize.width) - r.width)
        r.y = min(max(r.y, 0), Double(displaySize.height) - r.height)
        return r
    }
}

public enum PDFQuality: String, Codable, CaseIterable, Sendable {
    case high
    case medium
    case lossless

    /// JPEG 압축 품질. 무손실은 nil.
    public var jpegQuality: Double? {
        switch self {
        case .high: return 0.9
        case .medium: return 0.75
        case .lossless: return nil
        }
    }

    public var label: String {
        switch self {
        case .high: return "높음"
        case .medium: return "보통"
        case .lossless: return "무손실"
        }
    }
}

/// 앱 설정. 앱 재시작 후에도 유지된다.
public struct CaptureSettings: Codable, Equatable, Sendable {
    public var displayUUID: String?
    /// 디스플레이 UUID → 캡처 영역. 없으면 전체화면.
    public var regions: [String: CaptureRegion] = [:]
    /// 디스플레이 UUID → 마지막으로 지정한 영역. [전체화면]으로 되돌려도 남아서 다음 영역 지정 때 다시 띄운다.
    public var lastRegions: [String: CaptureRegion] = [:]
    public var nextKey: KeyCombo = .rightArrow
    public var stopHotKey: KeyCombo = .defaultStopHotKey
    public var countdownSeconds: Int = 5
    public var resumeCountdownSeconds: Int = 3
    public var minWait: Double = 0.3
    public var maxWait: Double = 5.0
    /// 넘긴 뒤 빈 화면(로딩 화면)이면 내용이 나타날 때까지 기다리는 최대 시간. 넘기면 빈 쪽으로 보고 저장한다.
    public var loadingMaxWait: Double = 20
    public var sampleInterval: Double = 0.15
    public var requiredStableSamples: Int = 2
    public var endRetryCount: Int = 2
    public var retryDelay: Double = 1.0
    public var maxPages: Int = 2000
    public var quality: PDFQuality = .high
    /// nil이면 ~/Documents/PageSnap
    public var outputFolderPath: String?
    public var comparator: FrameComparator = FrameComparator()
    /// 책 유형 (완료 화면 기본 출력 형식을 정함)
    public var bookKind: BookKind = .text
    /// Kindle 모델 (`KindleProfile.presets`의 id)
    public var kindleProfileID: String = KindleProfile.default.id

    public var kindleProfile: KindleProfile { KindleProfile.profile(id: kindleProfileID) }

    public init() {}

    public static let `default` = CaptureSettings()

    /// 고급 설정 값만 기본값으로 되돌린다.
    public mutating func resetAdvanced() {
        let d = CaptureSettings.default
        countdownSeconds = d.countdownSeconds
        minWait = d.minWait
        maxWait = d.maxWait
        loadingMaxWait = d.loadingMaxWait
        endRetryCount = d.endRetryCount
        maxPages = d.maxPages
    }

    /// 입력값을 허용 범위로 보정한다.
    public mutating func clamp() {
        countdownSeconds = min(max(countdownSeconds, 3), 15)
        resumeCountdownSeconds = min(max(resumeCountdownSeconds, 1), 10)
        minWait = min(max(minWait, 0.05), 10)
        maxWait = min(max(maxWait, minWait + 0.2), 60)
        loadingMaxWait = min(max(loadingMaxWait, 0), 120)
        sampleInterval = min(max(sampleInterval, 0.05), 2)
        requiredStableSamples = min(max(requiredStableSamples, 1), 10)
        endRetryCount = min(max(endRetryCount, 0), 10)
        maxPages = min(max(maxPages, 1), 99_999)
    }

    // 이후 버전에서 필드가 추가되어도 기존 저장값을 읽을 수 있도록 누락된 키는 기본값을 쓴다.
    private enum CodingKeys: String, CodingKey {
        case displayUUID, regions, lastRegions, nextKey, stopHotKey, countdownSeconds, resumeCountdownSeconds
        case minWait, maxWait, loadingMaxWait, sampleInterval, requiredStableSamples, endRetryCount, retryDelay
        case maxPages, quality, outputFolderPath, comparator, bookKind, kindleProfileID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = CaptureSettings()
        displayUUID = try c.decodeIfPresent(String.self, forKey: .displayUUID)
        regions = try c.decodeIfPresent([String: CaptureRegion].self, forKey: .regions) ?? d.regions
        lastRegions = try c.decodeIfPresent([String: CaptureRegion].self, forKey: .lastRegions) ?? regions
        nextKey = try c.decodeIfPresent(KeyCombo.self, forKey: .nextKey) ?? d.nextKey
        stopHotKey = try c.decodeIfPresent(KeyCombo.self, forKey: .stopHotKey) ?? d.stopHotKey
        countdownSeconds = try c.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? d.countdownSeconds
        resumeCountdownSeconds = try c.decodeIfPresent(Int.self, forKey: .resumeCountdownSeconds) ?? d.resumeCountdownSeconds
        minWait = try c.decodeIfPresent(Double.self, forKey: .minWait) ?? d.minWait
        maxWait = try c.decodeIfPresent(Double.self, forKey: .maxWait) ?? d.maxWait
        loadingMaxWait = try c.decodeIfPresent(Double.self, forKey: .loadingMaxWait) ?? d.loadingMaxWait
        sampleInterval = try c.decodeIfPresent(Double.self, forKey: .sampleInterval) ?? d.sampleInterval
        requiredStableSamples = try c.decodeIfPresent(Int.self, forKey: .requiredStableSamples) ?? d.requiredStableSamples
        endRetryCount = try c.decodeIfPresent(Int.self, forKey: .endRetryCount) ?? d.endRetryCount
        retryDelay = try c.decodeIfPresent(Double.self, forKey: .retryDelay) ?? d.retryDelay
        maxPages = try c.decodeIfPresent(Int.self, forKey: .maxPages) ?? d.maxPages
        quality = try c.decodeIfPresent(PDFQuality.self, forKey: .quality) ?? d.quality
        outputFolderPath = try c.decodeIfPresent(String.self, forKey: .outputFolderPath)
        comparator = try c.decodeIfPresent(FrameComparator.self, forKey: .comparator) ?? d.comparator
        bookKind = (try? c.decodeIfPresent(BookKind.self, forKey: .bookKind)) ?? d.bookKind
        kindleProfileID = try c.decodeIfPresent(String.self, forKey: .kindleProfileID) ?? d.kindleProfileID
    }
}
