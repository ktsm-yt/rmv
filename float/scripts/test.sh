#!/bin/zsh
set -euo pipefail
setopt extended_glob

root="${0:A:h:h}"
work="$(mktemp -d)"
trap 'rm -rf "$work"; defaults delete page-load-tests 2>/dev/null || true' EXIT
binary="$work/homepage-store-tests"
xcrun swiftc "$root/Sources/HomepageStore.swift" "$root/Sources/NavigationRouting.swift" "$root/Sources/Zoom.swift" "$root/Sources/FloatSettings.swift" "$root/Sources/ShortcutStore.swift" "$root/Sources/GlobalHotKey.swift" "$root/Tests/HomepageStoreTests.swift" -o "$binary"
"$binary"

# The real app against a local site that refuses, hangs, or serves. Each case is its own process, and WebKit keeps its files under the temporary home.
pages="$work/page-load-tests"
xcrun swiftc "$root"/Sources/*.swift~*/RMVFloatMain.swift "$root/Tests/PageLoadTests.swift" -o "$pages"
pids=()
for scenario in window refuse hang; do
  mkdir "$work/$scenario"
  CFFIXED_USER_HOME="$work/$scenario" "$pages" "$scenario" & pids+=($!)
done
failed=0
for pid in $pids; do wait $pid || failed=1; done
exit $failed
