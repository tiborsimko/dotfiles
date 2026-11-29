#!/bin/sh
#
# Jump to the email referenced by the given Taskwarrior task (looked up via the
# `mid` UDA). Finds a running NeoMutt in the same Kitty instance. The `,j` macro
# sources the Notmuch virtual-folder query prepared in ~/.cache/neomutt-jump.rc;
# Kitty then focuses that pane and its tab/OS window.
set -eu

if [ $# -ne 1 ]; then
  echo "Usage: task-jump-mail.sh <task-id-or-uuid>" >&2
  exit 2
fi

mid=$(task _get "$1.mid" 2>/dev/null || true)

if [ -z "$mid" ]; then
  echo "task-jump-mail.sh: task $1 has no mid attribute" >&2
  exit 1
fi

if ! command -v kitten >/dev/null 2>&1 || [ -z "${KITTY_LISTEN_ON:-}" ]; then
  echo "task-jump-mail.sh: not running inside the local Kitty instance" >&2
  exit 1
fi

kitty_config=${KITTY_CONFIG_DIRECTORY:-$HOME/.config/kitty}
if ! mail_windows=$("$kitty_config/neomutt-windows.sh"); then
  echo "task-jump-mail.sh: cannot query NeoMutt panes in this Kitty instance" >&2
  exit 1
fi
mail_window=$(printf '%s\n' "$mail_windows" | head -n 1)
if [ -z "$mail_window" ]; then
  echo "task-jump-mail.sh: no available NeoMutt pane — return from its editor or start NeoMutt in this Kitty instance" >&2
  exit 1
fi
kitty_match="id:$mail_window"

# Refresh Notmuch so folder moves since the last mbsync are picked up.
notmuch new --quiet >/dev/null 2>&1 || true

cache_root="${XDG_CACHE_HOME:-$HOME/.cache}"
jump_file="$cache_root/neomutt-jump.rc"
printf 'push "<vfolder-from-query>id:%s<enter>"\n' "$mid" > "$jump_file"
kitten @ send-text --match "$kitty_match" ',j'
exec kitten @ focus-window --match "$kitty_match"
