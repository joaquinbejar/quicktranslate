import AppKit
import os
import SwiftUI

/// Orchestrates the full capture → translate → replace flow.
///
/// Ties together the hotkey manager, clipboard gateway, and translation service
/// to provide seamless in-place translation triggered by global shortcuts.
@MainActor
final class AppCoordinator: ObservableObject {
    // MARK: - Published State

    /// Whether a translation is currently in progress.
    @Published var isTranslating = false
    /// The last error message to display to the user.
    @Published var lastError: String?
    /// Whether the app has Accessibility permission.
    @Published var hasAccessibilityPermission = false

    // MARK: - Dependencies

    private let clipboard: ClipboardGateway
    private let hotkeyManager: HotkeyManager
    private let preferences: UserPreferences
    private let logger = Logger(subsystem: "com.quicktranslate", category: "AppCoordinator")

    /// Creates a new coordinator and wires up the hotkey callbacks.
    ///
    /// - Parameters:
    ///   - preferences: User preferences for provider/model/prompt selection.
    ///   - clipboard: Gateway for clipboard read/write.
    ///   - hotkeyManager: Manages global keyboard shortcuts.
    init(
        preferences: UserPreferences,
        clipboard: ClipboardGateway,
        hotkeyManager: HotkeyManager
    ) {
        self.preferences = preferences
        self.clipboard = clipboard
        self.hotkeyManager = hotkeyManager

        // Wire hotkey events to the translation flow.
        self.hotkeyManager.onTranslationRequested = { [weak self] language in
            guard let self else { return }
            Task { @MainActor in
                await self.handleTranslation(to: language)
            }
        }

        // Escape closes the popup through the event tap, so the popup needs no focus.
        self.hotkeyManager.onEscape = {
            MainActor.assumeIsolated { TranslationPopup.dismiss() }
        }
        TranslationPopup.onVisibilityChange = { [weak hotkeyManager] isVisible in
            hotkeyManager?.capturesEscape = isVisible
        }

        // Permission is often granted after launch, and can be revoked at any time.
        Task { [weak self] in
            while let isRunning = self?.checkAccessibility() {
                try? await Task.sleep(nanoseconds: isRunning ? 10_000_000_000 : 2_000_000_000)
            }
        }
    }

    // MARK: - Accessibility

    /// Updates the Accessibility permission status and starts the hotkeys once granted.
    ///
    /// - Returns: `true` when the global hotkeys are running.
    @discardableResult
    func checkAccessibility() -> Bool {
        let granted = hotkeyManager.isAccessibilityGranted
        if hasAccessibilityPermission != granted {
            hasAccessibilityPermission = granted
        }
        hotkeyManager.startIfPossible()
        return hotkeyManager.isRunning
    }

    /// Opens System Settings to the Accessibility pane.
    func requestAccessibilityPermission() {
        hotkeyManager.requestAccessibilityPermission()
    }

    // MARK: - Translation Flow

    /// Builds a `TranslationService` that tries the default provider and then its backups.
    private func buildTranslator() -> TranslationService {
        TranslatorFactory.makeChain(preferences: preferences)
    }

    /// Executes the translation flow.
    ///
    /// - English (⌘⇧E): In-place replacement — copies selected text, translates, pastes back.
    /// - Spanish (⌘⇧S): Popup display — copies selected text, translates, shows floating popup.
    ///
    /// - Parameter targetLanguage: The language to translate the selected text into.
    func handleTranslation(to targetLanguage: TargetLanguage) async {
        guard !isTranslating else {
            logger.warning("Translation already in progress, ignoring request")
            return
        }

        isTranslating = true
        defer { isTranslating = false }
        lastError = nil
        logger.info("Starting translation to \(targetLanguage.displayName) via \(self.preferences.selectedProvider.displayName)")

        do {
            // An open popup could hold the focus and receive the copy.
            TranslationPopup.dismiss(animated: false)
            let source = PasteTarget.current()

            // 1. Wait until the user physically releases the hotkey modifiers.
            //    Posting Cmd+C while Shift is still held makes the target app
            //    receive Cmd+Shift+C, which is not "Copy" in most apps.
            await waitForModifiersReleased(timeout: 2.0)

            // 2. Copy the selection, then put the user's clipboard back right away:
            //    the translation can take long, or fail.
            guard let selectedText = await captureSelection() else {
                TranslationHUD.show(text: "No text selected", style: .error)
                return
            }

            logger.info("Captured text (\(selectedText.count) chars)")

            // 3. Translate using the default provider, falling back to backups
            let translator = buildTranslator()
            let request = TranslationRequest(sourceText: selectedText, targetLanguage: targetLanguage)
            let progress = showProgressIfSlow()
            defer { progress.cancel() }
            let result = try await translator.translate(request)
            progress.cancel()

            logger.info("Translation complete")

            // 4. Deliver it. Never paste into an app or field the user moved to meanwhile.
            await waitForModifiersReleased(timeout: 2.0)

            if targetLanguage == .english, source.matches(PasteTarget.current()) {
                await pasteOverSelection(result.translatedText)
                TranslationHUD.show(text: String(result.translatedText.prefix(80)), style: .success)
            } else {
                TranslationHUD.dismiss()
                TranslationPopup.show(
                    originalText: selectedText,
                    translatedText: result.translatedText,
                    targetLanguage: targetLanguage.displayName
                )
            }
        } catch let error as TranslationError {
            let message = error.errorDescription ?? "Unknown translation error"
            logger.error("Translation error: \(message)")
            lastError = message
            TranslationHUD.show(text: message, style: .error)
        } catch {
            let message = "Unexpected error: \(error.localizedDescription)"
            logger.error("\(message)")
            lastError = message
            TranslationHUD.show(text: message, style: .error)
        }
    }

