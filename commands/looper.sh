# shellcheck shell=bash
# Looper deploy + systemd restart (fixed SSH surface for agents).

# shellcheck source=../lib/repo.sh
source "$MPE_CLI_ROOT/lib/repo.sh"
# shellcheck source=../lib/target.sh
source "$MPE_CLI_ROOT/lib/target.sh"
# shellcheck source=../lib/engine_switch.sh
source "$MPE_CLI_ROOT/lib/engine_switch.sh"

mpe_cli_default_looper_branch() {
    # dev is the branch the Pi runs. This defaulted to a feature branch long
    # after that branch was deleted from the remote, so a bare `mpe looper
    # deploy` fetched nothing, checked out the stale local copy, and quietly
    # reverted the appliance to months-old looper code (2026-08-15).
    printf '%s' "${MPE_LOOPER_DEPLOY_BRANCH:-dev}"
}

cmd_looper() {
    local sub="${1:-}"
    shift || true
    case "$sub" in
        deploy)
            cmd_looper_deploy "$@"
            ;;
        restart)
            cmd_looper_restart "$@"
            ;;
        debug)
            cmd_looper_debug "$@"
            ;;
        buffer)
            cmd_looper_buffer "$@"
            ;;
        on | off | status)
            mpe_cli_engine_switch looper "$sub"
            ;;
        enable)
            cmd_looper_enable "$@"
            ;;
        disable)
            cmd_looper_disable "$@"
            ;;
        sl-clips)
            cmd_looper_sl_clips "$@"
            ;;
        sl-smoke)
            cmd_looper_sl_smoke "$@"
            ;;
        sl-diagnose)
            cmd_looper_sl_diagnose "$@"
            ;;
        sl-rewire)
            cmd_looper_sl_rewire "$@"
            ;;
        sl-watchdog)
            cmd_looper_sl_watchdog "$@"
            ;;
        sl-hud)
            cmd_looper_sl_hud "$@"
            ;;
        sl-health)
            cmd_looper_sl_health "$@"
            ;;
        sl-bench)
            cmd_looper_sl_bench "$@"
            ;;
        sl-stop)
            cmd_looper_sl_stop "$@"
            ;;
        sl-reset)
            cmd_looper_sl_reset "$@"
            ;;
        sl-restart)
            cmd_looper_sl_restart "$@"
            ;;
        -h | --help | help | "")
            cat <<EOF
