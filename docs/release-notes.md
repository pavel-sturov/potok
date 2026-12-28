**Download `Potok.dmg` under Assets.** Requires macOS 26 or later and an Apple silicon Mac (M1 or newer).

Open the disk image, drag Potok to Applications, then launch it from there. This build is ad hoc signed and **not notarized by Apple**. If macOS blocks it, review [Apple’s guidance for opening downloaded apps](https://support.apple.com/en-us/102445) before deciding whether to proceed.

### In this release

- Paste magnet links or open torrent files, select files, and start a transfer.
- Check peers, trackers, piece availability, and possible reasons for a stalled download.
- Set download and upload limits, manage the queue, and monitor transfers from the menu bar.
- Switch between English, Simplified Chinese, Spanish, and German in Settings → General.
- Recover saved progress when an external drive reconnects and verify paused torrents without starting transfers.

### Verify your download

Download both files to the same folder and run this command there.

```sh
shasum -a 256 -c Potok.dmg.sha256
```

The expected result is `Potok.dmg: OK`. The checksum verifies file integrity. It does not authenticate the developer.
