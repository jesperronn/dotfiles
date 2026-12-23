# shellcheck shell=bash
# jira-cli wrapper: fetch the API token from 1Password for this one call.

JIRA_OP_REFERENCE="${JIRA_OP_REFERENCE:-op://stil/JIRA_API_TOKEN_NINE_JRJ/token}"

jira() {
  local dim="" reset=""

  # A token already in the environment wins. Completion and help need none,
  # so they never trigger a Touch ID prompt.
  case "${1:-}" in
    completion | __complete* | help | --help | -h | version)
      command jira "$@"
      return
      ;;
  esac
  if [[ -n "${JIRA_API_TOKEN:-}" ]]; then
    command jira "$@"
    return
  fi

  if [[ -z "${NO_COLOR:-}" && (-t 2 || -n "${FORCE_COLOR:-}") ]]; then
    dim=$'\033[90m'
    reset=$'\033[0m'
  fi
  printf '%sWaiting for 1Password: op run JIRA_API_TOKEN=%s...%s\n' \
    "$dim" "$JIRA_OP_REFERENCE" "$reset" >&2

  # --no-masking keeps stdout on the terminal, which the interactive views need.
  JIRA_API_TOKEN="$JIRA_OP_REFERENCE" op run --no-masking -- jira "$@"
}
