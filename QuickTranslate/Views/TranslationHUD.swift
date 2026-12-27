import AppKit
import SwiftUI

/// A floating HUD overlay that briefly shows progress, results or errors.
///
/// Displays a borderless, translucent panel centered on screen. Progress stays until it is
/// replaced or dismissed; results fade out after 1.5 seconds and errors after 5.
@MainActor
final class TranslationHUD {
    /// What the HUD is reporting.
    enum Style {
        case progress
        case success
        case error

        /// How long the HUD stays on screen, or `nil` to stay until dismissed.
        fileprivate var duration: TimeInterval? {
            switch self {
            case .progress: return nil
            case .success: return 1.5
            case .error: return 5
            }
        }
    }

    private static let width: CGFloat = 360
    private static var currentWindow: NSWindow?

    /// Shows the HUD with the given text, replacing any previous one.
    ///
    /// - Parameters:
    ///   - text: The message to display. Long messages are cut after a few lines.
    ///   - style: Whether it reports progress, success or an error.
    static func show(text: String, style: Style) {
        currentWindow?.orderOut(nil)
        currentWindow = nil

        let hostingView = NSHostingView(rootView: HUDContentView(text: text, style: style).frame(width: width))
        let size = NSSize(width: width, height: hostingView.fittingSize.height)
        hostingView.frame = NSRect(origin: .zero, size: size)

        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .floating
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        panel.ignoresMouseEvents = true
        panel.contentView = hostingView

        // Center on screen
        if let screen = NSScreen.main {
            let screenFrame = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(
                x: screenFrame.midX - size.width / 2,
                y: screenFrame.midY - size.height / 2
            ))
        }

        panel.alphaValue = 0
        panel.orderFrontRegardless()
        currentWindow = panel

        // Fade in
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            panel.animator().alphaValue = 1.0
        }

        if let duration = style.duration {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
                fadeOut(panel)
            }
        }
    }

    /// Hides the HUD, if one is visible.
    static func dismiss() {
        if let currentWindow { fadeOut(currentWindow) }
    }

    private static func fadeOut(_ panel: NSWindow) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            panel.animator().alphaValue = 0.0
        }, completionHandler: {
            // AppKit calls this on the main thread.
            MainActor.assumeIsolated {
                panel.orderOut(nil)
                if currentWindow === panel {
                    currentWindow = nil
                }
            }
        })
    }
}

/// SwiftUI content for the HUD overlay.
struct HUDContentView: View {
    let text: String
    let style: TranslationHUD.Style

    var body: some View {
        HStack(spacing: 12) {
            icon

            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.primary)
                .lineLimit(style == .error ? 6 : 2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(.ultraThinMaterial)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
        )
    }

    @ViewBuilder
    private var icon: some View {
        switch style {
        case .progress:
            ProgressView()
                .controlSize(.small)
        case .success:
            Image(systemName: "checkmark.circle.fill")
                .font(.title2)
                .foregroundColor(.green)
        case .error:
            Image(systemName: "xmark.circle.fill")
                .font(.title2)
                .foregroundColor(.red)
        }
    }
}
