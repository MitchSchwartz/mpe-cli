#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2016
# `jack` picks its DAC with the appliance's own virtual-card predicate, sourced
# from the appliance repo, never a list of its own. A stub repo whose predicate
# calls an ordinary card virtual proves the delegation: the snippet must skip it.
# The stub cards are made-up names so this file holds no copy of the real list.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MPE_CLI_NAME="mpe"
source "$ROOT/lib/config.sh"
source "$ROOT/commands/jack.sh"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/repo/scripts/lib" "$work/bin"
cat > "$work/bin/aplay" <<'APLAY'
#!/bin/sh
cat <<'OUT'
**** List of PLAYBACK Hardware Devices ****
card 0: VirtA [Virtual A], device 0: PCM [PCM]
card 0: VirtA [Virtual A], device 1: PCM [PCM]
card 1: VirtB0 [Virtual B], device 0: PCM [PCM]
card 2: Play3 [Play3], device 0: USB Audio [USB Audio]
card 3: Scarlett [Scarlett 4i4], device 0: USB Audio [USB Audio]
OUT
APLAY
chmod +x "$work/bin/aplay"

export PI_MPE_MODULE="$work/repo"
fail=0
pick() {  # $1: the stub predicate's case patterns for "virtual"
    printf 'mpe_card_is_virtual() { case "$1" in %s) return 0 ;; *) return 1 ;; esac; }\n' "$1" \
        > "$work/repo/scripts/lib/audio-engine.sh"
    PATH="$work/bin:$PATH" bash -c "$(mpe_jack_detect_snippet)"$'\n_jack_pick_dac'
}
check() {
    if [ "$3" != "$2" ]; then
        echo "FAIL $1: expected '$2' got '$3'" >&2
        fail=1
    fi
}

check "cards the appliance calls virtual are skipped" "hw:2" "$(pick 'VirtA|VirtB*')"
check "an ordinary card the appliance calls virtual is skipped too" "hw:3" "$(pick 'VirtA|VirtB*|Play3')"
check "no list of its own: a card the appliance does not call virtual is taken" "hw:0" "$(pick 'Nothing')"

rm "$work/repo/scripts/lib/audio-engine.sh"
if PATH="$work/bin:$PATH" bash -c "$(mpe_jack_detect_snippet)" 2>/dev/null; then
    echo "FAIL a missing appliance library must stop the command" >&2
    fail=1
fi

[ "$fail" = 0 ] && echo "test_jack_detect: ok"
exit "$fail"
