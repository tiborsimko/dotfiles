#!/bin/bash
# Switch Kitty OS windows, opening presets, or search panes, most recent first, the current one last.

set -euo pipefail

mode=${1:-panes}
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

case $mode in
  panes|windows) ;;
  *) die "usage: window-picker.sh [panes|windows]" ;;
esac

if [[ $mode == windows ]]; then
  # Keep Cmd-P fast: one call builds the rows inside Kitty.
  targets=$(kitten @ kitten window-names.py rows "$picker_id") ||
    die "window-picker: cannot list OS windows"
else
  kitty_state=$(kitten @ ls) || die "window-picker: cannot query Kitty"
  # `kitten @ ls` omits OS window names, so window-names.py supplies them.
  window_names=$(kitten @ kitten window-names.py) ||
    die "window-picker: cannot query OS window names"
  # Use Kitty's width helpers; resolve Stow's launcher symlink to find the helper.
  targets=$(kitty +runpy 'import pathlib, runpy, sys; runpy.run_path(str(pathlib.Path(sys.argv[1]).resolve().with_suffix(".py")), run_name="__main__")' \
    "${BASH_SOURCE[0]}" "$picker_id" "$window_names" <<< "$kitty_state") ||
    die "window-picker: cannot build the pane list"
fi
[[ -n "$targets" ]] || exit 0 # Nothing to pick from.

if [[ $mode == windows ]]; then
  # Match names from their start; jump once typing leaves a single row, but
  # always show the list first, also when it holds a single window.
  fzf_options=(--border-label=' switch window ' --prompt='window> '
    --exact --query='^' --bind='one:accept'
    --bind='start:unbind(one)' --bind='change:rebind(one)')
else
  fzf_options=(--border-label=' switch pane ' --prompt='pane> ')
fi
# Show the marker field, but match only the first.
status=0
selection=$(fzf --sync --height=100% --layout=reverse --border --no-multi --ansi \
  --tiebreak=index --ignore-case --delimiter=$'\t' --nth=1 '--with-nth=1,2' \
  --tabstop=1 "${fzf_options[@]}" <<< "$targets") || status=$?
case $status in
  0) ;;
  1|130) exit 0 ;; # No match or user cancellation.
  *) die "window-picker: fzf failed with status $status" ;;
esac
[[ -n "$selection" ]] || exit 0

# The final field is an opaque target, never part of display or fuzzy matching.
target=${selection##*$'\t'}
case $target in
  stay) ;; # The current OS window or pane: closing the picker returns to it.
  preset:*) exec "${BASH_SOURCE[0]%/*}/open-preset.sh" "${target#preset:}" ;;
  window:*)
    [[ $(kitten @ kitten window-names.py goto "${target#window:}") == True ]] ||
      die "window-picker: the selected OS window has closed"
    ;;
  *)
    kitten @ focus-window --match "id:$target" ||
      die "window-picker: cannot focus the selected pane"
    ;;
esac
