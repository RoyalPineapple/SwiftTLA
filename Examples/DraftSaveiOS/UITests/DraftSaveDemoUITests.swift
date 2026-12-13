import XCTest

@MainActor
final class DraftSaveDemoUITests: XCTestCase {
    func testAppFindsReplaysAndChecksTheRepairedOrder() {
        let app = XCUIApplication()
        app.launch()

        let result = app.staticTexts["draft-save.check-result"]
        tap("draft-save.find-defect", in: app)
        wait(for: "Public replay reached revision 2 with saved revision 1.", in: result)
        XCTAssertTrue(result.label.contains("stopped on counterexample"))
        XCTAssertTrue(result.label.contains("edit → save → edit → acknowledged(request: 1)"))

        tap("draft-save.check-repair", in: app)
        wait(for: "The old acknowledgment leaves the newer edit unsaved.", in: result)
        XCTAssertTrue(result.label.contains("full snapshot identity"))
        XCTAssertTrue(result.label.contains("search exhausted"))
    }

    func testOldAcknowledgmentLeavesTheNewEditUnsaved() {
        let app = XCUIApplication()
        app.launch()

        tap("draft-save.open", in: app)
        let badge = app.staticTexts["draft-save.badge"]
        wait(for: "Saved", in: badge)
        tap("draft-save.edit", in: app)
        tap("draft-save.save", in: app)
        tap("draft-save.edit", in: app)
        tap("draft-save.acknowledge.1", in: app)
        XCTAssertFalse(app.buttons["draft-save.acknowledge.1"].exists)
        wait(for: "Unsaved edits", in: badge)

        tap("draft-save.save", in: app)
        tap("draft-save.acknowledge.2", in: app)
        XCTAssertFalse(app.buttons["draft-save.acknowledge.2"].exists)
        wait(for: "Saved", in: badge)
    }

    private func tap(_ identifier: String, in app: XCUIApplication) {
        let button = app.buttons[identifier]
        guard button.waitForExistence(timeout: 5) else {
            XCTFail("Missing button \(identifier)")
            return
        }
        button.tap()
    }

    private func wait(for text: String, in element: XCUIElement) {
        let predicate = NSPredicate(format: "exists == true AND label CONTAINS %@", text)
        let expected = XCTNSPredicateExpectation(predicate: predicate, object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [expected], timeout: 15), .completed, "Expected \(text)")
    }
}
