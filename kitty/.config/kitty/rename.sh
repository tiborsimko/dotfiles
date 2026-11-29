#!/bin/bash
# Name the tab or OS window; an empty name restores the automatic label, Esc changes nothing.
set -euo pipefail

target=${1:-}

die() {
  printf '\n%s\n\nPress any key to close.' "$1" >&2
  IFS= read -r -n 1 _ || true
  exit 1
}

case "$target" in
  tab)
    current=$(kitten @ ls | jq -er --argjson id "$KITTY_WINDOW_ID" '
      .[].tabs[] | select(any(.windows[]; .id == $id))
      | if .title_overridden then .title else "" end') ||
      die "rename: cannot query the current tab"
    ;;
  window)
    # `kitten @ ls` omits OS window names, so window-names.py supplies them.
    os_window=$(kitten @ ls | jq -er --argjson id "$KITTY_WINDOW_ID" '
      .[] | select(any(.tabs[].windows[]; .id == $id)) | .id') ||
      die "rename: cannot query the current OS window"
    current=$(kitten @ kitten window-names.py | jq -er --arg id "$os_window" '.[$id] // ""') ||
      die "rename: cannot query the OS window names"
    ;;
  *) die "usage: rename.sh tab|window" ;;
esac

status=0
name=$(fzf --height=100% --layout=reverse --border --border-label=" rename $target " \
  --prompt='name> ' --query="$current" --bind='enter:print-query' < /dev/null) ||
  status=$?
case $status in
  0) ;; # Empty input deliberately restores the automatic label.
  130) exit 0 ;;
  *) die "rename: fzf failed with status $status" ;;
esac

if [[ $target == tab ]]; then
  kitten @ set-tab-title --match "window_id:$KITTY_WINDOW_ID" -- "$name" ||
    die "rename: cannot set the tab title"
else
  kitten @ set-os-window-title --match "id:$KITTY_WINDOW_ID" -- "$name" ||
    die "rename: cannot set the OS window title"
fi