Usage: $MPE_CLI_NAME looper deploy [branch]
       $MPE_CLI_NAME looper restart
       $MPE_CLI_NAME looper debug on|off
       $MPE_CLI_NAME looper buffer 512|1024
       $MPE_CLI_NAME looper on|off|status
       $MPE_CLI_NAME looper enable|disable
       $MPE_CLI_NAME looper sl-clips [local|pi]
       $MPE_CLI_NAME looper sl-smoke [local|pi]
       $MPE_CLI_NAME looper sl-diagnose [local|pi]
       $MPE_CLI_NAME looper sl-rewire [local|pi]
       $MPE_CLI_NAME looper sl-restart [local|pi]
       $MPE_CLI_NAME looper sl-bench [start|restart|stop|status]
       $MPE_CLI_NAME looper sl-health [--record-test]
       $MPE_CLI_NAME looper sl-hud [start|restart|stop|status]
       $MPE_CLI_NAME looper sl-watchdog [start|restart|stop|status|once]

  deploy    git pull on Pi + restart mpe-looper-session.service (default branch: $(mpe_cli_default_looper_branch))
  on|off    The owner's switch: record the choice (kept through a reboot) and start/stop the
            looper units. Nothing starts a looper that is off, including deploy and sl-restart.
  status    What the engine switch says for the sampler and the looper
  restart   Restart mpe-looper-session.service only (a looper that is off stays off)
  debug     Toggle MPE_LOOPER_DEBUG in /etc/mpe/mpe.env and restart looper
  buffer    Set MPE_SURGE_BUFFER_SIZE (Surge + looper period) and restart both services
  enable    Set the MPE_LOOPER_ENABLED guard (guard=on) in /etc/mpe/mpe.env (D5 guard test —
            reboot after). Not the owner's switch: that is on|off above.
  disable   Remove the MPE_LOOPER_ENABLED guard (guard=off)
  sl-clips  Generate 16 SooperLooper fixture WAVs (default target: pi)
  sl-smoke  Restart SooperLooper -l 16, load clips, trigger all, sample load (default: pi)
  sl-diagnose 45s soak: xrun delta, fan-in count, peak dBFS (default: pi)
  sl-rewire   Fix graph: common_out -> playback, dry=0 all loops (default: pi)
  sl-stop     Pause all SooperLooper loops immediately (default: pi)
  sl-reset    Pause + undo_all every loop — silence + clear (default: pi)
  sl-restart  Restart SooperLooper on JACK + wire record path (after jackd restart)
  sl-watchdog Repairs the JACK graph automatically; ALARMS on a wedged engine
              rather than restarting it (a restart destroys recorded loops).
  sl-hud      Beat/bar HUD monitor. Follows whichever clock is live
              (SL internal tempo or JACK transport).
  sl-health   Is the engine COMMAND path alive, not just the read path? The
              engine can wedge so /get answers but /set and /hit are ignored.
              Exit 0 = accepts commands. Run before debugging anything else.
  sl-bench    Start/stop the APC 16-pad bench on the Pi (pulls first).
              MPE_SL_SYNC_MODE=grid|freeform  MPE_SL_GRID_CLOCK=internal|transport
EOF
            ;;
        *)
            echo "$MPE_CLI_NAME looper: unknown subcommand: $sub (use deploy|restart|on|off|status|debug|buffer|sl-clips|sl-smoke)" >&2
            exit 1
            ;;
    esac
}

# SooperLooper eval scripts live in the product repo; default target is the appliance.
mpe_cli_looper_sl_target() {
    local raw="${1:-pi}"
    if mpe_cli_target_is_known "$raw"; then
        mpe_cli_normalize_target "$raw"
    else
        echo "$MPE_CLI_NAME looper: unknown target: $raw (use local or pi)" >&2
        exit 1
    fi
}

mpe_cli_looper_run_sl_script() {
    local script_rel="$1"
    local target="$2"
    local label="$3"

    case "$target" in
        local)
            local repo script
            repo="$(mpe_cli_require_local_repo)"
            script="${repo}/${script_rel}"
            if [ ! -f "$script" ]; then
                echo "$MPE_CLI_NAME looper: missing script: $script" >&2
                echo "Checkout docs/sooperlooper-eval (or newer) in $repo" >&2
                exit 1
            fi
            echo "=== $label (local) ==="
            echo "Repo: $repo"
            (
                cd "$repo" || exit 1
                bash "$script"
            )
            ;;
        pi)
            mpe_cli_require_config
            echo "=== $label (Pi) ==="
            echo "Host: $PI_USER@$PI_HOST"
            mpe_cli_remote_bash "
set -euo pipefail
$(mpe_cli_remote_repo_cd)
script=\"${script_rel}\"
if [ ! -f \"\$script\" ]; then
  echo 'missing script: '\$script >&2
  echo 'git pull docs/sooperlooper-eval on the Pi' >&2
  exit 1
fi
bash \"\$script\"
"
            ;;
        *)
            echo "$MPE_CLI_NAME looper: internal target error: $target" >&2
            exit 1
            ;;
    esac
}

cmd_looper_sl_clips() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/generate-test-clips.sh" "$target" "SooperLooper test clips"
}

cmd_looper_sl_smoke() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/smoke-16-loops.sh" "$target" "SooperLooper 16-loop smoke"
}

