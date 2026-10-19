import XCTest
@testable import PageSnapCore

final class LoadingScreenTests: XCTestCase {
    /// 실제 로딩 화면: 흰 바탕 가운데 옅은 회색(배경과 밝기 차이 32 미만) 책 아이콘
    func testFaintLoadingIconIsBlank() {
        var pixels = [UInt8](repeating: 255, count: 256 * 160)
        for y in 70..<90 { for x in 118..<138 { pixels[y * 256 + x] = 236 } }
        XCTAssertTrue(LoadingScreen.isBlank(GrayFrame(width: 256, height: 160, pixels: pixels)))
        XCTAssertTrue(LoadingScreen.isBlank(.filled(width: 256, height: 160, value: 255)))
    }

    /// 섹션 끝에 한 줄만 있는 쪽 (실측 잉크 0.08%)은 빈 화면이 아니다
    func testSingleShortLineIsNotBlank() {
        var pixels = [UInt8](repeating: 255, count: 256 * 160)
        for x in 10..<50 where x % 3 != 0 { pixels[3 * 256 + x] = 40 }
        let frame = GrayFrame(width: 256, height: 160, pixels: pixels)
        XCTAssertGreaterThan(LoadingScreen.inkRatio(frame), LoadingScreen.blankInkRatio)
        XCTAssertFalse(LoadingScreen.isBlank(frame))
    }

    /// 어두운 테마 뷰어: 배경이 검정이어도 가장 흔한 밝기를 배경으로 본다
    func testDarkBackground() {
        var pixels = [UInt8](repeating: 20, count: 256 * 160)
        XCTAssertTrue(LoadingScreen.isBlank(GrayFrame(width: 256, height: 160, pixels: pixels)))
        for i in stride(from: 0, to: pixels.count, by: 50) { pixels[i] = 220 }
        XCTAssertFalse(LoadingScreen.isBlank(GrayFrame(width: 256, height: 160, pixels: pixels)))
    }

    func testLoadingMaxWaitSettingDefaultsAndClamp() throws {
        var s = CaptureSettings()
        XCTAssertEqual(s.loadingMaxWait, 20)
        s.loadingMaxWait = 999
        s.clamp()
        XCTAssertEqual(s.loadingMaxWait, 120)
        // 예전 설정(키 없음)은 기본값
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(CaptureSettings())) as! [String: Any]
        json["loadingMaxWait"] = nil
        let decoded = try JSONDecoder().decode(CaptureSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.loadingMaxWait, 20)
    }
}
