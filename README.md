# Potok

A torrent client for macOS 26, built with SwiftUI. The engine is libtorrent 2.1.3, linked statically; Homebrew is not required.

- Magnet links, info-hashes and `.torrent` files, with file selection before the download starts
- A progress bar that maps which pieces have arrived, plus speed graph, peers and trackers
- Plain-language diagnosis of why a torrent is not downloading
- Speed limits, Slow Mode, queue, per-file priorities, menu bar panel

## Building

Requires Xcode 26 and Apple silicon.

```bash
scripts/build.sh          # Release → build/Potok.app
scripts/test.sh           # all tests, about 20 seconds
open Potok.xcodeproj      # or use the Potok scheme in Xcode
```

The first build runs `scripts/build-deps.sh`, which downloads and compiles libtorrent, OpenSSL and Boost into `Vendor/dist`.
Versions are pinned and checksums live in `scripts/sums`. Nothing is installed system-wide.

## Layout

| Folder | Contents |
| --- | --- |
| `Potok/Bridge` | `PTEngine`, the Objective-C++ wrapper around libtorrent. All work happens on its own queue; replies arrive on the main thread |
| `Potok/Model` | `TorrentStore` (state), `Diagnosis` (why it is not downloading), `FolderAccess` (sandbox folder access) |
| `Potok/Views` | The interface. `FlowBar` draws the piece map |
| `PotokTests` | Unit tests, plus end-to-end tests where two real engines exchange files over localhost |

Once a second the engine reports only the torrents that changed, so idle ones are never redrawn.
Files, peers and trackers are fetched only for the torrent open in the details panel.

## Links from the browser

macOS does not let a sandboxed app make itself the handler for magnet links. To do it on your own Mac:

```bash
scripts/make-default.sh /path/to/Potok.app
```

## Publishing

The project is signed to run locally (`CODE_SIGN_IDENTITY = "-"`). For the App Store or Developer ID, choose a team
in Signing & Capabilities. The sandbox and the entitlements it needs are already set in `Config/Potok.entitlements`.
