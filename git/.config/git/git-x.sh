#!/usr/bin/env bash
#
# Dispatch explicit, multi-step Git workflows behind `git x`.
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

usage() {
  cat >&2 <<EOF
Usage:
  git x land-branch <branch>
  git x land-pr <number>

Fast-forward master through a local branch or upstream pull request, push the
result, and delete the corresponding local branch. The pull request must be open
with green CI and, for land-branch, have the same commit as the local branch.
land-branch also deletes the origin branch once the pull request is merged.
EOF
}

die() {
  print_error "$*"
  exit 1
}

require_arguments() {
  local expected=$1
  shift
  [ "$#" -eq "$expected" ] || {
    usage
    exit 2
  }
}

# Print the latest commit of a pull request, provided that it may be landed.
# Everything is read in one query, so the checks belong to the printed commit.
checked_commit() {
  local number=$1 upstream result runs
  upstream=$(git remote get-url upstream) || die "No upstream remote."
  # The variable belongs to jq.
  # shellcheck disable=SC2016
  result=$(gh pr view "$number" -R "$upstream" \
    --json state,isDraft,baseRefName,headRefOid,statusCheckRollup --jq '
      [(.statusCheckRollup // [])[] | .conclusion // .state] as $checks |
      if .state != "OPEN" or .isDraft or .baseRefName != "master" then
        "is not open, ready and based on master"
      elif any($checks[]; . == "SUCCESS") and
        all($checks[]; . == "SUCCESS" or . == "SKIPPED" or . == "NEUTRAL")
      then .headRefOid
      else "does not have green CI" end') ||
    die "Cannot read pull request $number."
  [[ "$result" =~ ^[0-9a-f]{40}$ ]] || die "Pull request $number $result."

  # Runs without any jobs are missing from the checks, for example when they
  # could not start or when a new contributor needs an approval.
  runs=$(gh run list -R "$upstream" --commit "$result" \
    --limit 100 --json conclusion --jq 'map(select(.conclusion != "success" and
      .conclusion != "skipped" and .conclusion != "neutral")) | length') ||
    die "Cannot read CI runs of pull request $number."
  [ "$runs" = 0 ] || die "Pull request $number has CI runs without success."
  echo "$result"
}

# Move master to exactly the given commit and push it.
land_commit() {
  local commit=$1 branch=$2

  run_cmd git checkout master
  run_cmd git merge --ff-only upstream/master
  run_cmd git merge --ff-only "$commit"
  [ "$(git rev-parse master)" = "$commit" ] ||
    die "Local master has other commits; not pushing."
  run_cmd git branch -d "$branch"
  run_cmd git push upstream "$commit:refs/heads/master"
  run_cmd git push origin "$commit:refs/heads/master"
}

# Wait until GitHub marks the pull request as merged, because deleting its
# branch earlier closes it instead.
wait_for_merge() {
  local number=$1 upstream state
  upstream=$(git remote get-url upstream) || return 1
  for _ in {1..15}; do
    state=$(gh pr view "$number" -R "$upstream" --json state --jq .state) ||
      return 1
    [ "$state" != MERGED ] || return 0
    sleep 2
  done
  return 1
}

land_branch() {
  require_arguments 1 "$@"
  local branch=$1 upstream commit number checked

  git check-ref-format --branch "$branch" >/dev/null 2>&1 ||
    die "Invalid branch name: $branch."
  [ "$branch" != master ] || die "Refusing to land master into itself."

  commit=$(git rev-parse --verify --quiet "refs/heads/$branch") ||
    die "No local branch: $branch."
  upstream=$(git remote get-url upstream) || die "No upstream remote."
  number=$(gh pr list -R "$upstream" --head "$branch" --base master \
    --json number,headRefOid \
    --jq "[.[] | select(.headRefOid == \"$commit\").number][0] // empty")
  [ -n "$number" ] ||
    die "No open pull request for the current commit of $branch."
  checked=$(checked_commit "$number")
  [ "$checked" = "$commit" ] || die "Pull request $number has just changed."

  print_heading "Landing $branch (pull request $number)"
  run_cmd git fetch upstream
  run_cmd git fetch origin
  land_commit "$commit" "$branch"
  print_heading "Waiting for pull request $number to be merged"
  wait_for_merge "$number" ||
    die "Pull request $number is not confirmed as merged; keeping origin/$branch."
  # Keep the origin branch if it has received another commit meanwhile.
  run_cmd git push --force-with-lease="refs/heads/$branch:$commit" \
    origin ":refs/heads/$branch"
}

land_pr() {
  require_arguments 1 "$@"
  local number=$1 commit

  [[ "$number" =~ ^[0-9]+$ ]] || die "Pull-request number must be numeric."

  commit=$(checked_commit "$number")
  print_heading "Landing pull request $number"
  run_cmd git fetch upstream
  land_commit "$commit" "pr-$number"
}

case "${1:-}" in
  land-branch)
    shift
    land_branch "$@"
    ;;
  land-pr)
    shift
    land_pr "$@"
    ;;
  -h | --help | help)
    usage
    ;;
  *)
    usage
    exit 2
    ;;
esac