    /// Shows a progress HUD if the translation takes over a second (local models can be slow).
    private func showProgressIfSlow() -> Task<Void, Never> {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            TranslationHUD.show(text: "Translating…", style: .progress)
        }
    }

    /// Copies the current selection and restores the user's clipboard.
    ///
    /// - Returns: The selected text, or `nil` if nothing translatable is selected.
    private func captureSelection() async -> String? {
        let savedClipboard = clipboard.save()
        let changeCountBefore = clipboard.changeCount
        simulateCopy()

        // The change count is the only reliable signal: it moves even when the
        // copied text is identical to what was already on the clipboard.
        guard await clipboard.waitForChange(since: changeCountBefore, timeout: 1.0) else {
            logger.warning("No text selected (pasteboard unchanged)")
            return nil
        }
        let text = await clipboard.readCopiedText(timeout: 0.3)
        await clipboard.waitUntilStable()
        clipboard.restore(savedClipboard, ifUnchangedSince: clipboard.changeCount)

        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            logger.warning("Selection has no text")
            return nil
        }
        return text
    }

    /// Pastes text over the selection of the frontmost app, then restores the clipboard.
    private func pasteOverSelection(_ text: String) async {
        let savedClipboard = clipboard.save()
        clipboard.write(text)
        let changeCountAfterWrite = clipboard.changeCount
        simulatePaste()

        // Slow apps read the clipboard late; restoring too soon would paste the old content.
        try? await Task.sleep(nanoseconds: 500_000_000)
        clipboard.restore(savedClipboard, ifUnchangedSince: changeCountAfterWrite)
    }

    // MARK: - CGEvent Simulation

    /// Waits until no modifier key (Cmd, Shift, Option, Control) is physically held.
    ///
    /// The translation hotkey is Cmd+Shift+E/S. The event tap fires on key down, so
    /// the user is still holding Cmd and Shift when the flow starts. If the synthetic
    /// Cmd+C is posted at that moment, the hardware Shift state is merged into it and
    /// the target app sees Cmd+Shift+C instead of Copy, so nothing reaches the clipboard.
    ///
    /// - Parameter timeout: Maximum time to wait, in seconds. If the modifiers are still
    ///   held after this, the flow proceeds anyway.
    private func waitForModifiersReleased(timeout: TimeInterval) async {
        let modifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        let deadline = Date().addingTimeInterval(timeout)

        while !CGEventSource.flagsState(.combinedSessionState).intersection(modifiers).isEmpty {
            guard Date() < deadline else {
                logger.warning("Modifier keys still held after \(timeout)s, copying anyway")
                return
            }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
    }

    /// Simulates pressing Cmd+C to copy the current selection.
    private func simulateCopy() {
        simulateKeyPress(keyCode: 8, flags: .maskCommand) // C key = 8
    }

    /// Simulates pressing Cmd+V to paste from the clipboard.
    private func simulatePaste() {
        simulateKeyPress(keyCode: 9, flags: .maskCommand) // V key = 9
    }

    /// Simulates a key press event with the given virtual keycode and modifier flags.
    ///
    /// - Parameters:
    ///   - keyCode: The virtual keycode (e.g., 8 for C, 9 for V).
    ///   - flags: The modifier flags to apply.
    private func simulateKeyPress(keyCode: CGKeyCode, flags: CGEventFlags) {
        let source = CGEventSource(stateID: .hidSystemState)

        guard
            let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
            let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
        else {
            logger.error("Failed to create CGEvent for keycode \(keyCode)")
            return
        }

        keyDown.flags = flags
        keyUp.flags = flags

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }
}

/// The app and text field that will receive a paste.
struct PasteTarget {
    let processIdentifier: pid_t?
    /// The focused control, or `nil` if the app does not expose it through Accessibility.
    let focusedElement: AXUIElement?

    /// Whether both are the same place, as far as Accessibility can tell.
    func matches(_ other: PasteTarget) -> Bool {
        guard processIdentifier == other.processIdentifier else { return false }
        guard let focusedElement, let otherElement = other.focusedElement else { return true }
        return CFEqual(focusedElement, otherElement)
    }

    /// The place that currently has keyboard focus.
    @MainActor
    static func current() -> PasteTarget {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard let pid else { return PasteTarget(processIdentifier: nil, focusedElement: nil) }

        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3) // A hung app must not freeze this one.
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value)
        guard status == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return PasteTarget(processIdentifier: pid, focusedElement: nil)
        }
        return PasteTarget(processIdentifier: pid, focusedElement: (value as! AXUIElement))
    }
}
