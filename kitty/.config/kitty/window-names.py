"""Name Kitty OS windows and report the names, which `kitten @ ls` omits.

`kitten @ kitten window-names.py` prints explicit names as JSON. Its modes:

- `rows PICKER_ID`: Cmd-P's rows, the OS windows with the picker's own last
  and then the presets not open yet, built here inside Kitty so that Cmd-P
  needs no `kitten @ ls`, Python start-up or `ps`.
- `goto OS_WINDOW_ID`: focus the pane to return to in that OS window, chosen
  only now, and print whether the window still exists.
- `find NAME`: the ID of the OS window of that name, if any.
- `recent`: the OS windows' platform IDs, which equal AeroSpace's window IDs,
  most recently focused first, so that Hyper-T can return to the last one.
- `new`: as Cmd-N runs it, open an OS window in the home directory named
  scratch1, scratch2 and so on.

Loaded as a watcher, it gives the windows Kitty opens at startup such names.
"""

import json
import os
import re
import runpy
from itertools import count

from kittens.tui.handler import result_handler
from kitty.constants import config_dir
from kitty.fast_data_types import (
    add_timer,
    get_os_window_title,
    os_window_focus_counters,
    set_os_window_title,
    wcswidth,
)
from kitty.launch import launch, parse_launch_args
from kitty.utils import platform_window_id


def main(args):
    pass


def return_pane(tab_manager):
    """Return the pane to come back to in an OS window, while it has any.

    Prefer the active tab's most recently used ordinary pane, then any tab's,
    then even an overlay: an overlay can outlive the pane it was opened for.
    Recognise overlays by that pane: focusing a pane below an overlay moves it
    on top, which turns overlay_parent the other way round.
    """
    every = [w for tab in tab_manager for w in tab]
    for panes in (list(tab_manager.active_tab or ()), every):
        ordinary = [
            w for w in panes if not getattr(w.creation_spec, "overlay_for", None)
        ]
        if ordinary:
            return max(ordinary, key=lambda w: w.last_focused_at)
    return max(every, key=lambda w: w.last_focused_at, default=None)


def picker_rows(boss, picker_id):
    """Yield name, marker and target of every OS window, then of presets.

    Order windows by Kitty's OS window focus counters, as Cmd-S does, so that
    the top row is Cmd-S's target, but put the picker's own window last, with
    a target that only closes the picker; mark alerts with !. Target the
    window, not a pane, as its panes may change while the list is open. Follow
    with presets that no OS window is named after, named +NAME, whose target
    opens them: presets are singletons, and typing a name's start reaches open
    windows without competing with presets, which start with +.
    """
    # Label windows exactly as the tab bar, which Kitty loads from here too.
    tab_bar = runpy.run_path(os.path.join(config_dir, "tab_bar.py"))
    counters = os_window_focus_counters()
    picker = boss.window_id_map.get(picker_id)
    rows, own = [], []
    for os_window_id, tab_manager in sorted(
        boss.os_window_map.items(),
        key=lambda item: counters.get(item[0], 0),
        reverse=True,
    ):
        if (target := return_pane(tab_manager)) is None:
            continue
        label, suffix = tab_bar["window_label"](os_window_id, target)
        alert = any(w.needs_attention for t in tab_manager for w in t)
        name = re.sub(r"\s+", " ", label + suffix).strip()
        if picker is not None and os_window_id == picker.os_window_id:
            own.append((name, "!" if alert else "", "stay"))
        else:
            rows.append((name, "!" if alert else "", f"window:{os_window_id}"))
    rows += own
    names = {
        get_os_window_title(os_window_id, True) for os_window_id in boss.os_window_map
    }
    presets = os.path.join(config_dir, "presets")
    for preset in sorted(os.listdir(presets) if os.path.isdir(presets) else ()):
        hidden = preset.startswith(".")  # Such as macOS's .DS_Store.
        if (
            not hidden
            and preset not in names
            and os.path.isfile(os.path.join(presets, preset))
        ):
            rows.append(("+" + preset, "", f"preset:{preset}"))
    width = max((wcswidth(name) for name, _, _ in rows), default=0)
    for name, marker, target in rows:
        # The name alone fills the first field, so that ^prefix queries match it.
        yield f"{name}{' ' * (width - wcswidth(name) + 1)}\t{marker}\t{target}"


def goto_window(boss, os_window_id):
    """Focus the pane to return to in an OS window; False if it has gone."""
    tab_manager = boss.os_window_map.get(os_window_id)
    pane = return_pane(tab_manager) if tab_manager is not None else None
    if pane is None:
        return False
    boss.set_active_window(pane, switch_os_window_if_needed=True)
    return True


def find_window(boss, name):
    """Return the ID of the OS window called name, if any."""
    for os_window_id in boss.os_window_map:
        if get_os_window_title(os_window_id, True) == name:
            return str(os_window_id)
    return ""


def scratch_name(boss):
    """Return the first scratch name no OS window has."""
    names = {get_os_window_title(i, True) for i in boss.os_window_map}
    return next(f"scratch{n}" for n in count(1) if f"scratch{n}" not in names)


def new_scratch_window(boss):
    spec = parse_launch_args(["--type=os-window", "--cwd=~"])
    if (window := launch(boss, spec.opts, spec.args)) is not None:
        # Name it only now: a title given at creation can never be changed.
        set_os_window_title(window.os_window_id, scratch_name(boss))


def on_load(boss, data):
    """Name the windows Kitty opened itself at startup, as Cmd-N names its own."""

    def name_unnamed(timer_id):
        for os_window_id, tab_manager in boss.os_window_map.items():
            if not get_os_window_title(os_window_id, True):
                set_os_window_title(os_window_id, scratch_name(boss))
                tab_manager.mark_tab_bar_dirty()  # Renaming alone does not redraw.

    # Kitty loads watchers while creating its first window; wait until it exists.
    add_timer(name_unnamed, 0, False)


@result_handler(no_ui=True)
def handle_result(args, answer, target_window_id, boss):
    if len(args) > 2 and args[1] == "rows":
        return "\n".join(picker_rows(boss, int(args[2])))
    if len(args) > 2 and args[1] == "goto":
        return goto_window(boss, int(args[2]))
    if len(args) > 1 and args[1] == "recent":
        counters = os_window_focus_counters()
        recent = sorted(
            boss.os_window_map, key=lambda i: counters.get(i, 0), reverse=True
        )
        return " ".join(
            str(p) for i in recent if (p := platform_window_id(i)) is not None
        )
    if len(args) > 2 and args[1] == "find":
        return find_window(boss, args[2])
    if len(args) > 1 and args[1] == "new":
        new_scratch_window(boss)
        return None
    names = {}
    for os_window_id in boss.os_window_map:
        if name := get_os_window_title(os_window_id, True):
            names[str(os_window_id)] = name
    return json.dumps(names)
