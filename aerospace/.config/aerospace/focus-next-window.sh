#!/bin/bash
#
# Cycle to the next window of the focused app across all workspaces. Useful
# when one app has multiple windows scattered across spaces.
#
# Usage: focus-next-window.sh

# Get current window info
CURRENT=$(aerospace list-windows --focused --json | jq -r '.[0]')
CURRENT_ID=$(echo "$CURRENT" | jq -r '.["window-id"]')
CURRENT_APP=$(echo "$CURRENT" | jq -r '.["app-name"]')

# Get the IDs of all windows of this app
WINDOWS=$(aerospace list-windows --all --json | jq -r --arg app "$CURRENT_APP" '.[] | select(.["app-name"] == $app) | .["window-id"]')

# Convert to an array
IDS=()
while read -r id; do
    [[ -z "$id" ]] && continue
    IDS+=("$id")
done <<< "$WINDOWS"

# Skip if only one window
[[ ${#IDS[@]} -le 1 ]] && exit 0

# Find current index and get next
for i in "${!IDS[@]}"; do
    if [[ "${IDS[$i]}" == "$CURRENT_ID" ]]; then
        NEXT_INDEX=$(( (i + 1) % ${#IDS[@]} ))
        # Focusing the window switches to its workspace.
        aerospace focus --window-id "${IDS[$NEXT_INDEX]}"
        exit 0
    fi
done
