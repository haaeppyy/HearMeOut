import XCTest

final class OnboardingUITests: XCTestCase {
    let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        app.launchArguments = ["-hasCompletedOnboarding", "0"]
        app.launch()
    }

    func testOnboardingContinueDisabled() {
        let continueBtn = app.buttons["Continue"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 5))
        XCTAssertFalse(continueBtn.isEnabled)
        let shot = app.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = "onboarding_empty"
        att.lifetime = .keepAlways
        add(att)
    }

    func testOnboardingFillAndContinue() {
        let name = app.textFields["Your name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap(); name.typeText("QA User")
        let phone = app.textFields["+91 98765 43210"]
        phone.tap(); phone.typeText("9876543210")
        let profile = app.buttons["I can hear & speak"]
        XCTAssertTrue(profile.waitForExistence(timeout: 5))
        profile.tap()
        let continueBtn = app.buttons["Continue"]
        XCTAssertTrue(continueBtn.isEnabled)
        continueBtn.tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
    }

    func testAccessibilityAudit() throws {
        try app.performAccessibilityAudit()
    }
}
