**Download `Potok.dmg` under Assets.** Requires macOS 26 or later and an Apple silicon Mac (M1 or newer).

Open the disk image, drag Potok to Applications, then launch it from there. This build is ad hoc signed and **not notarized by Apple**. If macOS blocks it, review [Apple’s guidance for opening downloaded apps](https://support.apple.com/en-us/102445) before deciding whether to proceed.

### In this release

- Russian is available again alongside English, Simplified Chinese, Spanish and German.
- Choose Russian in **Settings → General → Language**, or leave **System Default** selected to follow macOS. Your existing language choice stays the same.
- Russian translations cover the new settings, alerts and file import errors. Counts use Russian plural forms.

### Verify your download

Download both files to the same folder and run this command there.

```sh
shasum -a 256 -c Potok.dmg.sha256
```

The expected result is `Potok.dmg: OK`. The checksum verifies file integrity. It does not authenticate the developer.
