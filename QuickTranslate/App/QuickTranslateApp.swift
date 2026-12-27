import os
import SwiftUI

/// Main entry point for the QuickTranslate menu bar application.
@main
struct QuickTranslateApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var coordinator: AppCoordinator
    @StateObject private var preferences: UserPreferences

    init() {
        let prefs = UserPreferences()
        Self.adoptLegacyDeepLKey()
        let clipboard = ClipboardGateway()
        let hotkeyManager = HotkeyManager()

        let coord = AppCoordinator(
            preferences: prefs,
            clipboard: clipboard,
            hotkeyManager: hotkeyManager
        )

        _coordinator = StateObject(wrappedValue: coord)
        _preferences = StateObject(wrappedValue: prefs)
    }

    /// Version 0.1 only supported DeepL and stored its key without a provider suffix.
    private static func adoptLegacyDeepLKey() {
        let doneKey = "adoptedLegacyDeepLKey"
        guard !UserDefaults.standard.bool(forKey: doneKey) else { return }
        let vault = KeychainVault(serviceIdentifier: TranslationProvider.deepl.keychainServiceId)
        if (try? vault.adoptKey(from: "com.quicktranslate.api-key")) != nil {
            UserDefaults.standard.set(true, forKey: doneKey)
        }
    }

    var body: some Scene {
        MenuBarExtra("QuickTranslate", systemImage: "globe") {
            MenuBarView(coordinator: coordinator, preferences: preferences)
        }
    }
}

/// Build information stamped into Info.plist by `make app` and the release workflow.
enum AppVersion {
    private static var info: [String: Any] { Bundle.main.infoDictionary ?? [:] }

    /// Marketing version from the latest git tag (e.g. `0.3.0`).
    static var version: String { info["CFBundleShortVersionString"] as? String ?? "dev" }
    /// Build number: commit count at build time.
    static var build: String { info["CFBundleVersion"] as? String ?? "0" }
    /// Output of `git describe --tags --always --dirty` at build time.
    static var gitDescribe: String { info["QTGitDescribe"] as? String ?? "unbundled build" }
    /// UTC timestamp of the build.
    static var buildDate: String { info["QTBuildDate"] as? String ?? "" }

    /// One-line summary, e.g. `0.3.0 (7) v0.3.0-dirty`.
    static var summary: String { "\(version) (\(build)) \(gitDescribe)" }
}

/// App delegate handling lifecycle events.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger(subsystem: "com.quicktranslate", category: "AppDelegate")

    func applicationDidFinishLaunching(_ notification: Notification) {
        logger.info("QuickTranslate \(AppVersion.summary, privacy: .public) launched (built \(AppVersion.buildDate, privacy: .public))")

        // Check accessibility on first launch
        if !AXIsProcessTrusted() {
            logger.warning("Accessibility permission not granted")
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        logger.info("QuickTranslate terminating")
    }
}
