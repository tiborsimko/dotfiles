#!/usr/bin/env bash

# Check which Kitty panes may receive NeoMutt keystrokes.
set -euo pipefail

dotfiles_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
mkdir -p "$test_dir/bin"
cat > "$test_dir/bin/kitten" <<'EOF'
#!/bin/sh
cat "$KITTY_TEST_STATE_FILE"
EOF
chmod +x "$test_dir/bin/kitten"

# Mail discovery works with untagged, manually launched processes in any OS
# window. An editor visiting a neomutt config and a shell mentioning neomutt
# must not receive mail keystrokes. Neither may a child sharing NeoMutt's
# foreground process group, regardless of which process appears first.
cat > "$test_dir/state.json" <<'EOF'
[
  {"tabs": [{"windows": [
    {"id": 1, "last_focused_at": 10, "cmdline": ["zsh"],
     "foreground_processes": [{"cmdline": ["/opt/homebrew/bin/neomutt"]}]},
    {"id": 2, "foreground_processes": [{"cmdline": ["nvim", "neomuttrc"]}]},
    {"id": 3, "foreground_processes": [{"cmdline": ["zsh", "-c", "neomutt"]}]}
  ]}]},
  {"tabs": [{"windows": [
    {"id": 4, "last_focused_at": 20,
     "foreground_processes": [{"cmdline": ["neomutt", "-f", "inbox"]}]},
    {"id": 5, "foreground_processes": []},
    {"id": 6, "last_focused_at": 30,
     "foreground_processes": [{"cmdline": ["sleep"]}, {"cmdline": ["neomutt"]}]},
    {"id": 7, "last_focused_at": 40,
     "foreground_processes": [{"cmdline": ["neomutt"]}, {"cmdline": ["nvim"]}]},
    {"id": 8}
  ]}]}
]
EOF
mail_ids=$(env PATH="$test_dir/bin:$PATH" KITTY_TEST_STATE_FILE="$test_dir/state.json" \
  "$dotfiles_dir/kitty/.config/kitty/neomutt-windows.sh")
if [[ $mail_ids != $'4\n1' ]]; then
  printf 'Error: NeoMutt discovery\nexpected: %q\nactual:   %q\n' $'4\n1' "$mail_ids" >&2
  exit 1
fi

echo "Kitty NeoMutt discovery: OK"
