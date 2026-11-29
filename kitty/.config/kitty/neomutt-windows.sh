#!/bin/bash
# Find manually launched NeoMutt panes in this Kitty instance, most recent first.
# Require only NeoMutt in the foreground group: a child editor must not receive
# mail macros or theme-refresh keys.
set -euo pipefail

kitten @ ls | jq -r '
  [.[].tabs[].windows[]
   | select((.foreground_processes // []) as $p
       | ($p | length) > 0
         and all($p[]; ((.cmdline[0] // "") | split("/") | last) == "neomutt"))]
  | sort_by(.last_focused_at // 0) | reverse | .[].id
'
