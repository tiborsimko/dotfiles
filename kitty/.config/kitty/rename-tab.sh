#!/bin/bash
# Name the tab; an empty name restores its automatic label, Esc changes nothing.
set -euo pipefail

die() {
  printf '\n%s\n\nPress any key to close.' "$1" >&2
  IFS= read -r -n 1 _ || true
  exit 1
}

current=$(kitten @ ls | jq -er --argjson id "$KITTY_WINDOW_ID" '
  .[].tabs[] | select(any(.windows[]; .id == $id))
  | if .title_overridden then .title else "" end') ||
  die "rename-tab: cannot query the current tab"

status=0
name=$(fzf --height=100% --layout=reverse --border --border-label=' rename tab ' \
  --prompt='name> ' --query="$current" --bind='enter:print-query' < /dev/null) ||
  status=$?
case $status in
  0) ;; # Empty input deliberately restores the automatic label.
  130) exit 0 ;;
  *) die "rename-tab: fzf failed with status $status" ;;
esac

kitten @ set-tab-title --match "window_id:$KITTY_WINDOW_ID" -- "$name" ||
  die "rename-tab: cannot set the tab title"
