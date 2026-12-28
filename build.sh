#!/bin/sh
# Builds build/Unslop.ipa, unsigned: SideStore, AltStore or Xcode signs it at install time.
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

xcodebuild -quiet -project Unslop.xcodeproj -scheme Unslop -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath build/derived CODE_SIGNING_ALLOWED=NO build

rm -rf build/Payload build/Unslop.ipa && mkdir build/Payload
cp -R build/derived/Build/Products/Release-iphoneos/Unslop.app build/Payload/
(cd build && zip -qr Unslop.ipa Payload && rm -rf Payload)
ls -lh build/Unslop.ipa
