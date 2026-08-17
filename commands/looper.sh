# shellcheck shell=bash
# Looper yolo deploy + systemd restart (fixed SSH surface for agents).

# shellcheck source=../lib/repo.sh
source "$MPE_CLI_ROOT/lib/repo.sh"
# shellcheck source=../lib/target.sh
source "$MPE_CLI_ROOT/lib/target.sh"

mpe_cli_default_looper_branch() {
    # dev is the branch the Pi runs. This defaulted to yolo/looper-phase0 long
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
       $MPE_CLI_NAME looper buffer 512|1024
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

  deploy    git pull on Pi, checkout only (default branch: $(mpe_cli_default_looper_branch)).
            Does NOT restart the engine — that would destroy recorded loops.
  restart   Alias for sl-restart. DESTROYS recorded loops.
  buffer    Set MPE_JACK_BUFFER + MPE_SURGE_BUFFER_SIZE (mirrored) and restart Surge.
            The looper keeps the old period until sl-restart. Prefer touch Audio → Buffer
            or set-surge-audio.sh for a full graph restart.
  enable    Set MPE_LOOPER_ENABLED=1 in /etc/mpe/mpe.env (D5 guard test — reboot after)
  disable   Remove MPE_LOOPER_ENABLED from /etc/mpe/mpe.env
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
            echo "$MPE_CLI_NAME looper: unknown subcommand: $sub (use deploy|restart|debug|buffer|sl-clips|sl-smoke)" >&2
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

# Emits a snippet that sets $_unit=yes/no on the Pi: is the named unit actually
# installed there? The repo having the unit file proves nothing about the
# appliance — install-units.sh has to have run.
#
# Defaults to sl-watchdog.service for back-compat with existing call sites. The
# looper engine, APC bench and HUD writer gained units on 2026-08-17; before that
# they were hand-started here with `setsid nohup`, and running both would mean two
# HUD writers racing on one JSON file (the bench at least fails loudly, since it
# refuses to start without its OSC port).
mpe_cli_looper_sl_unit_check() {
    local unit="${1:-sl-watchdog.service}"
    cat <<EOF
_unit=no
systemctl list-unit-files ${unit} >/dev/null 2>&1 \\
  && [ -f /etc/systemd/system/${unit} ] && _unit=yes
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
$(mpe_cli_looper_sl_unit_check)
if [ \"\$_unit\" = yes ]; then
  systemctl is-active sl-watchdog.service >/dev/null 2>&1 \\
    && echo 'watchdog: running (sl-watchdog.service)' \\
    || echo 'watchdog: NOT RUNNING (sl-watchdog.service inactive)'
else
  pgrep -af 'sl-watchdog' | grep -v pgrep || echo 'watchdog: NOT RUNNING'
fi
echo '--- alarm file ---'
cat ~/.mpe_sl_watchdog.json 2>/dev/null | head -40 || echo '(none)'
echo ''
if [ \"\$_unit\" = yes ]; then
  journalctl -u sl-watchdog.service -n 8 --no-pager 2>/dev/null
else
  tail -8 ${log} 2>/dev/null
fi
"
            ;;
        stop)
            mpe_cli_remote_bash "
$(mpe_cli_looper_sl_unit_check)
if [ \"\$_unit\" = yes ]; then
  echo 'NOTE: sl-watchdog.service is installed with Restart=always — it will'
  echo '      come back in ~10s. To keep it down: sudo systemctl stop sl-watchdog'
  sudo systemctl stop sl-watchdog.service 2>/dev/null || true
fi
pkill -f 'sl-watchdog' 2>/dev/null || true
sleep 1
pgrep -af 'sl-watchdog' | grep -v pgrep && echo 'watchdog: still running' || echo 'watchdog: stopped'
"
            ;;
        start | restart)
            echo "=== SL watchdog ${action} (Pi) ==="
            # The unit is the single owner of UDP 9961. Starting a second
            # nohup'd copy alongside it does not fail visibly — the loser just
            # never receives an OSC reply and reports a wedged engine, whose
            # remedy destroys loops. So: defer to the unit whenever it exists.
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
$(mpe_cli_looper_sl_unit_check)
if [ \"\$_unit\" = yes ]; then
  pkill -f 'sl-watchdog.py' 2>/dev/null || true
  sudo systemctl restart sl-watchdog.service
  sleep 4
  systemctl is-active sl-watchdog.service >/dev/null 2>&1 \\
    && echo 'watchdog: running (sl-watchdog.service)' \\
    || { echo 'watchdog: FAILED TO START' >&2; }
  journalctl -u sl-watchdog.service -n 5 --no-pager 2>/dev/null
else
  echo 'NOTE: sl-watchdog.service not installed — running unsupervised.'
  echo '      It will not survive a reboot or its own crash. Install with:'
  echo '        sudo ./scripts/install-units.sh && sudo systemctl enable --now sl-watchdog'
  pkill -f 'sl-watchdog' 2>/dev/null || true
  sleep 1
  : > ${log}
  PYTHONUNBUFFERED=1 setsid nohup /usr/bin/python3 \"\$(pwd)/scripts/sooperlooper/sl-watchdog.py\" >> ${log} 2>&1 < /dev/null &
  sleep 4
  pgrep -f 'sl-watchdog' > /dev/null && echo \"watchdog: running pid \$(pgrep -f 'sl-watchdog' | head -1)\" || echo 'watchdog: FAILED TO START' >&2
  tail -5 ${log}
fi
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
$(mpe_cli_looper_sl_unit_check sl-hud-monitor.service)
if [ \"\$_unit\" = yes ]; then
  echo 'NOTE: sl-hud-monitor.service has Restart=always — pkill would just bounce it.'
  sudo systemctl stop sl-hud-monitor.service 2>/dev/null || true
  systemctl is-active sl-hud-monitor.service >/dev/null 2>&1 && echo 'hud: still running' || echo 'hud: stopped'
else
  pkill -f 'sl_hud_monitor|sl-hud-monitor' 2>/dev/null || true
  sleep 1
  pgrep -af 'sl_hud_monitor|sl-hud-monitor' | grep -v pgrep && echo 'hud: still running' || echo 'hud: stopped'
fi
"
            ;;
        start | restart)
            echo "=== SL HUD monitor ${action} (Pi) ==="
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
$(mpe_cli_looper_sl_unit_check sl-hud-monitor.service)
if [ \"\$_unit\" = yes ]; then
  sudo systemctl restart sl-hud-monitor.service
  sleep 3
  systemctl is-active sl-hud-monitor.service >/dev/null 2>&1 \\
    && echo 'hud: running (sl-hud-monitor.service)' \\
    || { echo 'hud: FAILED TO START' >&2; journalctl -u sl-hud-monitor.service -n 10 --no-pager; }
else
  pkill -f 'sl_hud_monitor|sl-hud-monitor' 2>/dev/null || true
  sleep 1
  : > ${log}
  PYTHONUNBUFFERED=1 setsid nohup /usr/bin/python3 \"\$(pwd)/scripts/sooperlooper/sl-hud-monitor.py\" >> ${log} 2>&1 < /dev/null &
  sleep 3
  pgrep -f 'sl_hud_monitor|sl-hud-monitor' > /dev/null && echo \"hud: running pid \$(pgrep -f 'sl-hud-monitor' | head -1)\" || echo 'hud: FAILED TO START' >&2
  head -3 ${log}
fi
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
            mpe_cli_remote_bash "
$(mpe_cli_looper_sl_unit_check mpe-apc-bench.service)
if [ \"\$_unit\" = yes ]; then
  echo 'NOTE: mpe-apc-bench.service has Restart=always — pkill would just bounce it.'
  sudo systemctl stop mpe-apc-bench.service 2>/dev/null || true
  systemctl is-active mpe-apc-bench.service >/dev/null 2>&1 && echo 'bench: still running' || echo 'bench: stopped'
else
  pkill -f 'sooperlooper-apc-bench.py' 2>/dev/null || true
  sleep 1
  pgrep -af 'sooperlooper-apc-bench.py' | grep -v pgrep && echo 'bench: still running' || echo 'bench: stopped'
fi
"
            ;;
        start | restart)
            echo "=== APC bench ${action} (Pi) ==="
            echo "Host: $PI_USER@$PI_HOST"
            echo "Mode: MPE_SL_SYNC_MODE=${mode} MPE_SL_GRID_CLOCK=${clock}"
            # Absolute python path + explicit cwd: wrapper scripts have failed
            # from the wrong cwd before and the failure was silent.
            mpe_cli_remote_bash "$(mpe_cli_looper_sl_pi_pull)
$(mpe_cli_looper_sl_unit_check mpe-apc-bench.service)
echo \"bench: repo at \$(git log --oneline -1)\"
if [ \"\$_unit\" = yes ]; then
  # MPE_SL_SYNC_MODE / MPE_SL_GRID_CLOCK come from /etc/mpe/mpe.env under the
  # unit, not from this shell — set them there to change them persistently.
  sudo systemctl restart mpe-apc-bench.service
  sleep 4
  if systemctl is-active mpe-apc-bench.service >/dev/null 2>&1; then
    echo 'bench: running (mpe-apc-bench.service)'
  else
    echo 'bench: FAILED TO START' >&2
    journalctl -u mpe-apc-bench.service -n 10 --no-pager
  fi
else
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
    # Syncs the checkout only. It used to end by running looper-deploy.sh, which
    # restarted mpe-looper.service; both that script and that unit's ExecStart
    # are gone. Restarting the sooperlooper engine destroys recorded loops, so a
    # deploy must NOT do it implicitly — it prints the command instead.
    mpe_cli_remote_bash "$(mpe_cli_remote_repo_cd)
branch=$(printf '%q' "$branch")
if ! git fetch origin \"\$branch\"; then
    echo \"mpe looper deploy: no remote branch '\$branch' — refusing to touch the checkout\" >&2
    echo \"mpe looper deploy: still on \$(git branch --show-current) @ \$(git log --oneline -1)\" >&2
    exit 1
fi
git checkout \"\$branch\"
git pull origin \"\$branch\"
echo \"mpe looper deploy: checkout synced. The engine is still running the OLD code.\"
echo \"  To load it:  $MPE_CLI_NAME looper sl-restart   (DESTROYS recorded loops)\"
echo \"  Watchdog and scripts pick up changes without a restart.\""
}

cmd_looper_restart() {
    # Kept as an alias so muscle memory still lands somewhere real. The v0 unit
    # it used to restart has no ExecStart and exits 0 doing nothing.
    cmd_looper_sl_restart "${1:-pi}"
}

cmd_looper_debug() {
    # MPE_LOOPER_DEBUG was read by scripts/mpe-looper.py, stripped in 8e6759b.
    # Nothing in MPE-Module reads it now (verified 2026-08-17), so this command
    # wrote a dead variable into /etc/mpe/mpe.env and reported success. Refuse
    # rather than quietly persist config nothing consumes.
    echo "$MPE_CLI_NAME looper debug: retired — MPE_LOOPER_DEBUG has no readers." >&2
    echo "  The v0 looper it configured was removed on 2026-08-12 (8e6759b)." >&2
    echo "  For the sooperlooper stack use:" >&2
    echo "    $MPE_CLI_NAME looper sl-watchdog status   # orphan / wedge / graph state" >&2
    echo "    $MPE_CLI_NAME logs looper -n 40           # watchdog unit + engine stdout" >&2
    echo "    $MPE_CLI_NAME looper sl-health            # is the COMMAND path alive?" >&2
    exit 1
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
    mpe_cli_ssh "sudo bash -c 'for key in MPE_JACK_BUFFER MPE_SURGE_BUFFER_SIZE; do if grep -q \"^\${key}=\" /etc/mpe/mpe.env 2>/dev/null; then sed -i \"s/^\${key}=.*/\${key}=${size}/\" /etc/mpe/mpe.env; else echo \${key}=${size} >> /etc/mpe/mpe.env; fi; done'"
    mpe_cli_ssh "sudo systemctl restart surge-xt-cli.service"
    echo "$MPE_CLI_NAME: MPE_JACK_BUFFER=${size} MPE_SURGE_BUFFER_SIZE=${size} (mirrored) — restarted surge"
    # Deliberately does NOT restart the looper. It used to restart
    # mpe-looper.service, which did nothing; the sooperlooper equivalent would
    # destroy every recorded loop as a side effect of a buffer change.
    echo "  The looper still holds the OLD period. A buffer change reaches it only"
    echo "  through a restart, which DESTROYS recorded loops — so do it deliberately:"
    echo "    $MPE_CLI_NAME looper sl-restart"
    echo "  Verify: mpe sysinfo && mpe logs looper -n 8"
}

cmd_looper_enable() {
    mpe_cli_require_config
    mpe_cli_ssh "sudo bash -c 'if grep -q \"^MPE_LOOPER_ENABLED=\" /etc/mpe/mpe.env 2>/dev/null; then sed -i \"s/^MPE_LOOPER_ENABLED=.*/MPE_LOOPER_ENABLED=1/\" /etc/mpe/mpe.env; else echo MPE_LOOPER_ENABLED=1 >> /etc/mpe/mpe.env; fi'"
    echo "$MPE_CLI_NAME: MPE_LOOPER_ENABLED=1 — reboot for D5 guard test"
}

cmd_looper_disable() {
    mpe_cli_require_config
    mpe_cli_ssh "sudo bash -c 'sed -i \"/^MPE_LOOPER_ENABLED=/d\" /etc/mpe/mpe.env'"
    echo "$MPE_CLI_NAME: MPE_LOOPER_ENABLED removed"
}
