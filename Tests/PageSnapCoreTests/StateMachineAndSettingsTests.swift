import XCTest
@testable import PageSnapCore

final class CaptureStateMachineTests: XCTestCase {
    func testHappyPath() {
        var m = CaptureStateMachine()
        XCTAssertTrue(m.handle(.start))
        XCTAssertEqual(m.state, .countdown(resuming: false))
        XCTAssertTrue(m.handle(.countdownDone))
        XCTAssertEqual(m.state, .capturing)
        XCTAssertTrue(m.handle(.lastPageDetected))
        XCTAssertEqual(m.state, .finished(.lastPageDetected))
        XCTAssertTrue(m.handle(.beginExport))
        XCTAssertEqual(m.state, .exporting(.lastPageDetected))
        XCTAssertTrue(m.handle(.exportSucceeded))
        // 다른 형식도 만들 수 있도록 완료 화면에 남는다
        XCTAssertEqual(m.state, .finished(.lastPageDetected))
        XCTAssertTrue(m.handle(.close))
        XCTAssertEqual(m.state, .idle)
    }

    func testFocusLossPauseAndResume() {
        var m = CaptureStateMachine(state: .capturing)
        XCTAssertTrue(m.handle(.focusLost))
        XCTAssertEqual(m.state, .paused(.focusLost))
        XCTAssertTrue(m.handle(.resume))
        XCTAssertEqual(m.state, .countdown(resuming: true))
        XCTAssertTrue(m.handle(.countdownDone))
        XCTAssertEqual(m.state, .capturing)
    }

    func testCancelledInitialCountdownReturnsToIdle() {
        var m = CaptureStateMachine(state: .countdown(resuming: false))
        XCTAssertTrue(m.handle(.countdownCancelled))
        XCTAssertEqual(m.state, .idle)
    }

    func testStopWhilePausedFinishes() {
        var m = CaptureStateMachine(state: .paused(.user))
        XCTAssertTrue(m.handle(.userStop))
        XCTAssertEqual(m.state, .finished(.userStopped))
    }

    func testInvalidEventsAreIgnored() {
        var m = CaptureStateMachine()
        XCTAssertFalse(m.handle(.countdownDone))
        XCTAssertFalse(m.handle(.beginExport))
        XCTAssertFalse(m.handle(.close))
        XCTAssertEqual(m.state, .idle)
        m = CaptureStateMachine(state: .exporting(.userStopped))
        XCTAssertFalse(m.handle(.userStop))
        XCTAssertFalse(m.handle(.close))
        XCTAssertEqual(m.state, .exporting(.userStopped))
    }

    func testExportFailureKeepsCapturesAvailable() {
        var m = CaptureStateMachine(state: .exporting(.userStopped))
        XCTAssertTrue(m.handle(.exportFailed))
        XCTAssertEqual(m.state, .finished(.userStopped))
        XCTAssertTrue(m.handle(.beginExport))
    }

    func testImportGoesToFinished() {
        var m = CaptureStateMachine()
        XCTAssertTrue(m.handle(.importPDF))
        XCTAssertEqual(m.state, .finished(.imported))
    }

    func testRecoverGoesToFinished() {
        var m = CaptureStateMachine()
        XCTAssertTrue(m.handle(.recover))
        XCTAssertEqual(m.state, .finished(.recovered))
    }
}

final class CaptureSettingsTests: XCTestCase {
    func testRoundTrip() throws {
        var s = CaptureSettings()
        s.displayUUID = "ABC"
        s.regions["ABC"] = CaptureRegion(x: 10, y: 20, width: 300, height: 400)
        s.nextKey = .space
        s.quality = .lossless
        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(CaptureSettings.self, from: data)
        XCTAssertEqual(decoded, s)
    }

