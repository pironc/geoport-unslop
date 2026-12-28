# Install guide for an AI agent

You are installing geoport-unslop for the person you work for: an app on their Mac, and one on their iPhone.
The iPhone is connected to the Mac with a cable. The [README](README.md) explains what the apps do.

## Rules

- Do the steps marked **You** yourself. For the steps marked **Person**, say exactly what to tap, then wait until they say it is done.
- Check each step before you start the next one. If a check fails, say what failed and show the error. Do not skip it.
- Never ask for an Apple ID, password or verification code. The person types those into iloader or SideStore.
- Do not change the iPhone's location yourself. The person does that in the app.
- Ask before you install anything that is not named here, delete files, or remove another app from the iPhone.
- If the person only wants the Mac app, stop after part 2.

## 1. Check the Mac

**You:**

```sh
sw_vers -productVersion                       # 27 or later
xcodebuild -version                           # Xcode 27 or later
xcodebuild -checkFirstLaunchStatus; echo $?   # 0
xcodebuild -showsdks | grep iphoneos          # one line
ls /Library/Developer/DeveloperDiskImages/iOS_DDI/Restore/BuildManifest.plist
```

- No Xcode: **Person** installs it from the App Store and opens it once. It is a large download.
- Status is not 0, or the last file is missing: **Person** runs `sudo xcodebuild -runFirstLaunch`, because it asks for the Mac's password.
- No `iphoneos` line: run `xcodebuild -downloadPlatform iOS`. This is large too, so say so first.

## 2. The Mac app

**You:** build both apps from the folder of this repository.

```sh
./test.sh     # prints: ok
./build.sh    # ends with build/geoport-unslop.app and build/geoport-unslop.ipa
```

**You:** find the iPhone.

```sh
xcrun devicectl list devices
xcrun devicectl list devices --json-output - 2>/dev/null | grep -E '"(developerModeStatus|osVersionNumber|transportType)"'
```

- Not listed, or not paired: **Person** unlocks the iPhone, taps **Trust** and enters the passcode.
- Developer Mode is not `enabled`: **Person** turns it on in Settings › Privacy & Security › Developer Mode. The iPhone restarts,
  then asks once more. If the option is missing, it appears after Xcode has seen the iPhone: open Xcode › Window › Devices and Simulators.

**You:** install and open it. If an older copy is running, quit it first.

```sh
ditto build/geoport-unslop.app /Applications/geoport-unslop.app
open /Applications/geoport-unslop.app
```

**Person:** checks that the app shows a green check with the name of the iPhone, clicks the map, then **Simulate**, looks at
Apple Maps on the iPhone, then clicks **Stop**.

The Mac app is finished. It needs no VPN and no renewal, and it also works over Wi-Fi.

## 3. SideStore on the iPhone

The iPhone app needs iOS 27 or later. SideStore signs it with the person's Apple ID, and renews it every 7 days on the phone.
A free Apple ID allows three such apps at a time, and SideStore is one of them.

**You:** skip this part if SideStore is already there:

```sh
xcrun devicectl device info apps --device "<name of the iPhone>" | grep -i sidestore
```

**You:** get iloader, the tool that installs SideStore. It is only official from this address.

```sh
curl -fL -o ~/Downloads/iloader.dmg https://github.com/nab138/iloader/releases/latest/download/iloader-darwin-universal.dmg
open ~/Downloads/iloader.dmg
```

**Person:**

1. Drags iloader to Applications, opens it and signs in with their Apple ID.
2. Selects the iPhone, then **Install SideStore (Stable)**.
3. On the iPhone: Settings › General › VPN & Device Management › their Apple ID › **Trust**.

**You:** run the check above again. SideStore must be listed now.

## 4. The loopback VPN

An iPhone app cannot reach its own phone's developer service without it. No traffic goes to a VPN company.
iOS allows one VPN at a time: if the person uses another one, tell them it has to be off while they simulate, install or renew.

**Person**, on the iPhone:

1. Installs [Clash Mi](https://apps.apple.com/app/clash-mi/id6744321968), which is free.
2. Opens this link in Safari to add the profile:
   `clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Fa70698fb4d720c8dfcbe98b444e28ebfb8fe2b36%2Floopback.yaml&name=loopback.yaml`
3. Selects **loopback.yaml** in Clash Mi, turns the VPN on and allows it.
4. Opens SideStore, allows local network access and signs in with the same Apple ID.

SideStore's own guide uses WireGuard instead. If SideStore reports a VPN or connection problem with Clash Mi,
follow <https://docs.sidestore.io/docs/installation/install> for SideStore. geoport-unslop itself still needs Clash Mi to simulate.

## 5. The iPhone app

**You:** put the IPA into SideStore's folder. Take the full bundle identifier from the check in part 3. It can have a suffix.

```sh
xcrun devicectl device copy to --device "<name of the iPhone>" \
    --domain-type appDataContainer --domain-identifier "<bundle identifier of SideStore>" \
    --source build/geoport-unslop.ipa --destination Documents/geoport-unslop.ipa
```

If that fails, run `open -R build/geoport-unslop.ipa`, and the **Person** sends the file to the iPhone with AirDrop and saves it to Files.

**Person**, on the iPhone:

1. In SideStore, opens **My Apps**, taps **+** and chooses `geoport-unslop.ipa`, under On My iPhone › SideStore.
2. Opens geoport-unslop and allows local network and location access.
3. On Wi-Fi, taps **Pair this iPhone**. Then, in Settings › Privacy & Security › Developer Mode, taps **Pair with geoport-unslop**.
4. Checks that the app shows a green **Ready**, chooses a place, taps **Simulate**, and later **Stop**.

## 6. Tell the person

- What is installed and what is not, and any step that did not work.
- SideStore renews the app in the background. By hand: SideStore › My Apps › tap the days counter, with Clash Mi on.
  If the 7 days pass without a renewal, the app no longer opens until it is renewed.
- After a restart of the iPhone, the first simulation needs internet and takes longer.
