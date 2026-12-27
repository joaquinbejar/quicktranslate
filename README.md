# QuickTranslate

A macOS menu bar app that translates the selected text in any app with OpenAI, Google Gemini, Anthropic Claude, DeepL or a local Ollama server. One shortcut replaces the selection with its English translation; another shows the Spanish translation in a popup.

## Features

- **Menu bar app** — lives in the macOS menu bar, no dock icon
- **Global hotkeys** — `Cmd+Shift+E` (translate to English), `Cmd+Shift+S` (translate to Spanish)
- **In-place English** — the selection is replaced with the translation, or shown in a popup if you switched apps meanwhile
- **Spanish popup** — the translation appears near the pointer, without touching the original
- **Several providers** — OpenAI, Gemini, Claude, DeepL and Ollama, each with its own model
- **Backups** — if the default provider fails, the others are tried in the order you set
- **Clipboard kept** — text, images and files on your clipboard are restored
- **HUD notifications** — floating overlay shows progress, results and errors
- **Secure API key storage** — API keys are stored in the macOS Keychain

## Requirements

- macOS 13.0+
- Swift toolchain (Command Line Tools is enough to build; Xcode needed for tests)
- An API key for one of the cloud providers, or a reachable [Ollama](https://ollama.com) server

## Installation

### Quick install (from source)

```bash
git clone https://github.com/joaquinbejar/quicktranslate.git
cd quicktranslate
make install    # builds, copies to /Applications and launches
```

### Create a DMG for distribution

```bash
make dmg        # produces .build/release/QuickTranslate-<version>.dmg
```

Then open the DMG and drag **QuickTranslate.app** to **Applications**.

### Makefile targets

| Command | Description |
|---|---|
| `make build` | Build the executable (release mode) |
| `make app` | Build a complete `.app` bundle |
| `make install` | Install to `/Applications` |
| `make dmg` | Create a distributable `.dmg` |
| `make uninstall` | Remove from `/Applications` |
| `make clean` | Remove build artifacts |
| `make version` | Show the version of the next build |

The version comes from the latest git tag, and the menu shows it together with the exact commit.

Builds are signed ad hoc by default, so macOS may ask for Accessibility again after each install. To avoid it, sign with your own certificate: put `SIGN_IDENTITY = Developer ID Application: Name (TEAMID)` in a `local.mk` file, which git ignores.

GitHub releases are signed and notarized when the repository has these Actions secrets; without any of them they are signed ad hoc:

| Secret | Value |
|---|---|
| `MACOS_CERTIFICATE_P12` | Developer ID Application certificate and private key, exported as `.p12` and encoded in base64 |
| `MACOS_CERTIFICATE_PASSWORD` | Password of the `.p12` |
| `APPLE_ID` | Email of the Apple developer account |
| `APPLE_TEAM_ID` | Team ID, shown in parentheses in the certificate name |
| `APPLE_APP_PASSWORD` | App-specific password from [account.apple.com](https://account.apple.com) |

To test them without publishing, run the **Release** workflow by hand from the Actions tab.

## Getting Started

### 1. Grant Accessibility permission

On first launch, the app will prompt you to grant Accessibility permission in **System Settings → Privacy & Security → Accessibility**. This is required for the global hotkeys and simulated copy/paste to work.

### 2. Configure a provider

Click the globe icon in the menu bar → **Settings...** and choose a provider:

- **OpenAI, Gemini, Claude, DeepL**: paste the API key, **Test** it and **Save**. Claude keys that are not scoped to a workspace also need the workspace ID.
- **Ollama**: enter the server address, for example `http://192.168.1.10:11434`, and pick a model. Plain `http` also works outside your local network, but then the text travels unencrypted unless you use a VPN such as Tailscale.

**Set as Default** chooses the provider tried first, and **Use as backup** adds others.

### 3. Translate

1. Select text in any app
2. Press `Cmd+Shift+E` to replace it with English, or `Cmd+Shift+S` to read it in Spanish

## Architecture

```
QuickTranslate/
├── App/
│   └── QuickTranslateApp.swift       # Entry point, wires dependencies
├── Models/
│   ├── TranslationProvider.swift      # Providers and their models
│   ├── TranslationRequest.swift       # Source text + target language
│   ├── TranslationResult.swift        # Translated text + metadata
│   └── UserPreferences.swift          # Default provider, backups, models, prompt
├── Services/
│   ├── TranslationService.swift       # Protocol, errors, fallback chain
│   ├── LLMTranslator.swift            # OpenAI, Gemini, Claude and Ollama
│   ├── DeepLTranslator.swift          # DeepL API implementation
│   ├── ClipboardGateway.swift         # NSPasteboard read/write
│   ├── HotkeyManager.swift            # CGEvent global shortcuts
│   └── KeychainVault.swift            # Keychain API key storage
├── Coordination/
│   └── AppCoordinator.swift           # Orchestrates the translation flow
├── Views/
│   ├── MenuBarView.swift              # Menu bar popover content
│   ├── SettingsView.swift             # Provider configuration
│   ├── TranslationHUD.swift           # Progress, result and error overlay
│   └── TranslationPopup.swift         # Translation popup near the pointer
├── Resources/
│   └── AppIcon.icns                   # App icon
├── Info.plist
└── QuickTranslate.entitlements
```

## Translation Flow

1. User selects text and presses `Cmd+Shift+E` (or `S`)
2. `HotkeyManager` fires event → `AppCoordinator`
3. `AppCoordinator` simulates `Cmd+C`, reads the copied text and restores the clipboard
4. `FallbackTranslator` tries the default provider, then each backup
5. English: pastes the translation with `Cmd+V` and restores the clipboard again
6. Spanish, or if you switched apps: shows the translation in a popup

## Building

```bash
make build      # release build
swift build     # debug build
```

No Xcode required — Command Line Tools is sufficient.

## Xcode Project

If you prefer working in Xcode:

```bash
brew install xcodegen
xcodegen generate
open QuickTranslate.xcodeproj
```

## Testing

Tests cover the domain models, preferences, Keychain storage, clipboard handling, the fallback chain, and the requests and responses of every provider (via URLProtocol mocking).

**Tests require Xcode** (XCTest is not available with Command Line Tools alone):

```bash
swift test
```

## Contribution and Contact

We welcome contributions to this project! If you would like to contribute, please follow these steps:

1. Fork the repository.
2. Create a new branch for your feature or bug fix.
3. Make your changes and ensure that the project still builds and all tests pass.
4. Commit your changes and push your branch to your forked repository.
5. Submit a pull request to the main repository.

If you have any questions, issues, or would like to provide feedback, please feel free to contact the project
maintainer:

### **Contact Information**
- **Author**: Joaquín Béjar García
- **Email**: jb@taunais.com
- **Telegram**: [@joaquin_bejar](https://t.me/joaquin_bejar)
- **Repository**: <https://github.com/joaquinbejar/quicktranslate>

We appreciate your interest and look forward to your contributions!

**License**: MIT

<!-- related-projects:start -->
## Related projects

No other repositories by the same author depend on this project, and it depends on none of them. See all repositories at <https://github.com/joaquinbejar?tab=repositories>.

<!-- related-projects:end -->
