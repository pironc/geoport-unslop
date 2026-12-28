#!/bin/sh
# Builds build/geoport-unslop.ipa for the iPhone and build/geoport-unslop.app for the Mac.
# The IPA is unsigned: SideStore, AltStore or Xcode signs it at install time.
# Needs Xcode 27 with the iOS platform installed.
set -e
cd "$(dirname "$0")"
mkdir -p vendor build

# The Rust library that talks to the iPhone (https://github.com/jkcoxson/idevice), as built by StikDebug.
source=https://raw.githubusercontent.com/StikDebug/StikDebug/a70698fb4d720c8dfcbe98b444e28ebfb8fe2b36/StikDebug/idevice
for file in libidevice_ffi.a idevice.h module.modulemap; do
    [ -f "vendor/$file" ] || { curl -fL --progress-bar -o "vendor/$file.part" "$source/$file" && mv "vendor/$file.part" "vendor/$file"; }
done
(cd vendor && shasum -a 256 -c ../vendor.sha256)

# Apple's developer disk image, from the Xcode on this Mac.
if [ ! -d vendor/DDI ]; then
    ddi=/Library/Developer/DeveloperDiskImages/iOS_DDI/Restore
    image=$(basename "$ddi"/Firmware/*.root_hash .root_hash)
    rm -rf vendor/DDI.part && mkdir -p vendor/DDI.part/Firmware
    cp "$ddi/BuildManifest.plist" "$ddi/$image" vendor/DDI.part/
    cp "$ddi/Firmware/$image".* vendor/DDI.part/Firmware/
    mv vendor/DDI.part vendor/DDI
fi

build() {
    xcodebuild -quiet -project geoport-unslop.xcodeproj -scheme geoport-unslop -configuration Release \
        -destination "generic/platform=$1" -derivedDataPath "build/derived-$1" $2 build
}
build iOS CODE_SIGNING_ALLOWED=NO & ios=$!
build macOS & mac=$!
wait $ios
wait $mac

rm -rf build/Payload build/geoport-unslop.ipa build/geoport-unslop.app
mkdir build/Payload
cp -R build/derived-iOS/Build/Products/Release-iphoneos/geoport-unslop.app build/Payload/
(cd build && zip -qr geoport-unslop.ipa Payload && rm -rf Payload)
cp -R build/derived-macOS/Build/Products/Release/geoport-unslop.app build/
ls -d build/geoport-unslop.*