cmd_looper_sl_diagnose() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    if [ "$target" = pi ]; then
        mpe_cli_require_config
        echo "=== SooperLooper 16-loop crackle diagnostic (Pi) ==="
        echo "Host: $PI_USER@$PI_HOST"
        mpe_cli_remote_bash "
set -euo pipefail
$(mpe_cli_remote_repo_cd)
git fetch origin docs/sooperlooper-eval 2>/dev/null || true
git pull --ff-only origin docs/sooperlooper-eval 2>/dev/null || true
script=\"scripts/sooperlooper/diagnose-16loop-crackle.sh\"
if [ ! -f \"\$script\" ]; then
  echo 'missing script: '\$script >&2
  exit 1
fi
export MPE_SL_DIAG_SEC=\"\${MPE_SL_DIAG_SEC:-45}\"
bash \"\$script\"
"
        return
    fi
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/diagnose-16loop-crackle.sh" "$target" "SooperLooper 16-loop crackle diagnostic"
}

cmd_looper_sl_rewire() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    if [ "$target" = pi ]; then
        mpe_cli_require_config
        echo "=== SooperLooper JACK rewire (Pi) ==="
        echo "Host: $PI_USER@$PI_HOST"
        mpe_cli_remote_bash "
set -euo pipefail
$(mpe_cli_remote_repo_cd)
git fetch origin docs/sooperlooper-eval 2>/dev/null || true
git pull --ff-only origin docs/sooperlooper-eval 2>/dev/null || true
bash scripts/sooperlooper/stop-all-loops.sh 2>/dev/null || true
bash scripts/sooperlooper/wire-jack-graph.sh rewire
echo ''
echo '=== playback fan-in ==='
jack_lsp -c 2>/dev/null | awk '/^system:playback/ { inblock=1; next } inblock && /^[[:space:]]/ { print; next } inblock { inblock=0 }' | head -20
"
        return
    fi
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/wire-jack-graph.sh" "$target" "SooperLooper JACK rewire"
}

mpe_cli_sl_branch() {
    # Default to whatever the Pi already has checked out. Hard-coding a branch
    # here used to pull docs/sooperlooper-eval over whatever you were testing.
    printf '%s' "${MPE_SL_BRANCH:-}"
}

mpe_cli_looper_sl_pi_pull() {
    cat <<EOF
set -euo pipefail
$(mpe_cli_remote_repo_cd)
_br="$(mpe_cli_sl_branch)"
[ -n "\$_br" ] || _br="\$(git rev-parse --abbrev-ref HEAD)"
git fetch origin "\$_br" 2>/dev/null || true
git pull --ff-only origin "\$_br" 2>/dev/null || true
EOF
}

cmd_looper_sl_watchdog() {
    local action="${1:-start}"
    mpe_cli_require_config
    local log="/tmp/sl-watchdog.log"
    case "$action" in
        once)
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
python3 scripts/sooperlooper/sl-watchdog.py --once"
            ;;
        status)
            mpe_cli_remote_bash "
if systemctl cat sl-watchdog.service >/dev/null 2>&1; then
    echo \"watchdog: sl-watchdog.service \$(systemctl is-active sl-watchdog.service)\"
else
    pgrep -af 'sl-watchdog' | grep -v pgrep || echo 'watchdog: NOT RUNNING'
fi
echo '--- alarm file ---'
cat ~/.mpe_sl_watchdog.json 2>/dev/null | head -40 || echo '(none)'
echo ''
tail -8 ${log} 2>/dev/null
"
            ;;
        stop)
            mpe_cli_remote_bash "
if systemctl cat sl-watchdog.service >/dev/null 2>&1; then
    sudo -n systemctl stop sl-watchdog.service
    echo \"watchdog: sl-watchdog.service \$(systemctl is-active sl-watchdog.service)\"
    exit 0
