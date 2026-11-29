#!/bin/bash
#
# Focus an app's window wherever it is; never launch the app.
# Order: a --prefer-title match, then any window of the app, each preferring
# the focused window, so that a qualifying one stays, then the focused
# workspace. Without a window, or if the query fails, stay put.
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
# AeroSpace lists windows by app and title, not by recency, so rank explicitly.
# shellcheck disable=SC2016  # $app, $prefer and $focused are jq vars (bound via --arg), not shell vars
PICK='[.[] | select(.["app-name"] == $app)]
    | sort_by([
        (if $prefer != "" and ((.["window-title"] // "") | contains($prefer)) then 0 else 1 end),
        (if (.["window-id"] | tostring) == $focused then 0 else 1 end),
        (if .["workspace-is-focused"] then 0 else 1 end)
      ])
    | .[0]["window-id"] // empty'

# The default JSON omits the workspace fields, so request them explicitly.
WINDOWS=$(aerospace list-windows --all --json \
    --format '%{window-id} %{workspace-is-focused} %{app-name} %{window-title}' 2>/dev/null) ||
    exit 0
# An empty workspace has no focused window, which simply matches nothing.
FOCUSED=$(aerospace list-windows --focused --format '%{window-id}' 2>/dev/null) || FOCUSED=""
WINDOW_ID=$(printf '%s' "$WINDOWS" |
    jq -r --arg app "$APP_NAME" --arg prefer "$PREFER_TITLE" --arg focused "$FOCUSED" "$PICK" 2>/dev/null) ||
    exit 0
[ -n "$WINDOW_ID" ] || exit 0
aerospace focus --window-id "$WINDOW_ID"
