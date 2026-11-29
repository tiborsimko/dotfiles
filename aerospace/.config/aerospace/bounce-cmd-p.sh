#!/bin/bash
#
# Focus the default terminal, wait until it is frontmost, then synthesize Cmd-P
# so Kitty's picker fires. Karabiner excludes Kitty and Ghostty from this route;
# Ghostty currently has no Cmd-P binding in these dotfiles.
#
# Usage: bounce-cmd-p.sh

set -euo pipefail

# Karabiner's shell_command runs with a minimal PATH; reach Homebrew tools.
export PATH="/opt/homebrew/bin:$PATH"

TERMINAL_BINDING=$(aerospace config --get mode.main.binding.ctrl-alt-cmd-t)
TERMINAL_APP=${TERMINAL_BINDING##*focus-app.sh }

if [ "$TERMINAL_APP" = "$TERMINAL_BINDING" ]; then
    echo "Cannot determine the default terminal from AeroSpace" >&2
    exit 1
fi

TERMINAL_APP=${TERMINAL_APP%%;*}
TERMINAL_APP=${TERMINAL_APP##* }

case "$TERMINAL_APP" in
    '' | *[!A-Za-z0-9._-]*)
        echo "Invalid default terminal in AeroSpace: $TERMINAL_APP" >&2
        exit 1
        ;;
esac

# Stay on this workspace if it already has a terminal window. Otherwise let
# macOS activate the app, without choosing a window by title or sending reopen.
WINDOW_ID=$(aerospace list-windows --workspace focused --json 2>/dev/null |
    jq -r --arg app "$TERMINAL_APP" '[.[] | select(.["app-name"] == $app)]
      | .[0]["window-id"] // empty') || WINDOW_ID=""
ACTIVATE_TERMINAL=true
if [ -n "$WINDOW_ID" ] && aerospace focus --window-id "$WINDOW_ID"; then
    ACTIVATE_TERMINAL=false
fi

/usr/bin/osascript - "$TERMINAL_APP" "$ACTIVATE_TERMINAL" <<'OSA'
on run argv
  set terminalName to item 1 of argv

  if item 2 of argv is "true" then
    tell application terminalName to activate
  end if

  tell application "System Events"
    repeat 25 times
      if exists application process terminalName then
        if frontmost of application process terminalName then
          keystroke "p" using command down
          return
        end if
      end if
      delay 0.02
    end repeat
  end tell
  error "Default terminal did not become frontmost; Cmd-P was not sent."
end run
OSA
