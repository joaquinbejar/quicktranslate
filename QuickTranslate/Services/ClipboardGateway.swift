import AppKit
import os

/// Gateway for reading and writing the macOS system clipboard.
///
/// All operations use `NSPasteboard.general` and must run on the main actor.
@MainActor
final class ClipboardGateway {
    private let logger = Logger(subsystem: "com.quicktranslate", category: "ClipboardGateway")

    /// The pasteboard's current change count.
    ///
    /// Incremented by the system every time any process writes to the pasteboard,
    /// even if the new content is identical to the previous one.
    var changeCount: Int {
        NSPasteboard.general.changeCount
    }

    /// Waits until the pasteboard change count differs from `changeCount`.
    ///
    /// Polls every 20 milliseconds so fast apps are read immediately and slow apps
    /// (Electron, browsers, terminals) still get their copy picked up.
    ///
    /// - Parameters:
    ///   - changeCount: The change count observed before the copy was triggered.
    ///   - timeout: Maximum time to wait, in seconds.
    /// - Returns: `true` if the pasteboard changed before the timeout, `false` otherwise.
    func waitForChange(since changeCount: Int, timeout: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while NSPasteboard.general.changeCount == changeCount {
            guard Date() < deadline, !Task.isCancelled else {
                logger.debug("Clipboard unchanged after \(timeout, privacy: .public)s")
                return false
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        logger.debug("Clipboard changed")
        return true
    }

    /// Reads the current string from the system clipboard.
    ///
    /// - Returns: The clipboard string, or `nil` if no string content is available.
    func read() -> String? {
        let text = NSPasteboard.general.string(forType: .string)
        logger.debug("Clipboard read: \(text?.prefix(40) ?? "nil", privacy: .public)")
        return text
    }

    /// Writes a string to the system clipboard, clearing previous contents.
    ///
    /// - Parameter text: The text to place on the clipboard.
    func write(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        logger.debug("Clipboard write: \(text.prefix(40), privacy: .public)")
    }

    /// Saves the current clipboard content for later restoration.
    ///
    /// - Returns: The current clipboard string, or `nil` if empty.
    func save() -> String? {
        let content = read()
        logger.debug("Clipboard saved")
        return content
    }

    /// Restores previously saved clipboard content.
    ///
    /// - Parameter content: The content to restore. If `nil`, the clipboard is cleared.
    func restore(_ content: String?) {
        if let content {
            write(content)
        } else {
            NSPasteboard.general.clearContents()
        }
        logger.debug("Clipboard restored")
    }
}
