#!/bin/bash
#
# Focus an app's window wherever it is; never launch the app.
# Order: a --prefer-title match, then any window of the app, each preferring
# the focused window, so that a qualifying one stays, then the focused
# workspace. Kitty breaks the remaining ties with its own focus history, so
# Hyper-T returns to the last terminal. Without a window, or if the query
# fails, stay put.
#
# Usage: focus-app.sh [--prefer-title <substring>] <app-name>
#
# Example: focus-app.sh --prefer-title "Zoom Meeting" Zoom

PREFER_TITLE=""
USAGE="Usage: $0 [--prefer-title <substring>] <app-name>"

while [ "$#" -gt 0 ]; do
    case "$1" in
        --prefer-title)
            if [ "$#" -lt 2 ]; then
                echo "$USAGE"
                exit 1
            fi
            PREFER_TITLE="$2"
            shift 2
            ;;
        *)
            break
            ;;
    esac
done

APP_NAME="$1"

if [ "$#" -ne 1 ] || [ -z "$APP_NAME" ]; then
    echo "$USAGE"
    exit 1
fi

# Decide from one snapshot, then focus once, so Hyper-0 returns to the origin.
# AeroSpace lists windows by app and title, not by recency, so rank explicitly
# and print the best-ranked windows that tie, as "window-id app-pid" lines.
# shellcheck disable=SC2016  # $app, $prefer and $focused are jq vars (bound via --arg), not shell vars
TIED='[.[] | select(.["app-name"] == $app)
      | . + {rank: [
          (if $prefer != "" and ((.["window-title"] // "") | contains($prefer)) then 0 else 1 end),
          (if (.["window-id"] | tostring) == $focused then 0 else 1 end),
          (if .["workspace-is-focused"] then 0 else 1 end)
        ]}]
    | sort_by(.rank)
    | (.[0].rank // null) as $best
    | .[] | select(.rank == $best) | "\(.["window-id"]) \(.["app-pid"])"'

# The default JSON omits the workspace fields, so request them explicitly.
WINDOWS=$(aerospace list-windows --all --json \
    --format '%{window-id} %{workspace-is-focused} %{app-name} %{app-pid} %{window-title}' 2>/dev/null) ||
    exit 0
# An empty workspace has no focused window, which simply matches nothing.
FOCUSED=$(aerospace list-windows --focused --format '%{window-id}' 2>/dev/null) || FOCUSED=""
CANDIDATES=$(printf '%s' "$WINDOWS" |
    jq -r --arg app "$APP_NAME" --arg prefer "$PREFER_TITLE" --arg focused "$FOCUSED" "$TIED" 2>/dev/null) ||
    exit 0
[ -n "$CANDIDATES" ] || exit 0
WINDOW_ID=${CANDIDATES%% *}

# Ask Kitty only when terminals of one Kitty process tie: its OS window IDs
# equal AeroSpace's, its socket is named after its PID in the per-user
# temporary directory, and its focus history says nothing about other processes.
if [ "$APP_NAME" = kitty ] && [ "$(printf '%s\n' "$CANDIDATES" | wc -l)" -gt 1 ] &&
    [ "$(printf '%s\n' "$CANDIDATES" | awk '{print $2}' | sort -u | wc -l)" -eq 1 ]; then
    KITTY_PID=$(printf '%s\n' "$CANDIDATES" | awk 'NR == 1 {print $2}')
    SOCKET="unix:$(getconf DARWIN_USER_TEMP_DIR)kitty-$KITTY_PID"
    RECENT=$(kitten @ --to "$SOCKET" kitten window-names.py recent 2>/dev/null) || RECENT=""
    for ID in $RECENT; do
        if printf '%s\n' "$CANDIDATES" | awk -v id="$ID" '$1 == id {found = 1} END {exit !found}'; then
            WINDOW_ID=$ID
            break
        fi
    done
fi
aerospace focus --window-id "$WINDOW_ID"
