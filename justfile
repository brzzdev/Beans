set default-list
set shell := ["bash", "-euo", "pipefail", "-c"]

# Repo-scoped rather than the bare /tmp/swiftformat-base every repo in the family
# shares: two checkouts on different config revisions otherwise fight over one
# file, and each overwrites the other's config mid-commit.
swiftformat_base := "/tmp/swiftformat-base-beans"
swiftformat_url := "https://raw.githubusercontent.com/brzzdev/Configs/main/Swift/swiftformat"

# Build the project
build:
	xcodebuild -scheme Beans -destination 'platform=macOS' build | xcbeautify

# Clean Xcode derived data for this project
clean:
	xcodebuild -scheme Beans -destination 'platform=macOS' clean

# Fetched every run, so format always reads the Configs revision lint does.
[private]
fetch-swiftformat-config:
	#!/usr/bin/env bash
	set -euo pipefail

	# Per-invocation, so concurrent hooks never hand each other a half-written
	# config, and the rename below is atomic on the same filesystem.
	tmp="$(mktemp {{ swiftformat_base }}.XXXXXX)"
	trap 'rm -f "$tmp"' EXIT

	if curl -fsSL --retry 1 --max-time 5 -o "$tmp" {{ swiftformat_url }}; then
		mv "$tmp" {{ swiftformat_base }}
		exit 0
	else
		status=$?
	fi

	# curl's exit statuses for a network failure: an unresolved proxy or host; a
	# refused, timed-out, or dropped connection or transfer; and a failed TLS
	# handshake or certificate check, as a captive portal gives.
	case "$status" in
	5 | 6 | 7 | 16 | 18 | 28 | 35 | 52 | 55 | 56 | 60 | 92) ;;
	*)
		echo "error: fetching {{ swiftformat_url }} failed with curl exit $status." >&2
		exit 1
		;;
	esac

	if [ ! -f {{ swiftformat_base }} ]; then
		echo "error: cannot reach {{ swiftformat_url }} and no cached config at {{ swiftformat_base }}." >&2
		exit 1
	fi

	echo "warning: cannot reach {{ swiftformat_url }}; formatting with the cached config at {{ swiftformat_base }}, which may be stale." >&2

# Format code with SwiftFormat
format: fetch-swiftformat-config
	swiftformat . --base-config {{ swiftformat_base }}

[private]
format-staged: fetch-swiftformat-config
	git-format-staged --formatter "swiftformat stdin --stdinpath '{}' --base-config {{ swiftformat_base }}" "*.swift"

# Place pre-commit hook locally
pre-commit:
	cp .scripts/pre-commit .git/hooks/pre-commit
	chmod +x .git/hooks/pre-commit

# Archive, sign with Developer ID (not notarized), and install to /Applications
install:
	#!/bin/bash
	set -euo pipefail
	BUILD_DIR="$(mktemp -d)"
	trap 'rm -rf "$BUILD_DIR"' EXIT
	echo "Archiving..."
	xcodebuild archive \
		-scheme Beans \
		-destination 'platform=macOS' \
		-archivePath "$BUILD_DIR/Beans.xcarchive" \
		| xcbeautify
	echo "Exporting with Developer ID signing..."
	xcodebuild -exportArchive \
		-archivePath "$BUILD_DIR/Beans.xcarchive" \
		-exportOptionsPlist ExportOptions.plist \
		-exportPath "$BUILD_DIR/export" \
		| xcbeautify
	# A running Beans survives the bundle swap, and `open` would only bring it forward.
	if pkill -x Beans; then
		echo "Quitting the running Beans..."
	fi
	QUIT_TIMEOUT=10
	QUIT_DEADLINE=$((SECONDS + QUIT_TIMEOUT))
	while pgrep -xq Beans; do
		if ((SECONDS >= QUIT_DEADLINE)); then
			echo "error: Beans did not quit within $QUIT_TIMEOUT seconds; quit it and run again." >&2
			exit 1
		fi
		sleep 0.5
	done
	echo "Installing to /Applications..."
	rm -rf /Applications/Beans.app
	cp -R "$BUILD_DIR/export/Beans.app" /Applications/Beans.app
	open /Applications/Beans.app
	echo "Done. Beans.app installed and launched."

# Run SwiftLint
lint:
	swiftlint

# Run tests
test:
	xcodebuild -scheme Beans -destination 'platform=macOS' test | xcbeautify

# Install developer tools and the pre-commit hook
tools:
	mise install
	just pre-commit
