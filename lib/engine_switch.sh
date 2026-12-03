# shellcheck shell=bash
# The owner's engine switch (sampler, looper), driven from the laptop.
#
# The decision lives on the appliance in patch_browser/engine_switch.py, the one
# authority for "should this engine run". This file only asks it, or asks it to
# record a choice and apply it. Nothing here decides anything.

# Remote shell text, `engine` and `state` already validated as enum words:
#   on | off  -> `engine_switch apply`: record the choice, then one batched
#                `sudo -n systemctl` start|stop of the engine's units, then
#                `engine_switch check`: the authority's own verdict afterwards
#   status    -> what the authority says for every engine
mpe_cli_engine_switch_script() {
    local engine="$1" state="$2"
    printf '%s\n' "$(mpe_cli_remote_repo_cd)"
    case "$state" in
        on | off)
            printf '%s\n' "python3 -I patch_browser/engine_switch.py apply $engine $state || exit \$?"
            printf '%s\n' "python3 -I patch_browser/engine_switch.py check $engine || true"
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
    case "$state" in
        status)
            mpe_cli_remote_bash "$(mpe_cli_engine_switch_script "$engine" "$state")"
            ;;
        on | off)
            # Success is the authority's verdict after the units moved, not the
            # fact that the command ran: a unit its gate skips (a sampler this
            # unit does not have) returns 0 and runs nothing.
            local out verdict
            out="$(mktemp)"
            mpe_cli_remote_bash "$(mpe_cli_engine_switch_script "$engine" "$state")" >"$out"
            cat "$out"
            verdict="$(cat "$out")"
            rm -f "$out"
            case "$state:$verdict" in
                on:*"decision=run"* | off:*"decision=off-"*)
                    echo "$MPE_CLI_NAME: $engine switched $state (kept through a reboot)"
                    ;;
                *)
                    echo "$MPE_CLI_NAME: $engine choice recorded as $state, but the appliance does not agree (see the line above)" >&2
                    exit 1
                    ;;
            esac
            ;;
    esac
}

# Remote shell that defines `looper_off`: true only when the authority says the
# looper should not run. It asks through the appliance repo's own one-shot
# reader (scripts/lib/engine-switch-check.sh), so nothing about the answer is
# restated here. Fail-open like the unit gate: a checkout that predates the
# switch, or any error, is "not off". Run it from the appliance repo's root.
mpe_cli_remote_looper_off_function() {
    cat <<'EOF'
looper_off() {
    [ -f scripts/lib/engine-switch-check.sh ] || return 1
    . scripts/lib/engine-switch-check.sh || return 1
    mpe_engine_switched_off looper
}
EOF
}
