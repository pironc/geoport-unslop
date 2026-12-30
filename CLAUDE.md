# geoport-unslop

Sets the location of your own iPhone. A free, native replacement for GeoPort, without its accounts, payments and kill switch.
Two apps from one SwiftUI target: one runs on the iPhone itself, one on a Mac over cable or Wi-Fi.
[README.md](README.md) is for users, [INSTALL.md](INSTALL.md) is for an agent that installs it. This file is for working on it.

This repo is public. Never commit an Apple team ID, email, device name, pairing file or personal path.

## Commands

```sh
./test.sh    # route logic: geometry, limits, lights, playback, GPX. Prints "ok"
./build.sh   # both apps, about a minute: build/geoport-unslop.ipa (unsigned) and build/geoport-unslop.app
```

The first build downloads the `idevice` library (pinned commit, checked by `vendor.sha256`) and copies Apple's developer disk
image from the local Xcode into `vendor/`. Neither is in git.

## Code

| File in `App/` | What it does |
|---|---|
| `Route.swift` | Pure logic, no UI: points, routes, speed limits, lights, playback, GPX. The only file `test.sh` covers |
| `Streets.swift` | Routes from OSRM (routing.openstreetmap.de), limits and lights from Overpass (overpass-api.de) |
| `Model.swift` | All app state: modes place / route / walk, readiness, the loop that sends a position once a second |
| `App.swift`, `Controls.swift` | Map and search, bottom panel and joystick |
| `Saved.swift` | Saved places and routes, in Application Support/geoport-unslop/saved.json |
| `Device.swift`, `Pairing.swift`, `Setup.swift` | iPhone only: connection, self-pairing, VPN check, ⋯ menu |
| `MacDevice.swift` | Mac only: the same `Device` interface, through `xcrun devicectl device simulate location` |

`Device` exists twice, behind `#if os(iOS)` and `#if os(macOS)`. Both offer `readiness()`, `simulate(_:)`, `stop()` and `refresh`.

### How the iPhone app reaches its own phone

1. Pairing: the app advertises `_remotepairing-pairable-host._tcp`, and the person accepts it in Settings › Developer Mode.
2. iOS refuses direct connections to the phone's own developer service, so a loopback VPN sends 10.7.0.1 back to the phone.
3. The app opens a tunnel there, mounts the bundled disk image (Apple's gs.apple.com approves it), then sets the location.

The port is usually 49152, but it can change. `PortSearch` asks Bonjour and keeps the port that answers at 10.7.0.1.

## Decisions, and why

- **AGPL-3.0**: the iPhone connection is derived from StikDebug, which has that licence.
- **Clash Mi for the VPN**: an own VPN extension needs an entitlement that free Apple accounts do not get. An ordinary VPN cannot
  replace it, and iOS runs one VPN at a time. The app therefore tells "VPN off" and "another VPN is on" apart.
- **devicectl on the Mac**: it is Apple's own tool and needs no VPN or pairing code, but it needs Xcode. To drop Xcode, use the macOS
  build of `idevice`. Negative coordinates must be written as `--latitude=-33.8`.
- **No Bluetooth**: iOS offers this service only over USB and Wi-Fi.
- **No permanent install**: a free Apple ID signs for 7 days, a paid one for a year. iOS 27 has no way around it.
- **OpenStreetMap for streets**: Apple's directions do not work in every country.
- **Left out on purpose**: payments, accounts, version checks, analytics, themes, 3D map, VPN offers, scheduled routes,
  GeoPort's "Virtual GPS".

## Status on 2026-12-30

Works on real devices (iPhone 17 Pro, iOS 27.0.1):

- Mac app: setting, moving and restoring the location over cable, 0.2 to 0.7 s per command. It also finds the phone over Wi-Fi.
- Clash Mi with the loopback profile: the phone answers at 10.7.0.1:49152.
- SideStore 0.7.0-alpha accepts that address, but only with **Use Local VPN** off.

Not tested yet:

- The iPhone app on a real iPhone: pairing, disk image, setting the location. Its screens were only checked in the simulator.
- Installing the IPA with iloader's **Import IPA**.
- Setting the location over Wi-Fi from the Mac, and a real game controller.

Known problems:

- Signing in to SideStore fails with `ADI native error -45063`, for many people since November 2026
  ([guide](https://github.com/SideStore/SideStore/issues/1790), [open fix](https://github.com/SideStore/SideStore/pull/1809)).
  Until that is fixed, install and renew with iloader over the cable. The ⋯ menu still says **Renew in SideStore**.

Next: install the iPhone app with iloader, go through parts 3 to 5 of INSTALL.md, then update this section.

## Testing and debugging

- Screens without a phone: compile the `App/` files with a fake `Device`, `Pairing` and `KeepAlive` for the simulator or the Mac,
  using `xcrun swiftc`. The real iPhone files do not build for the simulator, because the library is for devices only.
- A Mac window that is hidden behind others draws no map. Bring it to the front before a screenshot.
- Setting the location by hand: `xcrun devicectl device simulate location coordinate --help`, and `clear` to restore it.
  It changes the real phone, so ask its owner first, and always clear it afterwards.
- SideStore's log, over the cable: `xcrun devicectl device copy from --domain-type appDataContainer
  --domain-identifier <SideStore's bundle identifier> --source Documents/ConsoleLogs/<newest file>`. `tcpProbe` lines show whether the VPN
  works. Pairing keys sit in the same Documents folder: do not copy those.

## Git

Work on `feat/ios-app` or another branch, and push to `master` only after the owner agrees. Conventional Commits, one line.
