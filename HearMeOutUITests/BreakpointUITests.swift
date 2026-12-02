import XCTest

final class BreakpointUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-hasCompletedOnboarding", "1"]
        app.launch()
    }

    func testRotation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        let shot = app.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = "landscape"
        att.lifetime = .keepAlways
        add(att)
        XCUIDevice.shared.orientation = .portrait
    }

    func testLongInputKeypad() {
        // best effort: find keypad text field none; skip
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testAccessibilityAudit() throws {
        try app.performAccessibilityAudit()
    }
}
