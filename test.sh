#!/bin/bash
set -eu
cd "$(dirname "$0")"
/bin/bash Tests/InstallLinks.sh
mkdir -p .build
xcrun swiftc -module-cache-path .build/modules -swift-version 6 -target arm64-apple-macos26.0 -D TESTING Sources/*.swift Tests/*.swift -o .build/smoke
.build/smoke "$@"
