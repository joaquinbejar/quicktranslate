import AppKit
@testable import QuickTranslate
import SwiftUI
import XCTest

/// Tests for the floating HUD and popup.
@MainActor
final class OverlayTests: XCTestCase {
    func testLongTextsStayOpenLonger() {
        XCTAssertEqual(TranslationPopup.readingTime(for: "Hola"), 15)
        XCTAssertEqual(TranslationPopup.readingTime(for: String(repeating: "hola ", count: 300)), 100)
    }

    func testPopupDoesNotTakeFocusAndReportsVisibility() {
        let previous = TranslationPopup.onVisibilityChange
        defer { TranslationPopup.onVisibilityChange = previous }
        var states: [Bool] = []
        TranslationPopup.onVisibilityChange = { states.append($0) }

        TranslationPopup.show(originalText: "a", translatedText: "b", targetLanguage: "Spanish")
        XCTAssertFalse(NSApplication.shared.windows.contains { $0 is NSPanel && $0.isKeyWindow })
        TranslationPopup.dismiss(animated: false)
        TranslationPopup.dismiss()
        XCTAssertEqual(states, [true, false])
    }

    func testPasteTargetComparesAppAndField() {
        let first = AXUIElementCreateApplication(1)
        let second = AXUIElementCreateApplication(2)
        let target = PasteTarget(processIdentifier: 1, focusedElement: first)
        XCTAssertTrue(target.matches(PasteTarget(processIdentifier: 1, focusedElement: first)))
        XCTAssertTrue(target.matches(PasteTarget(processIdentifier: 1, focusedElement: nil)))
        XCTAssertFalse(target.matches(PasteTarget(processIdentifier: 1, focusedElement: second)))
        XCTAssertFalse(target.matches(PasteTarget(processIdentifier: 2, focusedElement: first)))
    }

    func testErrorHUDGrowsToFitSeveralLines() {
        func height(_ text: String) -> CGFloat {
            NSHostingView(rootView: HUDContentView(text: text, style: .error).frame(width: 360)).fittingSize.height
        }
        XCTAssertGreaterThan(
            height("All providers failed.\nOllama: Could not connect\nClaude: The API key was rejected"),
            height("No text selected")
        )
    }
}
