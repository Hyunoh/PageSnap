import Foundation

/// 넘긴 뒤 뷰어가 다음 쪽을 불러오는 동안 보여 주는 빈 화면(옅은 아이콘만 있는 로딩 화면) 판정.
///
/// 로딩 화면도 잠시 멈춰 있으므로 화면 안정화만으로는 걸러지지 않는다. 실제 캡처 210장을 비교 해상도(폭 256px)로
/// 재 보니 로딩 화면 38장은 배경과 뚜렷이 다른 픽셀이 정확히 0%였고, 한 줄만 있는 쪽도 0.08% 이상, 본문 쪽 중앙값은
/// 7.6%였다. 빈 화면이면 내용이 나타날 때까지 기다리고, 정말 빈 쪽이면 제한 시간이 지난 뒤 저장한다.
public enum LoadingScreen {
    /// 배경과 이만큼 이상 밝기가 다르면 글자·그림 픽셀로 본다 (로딩 아이콘의 옅은 회색은 넘지 않는다)
    public static let inkDelta = 32
    /// 글자·그림 픽셀이 이 비율 미만이면 빈 화면
    public static let blankInkRatio = 0.0005

    /// 배경(가장 흔한 밝기)과 `inkDelta` 이상 다른 픽셀 비율 (0~1).
    public static func inkRatio(_ frame: GrayFrame) -> Double {
        var histogram = [Int](repeating: 0, count: 256)
        for p in frame.pixels { histogram[Int(p)] += 1 }
        let background = histogram.indices.max { histogram[$0] < histogram[$1] } ?? 255
        var ink = 0
        for p in frame.pixels where abs(Int(p) - background) >= inkDelta { ink += 1 }
        return Double(ink) / Double(frame.pixels.count)
    }

    /// 글자·그림이 없는 빈 화면인지 (로딩 화면 또는 정말 빈 쪽)
    public static func isBlank(_ frame: GrayFrame) -> Bool {
        inkRatio(frame) < blankInkRatio
    }
}
