#!/usr/bin/env bash
# Regression checks for scripts/periphery-assign-only.sh. A fake `periphery`
# on PATH stands in for the real tool, so this runs anywhere bash and python3
# do and never builds or scans the project.
set -euo pipefail

readonly SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly CHECK="$SCRIPT_DIR/periphery-assign-only.sh"
readonly TEMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/intent-periphery-assign-only.XXXXXX")"
readonly FAKE_BIN="$TEMP_ROOT/bin"
readonly DERIVED="$TEMP_ROOT/derived"
readonly SCAN_LOG="$TEMP_ROOT/scan.log"
trap 'rm -rf -- "$TEMP_ROOT"' EXIT

fail() {
  echo "error: $*" >&2
  exit 1
}

assert_contains() {
  local text=$1 expected=$2
  grep -Fq -- "$expected" <<< "$text" || fail "expected output to contain: $expected (got: $text)"
}

mkdir -p "$FAKE_BIN" "$DERIVED/Index.noindex/DataStore"
cat > "$FAKE_BIN/periphery" <<'FAKE'
#!/usr/bin/env bash
case "${1:-}" in
  version)
    echo "${FAKE_PERIPHERY_VERSION-3.8.0}"
    ;;
  scan)
    echo "scan $*" >> "$FAKE_SCAN_LOG"
    [ "${FAKE_SCAN_STATUS:-0}" -eq 0 ] || { echo "error: fake scan failed" >&2; exit "$FAKE_SCAN_STATUS"; }
    echo "${FAKE_SCAN_JSON:-[]}"
    ;;
  *)
    exit 64
    ;;
esac
FAKE
chmod +x "$FAKE_BIN/periphery"

run_check() {
  : > "$SCAN_LOG"
  set +e
  output=$(PATH="$FAKE_BIN:$PATH" FAKE_SCAN_LOG="$SCAN_LOG" DERIVED_DATA_DIR="$DERIVED" "$CHECK" "$@" 2>&1)
  status=$?
  set -e
}

assert_no_scan() {
  [ ! -s "$SCAN_LOG" ] || fail "$1 must not start a scan"
}

readonly UNUSED_ONLY='[{"hints":["unused"],"location":"Intent/A.swift:1:1","name":"a"}]'
readonly ASSIGN_ONLY='[{"hints":["unused"],"location":"Intent/A.swift:1:1","name":"a"},{"hints":["assignOnlyProperty"],"location":"Intent/B.swift:7:9","name":"flag"}]'

FAKE_PERIPHERY_VERSION=2.21.2 run_check
[ "$status" -eq 2 ] || fail "Periphery 2 exited $status instead of 2"
assert_contains "$output" "Periphery 3 or newer"
assert_contains "$output" "2.21.2"
assert_no_scan "an unsupported Periphery"

FAKE_PERIPHERY_VERSION="" run_check
[ "$status" -eq 2 ] || fail "an unreadable version exited $status instead of 2"
assert_contains "$output" "Periphery 3 or newer"
assert_no_scan "an unreadable Periphery version"

FAKE_SCAN_STATUS=1 run_check
[ "$status" -eq 2 ] || fail "a failed scan exited $status instead of 2"
assert_contains "$output" "periphery scan failed"

FAKE_SCAN_STATUS=1 run_check --write-baseline
[ "$status" -eq 2 ] || fail "a failed baseline scan exited $status instead of 2"
assert_contains "$output" "periphery scan failed"

FAKE_SCAN_JSON=$UNUSED_ONLY run_check
[ "$status" -eq 0 ] || fail "a scan without assign-only findings exited $status instead of 0: $output"
assert_contains "$output" "no new assign-only properties"

FAKE_SCAN_JSON=$ASSIGN_ONLY run_check
[ "$status" -eq 1 ] || fail "a new assign-only property exited $status instead of 1"
assert_contains "$output" "Intent/B.swift:7:9: warning: 'flag' is assigned but never read"
assert_contains "$output" "1 new assign-only property"

run_check --write-baseline
[ "$status" -eq 0 ] || fail "--write-baseline exited $status instead of 0: $output"
grep -Fq -- "--write-baseline" "$SCAN_LOG" || fail "--write-baseline did not reach the scan"

set +e
output=$(env -u DERIVED_DATA_DIR PATH="$FAKE_BIN:$PATH" FAKE_SCAN_LOG="$SCAN_LOG" "$CHECK" 2>&1 < /dev/null)
status=$?
set -e
[ "$status" -eq 2 ] || fail "a missing DERIVED_DATA_DIR exited $status instead of 2"
assert_contains "$output" "DERIVED_DATA_DIR"

echo "periphery-assign-only tests passed"
