# shellcheck shell=bash
cmd_logs() {
    mpe_cli_require_config
    local target="${1:-}"
    local lines="$MPE_LOG_LINES_DEFAULT"
    shift || true
    while [ $# -gt 0 ]; do
        case "$1" in
            -n)
                shift
                lines="$(mpe_cli_clamp_log_lines "${1:-}")"
                ;;
            -h | --help)
                echo "Usage: $MPE_CLI_NAME logs <surge|touch|looper|watchdog|jackd> [-n N]"
                exit 0
                ;;
            *)
                echo "$MPE_CLI_NAME logs: unknown option: $1" >&2
                exit 1
                ;;
        esac
        shift
    done
    case "$target" in
        surge)
            mpe_cli_remote_bash "tail -n $lines \"\${MPE_SURGE_LOG:-\$HOME/surge-cli.log}\" 2>/dev/null || echo '(no surge log)'"
            ;;
        touch)
            mpe_cli_ssh "journalctl -u touch-patch-browser.service -n $lines --no-pager"
            ;;
        looper)
            # mpe-looper.service never started (see restart.sh), so this used to
            # tail an empty journal and read as a healthy, quiet service. The
            # looper's real evidence is the watchdog unit plus the engine's own
            # stdout, which restart-sooperlooper.sh redirects to a log.
            # The header must name the file actually being tailed. Single quotes
            # here printed the literal "${MPE_SL_ENGINE_LOG:-/tmp/sooperlooper.log}".
            mpe_cli_ssh "journalctl -u sl-watchdog.service -n $lines --no-pager
_log=\"\${MPE_SL_ENGINE_LOG:-/tmp/sooperlooper.log}\"
echo ''
echo \"=== engine stdout (\$_log) ===\"
tail -n $lines \"\$_log\" 2>/dev/null || echo '(no engine log — started outside restart-sooperlooper.sh?)'"
            ;;
        watchdog)
            mpe_cli_ssh "journalctl -u surge-watchdog.service -n $lines --no-pager"
            ;;
        jackd)
            mpe_cli_ssh "journalctl -u mpe-jackd.service -n $lines --no-pager"
            ;;
        "" | -h | --help)
            echo "Usage: $MPE_CLI_NAME logs <surge|touch|looper|watchdog> [-n N]" >&2
            exit 1
            ;;
        *)
            echo "$MPE_CLI_NAME logs: unknown target: $target (use surge, touch, looper, watchdog, or jackd)" >&2
            exit 1
            ;;
    esac
}
