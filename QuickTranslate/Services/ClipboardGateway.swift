import AppKit
import os

/// Gateway for reading and writing the macOS system clipboard.
///
/// All operations must run on the main actor. Clipboard contents are never logged:
/// they can hold passwords.
@MainActor
final class ClipboardGateway {
    /// Every item on the pasteboard with all its representations (text, images, files...).
    typealias Snapshot = [[NSPasteboard.PasteboardType: Data]]

    private let pasteboard: NSPasteboard
    private let logger = Logger(subsystem: "com.quicktranslate", category: "ClipboardGateway")

    /// Creates a gateway.
    ///
    /// - Parameter pasteboard: The pasteboard to use. Defaults to the system clipboard.
    init(pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
    }

    /// The pasteboard's current change count.
    ///
    /// Incremented by the system every time any process writes to the pasteboard,
    /// even if the new content is identical to the previous one.
    var changeCount: Int {
        pasteboard.changeCount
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
        while pasteboard.changeCount == changeCount {
            guard Date() < deadline, !Task.isCancelled else {
                logger.debug("Clipboard unchanged after \(timeout, privacy: .public)s")
                return false
            }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        logger.debug("Clipboard changed")
        return true
    }

    /// Reads the current string from the clipboard.
    ///
    /// - Returns: The clipboard string, or `nil` if no string content is available.
    func read() -> String? {
        let text = pasteboard.string(forType: .string)
        logger.debug("Clipboard read (\(text?.count ?? 0) chars)")
        return text
    }

    /// Reads the string just copied, allowing for apps that clear the pasteboard
    /// first and write the text a moment later.
    ///
    /// - Parameter timeout: Maximum time to wait for text, in seconds.
    func readCopiedText(timeout: TimeInterval) async -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let text = read(), !text.isEmpty { return text }
            guard Date() < deadline, !Task.isCancelled else { return nil }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// Waits until the pasteboard stops changing: some apps write twice for one copy.
    ///
    /// - Parameters:
    ///   - interval: How long it must stay unchanged, in seconds.
    ///   - timeout: Maximum time to wait, in seconds.
    ///   - sleep: Waits the given seconds. Replaceable so tests do not depend on timing.
    func waitUntilStable(
        for interval: TimeInterval = 0.06,
        timeout: TimeInterval = 0.4,
        sleep: (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        var last = changeCount
        while Date() < deadline {
            await sleep(interval)
            if changeCount == last { return }
            last = changeCount
        }
    }

    /// Writes a string to the clipboard, clearing previous contents.
    ///
    /// - Parameter text: The text to place on the clipboard.
    func write(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        logger.debug("Clipboard write (\(text.count) chars)")
    }

    /// Saves the full clipboard content for later restoration.
    func save() -> Snapshot {
        (pasteboard.pasteboardItems ?? []).map { item in
            var representations: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                representations[type] = item.data(forType: type)
            }
            return representations
        }
    }

    /// Restores previously saved content, unless something newer was copied meanwhile.
    ///
    /// - Parameters:
    ///   - snapshot: The content to restore. If empty, the clipboard is cleared.
    ///   - expectedChangeCount: The change count after this app's last known clipboard
    ///     change. If the clipboard moved on since, the user's newer copy is kept.
    /// - Returns: `true` if the content was restored.
    @discardableResult
    func restore(_ snapshot: Snapshot, ifUnchangedSince expectedChangeCount: Int) -> Bool {
        guard pasteboard.changeCount == expectedChangeCount else {
            logger.debug("Clipboard changed by another app, not restoring")
            return false
        }
        pasteboard.clearContents()
        let items = snapshot.filter { !$0.isEmpty }.map { representations in
            let item = NSPasteboardItem()
            for (type, data) in representations {
                item.setData(data, forType: type)
            }
            return item
        }
        if !items.isEmpty {
            pasteboard.writeObjects(items)
        }
        logger.debug("Clipboard restored")
        return true
    }
}
