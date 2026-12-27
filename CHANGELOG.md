# Changelog

All notable changes to QuickTranslate will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.12] - 2026-12-27

### Fixed
- With the popup open, shortcuts that include Escape, such as Force Quit (⌘⌥Esc), reach macOS again.

## [0.3.11] - 2026-12-27

### Added
- GitHub releases are signed with a Developer ID certificate and notarized by Apple.

## [0.3.10] - 2026-12-27

### Added
- Ollama provider for local models, on any reachable `http` or `https` host.
- Default provider plus ordered backups, tried when the default fails.
- Workspace ID for Claude keys that are not scoped to a workspace.
- Version, build and commit in the menu, taken from git.
- Progress overlay for slow translations, and the last error in the menu.
- Optional signing with your own certificate through `local.mk`.
- MIT `LICENSE` file.
- Weekly Dependabot configuration for GitHub Actions and Swift packages.
- Least-privilege `permissions` and `concurrency` settings in CI workflow.

### Changed
- Current Claude models, with `claude-opus-5-6` as the default.
- **Test** no longer saves the API key; only **Save** does.
- The popup never takes keyboard focus; Escape or a click outside closes it.

### Fixed
- Shortcuts stopped working after a macOS timeout, or needed a relaunch after granting Accessibility.
- Images, files and rich text on the clipboard were lost after translating.
- The translation could be pasted into another app or field if you moved meanwhile.
- Empty, truncated or filtered answers replaced the selected text.
- DeepL cut long texts silently, and DeepL Pro keys did not work.
- Errors now give the real cause instead of blaming the internet connection.

## [0.2.0] - 2026-02-24

### Added
- Translation popup, dual translation flow, and Gemini provider fixes.
