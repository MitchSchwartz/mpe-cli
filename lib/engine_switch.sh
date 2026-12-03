# shellcheck shell=bash
# The owner's engine switch (sampler, looper), driven from the laptop.
#
# The decision lives on the appliance in patch_browser/engine_switch.py, the one
# authority for "should this engine run". This file only asks it, or asks it to
# record a choice and apply it. Nothing here decides anything.

# Remote shell text, `engine` and `state` already validated as enum words:
#   on | off  -> `engine_switch apply`: record the choice, then one batched
#                `sudo -n systemctl` start|stop of the engine's units
#   status    -> what the authority says for every engine
mpe_cli_engine_switch_script() {
    local engine="$1" state="$2"
    printf '%s\n' "$(mpe_cli_remote_repo_cd)"
    case "$state" in
        on | off)
            printf '%s\n' "python3 -I patch_browser/engine_switch.py apply $engine $state"
            ;;
        status)
            printf '%s\n' "python3 -I patch_browser/engine_switch.py show"
            ;;
    esac
}

# mpe_cli_engine_switch <sampler|looper> <on|off|status>
mpe_cli_engine_switch() {
    local engine="$1" state="${2:-}"
    case "$engine" in sampler | looper) ;; *)
        echo "$MPE_CLI_NAME: unknown engine: $engine" >&2
        exit 1
        ;;
    esac
    case "$state" in
        on | off | status) ;;
        *)
            echo "Usage: $MPE_CLI_NAME $engine on|off|status" >&2
            exit 1
            ;;
    esac
    mpe_cli_require_config
    mpe_cli_remote_bash "$(mpe_cli_engine_switch_script "$engine" "$state")"
    case "$state" in
        on) echo "$MPE_CLI_NAME: $engine switched on (kept through a reboot)" ;;
        off) echo "$MPE_CLI_NAME: $engine switched off (kept through a reboot)" ;;
    esac
}

# Remote shell that defines `looper_off`: true only when the authority says the
# looper should not run. Fail-open like the unit gate: a checkout that predates
# the switch, or any error, is "not off".
mpe_cli_remote_looper_off_function() {
    cat <<'EOF'
looper_off() {
    local rc=0
    [ -f patch_browser/engine_switch.py ] || return 1
    python3 -I patch_browser/engine_switch.py check looper >/dev/null 2>&1 || rc=$?
    [ "$rc" -eq 10 ]
}
EOF
}
