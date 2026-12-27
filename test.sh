#!/bin/bash
set -eu
cd "$(dirname "$0")"
source Resources/setup.sh
select_kiri_toolchain || { echo "Kiri needs Swift 6 and the macOS 26 SDK or newer." >&2; exit 1; }
/bin/bash Tests/InstallLinks.sh
mkdir -p .build
xcrun swiftc -module-cache-path .build/modules -swift-version 6 -target arm64-apple-macos26.0 -D TESTING Sources/*.swift Tests/*.swift -o .build/smoke
.build/smoke "$@"
