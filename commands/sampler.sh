# shellcheck shell=bash
# The sampler's owner switch. Same verbs as `looper on|off|status`.

# shellcheck source=../lib/repo.sh
source "$MPE_CLI_ROOT/lib/repo.sh"
# shellcheck source=../lib/engine_switch.sh
source "$MPE_CLI_ROOT/lib/engine_switch.sh"

cmd_sampler() {
    local sub="${1:-}"
    case "$sub" in
        on | off | status)
            mpe_cli_engine_switch sampler "$sub"
            ;;
        -h | --help | help | "")
            echo "Usage: $MPE_CLI_NAME sampler on|off|status" >&2
            echo "  on|off   record the owner's choice and start/stop mpe-sampler.service" >&2
            echo "  status   what the engine switch says for the sampler and the looper" >&2
            [ -n "$sub" ] || exit 1
            ;;
        *)
            echo "$MPE_CLI_NAME sampler: unknown subcommand: $sub (use on|off|status)" >&2
            exit 1
            ;;
    esac
}
