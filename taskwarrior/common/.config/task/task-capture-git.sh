#!/usr/bin/env bash
#
# Capture a GitHub/GitLab issue or pull/merge request from the current
# checkout, or complete a clipboard capture whose whole description is a
# supported forge URL.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

script_name=${0##*/}

# Output helpers shared by the dotfiles scripts; keep them in step.
# shellcheck disable=SC2329
{
  if [ -t 1 ] && [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then STDOUT_COLOUR=true; else STDOUT_COLOUR=false; fi
  if [ -t 2 ] && [ "${TERM:-dumb}" != dumb ] && [ -z "${NO_COLOR:-}" ]; then STDERR_COLOUR=true; else STDERR_COLOUR=false; fi

  print_arrow() {
    if [ "$STDOUT_COLOUR" = true ]; then
      printf '\033[%s;1m==>\033[0m \033[1m%s\033[0m\n' "$1" "$2"
    else
      printf '==> %s\n' "$2"
    fi
  }

  print_label() {
    if [ "$STDERR_COLOUR" = true ]; then
      printf '\033[%s;1m%s:\033[0m %s\n' "$1" "$2" "$3" >&2
    else
      printf '%s: %s\n' "$2" "$3" >&2
    fi
  }

  print_heading() { print_arrow 34 "$*"; }
  print_command() { print_arrow 32 "$*"; }
  print_success() { printf '%s\n' "$*"; }
  print_warning() { print_label 33 Warning "$*"; }
  print_error() { print_label 31 Error "$*"; }

  format_command() {
    local arg display="" quote="'" escaped="'\\''"
    for arg in "$@"; do
      case $arg in
      "{}") ;;
      "" | *[!A-Za-z0-9_./=:,+@%-]*)
        arg="'${arg//$quote/$escaped}'"
        ;;
      esac
      display="$display $arg"
    done
    printf '%s' "${display# }"
  }

  # Not for shell functions (set -e does not apply inside them) or captured
  # output (announce such commands with print_command instead).
  run_cmd() {
    local display status=0
    display=$(format_command "$@")
    print_command "$display"
    "$@" || status=$?
    if [ "$status" -ne 0 ]; then
      print_error "Command \`$display\` exited with status $status."
    fi
    return "$status"
  }
}
canonical_uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
common_file=${GIT_FORGE_COMMON:-"${XDG_CONFIG_HOME:-$HOME/.config}/git/git-forge-common.sh"}

usage() {
  cat >&2 <<EOF
Usage:
  $script_name capture <issue|pr> <number> [task-modifiers...]
  $script_name enrich <task-id-or-uuid>
EOF
}

die() {
  print_error "$*"
  exit 1
}

[ -r "$common_file" ] || die "Shared forge helper not found: $common_file."
# shellcheck source=git/.config/git/git-forge-common.sh
source "$common_file"

validate_modifiers() {
  local modifier

  for modifier in "$@"; do
    case "$modifier" in
      --* | description:* | status:* | uuid:* | rc.*)
        die "Unsupported task modifier: $modifier."
        ;;
      +?* | -?* | ?*:*)
        ;;
      *)
        die "Expected a Taskwarrior modifier, got: $modifier."
        ;;
    esac
  done
}

create_task() {
  local raw uuid

  if ! raw=$(task rc.verbose=new-uuid add "$@" -- "$forge_description"); then
    die "Task creation failed."
  fi

  uuid=$(
    printf '%s\n' "$raw" |
      sed -n 's/^Created task \([0-9a-f]\{8\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{4\}-[0-9a-f]\{12\}\)\.$/\1/p'
  )

  if [[ ! "$uuid" =~ $canonical_uuid_re ]]; then
    die "Task may have been created, but its UUID could not be parsed; do not retry automatically (output: $raw)."
  fi

  if ! task "$uuid" annotate -- "$forge_url"; then
    die "Task $uuid was created, but URL annotation failed; do not retry capture."
  fi

  printf 'Captured %s (%s): %s\n' "$uuid" "$forge_state" \
    "$forge_description"
}

capture() {
  [ "$#" -ge 2 ] || {
    usage
    exit 2
  }

  local item_kind=$1
  local reference=$2
  shift 2

  case "$item_kind" in
    issue | pr)
      ;;
    *)
      die "Item kind must be issue or pr."
      ;;
  esac

  [[ "$reference" =~ ^[0-9]+$ ]] || die "Issue or change-request number must be numeric."
  validate_modifiers "$@"
  detect_current_forge
  fetch_metadata "$current_forge" "$item_kind" "$reference" "$current_host"
  create_task "$@"
}

enrich() {
  [ "$#" -eq 1 ] || {
    usage
    exit 2
  }

  local selector=$1
  local uuid description lookup_url

  if [[ ! "$selector" =~ ^[0-9]+$ ]] &&
    [[ ! "$selector" =~ $canonical_uuid_re ]]; then
    die "Task selector must be an ID or canonical UUID."
  fi

  uuid=$(task _get "$selector.uuid" 2>/dev/null || true)
  [[ "$uuid" =~ $canonical_uuid_re ]] || die "Could not resolve task: $selector."

  description=$(task _get "$uuid.description" 2>/dev/null || true)
  lookup_url=${description%%\?*}
  lookup_url=${lookup_url%%\#*}
  lookup_url=${lookup_url%/}
  classify_url "$lookup_url" ||
    die "Task $selector does not have a bare supported forge URL."

  fetch_metadata "$url_forge" "$url_kind" "$url_reference" "$url_host" \
    "$url_project"

  if ! task "$uuid" annotate -- "$description"; then
    die "Could not preserve the original URL; description was not changed."
  fi

  if ! task "$uuid" modify -- "$forge_description"; then
    die "URL was annotated, but the readable description could not be applied."
  fi

  printf 'Enriched %s (%s): %s\n' "$uuid" "$forge_state" \
    "$forge_description"
}

require_command task
require_command sed

case "${1:-}" in
  capture)
    shift
    capture "$@"
    ;;
  enrich)
    shift
    enrich "$@"
    ;;
  -h | --help | help)
    usage
    ;;
  *)
    usage
    exit 2
    ;;
esac
