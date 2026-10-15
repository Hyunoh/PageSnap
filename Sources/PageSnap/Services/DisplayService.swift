import AppKit
import CoreGraphics

/// 연결된 디스플레이 정보.
struct DisplayInfo: Identifiable, Hashable {
    let displayID: CGDirectDisplayID
    /// 재부팅 후에도 유지되는 식별자. 캡처 영역 저장 키로 쓴다.
    let uuid: String
    let name: String
    /// 포인트 단위 크기
    let size: CGSize
    let scale: CGFloat
    let isMain: Bool

    var id: String { uuid }

    var pixelSize: CGSize { CGSize(width: size.width * scale, height: size.height * scale) }

    var menuTitle: String {
        "\(name) · \(Int(size.width))×\(Int(size.height))"
    }
}

enum DisplayService {
    static func displays() -> [DisplayInfo] {
        NSScreen.screens.compactMap { screen in
            guard let id = displayID(of: screen) else { return nil }
            return DisplayInfo(
                displayID: id,
                uuid: uuid(of: id),
                name: screen.localizedName,
                size: screen.frame.size,
                scale: screen.backingScaleFactor,
                isMain: CGDisplayIsMain(id) != 0
            )
        }
    }

    static func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return (screen.deviceDescription[key] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }

    static func screen(for displayID: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { Self.displayID(of: $0) == displayID }
    }

    static func uuid(of displayID: CGDirectDisplayID) -> String {
        if let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() {
            return CFUUIDCreateString(nil, cfUUID) as String
        }
        return "display-\(displayID)"
    }
}
