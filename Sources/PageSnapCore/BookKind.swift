import Foundation

/// 캡처 전에 사용자가 고르는 책 유형. 완료 화면의 기본 출력 형식을 정한다.
public enum BookKind: String, Codable, CaseIterable, Sendable {
    /// 소설·에세이·인문 등 글 위주 → 텍스트 EPUB
    case text
    /// 실용서·전공서 등 그림·표 위주 → Kindle 최적화 PDF
    case visual

    public var label: String {
        switch self {
        case .text: return "글 위주"
        case .visual: return "그림·표 위주"
        }
    }

    public var defaultFormat: OutputFormat {
        switch self {
        case .text: return .textEPUB
        case .visual: return .kindlePDF
        }
    }
}

/// 완료 화면에서 만들 수 있는 출력 형식.
public enum OutputFormat: String, Codable, CaseIterable, Sendable {
    /// 글자 인식으로 재구성한 EPUB (Send to Kindle용)
    case textEPUB
    /// Kindle 화면에 맞춘 흑백(또는 컬러) 이미지 PDF
    case kindlePDF
    /// 캡처 원본 그대로의 PDF
    case originalPDF

    public var label: String {
        switch self {
        case .textEPUB: return "텍스트 EPUB"
        case .kindlePDF: return "Kindle PDF"
        case .originalPDF: return "원본 PDF"
        }
    }

    public var fileExtension: String {
        self == .textEPUB ? "epub" : "pdf"
    }

    /// 파일 이름 뒤에 붙는 구분자. 같은 책의 원본 PDF와 겹치지 않게 한다.
    public var fileNameSuffix: String {
        self == .kindlePDF ? " (Kindle)" : ""
    }
}

/// Kindle 기기 화면 정보. 이미지를 이 해상도에 맞춘다.
public struct KindleProfile: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let width: Int
    public let height: Int
    public let isColor: Bool

    public init(id: String, name: String, width: Int, height: Int, isColor: Bool) {
        self.id = id
        self.name = name
        self.width = width
        self.height = height
        self.isColor = isColor
    }

    public var summary: String {
        "\(width)×\(height) · \(isColor ? "컬러" : "흑백")"
    }

    public static let paperwhite = KindleProfile(id: "paperwhite", name: "Paperwhite", width: 1236, height: 1648, isColor: false)
    public static let basic = KindleProfile(id: "basic", name: "Kindle 기본형", width: 1072, height: 1448, isColor: false)
    public static let oasis = KindleProfile(id: "oasis", name: "Oasis", width: 1264, height: 1680, isColor: false)
    public static let colorsoft = KindleProfile(id: "colorsoft", name: "Colorsoft", width: 1264, height: 1680, isColor: true)
    public static let scribe = KindleProfile(id: "scribe", name: "Scribe", width: 1860, height: 2480, isColor: false)

    public static let presets: [KindleProfile] = [.paperwhite, .basic, .oasis, .colorsoft, .scribe]
    public static let `default` = KindleProfile.oasis

    public static func profile(id: String) -> KindleProfile {
        presets.first { $0.id == id } ?? .default
    }

    /// 원본 크기의 이미지를 화면에 비율을 유지하며 맞춘 크기.
    public func fittedSize(width w: Int, height h: Int) -> (width: Int, height: Int) {
        guard w > 0, h > 0 else { return (width, height) }
        let k = min(Double(width) / Double(w), Double(height) / Double(h))
        return (max(1, Int((Double(w) * k).rounded())), max(1, Int((Double(h) * k).rounded())))
    }
}
