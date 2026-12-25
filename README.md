<p align="center">
  <img src="assets/vpntoris-logo.png" width="180" alt="VPNToris logo">
</p>

<h1 align="center">VPNToris</h1>

<p align="center">
  Multi-profile split-route corporate VPN client for macOS, Linux and Windows.
</p>

**VPNToris 2.1.0** runs fully native: VPN engines, the privileged helper and the local controller ship inside the platform installer — no Docker runtime. Split routes stay profile-scoped; the default internet path is not replaced.

## Status

This repository currently publishes **2.1.0** builds.

| Platform | Installer | Notes |
|---|---|---|
| macOS | Complete signed/notarized PKG | App + native engines |
| Linux | DEB / RPM | Controller, helper, tray + engines; bundled AppIndicator extension for GNOME |
| Windows | MSI | Controller, helper, tray, OpenVPN and OpenConnect (Fortinet/GlobalProtect) |

## Test status

| Platform | Status | Details |
|---|---|---|
| macOS | Tested | Tray UI, FortiGate SSL, IPsec (strongSwan, XAuth OTP), OpenConnect and OpenVPN verified end-to-end |
| Linux | Partially tested | AlmaLinux 9.7: tray and FortiGate SSL VPN verified; IPsec, OpenConnect and OpenVPN not yet tested |
| Windows | Partially tested | Service, tray, controller and simulated tunnel lifecycle tested. Live gateways and MSI installation still need verification. |

## Features

- Multiple concurrent VPN profiles with independent CIDR split routes
- FortiGate SSL (`openfortivpn`), OpenVPN, OpenConnect and IPsec (platform support varies)
- Local authenticated controller on `127.0.0.1:17984`
- Privileged native helper (macOS LaunchDaemon / Linux systemd / Windows service)
- Engines resolved from the install tree with manifest digests (not from `PATH`)
- OTP/2FA flow when the gateway challenges after connect
- macOS SwiftUI menu bar app, Windows desktop panel and Linux tray with CLI
- Credentials via platform stores (Keychain / Secret Service via libsecret with a 0600 file fallback / Windows Credential Manager)

## Requirements

### macOS

- Apple Silicon or Intel Mac
- macOS 13 Ventura or later
- Administrator rights for the privileged helper install

The macOS interface uses Apple's native SwiftUI Liquid Glass on macOS 26
(`glassEffect`, `GlassEffectContainer`, and the `glass` / `glassProminent` button
styles), with system-material fallbacks on macOS 13–15. Build with Xcode 26 or later.

The menu-bar panel is a floating glass panel, 400 points wide and up to 680 tall. It
covers everyday work without opening a window:

- **Connections**: connect, disconnect, enter verification codes, retry a failure and
  read its log. Live tunnels come first. Search accepts names, notes and IPs; an
  address finds the VPN whose network contains it, and one that no VPN covers can be
  added to a profile on the spot.
- **Connection details**: add or remove addresses, edit notes, pin, edit the profile,
  and switch automatic reconnect or connect-at-launch.
- **Traffic**, **History** and **Settings**, including notifications, backup, terminal
  setup and diagnostics.

Shortcuts: Command-1 to 4 switch tabs, Command-F searches, Command-N adds a connection,
arrows and Return connect, Escape goes back. Right-click the menu bar icon to toggle a
VPN directly. **Open Large Window** shows the same pages in a resizable window.

Single IPs become `/32`; duplicate networks and invalid addresses are reported before
saving. A live tunnel keeps the addresses it was opened with, so the panel offers
**Reconnect** after a change that needs it. Disconnect a VPN before renaming it. Notes
survive renames and are included in macOS profile backups. They are stored locally in
`~/Library/Application Support/VPNToris/route-notes.json` (permissions `0600`), separate
from the shared controller configuration; saving one never touches the VPN configuration
or an active tunnel. Linux and Windows are unchanged.