fi
pkill -f 'sl-watchdog' 2>/dev/null || true
sleep 1
pgrep -af 'sl-watchdog' | grep -v pgrep && echo 'watchdog: still running' || echo 'watchdog: stopped'
"
            ;;
        start | restart)
            echo "=== SL watchdog ${action} (Pi) ==="
            # Where the unit is installed, systemd owns the watchdog (it always
            # runs, looper on or off). A hand-launched copy would fight it for the
            # OSC port.
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
if systemctl cat sl-watchdog.service >/dev/null 2>&1; then
    sudo -n systemctl ${action} sl-watchdog.service
    sleep 2
    echo \"watchdog: sl-watchdog.service \$(systemctl is-active sl-watchdog.service) (systemd owns it)\"
    exit 0
fi
pkill -f 'sl-watchdog' 2>/dev/null || true
sleep 1
: > ${log}
PYTHONUNBUFFERED=1 setsid nohup /usr/bin/python3 \"\$(pwd)/scripts/sooperlooper/sl-watchdog.py\" >> ${log} 2>&1 < /dev/null &
sleep 4
pgrep -f 'sl-watchdog' > /dev/null && echo \"watchdog: running pid \$(pgrep -f 'sl-watchdog' | head -1)\" || echo 'watchdog: FAILED TO START' >&2
tail -5 ${log}
"
            ;;
        *)
            echo "$MPE_CLI_NAME looper sl-watchdog: unknown action: \$action" >&2
            exit 1
            ;;
    esac
}

cmd_looper_sl_hud() {
    local action="${1:-start}"
    mpe_cli_require_config
    local log="/tmp/sl-hud-monitor.log"
    case "$action" in
        status)
            echo "=== SL HUD monitor status (Pi) ==="
            mpe_cli_remote_bash "
pgrep -af 'sl_hud_monitor|sl-hud-monitor' | grep -v pgrep || echo 'hud: NOT RUNNING'
echo '--- state file ---'
cat ~/.mpe_sl_hud_state.json 2>/dev/null || echo '(no state file)'
echo ''
"
            ;;
        stop)
            echo "=== SL HUD monitor stop (Pi) ==="
            mpe_cli_remote_bash "
pkill -f 'sl_hud_monitor|sl-hud-monitor' 2>/dev/null || true
sleep 1
pgrep -af 'sl_hud_monitor|sl-hud-monitor' | grep -v pgrep && echo 'hud: still running' || echo 'hud: stopped'
"
            ;;
        start | restart)
            echo "=== SL HUD monitor ${action} (Pi) ==="
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
pkill -f 'sl_hud_monitor|sl-hud-monitor' 2>/dev/null || true
sleep 1
: > ${log}
PYTHONUNBUFFERED=1 setsid nohup /usr/bin/python3 \"\$(pwd)/scripts/sooperlooper/sl-hud-monitor.py\" >> ${log} 2>&1 < /dev/null &
sleep 3
pgrep -f 'sl_hud_monitor|sl-hud-monitor' > /dev/null && echo \"hud: running pid \$(pgrep -f 'sl-hud-monitor' | head -1)\" || echo 'hud: FAILED TO START' >&2
head -3 ${log}
echo '--- state file ---'
cat ~/.mpe_sl_hud_state.json 2>/dev/null || echo '(none yet)'
echo ''
"
            ;;
        *)
            echo "$MPE_CLI_NAME looper sl-hud: unknown action: $action" >&2
            exit 1
            ;;
    esac
}

cmd_looper_sl_health() {
    mpe_cli_require_config
    echo "=== SooperLooper engine health (Pi) ==="
    echo "Host: $PI_USER@$PI_HOST"
    mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
python3 scripts/sooperlooper/sl-health.py $*"
}

cmd_looper_sl_bench() {
    local action="${1:-start}"
    mpe_cli_require_config

    local mode="${MPE_SL_SYNC_MODE:-grid}"
    local clock="${MPE_SL_GRID_CLOCK:-internal}"
    local log="/tmp/sooperlooper-apc-bench.log"

    case "$action" in
        status)
            echo "=== APC bench status (Pi) ==="
            mpe_cli_remote_bash "
