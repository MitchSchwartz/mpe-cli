#!/usr/bin/env bash
# shellcheck disable=SC1091
# Exercises the real helpers in lib/snapshot.sh — not copies of their logic.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MPE_CLI_NAME="mpe"
source "$ROOT/lib/snapshot.sh"

fail=0
check() {
    local label="$1" expected="$2" got="$3"
    if [ "$got" = "$expected" ]; then
        return
    fi
    echo "FAIL $label: expected '$expected' got '$got'" >&2
    fail=1
}

# --- probes argument -> Python literal -------------------------------------
check "py_bool empty" "False" "$(mpe_cli_snapshot_py_include "")"
check "py_bool 0"     "False" "$(mpe_cli_snapshot_py_include 0)"
check "py_bool 1"     "True"  "$(mpe_cli_snapshot_py_include 1)"
check "py_bool true"  "False" "$(mpe_cli_snapshot_py_include true)"

# The literal must be valid Python that round-trips to the right bool.
for probes in "" 0 1; do
    lit="$(mpe_cli_snapshot_py_include "$probes")"
    got="$(python3 -c "include = $lit
print(repr(include))")"
    case "$probes" in
        1) check "python probes=1" "True" "$got" ;;
        *) check "python probes='$probes'" "False" "$got" ;;
    esac
done

# --- stale polarity ---------------------------------------------------------
# Regression: `.stale // true` in jq returns true for a HEALTHY unit, because
# jq's `//` treats false as absent. Three active+enabled units rendered as
# active=unknown on the appliance 2026-08-19.
export MPE_SNAPSHOT_JSON='{
  "services": {
    "mpe-jackd": {"active": "active", "enabled": "enabled", "stale": false},
    "sl-watchdog": {"active": "unknown", "enabled": "unknown", "stale": true}
  },
  "graph": {"surge_on_graph": false, "stale": false}
}'

check "healthy unit not stale" "false" \
    "$(mpe_cli_snapshot_stale --arg u mpe-jackd '.services[$u].stale')"
check "stale unit is stale" "true" \
    "$(mpe_cli_snapshot_stale --arg u sl-watchdog '.services[$u].stale')"
check "absent unit is stale" "true" \
    "$(mpe_cli_snapshot_stale --arg u nope '.services[$u].stale')"
check "graph not stale" "false" "$(mpe_cli_snapshot_stale '.graph.stale')"
check "missing path is stale" "true" "$(mpe_cli_snapshot_stale '.nothing.here')"

# surge_on_graph=false must survive as "false", not collapse to empty.
check "surge off graph reads false" "false" \
    "$(mpe_cli_snapshot_field '.graph.surge_on_graph')"

# --- engines: owner-off must not read as failed, and the guard is not "looper off" ---
export MPE_SNAPSHOT_JSON='{
  "engine": {"stale": false, "value": {"engine": "jack", "state": "ok", "guard": "off"}},
  "engines": {"looper": {"decision": "off-owner", "choice": "owner"}, "sampler": {"decision": "run", "choice": "default"}},
  "looper": {"guard": {"value": "off"}},
  "services": {
    "mpe-jackd": {"active": "active", "enabled": "enabled", "stale": false},
    "mpe-sooperlooper": {"active": "inactive", "enabled": "enabled", "stale": false, "expected": "off-owner"},
    "mpe-looper-session": {"active": "inactive", "enabled": "enabled", "stale": false, "expected": "idle"},
    "mpe-sampler": {"active": "inactive", "enabled": "enabled", "stale": false, "expected": "running"},
    "sl-watchdog": {"active": "active", "enabled": "enabled", "stale": false, "expected": "running"}
  }
}'
services="$(mpe_cli_render_services_block)"
case "$services" in *"mpe-sooperlooper.service active=inactive enabled=enabled  off (owner)"*) ;; *)
    echo "FAIL: an engine switched off must read 'off (owner)': $services" >&2; fail=1 ;;
esac
case "$services" in *"mpe-sampler.service active=inactive enabled=enabled  FAILED"*) ;; *)
    echo "FAIL: an engine expected running but inactive must read FAILED: $services" >&2; fail=1 ;;
esac
case "$services" in *"idle (no APC)"*) ;; *)
    echo "FAIL: the session without an APC is idle, not failed: $services" >&2; fail=1 ;;
esac
case "$services" in *"sl-watchdog.service active=active enabled=enabled"*) ;; *)
    echo "FAIL: the engine units are in the services block: $services" >&2; fail=1 ;;
