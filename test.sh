#!/bin/bash
set -eu
cd "$(dirname "$0")"
mkdir -p .build
xcrun swiftc -module-cache-path .build/modules -swift-version 6 -target arm64-apple-macos26.0 -D TESTING Sources/*.swift Tests/Smoke.swift -o .build/smoke
.build/smoke "$@"
