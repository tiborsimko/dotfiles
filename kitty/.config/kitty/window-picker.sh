#!/bin/bash
# Search panes across Kitty OS windows, most recently focused first.

set -euo pipefail

picker_id=${KITTY_WINDOW_ID:-0}

die() {
  printf '\n%s\n\nPress any key to close.' "$1" >&2
  IFS= read -r -n 1 _ || true
  exit 1
}

for command_name in fzf kitty kitten ps; do
  command -v "$command_name" >/dev/null 2>&1 ||
    die "window-picker: missing command: $command_name"
done

kitty_state=$(kitten @ ls) || die "window-picker: cannot query Kitty"
# Use Kitty's width helpers; resolve Stow's launcher symlink to find the helper.
targets=$(kitty +runpy 'import pathlib, runpy, sys; runpy.run_path(str(pathlib.Path(sys.argv[1]).resolve().with_suffix(".py")), run_name="__main__")' \
  "${BASH_SOURCE[0]}" "$picker_id" <<< "$kitty_state") ||
  die "window-picker: cannot build the pane list"
[[ -n "$targets" ]] || exit 0 # The originating pane may be the only real pane.

status=0
selection=$(fzf --sync --height=100% --layout=reverse --border --no-multi --ansi \
  --border-label=' switch pane ' --prompt='pane> ' --tiebreak=index --ignore-case \
  --delimiter=$'\t' --nth=1 --with-nth=1 <<< "$targets") || status=$?
case $status in
  0) ;;
  1|130) exit 0 ;; # No match or user cancellation.
  *) die "window-picker: fzf failed with status $status" ;;
esac
[[ -n "$selection" ]] || exit 0

# The final field is an opaque target, never part of display or fuzzy matching.
target=${selection##*$'\t'}
kitten @ focus-window --match "id:$target" ||
  die "window-picker: cannot focus the selected pane"
