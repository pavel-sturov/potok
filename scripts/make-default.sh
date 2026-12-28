#!/bin/bash
# Makes Potok the default app for magnet links and .torrent files on this Mac.
# A sandboxed app may not do this itself. Pass the path to Potok.app, or install it in /Applications first.
APP="${1:-/Applications/Potok.app}"
[ -d "$APP" ] || { echo "Not found: $APP"; exit 1; }
unset SDKROOT
xcrun swift - "$APP" <<'SWIFT'
import AppKit
import UniformTypeIdentifiers
let app = URL(fileURLWithPath: CommandLine.arguments[1])
do {
    try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: "magnet")
    if let type = UTType(filenameExtension: "torrent") {
        try await NSWorkspace.shared.setDefaultApplication(at: app, toOpen: type)
    }
    print("Potok now opens magnet links and .torrent files.")
} catch { print("Failed: \(error.localizedDescription)"); exit(1) }
SWIFT
