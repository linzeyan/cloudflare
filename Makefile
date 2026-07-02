# Simple CF — developer tasks
# Run `make` (or `make help`) for the list of targets.

PROJECT   := CloudflareMobile.xcodeproj
SCHEME    := CloudflareMobile
KIT       := CloudflareKit
BUNDLE_ID := com.zeyanlin.simplecf
TEAM_ID   := NKJSLB6HBR
DERIVED   := build
APP       := $(DERIVED)/Build/Products/Debug-iphonesimulator/$(SCHEME).app
ARCHIVE   := $(DERIVED)/$(SCHEME).xcarchive
EXPORT    := $(DERIVED)/export

# Override the target simulator with e.g. `make run SIMULATOR="iPhone 17 Pro"`.
SIMULATOR ?= iPhone 17
# iPad used by `make run-ipad` for App Store 13" screenshots.
IPAD ?= iPad Pro 13-inch (M5)

.DEFAULT_GOAL := help

.PHONY: help
help: ## Show this help
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-12s\033[0m %s\n", $$1, $$2}'

# --- Data layer: no Xcode / simulator runtime required ---

.PHONY: test
test: ## Run CloudflareKit unit tests (XCTest)
	swift test --package-path $(KIT)

.PHONY: kit
kit: ## Build the CloudflareKit package
	swift build --package-path $(KIT)

# --- App: requires the iOS simulator runtime (see `make runtime`) ---

.PHONY: project
project: ## Regenerate the Xcode project from project.yml
	xcodegen generate

.PHONY: build
build: project ## Compile the app for the simulator
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-destination 'generic/platform=iOS Simulator' \
		-derivedDataPath $(DERIVED) build

.PHONY: run
run: build ## Build, boot the simulator, then install & launch the app
	@xcrun simctl boot "$(SIMULATOR)" 2>/dev/null || true
	open -a Simulator
	xcrun simctl install booted "$(APP)"
	xcrun simctl launch booted $(BUNDLE_ID)

.PHONY: run-ipad
run-ipad: build ## Build, boot the iPad simulator, then install & launch (App Store screenshots)
	@# Target the iPad by name (not "booted") so it works while an iPhone sim is also booted.
	@xcrun simctl boot "$(IPAD)" 2>/dev/null || true
	open -a Simulator
	xcrun simctl install "$(IPAD)" "$(APP)"
	xcrun simctl launch "$(IPAD)" $(BUNDLE_ID)

.PHONY: open
open: project ## Open the project in Xcode
	open $(PROJECT)

# --- Release: signed App Store build (needs Xcode signed in to your Apple ID) ---
# Requires at least one registered device on the team (Xcode signs the archive
# for development first). `make release` does archive + ipa in one shot.

.PHONY: release
release: archive ipa ## Archive + export an uploadable .ipa

.PHONY: archive
archive: project ## Archive a signed Release build (auto signing)
	xcodebuild -project $(PROJECT) -scheme $(SCHEME) \
		-configuration Release \
		-destination 'generic/platform=iOS' \
		-archivePath $(ARCHIVE) \
		-allowProvisioningUpdates \
		archive

.PHONY: ipa
ipa: ## Export an uploadable .ipa from the archive (run `make archive` first)
	@# Force the system rsync first: a Homebrew rsync in PATH breaks the IPA
	@# packaging step with "Copy failed" (extended-attributes incompatibility).
	PATH="/usr/bin:/bin:/usr/sbin:/sbin:$$PATH" xcodebuild -exportArchive \
		-archivePath $(ARCHIVE) \
		-exportOptionsPlist ExportOptions.plist \
		-exportPath $(EXPORT) \
		-allowProvisioningUpdates
	@echo "IPA → $(EXPORT)/$(SCHEME).ipa  (upload via Transporter)"

# --- Setup / housekeeping ---

.PHONY: runtime
runtime: ## Download the iOS simulator runtime (~8.5 GB; run in a real terminal)
	xcodebuild -downloadPlatform iOS

.PHONY: runtimes
runtimes: ## List installed simulator runtimes
	@xcrun simctl list runtimes | grep -i ios || echo "No iOS runtime installed yet"

.PHONY: clean
clean: ## Remove build artifacts
	rm -rf $(DERIVED)
	swift package --package-path $(KIT) clean
	@xcodebuild -project $(PROJECT) -scheme $(SCHEME) clean >/dev/null 2>&1 || true
