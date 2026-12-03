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
mpe_cli_remote_bash() { SENT="$1"; }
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
SENT=""; cmd_looper on >/dev/null
expect_sent "looper on" "python3 -I patch_browser/engine_switch.py apply looper on"
SENT=""; cmd_looper off >/dev/null
expect_sent "looper off" "engine_switch.py apply looper off"
SENT=""; cmd_looper status >/dev/null
expect_sent "looper status" "engine_switch.py show"
expect_not_sent "status changes nothing" "apply"
SENT=""; cmd_sampler on >/dev/null
expect_sent "sampler on" "engine_switch.py apply sampler on"
SENT=""; cmd_sampler off >/dev/null
expect_sent "sampler off" "engine_switch.py apply sampler off"
SENT=""; cmd_sampler status >/dev/null
expect_sent "sampler status" "engine_switch.py show"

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

# The remote guard is fail-open: a checkout without the authority is "not off".
guard="$(mpe_cli_remote_looper_off_function)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
( cd "$tmp" && eval "$guard" && ! looper_off ) || { echo "FAIL: guard must be fail-open without the authority" >&2; fail=1; }
mkdir -p "$tmp/patch_browser"
printf 'import sys\nsys.exit(10)\n' > "$tmp/patch_browser/engine_switch.py"
( cd "$tmp" && eval "$guard" && looper_off ) || { echo "FAIL: exit 10 means off" >&2; fail=1; }
printf 'import sys\nsys.exit(2)\n' > "$tmp/patch_browser/engine_switch.py"
( cd "$tmp" && eval "$guard" && ! looper_off ) || { echo "FAIL: any other answer is not off" >&2; fail=1; }

# --- dispatcher and usage ----------------------------------------------------
grep -q 'sampler) handler=sampler' "$ROOT/bin/mpe" || { echo "FAIL: sampler is not dispatched" >&2; fail=1; }
if grep -rn 'mpe-looper\.service' "$ROOT/commands/restart.sh" "$ROOT/commands/logs.sh" "$ROOT/commands/looper.sh" \
    | grep -v '^[^:]*:[0-9]*:[[:space:]]*#'; then
    echo "FAIL: mpe-looper.service does not exist on the appliance" >&2
    fail=1
fi

[ "$fail" -eq 0 ] || exit 1
echo "test_engine_commands.sh: ok"
