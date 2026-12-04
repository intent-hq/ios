#!/usr/bin/env bash
set -euo pipefail

# GITHUB_TOKEN cannot read repository runner status. RUNNER_STATUS_TOKEN needs
# only Administration: read for this repository. When it is unavailable (for
# example on a fork PR), use a WarpBuild Mac.
hosted='"warp-macos-26-arm64-6x"'
local_runner='["self-hosted","macOS","ARM64","intent-ios"]'
pool_label=${RUNNER_POOL_LABEL:-intent-ios}
preferred_runner=$(jq -cn --arg pool "$pool_label" '["self-hosted","macOS","ARM64",$pool]')
selected="$hosted"
reserved='[]'
if [ -n "${RUNNER_RESERVATIONS_FILE:-}" ] && [ -f "$RUNNER_RESERVATIONS_FILE" ]; then
  reserved=$(cat "$RUNNER_RESERVATIONS_FILE")
fi
# EXCLUDED_RUNNERS lists exact runner names, separated by spaces or commas, that
# this selection must not use. They stay unreserved, so other selections can
# still use them.
excluded=$(jq -cn --arg names "${EXCLUDED_RUNNERS:-}" '[$names | scan("[^, ]+")]')
if [ "$excluded" != '[]' ]; then
  echo "::notice::Not selecting excluded runners: $(jq -r 'join(", ")' <<< "$excluded")"
fi

available_runner() {
  jq -er --argjson required "$1" --argjson reserved "$reserved" --argjson excluded "$excluded" '
    .runners as $fleet |
    first($fleet[] |
      select(.status == "online" and .busy == false) |
      select(($required - [.labels[].name]) | length == 0) |
      select(.name as $name | $reserved | index($name) | not) |
      select(.name as $name | $excluded | index($name) | not) |
      select((.id | type) == "number" and .id > 0) |
      ("intent-ios-runner-" + (.id | tostring)) as $routing |
      select(any(.labels[]; .name == $routing)) |
      select([$fleet[] | select(any(.labels[]; .name == $routing))] | length == 1) |
      {name, runsOn: ($required + [$routing])})
  ' "$response"
}

if [ "${FORCE_HOSTED:-}" = 1 ]; then
  echo '::notice::FORCE_HOSTED is set; using WarpBuild warp-macos-26-arm64-6x'
elif [ -z "${RUNNER_STATUS_TOKEN:-}" ]; then
  echo '::notice::RUNNER_STATUS_TOKEN is unavailable; using WarpBuild warp-macos-26-arm64-6x'
else
  response=$(mktemp)
  trap 'rm -f "$response"' EXIT
  if curl -fsS --connect-timeout 10 --max-time 20 \
      -H 'Accept: application/vnd.github+json' \
      -H "Authorization: Bearer $RUNNER_STATUS_TOKEN" \
      "https://api.github.com/repos/$GITHUB_REPOSITORY/actions/runners?per_page=100" \
      -o "$response"; then
    if available=$(available_runner "$preferred_runner"); then
      selected="$preferred_runner"
      echo "::notice::A matching Mac is online and idle; using the $pool_label runner pool"
    elif [ "$pool_label" != intent-ios ] && available=$(available_runner "$local_runner"); then
      selected="$local_runner"
      echo '::notice::Build pool unavailable; using the intent-ios runner pool'
    else
      echo '::notice::No unallocated matching Mac is online and idle; using WarpBuild warp-macos-26-arm64-6x'
    fi
  else
    echo '::warning::Could not check local Mac status; using WarpBuild warp-macos-26-arm64-6x'
  fi
fi

if [ "$selected" != "$hosted" ]; then
  selected=$(jq -c '.runsOn' <<< "$available")
  if [ -n "${RUNNER_RESERVATIONS_FILE:-}" ]; then
    jq -cn --argjson reserved "$reserved" --argjson allocated "$available" \
      '$reserved + [$allocated.name]' > "$RUNNER_RESERVATIONS_FILE"
  fi
fi

echo "runs-on=$selected" >> "$GITHUB_OUTPUT"
