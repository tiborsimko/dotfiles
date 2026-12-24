#!/usr/bin/env bash
#
# List recently updated local or remote branches behind `git b`.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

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
remote=false
selector=

usage() {
  cat >&2 <<EOF
Usage:
  git b [filter]
  git b -r|--remote [remote]

List local branches by commit date, optionally filtering their names. Use
--remote to list all remote-tracking branches or those belonging to one remote.
EOF
}

die() {
  print_error "$*"
  exit 1
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    -r | --remote)
      remote=true
      ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      die "Unknown option: $1."
      ;;
    *)
      [ -z "$selector" ] || die "Only one filter or remote is allowed."
      selector=$1
      ;;
  esac
  shift
done

if [ "$remote" = true ]; then
  ref_pattern=refs/remotes
  [ -z "$selector" ] || ref_pattern="$ref_pattern/$selector"
else
  ref_pattern=refs/heads
  [ -z "$selector" ] || ref_pattern="$ref_pattern/*$selector*"
fi

git for-each-ref \
  --format='%(committerdate:short) %(refname)' \
  --sort=committerdate "$ref_pattern"
