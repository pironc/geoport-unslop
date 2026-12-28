# Unslop

Sets the location of your own iPhone, from the iPhone. Pick a place, tap Simulate, tap Stop.

No account, no licence, no limits, no version check, no analytics. The only server the simulation
needs is Apple's: iOS asks it to approve the developer disk image after each restart. Maps and search are Apple Maps.

Needs iOS 27 or later. Not affiliated with GeoPort.

## Build

On a Mac with Xcode 27 and its iOS platform installed:

```sh
./build.sh   # makes build/Unslop.ipa
./test.sh    # checks the coordinate parser
```

The IPA is unsigned. SideStore, AltStore or Xcode signs it with your Apple ID when you install it.

## How long it stays installed

| Signed with | Lasts |
|---|---|
| Free Apple ID | 7 days. SideStore can renew it on the phone before it expires. |
| Apple Developer Program, $99 a year | 1 year |

iOS 27 has no way to install an IPA forever.

## Set up, once

1. Turn on Developer Mode in Settings › Privacy & Security.
2. In the app, open the ⋯ menu and tap **Get Clash Mi**, then **Add loopback profile**. In Clash Mi, select
   `loopback.yaml` and turn the VPN on. iOS does not let an app reach its own developer service directly.
   This profile sends one address, 10.7.0.1, back to the phone. Everything else goes out as usual.
3. On Wi-Fi, tap **Pair this iPhone**. Then, in Settings › Privacy & Security › Developer Mode, tap **Pair with Unslop**.

Changing the phone's passcode cancels the pairing. Use **Pair again** in the ⋯ menu.

## Use

Tap the map, or search for a place or for coordinates like `43.238, 76.945`. Then tap **Simulate**.
Keep the VPN on. Without Wi-Fi, turn on Airplane Mode while it connects, then turn it off.

The real location comes back when you tap **Stop**. If it does not, restart the phone.

## Credits

The connection and pairing code is derived from [StikDebug](https://github.com/StikDebug/StikDebug), and uses the Rust library
[idevice](https://github.com/jkcoxson/idevice). Licensed under the [AGPL-3.0](LICENSE), like StikDebug.
