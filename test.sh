#!/bin/sh
# Checks the route logic on the Mac.
set -e
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc App/Route.swift tests/main.swift -o build/tests
build/tests
