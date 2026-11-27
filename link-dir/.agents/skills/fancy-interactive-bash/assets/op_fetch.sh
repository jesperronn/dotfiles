#!/usr/bin/env bash
# shellcheck shell=bash
# op_fetch — fetch one field of a 1Password item for terminal scripts.
#
# Two ways to use it (the canonical copy is this file; a copy also lives in
# link-dir/.agents/skills/fancy-interactive-bash/assets/, kept identical by
# bin/op_fetch.test.sh):
#
#   1. Source it:  source "$(dirname "$(realpath "${BASH_SOURCE[0]}")")/lib/op_fetch.sh"
#   2. Copy the functions below into a script that must stay standalone
#      (e.g. one that is curl-piped or symlinked without bin/lib). Copy both
#      op_fetch and op_mask; they have no other dependencies.
#
# Usage:
#   token="$(op_fetch ITEM_NAME token MY_TOKEN_ENV)" || exit $?
#
# op_fetch <item> <field-label[,fallback-label...]> [env-var-name]
#   - If env-var-name is given and that variable is non-empty, its value is
#     used and `op` is never called (the override for CI/tests/no-op machines).
#   - Otherwise runs `op item get <item> --fields label=<field> --reveal`.
#     A comma-separated field list ("token,credential") tries each label in
#     order and uses the first non-empty value.
#   - Before the call a dim "Waiting for 1Password: <command>" hint goes to
#     stderr, since 1Password may block on Touch ID / unlock. The line stays
#     in the output (dim on a TTY or with FORCE_COLOR), so the log shows which
#     item was read.
#   - The secret goes to stdout only; all messaging goes to stderr.
#   - On failure prints "Could not fetch <item> from 1Password (exit N)" to
#     stderr and returns op's exit status (127 when `op` is not installed).
#
# op_mask <secret>
#   Prints "abc***xyz" (or "****" when the secret is 8 chars or fewer) so
#   verbose/debug output never shows the whole secret.
#
# Environment: NO_COLOR disables dimming; FORCE_COLOR dims even when stderr is
# not a TTY.

op_mask() {
  local secret="$1"
  if ((${#secret} > 8)); then
    printf '%s***%s' "${secret:0:3}" "${secret: -3}"
  else
    printf '****'
  fi
}

op_fetch() {
  local item="$1" fields="$2" env_name="${3:-}"
  local dim="" reset="" cmd field value="" status=0 hint=""

  if [[ -n "$env_name" && -n "${!env_name:-}" ]]; then
    printf '%s' "${!env_name}"
    return 0
  fi
  [[ -z "$env_name" ]] || hint="; or set $env_name"

  if ! command -v op >/dev/null 2>&1; then
    printf 'Could not fetch %s from 1Password: op (1Password CLI) not found%s\n' "$item" "$hint" >&2
    return 127
  fi

  if [[ -z "${NO_COLOR:-}" && (-t 2 || -n "${FORCE_COLOR:-}") ]]; then
    dim=$'\033[90m'
    reset=$'\033[0m'
  fi
  cmd="op item get $item --fields label=${fields%%,*}"
  printf '%sWaiting for 1Password: %s...%s\n' "$dim" "$cmd" "$reset" >&2

  local IFS=,
  for field in $fields; do
    status=0
    value="$(op item get "$item" --fields "label=$field" --reveal 2>/dev/null)" || status=$?
    ((status == 0)) && [[ -n "$value" ]] && break
    value=""
    ((status != 0)) || status=1
  done
  if [[ -z "$value" ]]; then
    printf 'Could not fetch %s from 1Password (exit %d)%s\n' "$item" "$status" "$hint" >&2
    return "$status"
  fi
  printf '%s' "$value"
}
