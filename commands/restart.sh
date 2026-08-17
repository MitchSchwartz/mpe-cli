# shellcheck shell=bash
# bin/mpe sources only config.sh, ssh.sh and validate.sh, so a command file that
# needs repo helpers must pull them in itself (looper.sh and test.sh do the same).
# Without this, `mpe restart looper` died on `mpe_cli_remote_repo_cd: command not
# found` and then ran the restart script from whatever directory it landed in.
# shellcheck source=../lib/repo.sh
source "$MPE_CLI_ROOT/lib/repo.sh"

cmd_restart() {
    mpe_cli_require_config
    local target="${1:-}"
    case "$target" in
        surge)
            mpe_cli_ssh "sudo systemctl restart surge-xt-cli.service && sudo systemctl start surge-watchdog.service"
            echo "$MPE_CLI_NAME: restarted surge-xt-cli.service (+ watchdog start)"
            ;;
        touch)
            mpe_cli_ssh "sudo systemctl restart touch-patch-browser.service"
            echo "$MPE_CLI_NAME: restarted touch-patch-browser.service"
            ;;
        looper)
            # Was `systemctl restart mpe-looper.service`, which exited 0 and did
            # nothing: that unit's ExecStart was stripped in 8e6759b and the unit
            # only ever logged "skipped, unmet condition". The looper is the
            # sooperlooper stack now, and it has no unit — restart-sooperlooper.sh
            # is its start path.
            echo "$MPE_CLI_NAME: restarting SooperLooper — THIS DESTROYS RECORDED LOOPS." >&2
            echo "  Use '$MPE_CLI_NAME looper sl-watchdog status' first if you are diagnosing;" >&2
            echo "  a wedge or orphan may be repairable without losing takes." >&2
            mpe_cli_remote_bash "$(mpe_cli_remote_repo_cd)
bash scripts/sooperlooper/restart-sooperlooper.sh"
            ;;
        jackd)
            mpe_cli_ssh "sudo systemctl restart mpe-jackd.service"
            echo "$MPE_CLI_NAME: restarted mpe-jackd.service"
            ;;
        watchdog)
            mpe_cli_ssh "sudo systemctl restart surge-watchdog.service"
            echo "$MPE_CLI_NAME: restarted surge-watchdog.service"
            ;;
        all)
            mpe_cli_remote_bash '
# shellcheck source=lib/mpe-services.sh
source "$MPE_MODULE_REPO/scripts/lib/mpe-services.sh"
mpe_restart_core_services
echo "  restarted surge + patch browser (+ boot animation when applicable)"
'
            echo "$MPE_CLI_NAME: restarted core services"
            ;;
        -h | --help | "")
            echo "Usage: $MPE_CLI_NAME restart <surge|touch|looper|jackd|all>" >&2
            exit 1
            ;;
        *)
            echo "$MPE_CLI_NAME restart: unknown target: $target (use surge, touch, looper, jackd, or all)" >&2
            exit 1
            ;;
    esac
}
