import AppKit
import SwiftUI

/// A floating speech-bubble popup that displays translation results near the mouse cursor.
///
/// The popup is interactive: users can copy the translated text or dismiss it.
/// It auto-dismisses after 15 seconds, or longer for long texts, unless the pointer is over it.
@MainActor
final class TranslationPopup {
    private static var currentWindow: NSPanel?
    private static var eventMonitors: [Any] = []

    /// Called when the popup appears (`true`) or closes (`false`).
    static var onVisibilityChange: ((Bool) -> Void)?

    /// Borderless panels refuse keyboard focus by default, which would disable copying a
    /// part of the text. It only takes focus when its text is clicked, never on showing:
    /// the user may be typing in another window.
    private final class KeyablePanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    /// Shows the translation popup near the current mouse cursor position.
    ///
    /// - Parameters:
    ///   - originalText: The original source text.
    ///   - translatedText: The translated text to display.
    ///   - targetLanguage: The language the text was translated to.
    static func show(originalText: String, translatedText: String, targetLanguage: String) {
        dismiss()

        let popupView = PopupContentView(
            translatedText: translatedText,
            targetLanguage: targetLanguage,
            onCopy: {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(translatedText, forType: .string)
                dismiss()
            },
            onDismiss: { dismiss() }
        )

        let hostingView = NSHostingView(rootView: popupView)
        hostingView.setFrameSize(NSSize(width: 480, height: 10))
        let fittingSize = hostingView.fittingSize

        // Clamp to screen-relative bounds
        let screenFrame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxW = min(screenFrame.width * 0.6, 600)
        let maxH = min(screenFrame.height * 0.7, 700)
        let width = min(max(fittingSize.width, 300), maxW)
        let height = min(max(fittingSize.height, 80), maxH)

        hostingView.setFrameSize(NSSize(width: width, height: height))

        let panel = KeyablePanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        panel.ignoresMouseEvents = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.contentView = hostingView

        // Position near mouse cursor, slightly above and to the right
        let mouseLocation = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLocation) }) ?? NSScreen.main {
            let screenFrame = screen.visibleFrame
            var x = mouseLocation.x + 12
            var y = mouseLocation.y + 12

            // Keep within screen bounds
            if x + width > screenFrame.maxX {
                x = mouseLocation.x - width - 12
            }
            if y + height > screenFrame.maxY {
                y = mouseLocation.y - height - 12
            }
            if x < screenFrame.minX { x = screenFrame.minX + 8 }
            if y < screenFrame.minY { y = screenFrame.minY + 8 }

            panel.setFrameOrigin(NSPoint(x: x, y: y))
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        currentWindow = panel

        // Fade in
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            panel.animator().alphaValue = 1.0
        }

        onVisibilityChange?(true)

        let mouseDown: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let monitors = [
            // Clicks in other apps are only visible to a global monitor.
            NSEvent.addGlobalMonitorForEvents(matching: mouseDown) { _ in
                dismiss()
            },
            NSEvent.addLocalMonitorForEvents(matching: mouseDown.union(.keyDown)) { event in
                if event.type == .keyDown {
                    guard event.keyCode == 53, event.window === panel else { return event } // Escape
                    dismiss()
                    return nil
                }
                if event.window !== panel { dismiss() }
                return event
            },
        ]
        eventMonitors = monitors.compactMap { $0 }

        scheduleAutoDismiss(of: panel, after: readingTime(for: translatedText))
    }

    /// Seconds the popup stays open: at least 15, longer for texts that take longer to read.
    static func readingTime(for text: String) -> TimeInterval {
        let words = text.split(whereSeparator: \.isWhitespace).count
        return max(15, Double(words) / 3)
    }

    private static func scheduleAutoDismiss(of panel: NSPanel, after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            guard currentWindow === panel else { return }
            if panel.frame.contains(NSEvent.mouseLocation) {
                // Being used: check again later.
                scheduleAutoDismiss(of: panel, after: 5)
            } else {
                dismiss()
            }
        }
    }

    /// Dismisses the current popup.
    ///
    /// - Parameter animated: Pass `false` to give keyboard focus back at once.
    static func dismiss(animated: Bool = true) {
        eventMonitors.forEach(NSEvent.removeMonitor)
        eventMonitors = []

        guard let panel = currentWindow else { return }
        currentWindow = nil
        onVisibilityChange?(false)
        guard animated else {
            panel.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.15
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            panel.orderOut(nil)
        })
    }
}

// MARK: - Popup Content View

/// SwiftUI content for the translation speech-bubble popup.
private struct PopupContentView: View {
    let translatedText: String
    let targetLanguage: String
    let onCopy: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack {
                Image(systemName: "bubble.left.fill")
                    .foregroundColor(.accentColor)
                    .font(.system(size: 14))
                Text("Translation → \(targetLanguage)")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                        .font(.system(size: 14))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }

            // Translation text
            ScrollView(.vertical, showsIndicators: true) {
                Text(translatedText)
                    .font(.system(size: 14))
                    .foregroundColor(.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Actions
            HStack {
                Button(action: onCopy) {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11))
                        Text("Copy")
                            .font(.system(size: 12, weight: .medium))
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Spacer()

                Text("Esc to close")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary.opacity(0.7))
            }
        }
        .padding(14)
        .frame(width: 480)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.regularMaterial)
                .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(Color.accentColor.opacity(0.3), lineWidth: 1)
        )
    }
}
