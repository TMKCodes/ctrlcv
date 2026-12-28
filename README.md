# ctrlcv

Copy and paste text and files between an Android phone and a Windows PC, directly
over your own network. No account, no cloud.

## Use

1. Start `ctrlcv.exe` on the PC. If Windows Firewall asks, allow it on the network
   type you use (Private for a home network).
2. Open ctrlcv on the phone, tap **Scan code** and scan the code on the PC.

| From | To | How |
| --- | --- | --- |
| Phone | PC | **Send clipboard**, type something, attach files, or use **Share > ctrlcv** in any app |
| PC | Phone | Ctrl+V in the window, drop files on it, or **Send clipboard** |

Received text goes straight to the clipboard. Received files are saved in
`Downloads/ctrlcv`; on the PC they are also put on the clipboard, so Ctrl+V in
Explorer pastes them.

Closing the PC window leaves ctrlcv in the notification area. Turn on **Start with
Windows** in the menu to have it always ready. Android does not let the app stay
connected in the background, so items sent to the phone wait on the PC until ctrlcv
is opened there. The list and waiting items are kept in memory only and are gone
after quitting.

## Security

The QR code carries the fingerprint of the PC's TLS certificate and a single-use
token. The phone only talks to that certificate, and the PC only accepts paired
phones. Remove a phone from the PC's menu if it is lost.

## If the phone cannot reach the PC

- Both must be on the same network. Guest Wi-Fi often isolates devices.
- Windows Firewall must allow ctrlcv: TCP 47820, and UDP 47821 to find the PC again
  after its address changes.

## Build

    flutter test
    flutter build windows --release
    flutter build apk --release

Windows builds need Developer Mode (`start ms-settings:developers`) because Flutter
links plugins with symlinks. Android 10 or newer is required. An APK built
this way is signed with your computer's debug key and is only for trying out.
[docs/RELEASING.md](docs/RELEASING.md) explains how GitHub builds and signs releases.

## Layout

- `lib/core`: protocol, PC server (`hub.dart`), phone client (`phone_link.dart`)
- `lib/models`: app state for each side
- `lib/ui`: screens
- `windows/runner`: tray icon, single instance
- `android/.../MainActivity.kt`: share sheet, saving to Downloads

## Licence

Copyright (C) 2026 The ctrlcv contributors

ctrlcv is free software: you can redistribute it and/or modify it under the terms
of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version. It comes
with no warranty. See [LICENSE](LICENSE) for the full text.

New dependencies have to be under compatible terms. That rules out QR scanners built
on Google's ML Kit, such as `mobile_scanner`, because ML Kit is not free software.
