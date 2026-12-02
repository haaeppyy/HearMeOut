import XCTest

final class CallsUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launch()
    }
    func testTabsExist() {
        XCTAssertTrue(app.buttons["Calls"].waitForExistence(timeout: 5) || app.staticTexts["Calls"].waitForExistence(timeout: 5))
        let shot = app.screenshot()
        let att = XCTAttachment(screenshot: shot); att.name = "calls_main"; att.lifetime = .keepAlways; add(att)
    }
    func testAccessibilityAudit() throws { try app.performAccessibilityAudit() }
}
