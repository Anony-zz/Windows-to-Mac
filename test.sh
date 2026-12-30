#!/bin/zsh
set -eu
cd "${0:A:h}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -warnings-as-errors -typecheck Sources/*.swift
xcrun swiftc -swift-version 5 Sources/Login.swift Tests/TestLogin.swift -o "$tmp/testLogin"
"$tmp/testLogin"
xcrun swiftc -swift-version 5 Sources/{Windows,Panel}.swift Tests/LayoutTest.swift -o "$tmp/testLayout"
"$tmp/testLayout"
xcrun swiftc -swift-version 5 Sources/Rules.swift Tests/WheelTest.swift -o "$tmp/testWheel"
"$tmp/testWheel"
xcrun swiftc -swift-version 5 Sources/Display.swift Tests/DisplayTest.swift -o "$tmp/testDisplay"
"$tmp/testDisplay"
xcrun swiftc -swift-version 5 Sources/{Presets,Input,Profile}.swift Tests/TestHabits.swift -o "$tmp/testHabits"
"$tmp/testHabits"
xcrun swiftc -swift-version 5 Sources/{Scroll,Screenshot}.swift Tests/ScrollTest.swift -o "$tmp/testScroll"
"$tmp/testScroll"
xcrun swiftc -swift-version 5 Sources/{FinderCut,FinderButtons,Wheel,Rules,Scroll}.swift Tests/FinderTest.swift -o "$tmp/testFinder"
"$tmp/testFinder"
xcrun swiftc -swift-version 5 Sources/Region.swift Tests/RegionTest.swift -o "$tmp/testRegion"
"$tmp/testRegion"
if [[ "${1:-}" == "--interactive" ]]; then
  xcrun swiftc -swift-version 5 -parse-as-library Tests/Fixture.swift -o "$tmp/Fixture"
  xcrun swiftc -swift-version 5 Sources/{HotKeys,Login,Panel,Switcher,Windows}.swift Tests/Integration.swift -o "$tmp/integration"
  mkdir -p "$tmp/run"
  cd "$tmp/run"
  "$tmp/integration"
fi