pgrep -af 'sooperlooper-apc-bench.py' | grep -v pgrep || echo 'bench: NOT RUNNING'
echo '--- startup ---'
grep -m5 -E 'bench:|APC \[' ${log} 2>/dev/null || echo '(no log)'
"
            ;;
        stop)
            echo "=== APC bench stop (Pi) ==="
            # The session unit has Restart=always: killing its process only restarts it.
            mpe_cli_remote_bash "$(mpe_cli_remote_repo_cd)
if systemctl cat mpe-looper-session.service >/dev/null 2>&1; then
    sudo -n systemctl stop mpe-looper-session.service
    echo \"bench: mpe-looper-session.service \$(systemctl is-active mpe-looper-session.service)\"
    exit 0
fi
pkill -f 'sooperlooper-apc-bench.py' 2>/dev/null || true
sleep 1
pgrep -af 'sooperlooper-apc-bench.py' | grep -v pgrep && echo 'bench: still running' || echo 'bench: stopped'
"
            ;;
        start | restart)
            echo "=== APC bench ${action} (Pi) ==="
            echo "Host: $PI_USER@$PI_HOST"
            echo "Mode: MPE_SL_SYNC_MODE=${mode} MPE_SL_GRID_CLOCK=${clock}"
            # Where the session unit is installed, systemd owns the bench: a
            # hand-launched copy would bypass the engine switch and fight the unit
            # for the APC. Refuses while the owner has the looper switched off.
            # Without the unit (a bench machine): absolute python path + explicit
            # cwd, because wrapper scripts have failed from the wrong cwd before
            # and the failure was silent.
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
$(mpe_cli_remote_looper_off_function)
if looper_off; then
    echo 'bench: the looper is switched off — run: mpe looper on' >&2
    exit 3
fi
if systemctl cat mpe-looper-session.service >/dev/null 2>&1; then
    bash scripts/restart-looper-session.sh
    exit \$?
fi
echo \"bench: repo at \$(git log --oneline -1)\"
pkill -f 'sooperlooper-apc-bench.py' 2>/dev/null || true
sleep 1
: > ${log}
cd \"\$(pwd)\"
MPE_SL_SYNC_MODE='${mode}' MPE_SL_GRID_CLOCK='${clock}' PYTHONUNBUFFERED=1 \
  setsid nohup /usr/bin/python3 \"\$(pwd)/scripts/sooperlooper-apc-bench.py\" \
  >> ${log} 2>&1 < /dev/null &
sleep 4
if pgrep -f 'sooperlooper-apc-bench.py' > /dev/null; then
  echo \"bench: running pid \$(pgrep -f 'sooperlooper-apc-bench.py' | head -1)\"
else
  echo 'bench: FAILED TO START' >&2
fi
echo '--- startup ---'
head -6 ${log}
"
            ;;
        *)
            echo "$MPE_CLI_NAME looper sl-bench: unknown action: $action (use start|restart|stop|status)" >&2
            exit 1
            ;;
    esac
}

cmd_looper_sl_stop() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    if [ "$target" = pi ]; then
        mpe_cli_require_config
        echo "=== SooperLooper stop all loops (Pi) ==="
        mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
bash scripts/sooperlooper/stop-all-loops.sh"
        return
    fi
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/stop-all-loops.sh" "$target" "SooperLooper stop all loops"
}

cmd_looper_sl_reset() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    if [ "$target" = pi ]; then
        mpe_cli_require_config
        echo "=== SooperLooper reset all loops (Pi) ==="
        mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
bash scripts/sooperlooper/reset-all-loops.sh"
        return
    fi
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/reset-all-loops.sh" "$target" "SooperLooper reset all loops"
}

