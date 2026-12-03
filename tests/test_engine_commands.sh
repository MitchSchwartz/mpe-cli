#!/usr/bin/env bash
# shellcheck disable=SC1091
# The owner's engine switch from the laptop: what each verb sends to the
# appliance. Nothing here talks to a host; the SSH wrappers are replaced by
# functions that record the script they were given.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MPE_CLI_ROOT="$ROOT"
MPE_CLI_NAME="mpe"
PI_USER="pi-user"
PI_HOST="pi-host"

fail=0
SENT=""
mpe_cli_require_config() { :; }
mpe_cli_remote_repo() { printf '%s' '~/MPE-Module'; }
mpe_cli_ssh() { SENT="$*"; }
# STUB_OUT is what the appliance would print: the authority's verdict line.
STUB_OUT=""
mpe_cli_remote_bash() { SENT="$1"; [ -z "$STUB_OUT" ] || printf '%s\n' "$STUB_OUT"; }
export -f mpe_cli_require_config mpe_cli_remote_repo mpe_cli_ssh mpe_cli_remote_bash 2>/dev/null || true

source "$ROOT/lib/repo.sh"
source "$ROOT/commands/looper.sh"
source "$ROOT/commands/sampler.sh"
source "$ROOT/commands/restart.sh"

expect_sent() {
    local label="$1" needle="$2"
    case "$SENT" in *"$needle"*) ;; *)
        echo "FAIL $label: expected '$needle' in: $SENT" >&2
        fail=1
        ;;
    esac
}
expect_not_sent() {
    local label="$1" needle="$2"
    case "$SENT" in *"$needle"*)
        echo "FAIL $label: did not expect '$needle' in: $SENT" >&2
        fail=1
        ;;
    esac
}
# Runs in a subshell: a refusal exits.
refuses() {
    local label="$1"
    shift
    if ( "$@" ) >/dev/null 2>&1; then
        echo "FAIL $label: expected a refusal" >&2
        fail=1
    fi
}

# --- looper on|off|status, sampler on|off|status -----------------------------
STUB_OUT="engine=looper decision=run reason=switched on by owner"
SENT=""; cmd_looper on >/dev/null
expect_sent "looper on" "python3 -I patch_browser/engine_switch.py apply looper on"
STUB_OUT="engine=looper decision=off-owner reason=switched off by owner"
SENT=""; cmd_looper off >/dev/null
expect_sent "looper off" "engine_switch.py apply looper off"
expect_sent "the verdict is asked after the units moved" "engine_switch.py check looper"
SENT=""; cmd_looper status >/dev/null
expect_sent "looper status" "engine_switch.py show"
expect_not_sent "status changes nothing" "apply"
STUB_OUT="engine=sampler decision=run reason=on by default (no owner choice)"
SENT=""; cmd_sampler on >/dev/null
expect_sent "sampler on" "engine_switch.py apply sampler on"
STUB_OUT="engine=sampler decision=off-owner reason=switched off by owner"
SENT=""; cmd_sampler off >/dev/null
expect_sent "sampler off" "engine_switch.py apply sampler off"
SENT=""; cmd_sampler status >/dev/null
expect_sent "sampler status" "engine_switch.py show"

# A verb that did not take effect is not reported as done: the appliance's own
# verdict after the units moved decides what is printed and the exit status.
STUB_OUT="engine=sampler decision=off-unprovisioned reason=not provisioned on this unit"
out="$( ( cmd_sampler on ) 2>&1 )" && { echo "FAIL: sampler on succeeded though the unit has no sampler" >&2; fail=1; }
case "$out" in *"switched on"*) echo "FAIL: printed success for a sampler that cannot run: $out" >&2; fail=1 ;; esac
STUB_OUT="engine=looper decision=run reason=switched on by owner"
out="$( ( cmd_looper off ) 2>&1 )" && { echo "FAIL: looper off succeeded though the appliance says run" >&2; fail=1; }
STUB_OUT=""

# Enum words only: nothing from argv reaches the appliance's shell.
refuses "looper rejects a free-form word" mpe_cli_engine_switch looper 'on; reboot'
refuses "sampler rejects a free-form word" cmd_sampler 'off; reboot'
refuses "engine is an enum" mpe_cli_engine_switch 'looper;x' on
refuses "sampler needs a verb" cmd_sampler

# --- the guard commands keep their name and are not the owner's switch -------
msg="$(mpe_cli_ssh() { SENT="$*"; }; cmd_looper_enable)"
case "$msg" in *"guard=on"*"not the owner's switch"*) ;; *)
    echo "FAIL: looper enable must say it is the guard: $msg" >&2; fail=1 ;;
esac

# --- restart looper is a real unit, through the session script ----------------
SENT=""; cmd_restart looper >/dev/null
expect_sent "restart looper" "restart-looper-session.sh"
expect_not_sent "restart looper" "mpe-looper.service"
SENT=""; cmd_looper restart >/dev/null
expect_sent "looper restart" "restart-looper-session.sh"

# --- bypass starters defer to systemd, and refuse when the looper is off ------
SENT=""; cmd_looper sl-watchdog start >/dev/null
expect_sent "watchdog start defers" "systemctl cat sl-watchdog.service"
expect_sent "watchdog start defers" "sudo -n systemctl start sl-watchdog.service"
SENT=""; cmd_looper sl-watchdog restart >/dev/null
expect_sent "watchdog restart defers" "sudo -n systemctl restart sl-watchdog.service"
SENT=""; cmd_looper sl-bench start >/dev/null
expect_sent "bench refuses when off" "looper_off"
expect_sent "bench refuses when off" "switched off"
expect_sent "bench refuses when off" "exit 3"
expect_sent "bench defers" "scripts/restart-looper-session.sh"
SENT=""; cmd_looper sl-bench stop >/dev/null
expect_sent "bench stop defers" "sudo -n systemctl stop mpe-looper-session.service"

