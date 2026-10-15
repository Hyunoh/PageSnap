import CoreGraphics
import Foundation

/// 대상 앱의 맨 앞 창 제목을 읽는다 (PDF 기본 파일 이름 제안용).
/// 다른 앱의 창 제목은 화면 기록 권한이 있어야 읽을 수 있다.
enum WindowTitleReader {
    static func frontWindowTitle(pid: pid_t) -> String? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        // 목록은 앞쪽 창부터 정렬되어 있다.
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  (info[kCGWindowLayer as String] as? Int) == 0,
                  let name = info[kCGWindowName as String] as? String,
                  !name.isEmpty else { continue }
            return name
        }
        return nil
    }
}
