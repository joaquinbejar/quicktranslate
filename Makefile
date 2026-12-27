# QuickTranslate — Build & Install
#
# Usage:
#   make build       Build the executable (release mode)
#   make app         Build a complete .app bundle
#   make install     Install to /Applications and relaunch
#   make version     Show the version that the next build will carry
#   make dmg         Create a distributable .dmg
#   make uninstall   Remove from /Applications
#   make clean       Remove build artifacts

APP_NAME     := QuickTranslate
BUNDLE_ID    := com.quicktranslate.app
# Versioning comes from git: the latest tag (vX.Y.Z) is the marketing version,
# the commit count is the build number, and `git describe` identifies the exact
# commit (plus "-dirty" when built with uncommitted changes).
# Override with `make app VERSION=1.2.3`.
VERSION      ?= $(or $(patsubst v%,%,$(shell git describe --tags --abbrev=0 2>/dev/null)),0.0.0)
BUILD_NUMBER ?= $(shell git rev-list --count HEAD 2>/dev/null || echo 0)
GIT_DESCRIBE := $(shell git describe --tags --always --dirty 2>/dev/null || echo unknown)
GIT_COMMIT   := $(shell git rev-parse --short HEAD 2>/dev/null || echo unknown)
# Ad-hoc by default. Ad-hoc builds change identity every time, so macOS asks for
# Accessibility and Keychain access again after each install. A real certificate
# avoids it; set it in local.mk (ignored by git):
#   SIGN_IDENTITY = Developer ID Application: Name (TEAMID)
-include local.mk
SIGN_IDENTITY ?= -
# Notarization requires the hardened runtime and a secure timestamp; ad-hoc builds
# cannot have the timestamp.
SIGN_FLAGS   := $(if $(filter-out -,$(SIGN_IDENTITY)),--options runtime --timestamp)
BUILD_DATE   := $(shell date -u +%Y-%m-%dT%H:%M:%SZ)
BUILD_DIR    := .build/release
APP_BUNDLE   := $(BUILD_DIR)/$(APP_NAME).app
CONTENTS     := $(APP_BUNDLE)/Contents
MACOS_DIR    := $(CONTENTS)/MacOS
RESOURCES    := $(CONTENTS)/Resources
DMG_NAME     = $(APP_NAME)-$(VERSION).dmg
INSTALL_DIR  := /Applications

.PHONY: build app install dmg uninstall clean lint-fix pre-push version

# ── Version ──────────────────────────────────────────────────────────────

version:
	@echo "$(VERSION) ($(BUILD_NUMBER)) $(GIT_DESCRIBE)"

# ── Build ────────────────────────────────────────────────────────────────

build:
	swift build -c release

# ── App Bundle ───────────────────────────────────────────────────────────

app: build
	@echo "📦 Creating $(APP_NAME).app bundle $(VERSION) ($(BUILD_NUMBER)) $(GIT_DESCRIBE)..."
	@rm -rf $(APP_BUNDLE)
	@mkdir -p $(MACOS_DIR) $(RESOURCES)
	@# Executable
	@cp $(BUILD_DIR)/$(APP_NAME) $(MACOS_DIR)/$(APP_NAME)
	@# Info.plist — copy and resolve Xcode variables
	@cp $(APP_NAME)/Info.plist $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleExecutable $(APP_NAME)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $(BUNDLE_ID)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleDevelopmentRegion en" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $(VERSION)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(BUILD_NUMBER)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Add :QTGitDescribe string $(GIT_DESCRIBE)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Add :QTGitCommit string $(GIT_COMMIT)" $(CONTENTS)/Info.plist
	@/usr/libexec/PlistBuddy -c "Add :QTBuildDate string $(BUILD_DATE)" $(CONTENTS)/Info.plist
	@# Icon
	@if [ -f $(APP_NAME)/Resources/AppIcon.icns ]; then \
		cp $(APP_NAME)/Resources/AppIcon.icns $(RESOURCES)/AppIcon.icns; \
		/usr/libexec/PlistBuddy -c "Delete :CFBundleIconFile" $(CONTENTS)/Info.plist 2>/dev/null || true; \
		/usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" $(CONTENTS)/Info.plist; \
	fi
	@# Ensure LSUIElement is set
	@/usr/libexec/PlistBuddy -c "Set :LSUIElement true" $(CONTENTS)/Info.plist 2>/dev/null || \
		/usr/libexec/PlistBuddy -c "Add :LSUIElement bool true" $(CONTENTS)/Info.plist
	@# PkgInfo
	@echo "APPL????" > $(CONTENTS)/PkgInfo
	@# Code sign to avoid Gatekeeper "damaged" error
	@codesign --force --deep $(SIGN_FLAGS) --sign "$(SIGN_IDENTITY)" $(APP_BUNDLE)
	@echo "✅ $(APP_BUNDLE) created (signed)"

# ── Install ──────────────────────────────────────────────────────────────

install: app
	@echo "📲 Installing to $(INSTALL_DIR)..."
	@# Quit the running copy so the new binary is the one that runs
	@pkill -x $(APP_NAME) 2>/dev/null && sleep 1 || true
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	@cp -R $(APP_BUNDLE) "$(INSTALL_DIR)/$(APP_NAME).app"
	@open "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "✅ Installed and launched $(APP_NAME) $(VERSION) ($(BUILD_NUMBER)) $(GIT_DESCRIBE)"

# ── DMG ──────────────────────────────────────────────────────────────────

dmg: app
	@echo "💿 Creating $(DMG_NAME)..."
	@rm -f $(BUILD_DIR)/$(DMG_NAME)
	@mkdir -p $(BUILD_DIR)/dmg-stage
	@cp -R $(APP_BUNDLE) $(BUILD_DIR)/dmg-stage/
	@ln -sf /Applications $(BUILD_DIR)/dmg-stage/Applications
	@hdiutil create -volname "$(APP_NAME)" \
		-srcfolder $(BUILD_DIR)/dmg-stage \
		-ov -format UDZO \
		$(BUILD_DIR)/$(DMG_NAME) 2>/dev/null
	@rm -rf $(BUILD_DIR)/dmg-stage
	@echo "✅ $(BUILD_DIR)/$(DMG_NAME) created"

# ── Uninstall ────────────────────────────────────────────────────────────

uninstall:
	@echo "🗑  Removing $(APP_NAME) from $(INSTALL_DIR)..."
	@rm -rf "$(INSTALL_DIR)/$(APP_NAME).app"
	@echo "✅ Uninstalled"

# ── Clean ────────────────────────────────────────────────────────────────

clean:
	swift package clean
	@rm -rf $(BUILD_DIR)/$(APP_NAME).app $(BUILD_DIR)/dmg-stage $(BUILD_DIR)/$(DMG_NAME)
	@echo "✅ Clean"

# ── Lint ─────────────────────────────────────────────────────────────────

lint-fix:
	swift build 2>&1

pre-push: lint-fix
	swift build -c release 2>&1
