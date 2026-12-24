#!/usr/bin/env bash

# Activate dotfiles via GNU Stow.
#
# Packages are uncommented progressively as each is verified via
# `make docker-test`.

set -o errexit
set -o nounset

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

# Resolve package paths relative to this script so callers need not run it from
# the repository root.
repo_dir=$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
cd "$repo_dir"

help() {
  echo "Usage: $0 [options] <target>..."
  echo "Options:"
  echo "  --help        Show this help [default]"
  echo "Targets:"
  echo "  all           Stow all enabled packages"
  echo "  <package>     Stow one or more named packages"
  echo "Packages:"
  printf '  %s\n' "${packages[@]}"
}

detect_os() {
  case "$(uname -s)" in
    Darwin)
      echo macos
      ;;
    Linux)
      echo linux
      ;;
    *)
      print_error "Unsupported OS: $(uname -s)."
      exit 1
      ;;
  esac
}

stow_package() {
  local package=$1
  local target_dir=$2

  stow --no-folding --target="$target_dir" "$package"
}

stow_variant_package() {
  local package=$1
  local variant=$2
  local target_dir=$3

  if [ -d "$package/common" ]; then
    stow --no-folding --dir="$package" --target="$target_dir" common
  fi
  if [ -d "$package/$variant" ]; then
    stow --no-folding --dir="$package" --target="$target_dir" "$variant"
  fi
}

stow_folded_package() {
  local package=$1
  local target_dir=$2

  # Codex's skill scanner discovers a skill only when its *directory* is a
  # symlink; a symlinked SKILL.md inside a real directory (what --no-folding
  # produces) is not picked up. (Claude tolerates the file-symlink form, so it
  # stays on the default --no-folding path.) Pre-create the real skills/ parent
  # so stow tree-folds each leaf skill directory into a single directory symlink.
  local leaf
  while IFS= read -r leaf; do
    mkdir -p "$target_dir/$(dirname "$leaf")"
    # A real directory here is the stale --no-folding form, which stow will not
    # re-fold; fail with the one-time cleanup rather than reporting false success.
    if [ -d "$target_dir/$leaf" ] && [ ! -L "$target_dir/$leaf" ]; then
      print_error "$target_dir/$leaf is a real directory from an earlier" \
        "--no-folding stow, which stow cannot fold. Remove it first:"
      printf '  rm -rf "%s"\n' "$target_dir/$leaf" >&2
      exit 1
    fi
  done < <(cd "$package" && find . -type d -path '*/skills/*' -prune -print | sed 's|^\./||')

  stow --target="$target_dir" "$package"
}

packages=(
  aerospace
  bash
  claude
  codex
  colima
  dunst
  # flake8
  fontconfig
  ghostty
  git
  gnupg
  i3
  inputrc
  journal
  karabiner
  kitty
  lazygit
  mbsync
  mimeapps
  mise
  msmtp
  neomutt
  notmuch
  nvim
  oauth2
  picom
  reclaim
  rsync
  ssh
  sshuttle
  starship
  taskwarrior
  theme
  tmux
  xinit
  xmodmap
  xresources
  # zathura
  zsh
)

if [ $# -eq 0 ]; then
  help
  exit 0
fi

case "$1" in
  --help)
    help
    exit 0
    ;;
  all)
    ;;
  *)
    packages=("$@")
    ;;
esac

os=$(detect_os)
# STOW_TARGET overrides the default home directory; useful for temp-target test runs.
target_dir=${STOW_TARGET:-"$HOME"}

for package in "${packages[@]}"; do
  case "$package" in
    gnupg|mise|taskwarrior)
      stow_variant_package "$package" "$os" "$target_dir"
      ;;
    codex)
      stow_folded_package "$package" "$target_dir"
      ;;
    *)
      stow_package "$package" "$target_dir"
      ;;
  esac
done
