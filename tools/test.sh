#!/bin/bash
# No-GUI tests (any Mac with the Command Line Tools). Usage: tools/test.sh
set -euo pipefail
A="$(builtin cd "$(dirname "$0")/.." && pwd)"; OUT="${TMPDIR:-/tmp}/sw1tests"; mkdir -p "$OUT"
S="$A/Sources"
# the machine model, shared by most test binaries (Config.swift uses Log from Util.swift)
CORE=("$S/Util.swift" "$S/Config.swift" "$S/Store.swift" "$S/Model.swift" "$S/Peek.swift" "$S/Tmux.swift" "$S/Context.swift" "$S/Summary.swift")
SEARCH=("$S/SearchSource.swift" "$S/Search.swift")
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "${CORE[@]}" "$A/tests/tests.swift" -o "$OUT/tests"
"$OUT/tests" "$A/Resources/schema.sql"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "$S/Util.swift" "$S/Config.swift" "$A/tests/config_tests.swift" -o "$OUT/config_tests"
"$OUT/config_tests"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "$S/RoomMath.swift" "$A/tests/room_tests.swift" -o "$OUT/room_tests"
"$OUT/room_tests"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "$S/Util.swift" "$S/Config.swift" "$S/Front.swift" "$A/tests/front_tests.swift" -o "$OUT/front_tests"
"$OUT/front_tests"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "$S/Util.swift" "$S/GhosttyScript.swift" "$A/tests/script_tests.swift" -o "$OUT/script_tests"
"$OUT/script_tests"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "${CORE[@]}" "${SEARCH[@]}" "$S/Highlight.swift" "$A/tests/search_tests.swift" -o "$OUT/search_tests" && "$OUT/search_tests"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "${CORE[@]}" "${SEARCH[@]}" "$S/Closed.swift" "$S/Reopen.swift" "$S/GhosttyScript.swift" "$A/tests/closed_tests.swift" -o "$OUT/closed_tests" && "$OUT/closed_tests"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "${CORE[@]}" "${SEARCH[@]}" "$S/Closed.swift" "$S/Reopen.swift" "$S/GhosttyScript.swift" "$S/WrapUp.swift" "$A/tests/wrap_tests.swift" -o "$OUT/wrap_tests" && "$OUT/wrap_tests" "$A/Resources/schema.sql"
/usr/bin/swiftc -O -swift-version 5 -parse-as-library "${CORE[@]}" "$S/Theme.swift" "$A/tests/theme_tests.swift" -o "$OUT/theme_tests" && "$OUT/theme_tests" "$A/ui/themes"
echo "all tests passed"
