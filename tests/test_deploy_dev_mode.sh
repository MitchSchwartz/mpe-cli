#!/usr/bin/env bash
# shellcheck disable=SC1091
# mpe deploy: what it sends to the appliance, and how it reads the exit codes.
# Nothing here talks to a host; mpe_cli_ssh is replaced by a recorder.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MPE_CLI_NAME="mpe"
PI_USER="pi-user"
PI_HOST="pi-host"
fail=0
SENT=""
STUB_RC=0
mpe_cli_require_config() { :; }
mpe_cli_ssh() { SENT="$*"; return "$STUB_RC"; }
source "$ROOT/lib/validate.sh"
source "$ROOT/commands/deploy.sh"

check() { local label="$1" needle="$2"; case "$SENT" in *"$needle"*) ;; *) echo "FAIL $label: '$needle' not in: $SENT" >&2; fail=1 ;; esac; }

cmd_deploy >/dev/null
check "default branch" "dev-mode.sh deploy --branch dev"
check "gate on by default" "MPE_DEPLOY_SKIP_CI_GATE=0"
check "sudo, fixed path" "sudo MPE_DEPLOY_SKIP_CI_GATE=0 /opt/mpe/MPE-Module/scripts/dev-mode.sh"

cmd_deploy fix/press-delay >/dev/null
check "named branch" "--branch fix/press-delay"

MPE_DEPLOY_SKIP_CI_GATE=1 cmd_deploy >/dev/null
check "skip passes through" "MPE_DEPLOY_SKIP_CI_GATE=1"

if ( cmd_deploy 'dev;reboot' >/dev/null 2>&1 ); then echo "FAIL: a branch with ; was accepted" >&2; fail=1; fi
if ( MPE_DEPLOY_SKIP_CI_GATE='1;x' cmd_deploy >/dev/null 2>&1 ); then echo "FAIL: a bad skip value was accepted" >&2; fail=1; fi

for code in 2 3 4 64; do
    STUB_RC=$code
    rc=0; msg=$(cmd_deploy 2>&1 >/dev/null) || rc=$?
    [ "$rc" = "$code" ] || { echo "FAIL: exit $code came back as $rc" >&2; fail=1; }
    [ -n "$msg" ] || { echo "FAIL: exit $code printed no explanation" >&2; fail=1; }
done
STUB_RC=0

[ "$fail" = 0 ] && echo "test_deploy_dev_mode: ok"
exit "$fail"
