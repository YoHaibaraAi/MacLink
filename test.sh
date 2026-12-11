#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
xcrun swiftc -swift-version 5 Sources/Transport.swift Sources/Probe.swift Sources/Input.swift Sources/PointerSurface.swift Sources/Sharing.swift Sources/Displays.swift Sources/Companion.swift Sources/Services.swift Tests/*.swift -o build/MacLinkSmoke
build/MacLinkSmoke "$@"