The macOS interface uses native AppKit segment controls with fixed hosting bounds
to avoid a repeated SwiftUI sizing loop on macOS 26. Unchanged profile snapshots
do not redraw the list, and traffic updates refresh only the traffic rows. A single
monitor polls once per second while the panel is open and every five seconds when
closed; unused traffic queries are skipped. Opening the panel requests fresh data.

Listing, searching and editing notes do not access Keychain. Leave credential fields
blank to keep saved secrets; use the explicit removal toggles to clear them. Secrets
are read only for the requested connection, an explicit encrypted backup with secrets,
or a profile rename, and successful reads are reused for the current app session.

macOS UI development checks, without starting a VPN or accessing real profiles:

```sh
./scripts/macos/test-ui.sh
./scripts/macos/preview-ui.sh         # isolated sample profiles
./scripts/macos/preview-ui.sh --dark  # dark appearance
./scripts/macos/preview-ui.sh --empty # empty state

# Opens the panel in the background and checks clicks, dragging, keys and closing
"build/macos-preview/VPNToris Preview.app/Contents/MacOS/VPNTorisPreview" --selftest
```

The checks include repeated identical controller responses, traffic isolation,
bounded traffic history, polling policy, connecting and reconnecting, verification
codes, search and in-place edits, alongside note and credential safety.

Preview data is kept in a temporary folder. The preview is
an interface fixture, not a VPN client; use the normal macOS package for connections.

### Linux

- amd64 or arm64
- systemd, iproute2, ppp (resolved automatically from base repos)
- GNOME: a private AppIndicator shell extension is bundled and enabled by default on next login
- Optional: `libsecret` (`secret-tool`) for keyring-backed credential storage; dialogs use `zenity` / `kdialog` / `whiptail`

### Windows

Open VPNToris from Start or its notification area icon. Closing the panel keeps it available in the tray. Use Ctrl+F to search profiles and Ctrl+N to create a profile. The menu includes a route tester, current routes, TCP connections, history and traffic summaries. Display settings switch between Turkish and English and between light, dark and system appearance. The desktop panel requires the Microsoft Edge WebView2 Runtime. It uses embedded assets and does not require Node.js at runtime.

The tray starts the local controller. FortiGate SSL and GlobalProtect use OpenConnect with Wintun. The interface helper configures an IPv4 tunnel address and MTU. The service applies profile routes and split DNS after the adapter is ready, and removes them on disconnect. The Windows engine does not implement IKEv1/IPsec or browser-based SSO. OpenVPN 2.7 requires a compatible DCO or TAP adapter.

For cross-builds, install 7z or 7zz to unpack the pinned upstream OpenConnect installer. Set SKIP_OPENCONNECT=1 only for a build without this engine.

- Windows 10/11 x64
- Administrator rights for the native helper service

## Install

Download the platform package from [Releases](https://github.com/maliyilmaz0/vpntoris/releases) (**2.1.0**).

- **macOS:** open the complete PKG (`*-universal-complete.pkg`)
- **Linux:** install the DEB or RPM for your architecture
- **Windows:** install the MSI

## Development (source)

Design and operational notes live in [`docs/`](docs/): architecture, security
model, packaging and development conventions.

```bash
cd vpntoris-tray
go test ./...
```

Maintainer packaging (local only; signing secrets stay out of the tree):

```bash
./build.sh 2.1.0 darwin
./build.sh 2.1.0 linux
./build.sh 2.1.0 windows
```

Output layout:

```text
versions/<ver>/
  macos/
  linux/
  windows/
```

## Safety contract

- No default route unless an explicit full-tunnel mode is enabled later
- Only profile CIDRs are installed as destinations
- Mutations are journaled before apply; failures roll back
- Recovery removes only resources whose ownership can be verified
- Secrets are never written to logs, process arguments or profile JSON

## License

See repository license terms for application code. Bundled VPN engines carry their own open-source licenses (GPL/LGPL/OpenSSL exception as applicable) and are redistributed with the product package.
