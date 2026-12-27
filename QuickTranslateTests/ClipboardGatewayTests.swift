import AppKit
@testable import QuickTranslate
import XCTest

/// Tests for ClipboardGateway on a private pasteboard, never the user's clipboard.
@MainActor
final class ClipboardGatewayTests: XCTestCase {
    private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    func testRestoreKeepsEveryItemAndRepresentation() {
        let pasteboard = makePasteboard()
        let gateway = ClipboardGateway(pasteboard: pasteboard)
        let image = Data([1, 2, 3])
        let first = NSPasteboardItem()
        first.setString("plain", forType: .string)
        first.setString("<b>plain</b>", forType: .html)
        let second = NSPasteboardItem()
        second.setData(image, forType: .png)
        pasteboard.clearContents()
        pasteboard.writeObjects([first, second])

        let saved = gateway.save()
        gateway.write("translation")
        XCTAssertTrue(gateway.restore(saved, ifUnchangedSince: gateway.changeCount))

        XCTAssertEqual(pasteboard.pasteboardItems?.count, 2)
        XCTAssertEqual(pasteboard.pasteboardItems?[0].string(forType: .string), "plain")
        XCTAssertEqual(pasteboard.pasteboardItems?[0].string(forType: .html), "<b>plain</b>")
        XCTAssertEqual(pasteboard.pasteboardItems?[1].data(forType: .png), image)
    }

    func testRestoreDoesNotOverwriteNewerCopy() {
        let gateway = ClipboardGateway(pasteboard: makePasteboard())
        gateway.write("original")
        let saved = gateway.save()
        gateway.write("translation")
        let ownChangeCount = gateway.changeCount
        gateway.write("copied by the user")

        XCTAssertFalse(gateway.restore(saved, ifUnchangedSince: ownChangeCount))
        XCTAssertEqual(gateway.read(), "copied by the user")
    }

    func testRestoringEmptySnapshotClears() {
        let gateway = ClipboardGateway(pasteboard: makePasteboard())
        let saved = gateway.save()
        gateway.write("translation")
        gateway.restore(saved, ifUnchangedSince: gateway.changeCount)
        XCTAssertNil(gateway.read())
    }

    func testWaitUntilStableCoversASecondWrite() async {
        let gateway = ClipboardGateway(pasteboard: makePasteboard())
        gateway.write("first")
        var waits = 0
        await gateway.waitUntilStable(timeout: 60) { _ in
            waits += 1
            if waits == 1 { gateway.write("second") }
        }
        XCTAssertEqual(gateway.read(), "second")
        XCTAssertEqual(waits, 2, "It must wait again after the second write")
    }

    func testReadCopiedTextWaitsForLateText() async {
        let gateway = ClipboardGateway(pasteboard: makePasteboard())
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 60_000_000)
            gateway.write("late")
        }
        let text = await gateway.readCopiedText(timeout: 2)
        XCTAssertEqual(text, "late")
    }
}