    func testMissingKeysUseDefaults() throws {
        let json = #"{"maxPages": 50}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(CaptureSettings.self, from: json)
        XCTAssertEqual(decoded.maxPages, 50)
        XCTAssertEqual(decoded.nextKey, .rightArrow)
        XCTAssertEqual(decoded.stopHotKey, .defaultStopHotKey)
        XCTAssertEqual(decoded.quality, .high)
    }

    func testClamp() {
        var s = CaptureSettings()
        s.minWait = 2
        s.maxWait = 1
        s.maxPages = 0
        s.countdownSeconds = 1
        s.clamp()
        XCTAssertGreaterThan(s.maxWait, s.minWait)
        XCTAssertEqual(s.maxPages, 1)
        XCTAssertEqual(s.countdownSeconds, 3)
    }

    func testStopHotKeyDisplay() {
        XCTAssertEqual(KeyCombo.defaultStopHotKey.displayString, "⌃⌥⌘S")
    }
}

final class FileNamingTests: XCTestCase {
    func testFrameNames() {
        XCTAssertEqual(FileNaming.frameFileName(index: 7), "0007.png")
        XCTAssertEqual(FileNaming.frameIndex(fromFileName: "0007.png"), 7)
        XCTAssertEqual(FileNaming.frameIndex(fromFileName: "12345.png"), 12345)
        XCTAssertNil(FileNaming.frameIndex(fromFileName: "session.json"))
    }

    func testSuggestedTitleStripsBrowserSuffix() {
        XCTAssertEqual(FileNaming.suggestedTitle(fromWindowTitle: "바다를 건너는 법 - Google Chrome"), "바다를 건너는 법")
        XCTAssertEqual(FileNaming.suggestedTitle(fromWindowTitle: "A/B: C"), "A-B- C")
        XCTAssertNil(FileNaming.suggestedTitle(fromWindowTitle: "   "))
        XCTAssertNil(FileNaming.suggestedTitle(fromWindowTitle: nil))
    }

    func testUniqueName() {
        let existing: Set<String> = ["책.pdf", "책 (2).pdf"]
        XCTAssertEqual(FileNaming.uniqueName(base: "책", ext: "pdf") { existing.contains($0) }, "책 (3).pdf")
        XCTAssertEqual(FileNaming.uniqueName(base: "새 책", ext: "pdf") { existing.contains($0) }, "새 책.pdf")
    }
}

final class RegionMemoryTests: XCTestCase {
    func testInitialSelectionPrefersCurrentThenLast() {
        let size = CGSize(width: 1512, height: 982)
        let a = CaptureRegion(x: 100, y: 80, width: 600, height: 800)
        let b = CaptureRegion(x: 50, y: 40, width: 500, height: 700)
        XCTAssertEqual(CaptureRegion.initialSelection(current: a, last: ["d1": b], displayUUID: "d1", displaySize: size), a)
        // [전체화면]으로 되돌려 현재 영역이 없어도 마지막 영역을 띄운다
        XCTAssertEqual(CaptureRegion.initialSelection(current: nil, last: ["d1": b], displayUUID: "d1", displaySize: size), b)
        XCTAssertNil(CaptureRegion.initialSelection(current: nil, last: [:], displayUUID: "d1", displaySize: size))
    }

    func testInitialSelectionFitsSmallerDisplay() {
        let big = CaptureRegion(x: 1800, y: 900, width: 1200, height: 1400)
        let r = CaptureRegion.initialSelection(current: nil, last: ["other": big], displayUUID: "d1",
                                               displaySize: CGSize(width: 1440, height: 900))
        XCTAssertEqual(r, CaptureRegion(x: 240, y: 0, width: 1200, height: 900))
    }

    func testLastRegionsDecodedFromOlderSettings() throws {
        var old = CaptureSettings()
        old.regions = ["d1": CaptureRegion(x: 1, y: 2, width: 300, height: 400)]
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(old)) as! [String: Any]
        json["lastRegions"] = nil
        let decoded = try JSONDecoder().decode(CaptureSettings.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(decoded.lastRegions, old.regions)
    }
}
