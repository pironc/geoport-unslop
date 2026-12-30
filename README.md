# geoport-unslop

Sets the location of your own iPhone. One app runs on the iPhone itself, the other on a Mac, over cable or Wi-Fi.

- **Place**: tap the map, or search for a place or for coordinates like `48.8584, 2.2945`.
- **Route**: tap stops and follow the streets on foot, by bike or by car, or import a GPX file. It can obey speed limits,
  stop at red lights, go back and forth or loop. You can change the speed on the way, pause, and export the route as GPX.
- **Walk**: steer with the on-screen joystick, or with the left stick of an Xbox or PlayStation controller.
- **Saved**: keep places and routes for later.

No account, no licence, no limits, no version check, no analytics. Not affiliated with GeoPort.

## Install with an AI agent

Connect the iPhone to the Mac with a cable. Copy this text with the button in its corner, and paste it into Claude Code
or another agent that can run commands on your Mac:

```text
Install geoport-unslop for me. It sets the location of my own iPhone, which is connected to this Mac with a cable.
Clone https://github.com/pironc/geoport-unslop into ~/geoport-unslop, or update it if it is already there.
Then read INSTALL.md in that folder and follow it from top to bottom.
Do everything you can yourself, and check each step before the next one.
When a step needs me, tell me exactly what to tap and wait. Never ask me for my Apple ID or password.
```

The agent builds both apps and guides you through what only you can do, such as signing in with your Apple ID.
[INSTALL.md](INSTALL.md) has every step, so you can also follow it yourself.

## Build

On a Mac with Xcode 27 and its iOS platform installed:

```sh
./build.sh   # makes build/geoport-unslop.ipa and build/geoport-unslop.app
./test.sh    # checks the route logic
```

## Mac

Open `build/geoport-unslop.app`. It uses `devicectl`, Apple's own tool from Xcode, so Xcode has to stay installed.

1. On the iPhone, turn on Developer Mode in Settings › Privacy & Security.
2. Connect the iPhone with a cable once, unlock it and trust the Mac. After that, Wi-Fi works too.

The iPhone needs no app, no VPN and no renewal for this. Bluetooth is not possible: iOS offers this service only over
cable and Wi-Fi. Quitting the app brings the real location back.

## iPhone

Needs iOS 27 or later.

### Install and renew

The IPA is unsigned. [iloader](https://github.com/nab138/iloader) signs it with your Apple ID and installs it over the cable, with
**Import IPA**.

| Signed with | Lasts |
|---|---|
| Free Apple ID | 7 days. Import the same IPA again to renew it. |
| Apple Developer Program, $99 a year | 1 year |

iOS 27 has no way to install an IPA forever. The ⋯ menu shows how long this copy still works.

[SideStore](https://sidestore.io) can renew it on the phone, without a Mac. Signing in to SideStore has failed for many people since
November 2026, with error -45063. Part 6 of [INSTALL.md](INSTALL.md) has the settings it needs.

### Set up, once

1. Turn on Developer Mode in Settings › Privacy & Security.
2. In the app, open the ⋯ menu and tap **Get Clash Mi**, then **Add loopback profile**. In Clash Mi, select
   `loopback.yaml` and turn the VPN on.
3. On Wi-Fi, tap **Pair this iPhone**. Then, in Settings › Privacy & Security › Developer Mode, tap **Pair with geoport-unslop**.

Changing the phone's passcode cancels the pairing. Use **Pair again** in the ⋯ menu.

### The VPN

iOS does not let an app reach its own phone's developer service directly. The loopback profile sends one address,
10.7.0.1, back to the phone. Everything else goes out as usual, and no VPN company is involved.

iOS allows one VPN at a time, so another VPN has to be off while you simulate. The app shows whether the loopback works.
Without Wi-Fi, turn on Airplane Mode while it connects, then turn it off.

The real location comes back when you tap **Stop**. If it does not, restart the phone.

## Who the apps talk to

- Apple: maps, search, and approving the developer disk image after each restart of the phone.
- [routing.openstreetmap.de](https://routing.openstreetmap.de): receives the stops of a route that follows streets.
- [overpass-api.de](https://overpass-api.de): receives the line of a route, if you turn on speed limits or traffic lights.

Speed limits and lights are only as complete as OpenStreetMap. Where a limit is missing, your chosen speed counts.

## Credits

The connection and pairing code on the iPhone is derived from [StikDebug](https://github.com/StikDebug/StikDebug), and uses the Rust
library [idevice](https://github.com/jkcoxson/idevice). Streets, speed limits and lights are © OpenStreetMap contributors.
Coastlines in the icon are from Natural Earth. Licensed under the [AGPL-3.0](LICENSE), like StikDebug.