esac
check "an engine switched off is not FAILED" "0" "$(printf '%s' "$services" | grep -c 'sooperlooper.*FAILED' || true)"
check "engines line" "engines: looper=off (owner) sampler=on  guard=off" "$(mpe_cli_render_engines_line)"
kv="$(mpe_cli_render_engine_state_kv)"
check "the guard is shown as guard=, never looper=off" "0" "$(printf '%s' "$kv" | grep -c '^looper=' || true)"
case "$kv" in *"guard=off"*) ;; *) echo "FAIL: engine.state guard= must render as guard=: $kv" >&2; fail=1 ;; esac
export MPE_SNAPSHOT_JSON='{"engine": {"stale": false, "value": {"guard": "on"}}}'
check "guard=on renders as guard=on" "guard=on" "$(mpe_cli_render_engine_state_kv)"
case "$(mpe_cli_render_engines_line)" in *"predates the engine switch"*) ;; *)
    echo "FAIL: an old appliance without engines must say so" >&2; fail=1 ;;
esac

# Each verdict is its own word. A sampler this unit does not have is not the
# owner's choice, and an engine that is running while switched off is loud.
export MPE_SNAPSHOT_JSON='{
  "services": {
    "mpe-sampler": {"active": "inactive", "enabled": "enabled", "stale": false, "expected": "off-unprovisioned"},
    "mpe-sooperlooper": {"active": "active", "enabled": "enabled", "stale": false, "expected": "off-owner"}
  }
}'
services="$(mpe_cli_render_services_block)"
case "$services" in *"mpe-sampler.service active=inactive enabled=enabled  off (not provisioned)"*) ;; *)
    echo "FAIL: an unprovisioned sampler must not read as the owner's choice: $services" >&2; fail=1 ;;
esac
case "$services" in *"mpe-sooperlooper.service active=active enabled=enabled  ACTIVE (switched off)"*) ;; *)
    echo "FAIL: an engine running while switched off must say so: $services" >&2; fail=1 ;;
esac
export MPE_SNAPSHOT_JSON='{"engines": {"looper": {"decision": "off-unprovisioned"}, "sampler": {"decision": "off-owner"}}, "looper": {"guard": {"value": "off"}}}'
check "an unprovisioned engine is not shown as on or as the owner's off" \
    "engines: looper=off (not provisioned) sampler=off (owner)  guard=off" "$(mpe_cli_render_engines_line)"
export MPE_SNAPSHOT_JSON='{"engines": {"looper": {"decision": "off-default"}, "sampler": {"decision": "off-owner"}}, "looper": {"guard": {"value": "off"}}, "services": {"mpe-sooperlooper": {"active": "inactive", "enabled": "enabled", "stale": false, "expected": "off-default"}, "mpe-sampler": {"active": "active", "enabled": "enabled", "stale": false, "expected": "off-default"}}}'
check "a default-off engine is not shown as the owner's choice" \
    "engines: looper=off (default) sampler=off (owner)  guard=off" "$(mpe_cli_render_engines_line)"
services="$(mpe_cli_render_services_block)"
case "$services" in *"mpe-sooperlooper.service active=inactive enabled=enabled  off (default)"*) ;; *)
    echo "FAIL: the services block says off (default) where the engines line does: $services" >&2; fail=1 ;; esac
case "$services" in *"ACTIVE (off by default)"*) ;; *)
    echo "FAIL: an active default-off engine must say so: $services" >&2; fail=1 ;; esac

# --- syntax -----------------------------------------------------------------
bash -n "$ROOT/lib/snapshot.sh"
bash -n "$ROOT/commands/status.sh"
bash -n "$ROOT/commands/diagnose.sh"
bash -n "$ROOT/commands/engine.sh"
bash -n "$ROOT/commands/jack.sh"
bash -n "$ROOT/commands/looper.sh"
bash -n "$ROOT/commands/sampler.sh"
bash -n "$ROOT/commands/restart.sh"
bash -n "$ROOT/lib/engine_switch.sh"

# No caller may reintroduce `.stale // true` — the bug this file exists for.
if grep -rn 'stale // true' "$ROOT/commands" "$ROOT/lib" | grep -v '^[^:]*:[0-9]*:#'; then
    echo "FAIL: '.stale // true' inverts polarity — use mpe_cli_snapshot_stale" >&2
    fail=1
fi

[ "$fail" -eq 0 ] || exit 1
echo "test_snapshot.sh: ok"
