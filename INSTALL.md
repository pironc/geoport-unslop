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

## 3. The loopback VPN

An iPhone app cannot reach its own phone's developer service without it. No traffic goes to a VPN company, and it is free.
iOS allows one VPN at a time: if the person uses another one, tell them it has to be off while they simulate.
An ordinary VPN cannot replace this one.

**Person:** installs [Clash Mi](https://apps.apple.com/app/clash-mi/id6744321968) on the iPhone, opens it once, and keeps the phone unlocked.

**You:** send it the profile over the cable.

```sh
xcrun devicectl device process launch --device "<name of the iPhone>" --payload-url \
    'clashmi://install-config?url=https%3A%2F%2Fraw.githubusercontent.com%2FStikDebug%2FStikDebug%2Fa70698fb4d720c8dfcbe98b444e28ebfb8fe2b36%2Floopback.yaml&name=loopback.yaml' \
    com.nebula.clashmi
```

**Person:** accepts the profile, selects **loopback.yaml**, turns the VPN on and allows it.

## 4. The iPhone app

It needs iOS 27 or later. iloader signs it with the person's Apple ID and installs it over the cable.
With a free Apple ID it works for 7 days, and three such apps are allowed at a time.

**You:** get iloader. It is only official from this address.

```sh
curl -fL -o ~/Downloads/iloader.dmg https://github.com/nab138/iloader/releases/latest/download/iloader-darwin-universal.dmg
open ~/Downloads/iloader.dmg
open -R build/geoport-unslop.ipa
```

**Person:**

1. Drags iloader to Applications, opens it and signs in with their Apple ID.
2. Selects the iPhone, clicks **Import IPA** and chooses `geoport-unslop.ipa`, which Finder now shows.
3. On the iPhone: Settings › General › VPN & Device Management › their Apple ID › **Trust**.

**You:** check that it is there.

```sh
xcrun devicectl device info apps --device "<name of the iPhone>" | grep -i geoport-unslop
```

## 5. Pair the iPhone app

**Person**, on the iPhone, with Wi-Fi and Clash Mi on:

1. Opens geoport-unslop, allows local network access, and chooses **While Using the App** for location.
2. Taps **Pair this iPhone**. Then, in Settings › Privacy & Security › Developer Mode, taps **Pair with geoport-unslop**.
3. Checks that the app shows a green **Ready**, chooses a place, taps **Simulate**, and later **Stop**.

## 6. Renew without the Mac (optional)

SideStore can renew the app on the phone. Signing in to it has failed for many people since November 2026, with
`ADI native error -45063`. Tell the person this first, and only go on if they want to try.
[This guide](https://github.com/SideStore/SideStore/issues/1790) follows the problem. It comes from a user, not from SideStore,
and changes the sign-in server and the device details sent to Apple, so do not apply it without asking.

**Person:**

1. In iloader, clicks **Install SideStore (Stable)**.
2. In SideStore › Settings › Connection Config, turns **Use Local VPN** off, sets **Device IP** to `10.7.0.1`, leaves the port empty
   and taps **Confirm**. Then closes SideStore completely and opens it again. SideStore does not recognise Clash Mi as a VPN, so without this
   it fails with `DeviceEndpointNotInitialized`.
3. Signs in with the same Apple ID as in iloader.

**You:** once that worked, put the IPA into SideStore's folder. Its bundle identifier can have a suffix.

```sh
xcrun devicectl device info apps --device "<name of the iPhone>" | grep -i sidestore
xcrun devicectl device copy to --device "<name of the iPhone>" \
    --domain-type appDataContainer --domain-identifier "<bundle identifier of SideStore>" \
    --source build/geoport-unslop.ipa --destination Documents/geoport-unslop.ipa
```

**Person:** in SideStore › **My Apps**, taps **+** and chooses `geoport-unslop.ipa`, under On My iPhone › SideStore.

## 7. Tell the person

- What is installed and what is not, and any step that did not work.
- The iPhone app stops opening after 7 days. To renew it, connect the cable and import the same IPA in iloader again,
  or tap the days counter in SideStore › My Apps if part 6 worked.
- After a restart of the iPhone, the first simulation needs internet and takes longer.
- The Mac app never expires, but it needs Xcode to stay installed.