# The remote guard asks the appliance repo's own one-shot reader and is
# fail-open: a checkout without it, or any error, is "not off".
guard="$(mpe_cli_remote_looper_off_function)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
( cd "$tmp" && eval "$guard" && ! looper_off ) || { echo "FAIL: guard must be fail-open without the reader" >&2; fail=1; }
mkdir -p "$tmp/scripts/lib"
printf 'mpe_engine_switched_off() { [ "$1" = looper ] && [ "$(cat answer)" = off ]; }\n' > "$tmp/scripts/lib/engine-switch-check.sh"
echo off > "$tmp/answer"
( cd "$tmp" && eval "$guard" && looper_off ) || { echo "FAIL: the reader's off is off" >&2; fail=1; }
echo on > "$tmp/answer"
( cd "$tmp" && eval "$guard" && ! looper_off ) || { echo "FAIL: the reader's on is not off" >&2; fail=1; }
printf 'this is not shell (\n' > "$tmp/scripts/lib/engine-switch-check.sh"
( cd "$tmp" && eval "$guard" && ! looper_off ) 2>/dev/null || { echo "FAIL: a broken reader is not off" >&2; fail=1; }
if grep -n 'sys.exit(10)\|-eq 10\|engine_switch.py check' "$ROOT/lib/engine_switch.sh" | grep -v '^[0-9]*:[[:space:]]*#' | grep -v 'printf'; then
    echo "FAIL: the remote guard must not restate how the authority answers" >&2
    fail=1
fi

# The refusal itself, run: the script sent for `sl-bench start`, executed
# against a fake appliance whose repo reader says off, then on.
run_bench_script() {
    local answer="$1" home
    home="$(mktemp -d)"
    mkdir -p "$home/MPE-Module/scripts/lib" "$home/bin"
    printf 'mpe_engine_switched_off() { [ "%s" = off ]; }\n' "$answer" > "$home/MPE-Module/scripts/lib/engine-switch-check.sh"
    printf '#!/bin/sh\necho STARTED-SESSION\n' > "$home/MPE-Module/scripts/restart-looper-session.sh"
    for tool in git sleep pkill; do printf '#!/bin/sh\nexit 0\n' > "$home/bin/$tool"; done
    printf '#!/bin/sh\nexit 0\n' > "$home/bin/systemctl"
    chmod +x "$home"/bin/*
    SENT=""; cmd_looper sl-bench start >/dev/null
    HOME="$home" PATH="$home/bin:$PATH" bash -c "$SENT" 2>&1
    local rc=$?
    rm -rf "$home"
    return "$rc"
}
out="$(run_bench_script off)" && { echo "FAIL: bench started with the looper off: $out" >&2; fail=1; }
case "$out" in *STARTED-SESSION*) echo "FAIL: the session ran with the looper off" >&2; fail=1 ;; esac
rc=0; run_bench_script off >/dev/null 2>&1 || rc=$?
[ "$rc" -eq 3 ] || { echo "FAIL: refusal must exit 3" >&2; fail=1; }
out="$(run_bench_script on)" || { echo "FAIL: bench did not start with the looper on: $out" >&2; fail=1; }
case "$out" in *STARTED-SESSION*) ;; *) echo "FAIL: looper on must reach the session script: $out" >&2; fail=1 ;; esac

# The always-on watchdog is stopped through systemd (a bare pkill is restarted
# by Restart=always): run the sent script against a fake appliance that has the
# unit, and record which tools it called.
home="$(mktemp -d)"
mkdir -p "$home/MPE-Module" "$home/bin"
for tool in pkill pgrep sleep git; do printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\nexit 0\n' "$tool" "$home" > "$home/bin/$tool"; done
printf '#!/bin/sh\necho "systemctl $*" >> "%s/calls"\nexit 0\n' "$home" > "$home/bin/systemctl"
printf '#!/bin/sh\nshift; echo "sudo $*" >> "%s/calls"\nexit 0\n' "$home" > "$home/bin/sudo"
chmod +x "$home"/bin/*
SENT=""; cmd_looper sl-watchdog stop >/dev/null
HOME="$home" PATH="$home/bin:$PATH" bash -c "$SENT" >/dev/null 2>&1 || true
grep -q 'sudo systemctl stop sl-watchdog.service' "$home/calls" || { echo "FAIL: watchdog stop must go through systemd: $(cat "$home/calls")" >&2; fail=1; }
grep -q '^pkill' "$home/calls" && { echo "FAIL: watchdog stop must not pkill a Restart=always unit" >&2; fail=1; }
rm -rf "$home"

# --- dispatcher and usage ----------------------------------------------------
grep -q 'sampler) handler=sampler' "$ROOT/bin/mpe" || { echo "FAIL: sampler is not dispatched" >&2; fail=1; }
if grep -rn 'mpe-looper\.service' "$ROOT/commands/restart.sh" "$ROOT/commands/logs.sh" "$ROOT/commands/looper.sh" \
    | grep -v '^[^:]*:[0-9]*:[[:space:]]*#'; then
    echo "FAIL: mpe-looper.service does not exist on the appliance" >&2
    fail=1
fi

[ "$fail" -eq 0 ] || exit 1
echo "test_engine_commands.sh: ok"
