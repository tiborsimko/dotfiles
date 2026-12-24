#!/usr/bin/env bash

# Verify the dotfiles environment to ensure that shell loads cleanly,
# Mise-managed binaries run, helm-diff plugin is installed.

set -eo pipefail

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

passed=0
failed=0
warnings=0
dotfiles_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

section() { print_heading "$1"; }

check() {
  local bin=$1 cmd=$2
  if ! command -v "$bin" >/dev/null 2>&1; then
    print_warning "$bin is missing."
    warnings=$((warnings + 1))
    return 0
  fi
  if output=$(bash -o pipefail -c "$cmd" 2>&1); then
    printf '%s\n' "$output"
    passed=$((passed + 1))
  else
    printf '%s\n' "$output" >&2
    print_error "$bin check failed."
    failed=$((failed + 1))
  fi
}

abbrev_keys() {
  local file=$1 marker=$2
  awk -v marker="$marker" '
    index($0, marker) {
      in_table = 1
      next
    }
    in_table && /^[[:space:]]*\)/ {
      exit
    }
    in_table {
      line = $0
      sub(/[[:space:]]*#.*/, "", line)
      sub(/^[[:space:]]*/, "", line)
      if (line == "") {
        next
      }
      if (line ~ /^\[/) {
        sub(/^\[/, "", line)
        sub(/\].*$/, "", line)
      } else {
        sub(/[[:space:]].*$/, "", line)
      }
      print line
    }
  ' "$file"
}

check_abbrev_table() {
  local label=$1 file=$2 marker=$3
  local key keys_seen="" count=0 bad=0

  if ! grep -Fq "$marker" "$file"; then
    print_error "$label abbreviation table not found."
    failed=$((failed + 1))
    return
  fi

  while IFS= read -r key; do
    [[ -z "$key" ]] && continue
    count=$((count + 1))
    keys_seen="${keys_seen:+$keys_seen }$key"
    if [[ ! "$key" =~ ^[a-z]$ ]]; then
      print_error "$label abbreviation '$key' is not one lowercase letter."
      bad=1
    fi
  done < <(abbrev_keys "$file" "$marker")

  if ((count == 0)); then
    print_error "$label abbreviation table is empty."
    failed=$((failed + 1))
  elif ((bad > 0)); then
    failed=$((failed + 1))
  else
    echo "$label: OK ($keys_seen)"
    passed=$((passed + 1))
  fi
}

section "Command abbreviations"
check_abbrev_table "Zsh" "$dotfiles_dir/zsh/.config/zsh/.zshrc" \
  "typeset -gA ZSH_ABBREVS=("
check_abbrev_table "Bash" "$dotfiles_dir/bash/.bashrc" \
  "declare -A BASH_ABBREVS=("

section "Kitty configuration"
check python3 "python3 \"$dotfiles_dir/tests/test_kitty_config.py\""
check jq "\"$dotfiles_dir/tests/test-kitty-mail.sh\""
check kitty "kitty +runpy 'import runpy; runpy.run_path(\"$dotfiles_dir/tests/test_kitty_tab_bar.py\", run_name=\"__main__\")'"

section "Git aliases"
check bash "\"$dotfiles_dir/tests/test-git-aliases.sh\""

section "Git forge shortcuts"
check bash "\"$dotfiles_dir/tests/test-git-forge.sh\""

section "Task capture syntax"
check bash "\"$dotfiles_dir/tests/test-task-capture.sh\""

section "Interactive shell"
stderr=$(bash -lic true 2>&1 1>/dev/null |
  grep -vE "cannot set terminal process group|no job control in this shell" || true)
if [[ -z "$stderr" ]]; then
  echo "OK"
  passed=$((passed + 1))
else
  printf '%s\n' "$stderr" >&2
  print_error "Interactive shell printed errors."
  failed=$((failed + 1))
fi

section "Mise activation"
if ! command -v mise >/dev/null 2>&1; then
  print_warning "mise is missing."
  warnings=$((warnings + 1))
elif activate=$(mise activate bash 2>/dev/null); then
  eval "$activate"
  echo "OK"
  passed=$((passed + 1))
else
  print_error "mise activate failed."
  failed=$((failed + 1))
fi

section "Tool versions"
check nvim "nvim --version | head -1"
check starship "starship --version"
check helm "helm version --short"
check kubectl "kubectl version --client 2>/dev/null | head -1"
check kind "kind version"
check delta "delta --version"
check lazygit "lazygit --version | head -1"
check cr "cr version | head -1"
for v in 3.15 3.14 3.13 3.12 3.11 3.10 3.9 3.8; do
  check "python$v" "python$v --version"
done

if command -v helm >/dev/null 2>&1; then
  section "Helm plugins"
  if output=$(helm plugin list 2>&1); then
    printf '%s\n' "$output"
    if echo "$output" | grep -q '^diff'; then
      passed=$((passed + 1))
    else
      print_warning "helm-diff plugin is missing."
      warnings=$((warnings + 1))
    fi
  else
    printf '%s\n' "$output" >&2
    print_error "helm plugin list failed."
    failed=$((failed + 1))
  fi
fi

section "Test results"
verdict=""
add_result() { verdict="${verdict:+$verdict, }$1"; }
((passed == 0)) || add_result "$passed passed"
((failed == 0)) || add_result "$failed failed"
((warnings != 1)) || add_result "1 warning"
((warnings < 2)) || add_result "$warnings warnings"
echo "${verdict:-0 passed}"

if ((failed > 0)); then
  exit 1
fi