cmd_looper_sl_restart() {
    local target
    target="$(mpe_cli_looper_sl_target "${1:-pi}")"
    if [ "$target" = pi ]; then
        mpe_cli_require_config
        echo "=== SooperLooper restart + JACK graph (Pi) ==="
        echo "Host: $PI_USER@$PI_HOST"
        mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
bash scripts/sooperlooper/restart-sooperlooper.sh"
        return
    fi
    mpe_cli_looper_run_sl_script "scripts/sooperlooper/restart-sooperlooper.sh" "$target" "SooperLooper restart + JACK graph"
}

cmd_looper_deploy() {
    mpe_cli_require_config
    local branch="${1:-$(mpe_cli_default_looper_branch)}"
    mpe_cli_validate_git_branch "$branch"
    echo "$MPE_CLI_NAME looper deploy → $PI_USER@$PI_HOST ($branch)"
    # CI gate, BEFORE the checkout moves. The Pi asks GitHub whether the
    # commit it is about to run has passed CI -- every job, the real-engine
    # one included -- using the gate script from the target commit itself,
    # so the checkout is never touched for a commit that is red, unjudged, or
    # unreachable. scripts/looper-deploy.sh gates again after the reset as a
    # belt for older paths; this is the braces. MPE_DEPLOY_SKIP_CI_GATE=1 on
    # the laptop skips both, and says so in the log.
    mpe_cli_remote_bash "$(mpe_cli_remote_repo_cd)
branch=$(printf '%q' "$branch")
skip_gate=$(printf '%q' "${MPE_DEPLOY_SKIP_CI_GATE:-0}")
export MPE_DEPLOY_SKIP_CI_GATE=\"\$skip_gate\"
git stash push -q -m mpe-looper-deploy -- scripts/mpe-looper.py 2>/dev/null || true
if ! git fetch origin \"\$branch\"; then
    echo \"mpe looper deploy: no remote branch '\$branch' — refusing to touch the checkout\" >&2
    echo \"mpe looper deploy: still on \$(git branch --show-current) @ \$(git log --oneline -1)\" >&2
    exit 1
fi
target=\$(git rev-parse \"origin/\$branch\")
if [ \"\$skip_gate\" = 1 ]; then
    echo \"mpe looper deploy: !! CI gate SKIPPED for \$target (MPE_DEPLOY_SKIP_CI_GATE=1)\"
else
    gate=\$(mktemp)
    if ! git show \"origin/\$branch:scripts/ci_gate.py\" > \"\$gate\" 2>/dev/null; then
        rm -f \"\$gate\"
        echo \"mpe looper deploy: origin/\$branch (\$target) carries no scripts/ci_gate.py — refusing to touch the checkout\" >&2
        exit 1
    fi
    if ! python3 \"\$gate\" --sha \"\$target\"; then
        rm -f \"\$gate\"
        echo \"mpe looper deploy: CI gate refused \$target — checkout untouched, still on \$(git log --oneline -1)\" >&2
        exit 1
    fi
    rm -f \"\$gate\"
fi
git checkout \"\$branch\"
git reset --hard \"origin/\$branch\"
if [ -x ./scripts/looper-deploy.sh ]; then
    ./scripts/looper-deploy.sh \"\$branch\"
else
    echo \"mpe looper deploy: scripts/looper-deploy.sh not found — git sync only (no looper restart)\"
fi"
}

cmd_looper_restart() {
    mpe_cli_require_config
    # mpe-looper.service does not exist on the appliance and never has. The
    # unit that runs looper-session.py — the APC bench and the HUD — is
    # mpe-looper-session.service. `mpe looper restart` is what you reach for
    # when the pads are dead, and it failed with "Unit not found" every time.
    #
    # Through restart-looper-session.sh, not a bare `systemctl restart`: the
    # script waits out the ALSA race, and reports a looper the owner switched
    # off as off (the unit's gate skips it) instead of a restart that did nothing.
    mpe_cli_remote_bash "$(mpe_cli_remote_repo_cd)
bash scripts/restart-looper-session.sh"
}

cmd_looper_debug() {
    mpe_cli_require_config
    local mode="${1:-}"
    case "$mode" in
        on | 1 | true)
            mpe_cli_ssh "sudo bash -c 'if grep -q \"^MPE_LOOPER_DEBUG=\" /etc/mpe/mpe.env 2>/dev/null; then sed -i \"s/^MPE_LOOPER_DEBUG=.*/MPE_LOOPER_DEBUG=1/\" /etc/mpe/mpe.env; else echo MPE_LOOPER_DEBUG=1 >> /etc/mpe/mpe.env; fi'"
            ;;
        off | 0 | false)
            mpe_cli_ssh "sudo bash -c 'if grep -q \"^MPE_LOOPER_DEBUG=\" /etc/mpe/mpe.env 2>/dev/null; then sed -i \"s/^MPE_LOOPER_DEBUG=.*/MPE_LOOPER_DEBUG=0/\" /etc/mpe/mpe.env; else echo MPE_LOOPER_DEBUG=0 >> /etc/mpe/mpe.env; fi'"
            ;;
        -h | --help | "")
            echo "Usage: $MPE_CLI_NAME looper debug on|off" >&2
            exit 1
            ;;
        *)
            echo "$MPE_CLI_NAME looper debug: use on or off" >&2
            exit 1
            ;;
    esac
    cmd_looper_restart
    echo "$MPE_CLI_NAME: MPE_LOOPER_DEBUG=$mode — reproduce stutter, then: mpe logs looper -n 30"
}

