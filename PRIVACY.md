# Potok privacy policy

Effective December 28, 2026 · Potok for macOS · Pavel Sturov

Potok is a BitTorrent client. It works without an account. The developer does not operate a server to collect your transfers, IP address or usage history. Potok has no advertising, tracking or analytics SDKs.

## What other people can see

BitTorrent is a public network. When you open a magnet link, Potok may contact peers and trackers to fetch the file list **before** you confirm a download. During transfers, the app may upload pieces to other peers, including after a download finishes.

- Peers, trackers and distributed hash table (DHT) nodes can see your IP address and port. They may also receive information such as a torrent identifier, client identifier and transfer statistics. A torrent identifier can reveal which files you are interested in.
- A server hosting a torrent file or web seed receives requests for the files you choose. This includes the URL and any access token it contains.
- If enabled, local discovery can announce torrent identifiers on your local network. Automatic port mapping requests a listening port from your router. Potok may contact DHT bootstrap servers at startup.

These services and peers are operated independently. They may keep their own logs. The developer cannot delete their records. Connection encryption and the option to hide the client name do not hide your IP address.

## What stays on your Mac

Potok saves settings, selected folder permissions, torrent metadata, tracker addresses, network session data and transfer progress locally. This lets you reopen the app and continue a transfer. Potok checks file metadata and free disk space to verify files and warn you about storage problems. Downloads stay in the folder you choose.

If you enable notifications, macOS may display the name of a completed transfer. Potok uses the local file path to reveal that download in Finder.

## Your choices

- In **Settings → Network**, you can turn off DHT, local peer discovery and automatic port mapping. Clear any extra trackers you no longer want to add to new transfers.
- Pause a transfer to stop sharing its pieces. Remove it from the list to delete its saved transfer record. The removal dialog gives you a separate option to move downloaded files to the Trash.
- In **Settings → General**, turn off completion notifications. You can also manage notification and local network permissions in System Settings.
- Quit Potok to stop all of its network activity. Closing the main window alone can leave transfers running.

Settings and session data are retained locally between launches. Removing a transfer does not erase the original torrent file, system backups or records kept by other network participants.

## Support and privacy questions

[Contact the developer through Potok Support](SUPPORT.md). GitHub issues are public. Do not post personal data, logs with IP addresses, private links or credentials. If you choose to use GitHub, its [privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement) applies. Updates to this policy will be published here.
