#!/bin/sh
# Checks the coordinate parser on the Mac.
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc App/Coordinate.swift tests/main.swift -o build/tests
build/tests