cmd_looper_buffer() {
    mpe_cli_require_config
    local size="${1:-}"
    case "$size" in
        512 | 1024) ;;
        -h | --help | "")
            echo "Usage: $MPE_CLI_NAME looper buffer 512|1024" >&2
            exit 1
            ;;
        *)
            echo "$MPE_CLI_NAME looper buffer: use 512 or 1024 (got: $size)" >&2
            exit 1
            ;;
    esac
    mpe_cli_ssh "sudo bash -c 'if grep -q \"^MPE_SURGE_BUFFER_SIZE=\" /etc/mpe/mpe.env 2>/dev/null; then sed -i \"s/^MPE_SURGE_BUFFER_SIZE=.*/MPE_SURGE_BUFFER_SIZE=${size}/\" /etc/mpe/mpe.env; else echo MPE_SURGE_BUFFER_SIZE=${size} >> /etc/mpe/mpe.env; fi'"
    mpe_cli_ssh "sudo systemctl restart surge-xt-cli.service"
    cmd_looper_restart
    echo "$MPE_CLI_NAME: MPE_SURGE_BUFFER_SIZE=${size} — restarted surge + looper"
    echo "  Verify: mpe sysinfo && mpe logs looper -n 8"
    echo "  Note: looper-audio-route.sh on forces 512 — skip during 1024 A/B"
}

cmd_looper_enable() {
    mpe_cli_require_config
    mpe_cli_ssh "sudo bash -c 'if grep -q \"^MPE_LOOPER_ENABLED=\" /etc/mpe/mpe.env 2>/dev/null; then sed -i \"s/^MPE_LOOPER_ENABLED=.*/MPE_LOOPER_ENABLED=1/\" /etc/mpe/mpe.env; else echo MPE_LOOPER_ENABLED=1 >> /etc/mpe/mpe.env; fi'"
    echo "$MPE_CLI_NAME: guard=on (MPE_LOOPER_ENABLED=1) — reboot for D5 guard test. This is the guard, not the owner's switch: mpe looper on|off"
}

cmd_looper_disable() {
    mpe_cli_require_config
    mpe_cli_ssh "sudo bash -c 'sed -i \"/^MPE_LOOPER_ENABLED=/d\" /etc/mpe/mpe.env'"
    echo "$MPE_CLI_NAME: guard=off (MPE_LOOPER_ENABLED removed)"
}
