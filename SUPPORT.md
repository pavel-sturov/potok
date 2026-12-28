# Potok support

Potok is a BitTorrent client for Apple silicon Macs running macOS 26 or later.

**[Contact Pavel Sturov about Potok](https://github.com/pavel-sturov/potok/issues/new)** · [View known issues](https://github.com/pavel-sturov/potok/issues) · [Privacy policy](PRIVACY.md)

## Start a transfer

Open a `.torrent` file with **⌘O** or paste a magnet link with **⌘V**. Check the destination and file selection before starting. Only transfer files you have permission to share. Peers can see your IP address.

## If a download stalls

1. Select the torrent, press **⌥⌘I**, and open **Overview**. Read the status message above the transfer details.
2. Check the **Peers** and **Trackers** tabs. A magnet link needs a peer with metadata before the file list can appear. A torrent needs someone with the missing pieces to finish.
3. Check **Settings → Speed** for transfer limits and the number of active downloads.
4. If files are on an external drive, reconnect it before choosing **Try Again**. If the folder needs permission, choose it again. Use **Verify Files** to check existing data.

## Common questions

**How do I stop sharing?** Pause the torrent. Closing the main window leaves Potok running. Quit Potok to stop all transfers.

**Can I remove a torrent and keep my files?** Choose **Remove from List** in the removal dialog.

**How do I change the language?** Open **Settings → General → Language**. Choose English, Simplified Chinese, Spanish, German, Russian or the system default.

## Report a problem

[Open an issue](https://github.com/pavel-sturov/potok/issues/new) with your Potok version, macOS version, Mac model, and steps to reproduce the problem. Tell us what you expected and what happened. Check screenshots for private information before posting.

GitHub issues are public and posting requires a GitHub account. Do not include your IP address, personal file paths, torrent files, magnet links, private tracker addresses or access tokens.
