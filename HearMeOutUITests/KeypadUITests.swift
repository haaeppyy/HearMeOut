import XCTest

final class KeypadUITests: XCTestCase {
    let app = XCUIApplication()
    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launch()
    }
    func testKeypadTab() {
        let keypad = app.buttons["Keypad"]
        if keypad.waitForExistence(timeout: 5) { keypad.tap() }
        let shot = app.screenshot()
        let att = XCTAttachment(screenshot: shot); att.name = "keypad"; att.lifetime = .keepAlways; add(att)
    }
    func testAccessibilityAudit() throws { try app.performAccessibilityAudit() }
}
