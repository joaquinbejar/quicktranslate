import CoreGraphics
@testable import QuickTranslate
import XCTest

/// Tests for the key matching of HotkeyManager.
final class HotkeyManagerTests: XCTestCase {
    func testOnlyEscapeAloneIsCaptured() {
        let escape = HotkeyManager.kVKEscape
        XCTAssertTrue(HotkeyManager.isPlainEscape(keyCode: escape, flags: []))
        XCTAssertTrue(HotkeyManager.isPlainEscape(keyCode: escape, flags: .maskAlphaShift), "Caps Lock is not a combination")
        XCTAssertFalse(HotkeyManager.isPlainEscape(keyCode: HotkeyManager.kVKE, flags: []))
        for modifier: CGEventFlags in [.maskCommand, .maskShift, .maskAlternate, .maskControl] {
            XCTAssertFalse(HotkeyManager.isPlainEscape(keyCode: escape, flags: modifier))
        }
        XCTAssertFalse(HotkeyManager.isPlainEscape(keyCode: escape, flags: [.maskCommand, .maskAlternate]))
    }
}
