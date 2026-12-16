# shellcheck shell=bash
# mpe deploy [branch]: put a branch on an image unit running in dev mode.
#
# On an image the app tree is read-only; dev mode (the appliance's
# scripts/dev-mode.sh) runs it from a git checkout on /state instead. This
# command calls that script's one fixed entry point. The appliance runs the
# CI gate on the target commit, fetches, fast-forwards and restarts the MPE
# services, and prints "deployed <branch> <sha>" last. No free-form input
# reaches the remote shell: the branch is validated and quoted here, and
# again on the appliance.

MPE_DEPLOY_DEFAULT_BRANCH="dev"

cmd_deploy() {
    mpe_cli_require_config
    local branch="${1:-$MPE_DEPLOY_DEFAULT_BRANCH}"
    mpe_cli_validate_git_branch "$branch"
    local skip="${MPE_DEPLOY_SKIP_CI_GATE:-0}"
    case "$skip" in 0 | 1) ;; *) echo "$MPE_CLI_NAME deploy: MPE_DEPLOY_SKIP_CI_GATE must be 0 or 1" >&2; exit 1 ;; esac
    echo "$MPE_CLI_NAME deploy → $PI_USER@$PI_HOST ($branch, dev mode)"
    local rc=0
    mpe_cli_ssh "sudo MPE_DEPLOY_SKIP_CI_GATE=$skip /opt/mpe/MPE-Module/scripts/dev-mode.sh deploy --branch $(printf '%q' "$branch")" || rc=$?
    case "$rc" in
        0) ;;
        2) echo "$MPE_CLI_NAME deploy: dev mode is off on the unit (turn it on there: scripts/dev-mode.sh on)" >&2 ;;
        3) echo "$MPE_CLI_NAME deploy: the unit's dev checkout has local changes or cannot fast-forward" >&2 ;;
        4) echo "$MPE_CLI_NAME deploy: CI has not passed for that commit (MPE_DEPLOY_SKIP_CI_GATE=1 to override)" >&2 ;;
        64) echo "$MPE_CLI_NAME deploy: the unit refused the branch name" >&2 ;;
    esac
    return "$rc"
}
