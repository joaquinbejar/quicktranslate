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
