#!/bin/bash
# Open a preset of ordinary panes in a new OS window named after it, or return
# to that window if it is already open. Cmd-P offers the presets.
set -euo pipefail

name=${1:-}
presets=${KITTY_CONFIG_DIRECTORY:-$HOME/.config/kitty}/presets

die() {
  printf '\n%s\n\nPress any key to close.' "$1" >&2
  IFS= read -r -n 1 _ || true
  exit 1
}

[[ -n "$name" ]] || die "usage: open-preset.sh NAME"
command -v kitten >/dev/null 2>&1 || die "open-preset: missing command: kitten"
[[ ${KITTY_WINDOW_ID:-} =~ ^[1-9][0-9]*$ ]] || die "open-preset: run this inside Kitty"
# Presets are singletons: return to the OS window already named after one.
existing=$(kitten @ kitten window-names.py find "$name") ||
  die "open-preset: cannot query OS window names"
if [[ -n "$existing" ]]; then
  [[ $(kitten @ kitten window-names.py goto "$existing") == True ]] ||
    die "open-preset: cannot focus the $name window"
  exit 0
fi
preset=$presets/$name
[[ -f "$preset" && -r "$preset" ]] || die "open-preset: cannot read $preset"
"$BASH" -n "$preset" || die "open-preset: syntax error in $name"

# Keep the picker visible while building, so launch errors remain readable.
launch() { # command-or-empty, then native launch options
  local command=$1
  shift
  if [[ -n "$command" ]]; then
    set -- --env "KITTY_SI_RUN_COMMAND_AT_STARTUP=$command" "$@"
  fi
  kitten @ launch --keep-focus --add-to-session='!' "$@"
}

title=
first=
last=
pane() { # directory [shell command]
  [[ -z "$first" ]] || die "open-preset: $name must contain only one pane command"
  [[ -d "$1" ]] || die "open-preset: directory does not exist: $1"
  last=$(launch "${2:-}" --type=os-window --cwd="$1") ||
    die "open-preset: cannot open the first pane in $1"
  [[ $last =~ ^[1-9][0-9]*$ ]] || die "open-preset: Kitty returned no pane ID"
  first=$last
}

split() { # vsplit|hsplit directory [shell command] [percentage for new pane]
  [[ -n "$last" ]] || die "open-preset: call pane before split in $name"
  [[ -d "$2" ]] || die "open-preset: directory does not exist: $2"
  case "$1" in
    vsplit|hsplit) ;;
    *) die "open-preset: unknown split direction: $1" ;;
  esac
  # --next-to picks the split; --match puts it in the correct tab even unfocused.
  last=$(launch "${3:-}" --match="window_id:$last" --next-to="id:$last" \
    --location="$1" --cwd="$2" --bias="${4:-0}") ||
    die "open-preset: cannot add the split in $2"
  [[ $last =~ ^[1-9][0-9]*$ ]] || die "open-preset: Kitty returned no pane ID"
}

# These are trusted shell fragments from this repository. Handle launch errors
# inside the functions: putting source in an || list changes Bash's errexit.
# shellcheck disable=SC1090
source "$preset"
[[ -n "$first" ]] || die "open-preset: $name did not create a pane"
# Name the OS window only now: a title given at creation can never be changed.
kitten @ set-os-window-title --match="id:$first" -- "$name" ||
  die "open-preset: cannot name the new OS window"
if [[ -n "$title" ]]; then
  kitten @ set-tab-title --match="window_id:$first" -- "$title" ||
    die "open-preset: cannot name the new tab"
fi
kitten @ focus-window --match="id:$first" ||
  die "open-preset: cannot focus the first pane"
