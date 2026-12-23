#!/usr/bin/env bash
#
# Dispatch explicit, multi-step Git workflows behind `git x`.
set -euo pipefail

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:${PATH:-}"

script_name='git x'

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
  local red='' reset=''
  [ ! -t 2 ] || red=$'\033[1;31m' reset=$'\033[0m'
  echo "$red✘$reset $script_name: $*" >&2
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
  upstream=$(git remote get-url upstream) || die "no upstream remote"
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
    die "cannot read pull request $number"
  [[ "$result" =~ ^[0-9a-f]{40}$ ]] || die "pull request $number $result"

  # Runs without any jobs are missing from the checks, for example when they
  # could not start or when a new contributor needs an approval.
  runs=$(gh run list -R "$upstream" --commit "$result" \
    --limit 100 --json conclusion --jq 'map(select(.conclusion != "success" and
      .conclusion != "skipped" and .conclusion != "neutral")) | length') ||
    die "cannot read CI runs of pull request $number"
  [ "$runs" = 0 ] || die "pull request $number has CI runs without success"
  echo "$result"
}

# Move master to exactly the given commit and push it.
land_commit() {
  local commit=$1 branch=$2

  git checkout master
  git merge --ff-only upstream/master
  git merge --ff-only "$commit"
  [ "$(git rev-parse master)" = "$commit" ] ||
    die "local master has other commits; not pushing"
  git branch -d "$branch"
  git push upstream "$commit:refs/heads/master"
  git push origin "$commit:refs/heads/master"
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
    die "invalid branch name: $branch"
  [ "$branch" != master ] || die "refusing to land master into itself"

  commit=$(git rev-parse --verify --quiet "refs/heads/$branch") ||
    die "no local branch: $branch"
  upstream=$(git remote get-url upstream) || die "no upstream remote"
  number=$(gh pr list -R "$upstream" --head "$branch" --base master \
    --json number,headRefOid \
    --jq "[.[] | select(.headRefOid == \"$commit\").number][0] // empty")
  [ -n "$number" ] ||
    die "no open pull request for the current commit of $branch"
  checked=$(checked_commit "$number")
  [ "$checked" = "$commit" ] || die "pull request $number has just changed"

  git fetch upstream
  git fetch origin
  land_commit "$commit" "$branch"
  wait_for_merge "$number" ||
    die "pull request not confirmed as merged; keeping origin/$branch"
  # Keep the origin branch if it has received another commit meanwhile.
  git push --force-with-lease="refs/heads/$branch:$commit" \
    origin ":refs/heads/$branch"
}

land_pr() {
  require_arguments 1 "$@"
  local number=$1 commit

  [[ "$number" =~ ^[0-9]+$ ]] || die "pull-request number must be numeric"

  commit=$(checked_commit "$number")
  git fetch upstream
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
