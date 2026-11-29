#!/bin/bash
# Open a fresh tab of ordinary panes, optionally in a new OS window.
set -euo pipefail

target=${1:-}
presets=${KITTY_CONFIG_DIRECTORY:-$HOME/.config/kitty}/presets
origin=${KITTY_WINDOW_ID:-}

die() {
  printf '\n%s\n\nPress any key to close.' "$1" >&2
  IFS= read -r -n 1 _ || true
  exit 1
}

case "$target" in
  tab|os-window) ;;
  *) die "usage: open-preset.sh tab|os-window" ;;
esac
for command_name in fzf kitten; do
  command -v "$command_name" >/dev/null 2>&1 ||
    die "open-preset: missing command: $command_name"
done
[[ $origin =~ ^[1-9][0-9]*$ ]] || die "open-preset: run this inside Kitty"
[[ -d "$presets" ]] || die "open-preset: cannot find $presets"

shopt -s nullglob
names=()
for path in "$presets"/*; do
  [[ -f "$path" && -r "$path" ]] && names+=("${path##*/}")
done
[[ ${#names[@]} -gt 0 ]] || die "open-preset: no presets in $presets"

status=0
name=$(printf '%s\n' "${names[@]}" |
  fzf --height=100% --layout=reverse --border --no-multi \
    --border-label=" open preset in new ${target/-/ } " --prompt='preset> ') || status=$?
case $status in
  0) ;;
  1|130) exit 0 ;;
  *) die "open-preset: fzf failed with status $status" ;;
esac
[[ -n "$name" ]] || exit 0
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
  local args=(--type="$target" --cwd="$1")
  if [[ $target == tab ]]; then
    args+=(--match="window_id:$origin" --next-to="id:$origin")
  fi
  last=$(launch "${2:-}" "${args[@]}") ||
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
if [[ -n "$title" ]]; then
  kitten @ set-tab-title --match="window_id:$first" -- "$title" ||
    die "open-preset: cannot name the new tab"
fi
kitten @ focus-window --match="id:$first" ||
  die "open-preset: cannot focus the first pane"
