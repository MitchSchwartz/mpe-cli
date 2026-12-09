#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016
# `jack stop` puts back exactly the looper units that were running before `jack start`,
# by their current names. A looper the owner switched off stays off. The device side runs
# locally here against stub systemctl/sudo/pkill, so the test records every unit it touches.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MPE_CLI_NAME="mpe"
source "$ROOT/lib/config.sh"
source "$ROOT/commands/jack.sh"
mpe_cli_require_config() { :; }
mpe_cli_ssh() { bash -s; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin"
printf '#!/bin/sh\nexec "$@"\n' > "$work/bin/sudo"
printf '#!/bin/sh\nexit 0\n' > "$work/bin/pkill"
printf '#!/bin/sh\nexit 0\n' > "$work/bin/sleep"
printf '#!/bin/sh\nexit 1\n' > "$work/bin/pgrep"
printf '#!/bin/sh\necho "$@" >> "$CALLS"\n' > "$work/bin/systemctl"
chmod +x "$work/bin/"*

run_stop() { # $1 = prior-state contents
    export HOME="$work/home" CALLS="$work/calls"
    rm -rf "$HOME"; mkdir -p "$HOME/.cache/mpe-jack"; : > "$CALLS"
    printf '%s' "$1" > "$HOME/.cache/mpe-jack/prior-state"
    PATH="$work/bin:$PATH" cmd_jack_stop >/dev/null 2>&1 || true
    grep '^start ' "$CALLS" | sort | tr '\n' ';'
}

fail=0
check() { [ "$2" = "$3" ] || { echo "FAIL $1: wanted [$2] got [$3]" >&2; fail=1; }; }

check "both units were running: both come back" \
    "start mpe-looper-session.service;start mpe-sooperlooper.service;start surge-xt-cli.service;" \
    "$(run_stop $'active mpe-sooperlooper.service\nactive mpe-looper-session.service\n')"
check "looper switched off: only Surge comes back" \
    "start surge-xt-cli.service;" "$(run_stop '')"
check "the retired unit name is never started" "" \
    "$(run_stop $'active mpe-looper.service\n' | grep -o 'start mpe-looper.service;' || true)"

[ "$fail" = 0 ] && echo "test_jack_looper_units: ok"
exit "$fail"
