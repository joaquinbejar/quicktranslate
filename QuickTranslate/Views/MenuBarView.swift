import SwiftUI

/// The menu bar popover content showing app status, shortcuts, and actions.
struct MenuBarView: View {
    @ObservedObject var coordinator: AppCoordinator
    @ObservedObject var preferences: UserPreferences
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Header
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("QuickTranslate")
                    .font(.headline)
                Text("v\(AppVersion.version) (\(AppVersion.build))")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Text(AppVersion.gitDescribe + (AppVersion.buildDate.isEmpty ? "" : " · \(AppVersion.buildDate)"))
                .font(.caption2)
                .foregroundColor(.secondary)
                .textSelection(.enabled)
                .padding(.bottom, 2)

            // Status
            HStack(spacing: 6) {
                if coordinator.isTranslating {
                    ProgressView()
                        .controlSize(.small)
                    Text("Translating...")
                        .foregroundColor(.secondary)
                } else {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 8, height: 8)
                    Text("Ready")
                        .foregroundColor(.secondary)
                }
            }
            .font(.subheadline)

            // Provider info
            HStack(spacing: 4) {
                Text("Provider:")
                    .foregroundColor(.secondary)
                Text("\(preferences.selectedProvider.displayName)")
            }
            .font(.subheadline)

            if preferences.selectedProvider.supportsModelSelection {
                HStack(spacing: 4) {
                    Text("Model:")
                        .foregroundColor(.secondary)
                    Text(preferences.selectedModel)
                }
                .font(.subheadline)
            }

            // API Key status (Ollama runs locally and has no key)
            if preferences.selectedProvider.requiresApiKey {
                HStack(spacing: 4) {
                    Text("API Key:")
                        .foregroundColor(.secondary)
                    if apiKeyConfigured {
                        Text("Configured ✓")
                            .foregroundColor(.green)
                    } else {
                        Text("Not Set ✗")
                            .foregroundColor(.red)
                    }
                }
                .font(.subheadline)
            } else {
                HStack(spacing: 4) {
                    Text("Server:")
                        .foregroundColor(.secondary)
                    Text(preferences.resolvedOllamaHost)
                        .lineLimit(1)
                }
                .font(.subheadline)
            }

            if !preferences.backupProviders.isEmpty {
                HStack(alignment: .top, spacing: 4) {
                    Text("Backups:")
                        .foregroundColor(.secondary)
                    Text(preferences.backupProviders.map(\.displayName).joined(separator: " → "))
                }
                .font(.subheadline)
            }

            Divider()

            // Settings
            Button("Settings...") {
                openSettings()
            }

            // Accessibility
            HStack(spacing: 4) {
                Text("Accessibility:")
                    .foregroundColor(.secondary)
                if coordinator.hasAccessibilityPermission {
                    Text("Granted ✓")
                        .foregroundColor(.green)
                } else {
                    Text("Not Granted ✗")
                        .foregroundColor(.red)
                }
            }
            .font(.subheadline)

            if !coordinator.hasAccessibilityPermission {
                Button("Grant Accessibility Permission") {
                    coordinator.requestAccessibilityPermission()
                }
                .font(.subheadline)
            }

            Divider()

            // Shortcuts reference
            Text("Keyboard Shortcuts")
                .font(.subheadline)
                .foregroundColor(.secondary)
            Text("⌘⇧E → English")
                .font(.system(.subheadline, design: .monospaced))
            Text("⌘⇧S → Spanish")
                .font(.system(.subheadline, design: .monospaced))

            Divider()

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
        }
        .padding(12)
        .frame(width: 260)
    }

    // MARK: - Helpers

    private var apiKeyConfigured: Bool {
        let vault = KeychainVault(serviceIdentifier: preferences.selectedProvider.keychainServiceId)
        return (try? vault.retrieve()) != nil
    }

    private func openSettings() {
        let settingsView = SettingsView(preferences: preferences)
        let hostingController = NSHostingController(rootView: settingsView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "QuickTranslate Settings"
        window.setContentSize(NSSize(width: 600, height: 680))
        window.styleMask = [.titled, .closable, .resizable]
        window.minSize = NSSize(width: 560, height: 500)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
