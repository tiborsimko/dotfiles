#!/bin/bash
#
# Gather the focused monitor's windows into a single column on the focused
# workspace, or send them back to the workspaces they came from. Windows moved
# by hand since then stay put. Undoing resets the layout of every workspace
# involved to the default accordion.
#
# Usage: gather-windows.sh [--undo]

# Stop at the first failure, so that the record below is never lost.
set -e

# One "window-id home-workspace gathered-on" line per gathered window, and one
# for a dummy window 0, so that undo resets the workspace if no others remain.
STATE="$(getconf DARWIN_USER_TEMP_DIR)aerospace-gathered-windows"

gather() {
    local focused here monitor windows homes moves
    focused=$(aerospace list-workspaces --focused --format '%{workspace} %{monitor-id}')
    read -r here monitor <<<"$focused"
    windows=$(aerospace list-windows --all --format '%{window-id} %{workspace} %{monitor-id}')

    # Gathering again keeps the recorded home of already gathered windows.
    touch "$STATE"
    homes=$(printf '%s\n' "$windows" | awk -v here="$here" -v monitor="$monitor" '
        !NF { next }
        pass == 1 { home[$1] = $2; at[$1] = $3; next }
        { from = ($1 in at && at[$1] == $2) ? home[$1] : $2 }
        { to = $3 == monitor ? here : $2 }
        from != to { print $1, from, to }
        END { print 0, here, here }
    ' pass=1 "$STATE" pass=2 -)
    printf '%s\n' "$homes" >"$STATE.new"

    moves=$(printf '%s\n' "$windows" | awk -v here="$here" -v monitor="$monitor" '
        NF && $3 == monitor && $2 != here { printf "move-node-to-workspace --window-id %s %s; ", $1, here }
    ')
    # A single eval lays the windows out once.
    aerospace eval "${moves}flatten-workspace-tree --workspace $here; layout --workspace $here --root v_accordion"
    # Replace the old record only once the windows have moved.
    mv "$STATE.new" "$STATE"
}

ungather() {
    local windows commands
    [ -f "$STATE" ] || exit 0
    windows=$(aerospace list-windows --all --format '%{window-id} %{workspace}')

    commands=$(printf '%s\n' "$windows" | awk '
        !NF { next }
        pass == 1 { home[$1] = $2; at[$1] = $3; involved[$3]; next }
        $1 in at && at[$1] == $2 {
            printf "move-node-to-workspace --window-id %s %s; ", $1, home[$1]
            involved[home[$1]]
        }
        END {
            for (workspace in involved)
                printf "%sflatten-workspace-tree --workspace %s; layout --workspace %s --root h_accordion", sep++ ? "; " : "", workspace, workspace
        }
    ' pass=1 "$STATE" pass=2 -)
    aerospace eval "$commands"
    rm -f "$STATE"
}

case "$*" in
    "") gather ;;
    --undo) ungather ;;
    *)
        echo "Usage: $0 [--undo]"
        exit 1
        ;;
esac
