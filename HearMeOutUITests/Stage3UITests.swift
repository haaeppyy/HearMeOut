import XCTest

final class Stage3UITests: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launch()
    }

    func testRotation() {
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        let shot = app.screenshot()
        let att = XCTAttachment(screenshot: shot); att.name = "landscape"; att.lifetime = .keepAlways; add(att)
        XCUIDevice.shared.orientation = .portrait
    }

    func testBackgroundForeground() {
        XCUIDevice.shared.press(.home)
        sleep(1)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testAccessibilityAudit() throws {
        try app.performAccessibilityAudit()
    }
}