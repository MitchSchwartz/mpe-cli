# shellcheck shell=bash
# Session snapshot — one fresh build per command (criterion 6).

mpe_cli_snapshot_py_include() {
    # Map shell probes flag to a Python literal for build_snapshot().
    local probes="${1:-0}"
    if [ "$probes" = "1" ]; then
        printf '%s' "True"
    else
        printf '%s' "False"
    fi
}

mpe_cli_snapshot_fetch() {
    # Arg: 1 = include runtime probes (processes/graph), 0 or empty = omit.
    local repo probes="${1:-0}" py_include
    py_include="$(mpe_cli_snapshot_py_include "$probes")"
    repo="$(mpe_cli_remote_repo)"
    MPE_SNAPSHOT_JSON="$(
        mpe_cli_ssh "bash -lc $(printf '%q' "cd $repo && python3 - <<PY
import json
import sys
from patch_browser.session_snapshot import build_snapshot
include = ${py_include}
try:
    snap = build_snapshot(include_runtime_probes=include)
except ValueError as exc:
    print(str(exc), file=sys.stderr)
    sys.exit(2)
print(json.dumps(snap))
PY")"
    )" || return 1
    export MPE_SNAPSHOT_JSON
}

mpe_cli_require_jq() {
    if ! command -v jq >/dev/null 2>&1; then
        echo "$MPE_CLI_NAME: jq is required for snapshot rendering (apt install jq)" >&2
        exit 1
    fi
}

mpe_cli_snapshot_field() {
    mpe_cli_require_jq
    printf '%s' "$MPE_SNAPSHOT_JSON" | jq -r "$@"
}

# Read a boolean `stale` flag with the correct polarity.
#
# Do NOT write `.stale // true` in a jq filter. jq's `//` treats `false` as
# absent, so a HEALTHY unit (stale=false) comes back `true` and every caller
# blanks its fields to "unknown". Observed on the appliance 2026-08-19: `mpe
# engine status` and `mpe jack status` reported active=unknown enabled=unknown
# for three units that were active and enabled, and the JACK GRAPH section
# never rendered. `mpe status` escaped it only because its branch lives inside
# jq, where `false` behaves.
#
# Anything that is not literally `false` — null, absent, empty — is stale.
mpe_cli_snapshot_stale() {
    local value
    value="$(mpe_cli_snapshot_field "$@")"
    if [ "$value" = "false" ]; then
        printf 'false'
    else
        printf 'true'
    fi
}

# engine.state carries the MPE_LOOPER_ENABLED guard as `guard=on|off`; it is not
# the owner's switch, which is the `engines:` line.
mpe_cli_render_engine_state_kv() {
    local stale
    stale="$(mpe_cli_snapshot_field '.engine.stale')"
    if [ "$stale" = "true" ]; then
        echo "(engine state stale or absent — unknown)"
        return
    fi
    mpe_cli_snapshot_field '
        .engine.value // {} | to_entries[]
        | "\(.key)=\(.value)"'
}

# One line: what the owner's engine switch says, then the guard.
# One vocabulary for "why is this engine not running", from the authority's own
# decision word; the engines line and the services block both use it.
_MPE_CLI_DECISION_JQ='
    def word($d): if $d == "run" then "on"
                  elif $d == "off-owner" then "off (owner)"
                  elif $d == "off-default" then "off (default)"
                  elif $d == "off-unprovisioned" then "off (not provisioned)"
                  else "unknown" end;
    def active_word($d): if $d == "off-owner" then "ACTIVE (switched off)"
                         elif $d == "off-default" then "ACTIVE (off by default)"
                         elif $d == "off-unprovisioned" then "ACTIVE (not provisioned)"
                         else "" end;
'

mpe_cli_render_engines_line() {
    if [ "$(mpe_cli_snapshot_field '.engines | type')" != "object" ]; then
        echo "engines: unknown (the appliance's code predates the engine switch)"
        return
    fi
    mpe_cli_snapshot_field -r "$_MPE_CLI_DECISION_JQ"'
        "engines: " + ((.engines | to_entries | map("\(.key)=\(word(.value.decision))") | join(" ")))
        + "  guard=" + (.looper.guard.value // "unknown")'
}

# Units an engine owns, or the always-on watchdog: shown with what the switch
# expects, so an engine that is off on purpose and FAILED stop reading the same.
mpe_cli_render_services_block() {
    mpe_cli_snapshot_field -r "$_MPE_CLI_DECISION_JQ"'
        def core: ["mpe-jackd","surge-xt-cli","surge-watchdog","touch-patch-browser","patch-browser","usb-audio-gadget","uac2-stall-watchdog","mpe-pressure-remap"];
        def verdict:
            if (.expected // "" | startswith("off-")) then (if .active == "active" then active_word(.expected) else word(.expected) end)
            elif .expected == "idle" then (if .active == "active" then "" else "idle (no APC)" end)
            elif .expected == "running" and .active != "active" then "FAILED"
            else "" end;
        .services // {} | to_entries[]
        | select(.key as $u | (core | index($u)) or (.value | has("expected")))
        | if .value.stale then
            "  \(.key).service active=unknown    enabled=unknown"
          else
            "  \(.key).service active=\(.value.active) enabled=\(.value.enabled)"
            + (.value | verdict | if . == "" then "" else "  " + . end)
          end
    '
}

mpe_cli_render_mpe_env_snippet() {
    if [ "$(mpe_cli_snapshot_field '.config.mpe_env | length')" = "0" ]; then
        return
    fi
    echo ""
    echo "  /etc/mpe/mpe.env:"
    mpe_cli_snapshot_field -r '.config.mpe_env | to_entries[] | "    \(.key)=\(.value)"'
}
