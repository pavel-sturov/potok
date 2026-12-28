<p align="center">
  <img src="docs/images/icon.png" width="104" alt="Potok app icon">
</p>

<h1 align="center">Potok · Torrent client for Mac</h1>

<p align="center">
  A native BitTorrent client for macOS. Pick the files you want, see which pieces have arrived,<br>
  and find out why a download has stalled.
</p>

<p align="center">
  <a href="https://github.com/pavel-sturov/potok/releases/latest/download/Potok.dmg"><img src="docs/images/download.svg" width="270" alt="Download Potok for Mac (.dmg)"></a>
</p>

<p align="center">
  <strong>macOS 26+ · Apple silicon (M1 or newer)</strong><br>
  <a href="https://github.com/pavel-sturov/potok/releases/latest">Release notes</a> ·
  <a href="https://github.com/pavel-sturov/potok/releases/latest/download/Potok.dmg.sha256">SHA-256</a> ·
  <a href="#install-on-macos">Installation</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/potok-dark.png">
    <img src="docs/images/potok-light.png" alt="Potok for macOS showing a Debian torrent, its piece map, connected peers and transfer speed graph">
  </picture>
  <br>
  <sub>Potok with example transfers. The teal graph shows downloads and the amber graph shows uploads.</sub>
</p>

## From magnet link to download

Copy a magnet link and press **⌘V** in Potok, or drag a `.torrent` file into the window. Choose a destination and uncheck anything you want to skip. If the file list is still loading, you can start right away and change priorities later.

- **See what’s missing.** The progress bar maps downloaded pieces. Open Details to see which pieces are in progress and how much of the torrent is available.
- **Diagnose a stalled torrent.** Potok checks peer availability, tracker responses, speed limits and disk space. When there’s something you can do, the explanation includes an action.
- **Leave bandwidth for other apps.** Set upload and download limits, or switch on Slow Mode for a video call. Monitor speeds from the menu bar while the main window is closed.
- **Control the queue.** Limit simultaneous transfers, download files in order, and stop seeding at a share ratio you choose.

Potok uses SwiftUI and [libtorrent](https://www.libtorrent.org/). The engine is bundled with the app. No account, ads, analytics or separate runtime.

## Install on macOS

1. [Download Potok.dmg](https://github.com/pavel-sturov/potok/releases/latest/download/Potok.dmg) from GitHub Releases.
2. Open the disk image, drag **Potok** to **Applications**, and eject the image.
3. Open Potok from Applications. Go to **Settings → General → Language** to choose English, Simplified Chinese, Spanish, German or Russian. By default, Potok follows macOS.

> [!IMPORTANT]
> This build is ad hoc signed and **not notarized by Apple**. macOS may block the first launch. Review [Apple’s guidance](https://support.apple.com/en-us/102445) and verify the source before deciding whether to open it. You can also build Potok locally.

<details>
<summary><strong>Verify the downloaded disk image</strong></summary>

Save the [SHA-256 checksum](https://github.com/pavel-sturov/potok/releases/latest/download/Potok.dmg.sha256) beside the disk image. In Terminal, open that folder and run the following command.

```sh
shasum -a 256 -c Potok.dmg.sha256
```

Look for `Potok.dmg: OK`. This checks that your file matches the release. You can also inspect the [build workflow](.github/workflows/release.yml) and [build logs](https://github.com/pavel-sturov/potok/actions/workflows/release.yml).

</details>

## Privacy and file access

[Privacy policy](PRIVACY.md) · [Support and troubleshooting](SUPPORT.md)

Potok runs in the macOS App Sandbox. It can write to Downloads and folders you choose. It stores transfer state on your Mac so downloads can resume after a restart.

BitTorrent connects you directly to other people. Peers and trackers can see your IP address. Potok can discover peers on your local network and request port forwarding from your router. Both options are in **Settings → Network**.

## Keyboard shortcuts

| Action | Shortcut |
| --- | --- |
| Paste a magnet link, info-hash or HTTPS torrent URL | ⌘V |
| Open a torrent file | ⌘O |
| Enter one or more links | ⌘L |
| Pause or resume the selection | Space |
| Show or hide details | ⌥⌘I |
| Reveal files in Finder | ⌘R |
| Toggle Slow Mode | ⇧⌘L |

## Build from source

Use Xcode 26 on an Apple silicon Mac with macOS 26 or later.

```sh
git clone https://github.com/pavel-sturov/potok.git
cd potok
./scripts/build.sh
open build/Potok.app
```

The first build downloads and compiles libtorrent, OpenSSL and Boost into `Vendor/dist`. The [dependency script](scripts/build-deps.sh) verifies [pinned checksums](scripts/sums) and installs nothing system-wide. See the [third-party notices](Potok/Resources/ThirdPartyNotices.txt) for bundled libraries.

| Task | Command |
| --- | --- |
| Run unit and local peer-to-peer transfer tests | `./scripts/test.sh` |
| Package a Release build | `./scripts/package-dmg.sh` |
| Mount and verify the disk image | `./scripts/verify-dmg.sh` |
| Open the Xcode project | `open Potok.xcodeproj` |

<details>
<summary>Project layout and optional browser integration</summary>

- [App](Potok/App) contains the macOS window, menu commands and notifications.
- [Bridge](Potok/Bridge) runs libtorrent on a serial queue and delivers snapshots to Swift.
- [Model](Potok/Model) manages the transfer list, diagnostics, folder access and preferences.
- [Views](Potok/Views) contains the SwiftUI interface and piece map.
- [Tests](PotokTests) include two isolated engines exchanging files over localhost.

To make Potok the default handler for magnet links and torrent files, install it in Applications and run `./scripts/make-default.sh /Applications/Potok.app` from the repository. This optional step requires the Xcode command line tools.

</details>

## Report a problem

[Open an issue](https://github.com/pavel-sturov/potok/issues/new) with your macOS version, Mac model, Potok version and steps to reproduce the problem. Remove private tracker URLs, IP addresses, magnet links and personal paths from screenshots and logs.
