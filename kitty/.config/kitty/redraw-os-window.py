"""Recover from black text or padding after sleep without restarting any panes."""

from kittens.tui.handler import result_handler
from kitty.fast_data_types import (
    WINDOW_FULLSCREEN,
    WINDOW_MAXIMIZED,
    add_timer,
    get_os_window_geometry,
    get_os_window_title,
    os_window_focus_counters,
    os_window_font_size,
    set_os_window_title,
)
from kitty.layout.interface import create_layout_object_for
from kitty.os_window_size import WindowSize, WindowSizes
from kitty.session import Session
from kitty.shaders.slang import load_shader_programs


def main(args):
    pass


def replacement_window(boss, source):
    # An empty session supplies the native window geometry without spawning a shell.
    session = Session()
    session.session_name = source.created_in_session_name
    geometry = get_os_window_geometry(source.os_window_id)
    if geometry:
        session.os_window_position = geometry["x"], geometry["y"]
        session.os_window_size = WindowSizes(
            WindowSize(geometry["width"], "px"), WindowSize(geometry["height"], "px")
        )
        session.os_window_state = {
            WINDOW_FULLSCREEN: "fullscreen",
            WINDOW_MAXIMIZED: "maximized",
        }.get(geometry["state"], "normal")
    window_id = boss.add_os_window(
        session, wclass=source.wm_class, wname=source.wm_name
    )
    os_window_font_size(window_id, os_window_font_size(source.os_window_id))
    return boss.os_window_map[window_id]


def move_tab(boss, tab, window_id):
    # detach-tab transfers the current layout. Kitty caches layouts by tab
    # ID, so register all of them again for Cmd-Z to find the same splits.
    layouts = tab._used_layouts.copy()
    layouts[tab._current_layout_name] = tab.current_layout
    moved = boss._move_tab_to(tab, window_id)
    for name, layout in layouts.items():
        layout.set_owner(window_id, moved.id)
        create_layout_object_for.cache[name, window_id, moved.id, ""] = layout
    moved._used_layouts = layouts
    moved.active_fg, moved.active_bg = tab.active_fg, tab.active_bg
    moved.inactive_fg, moved.inactive_bg = tab.inactive_fg, tab.inactive_bg
    return moved.id


def redraw_window(boss, source):
    active_tab_idx = source.active_tab_idx
    active_pane = source.active_tab.active_window
    history = tuple(source.active_tab_history)
    name = get_os_window_title(source.os_window_id, True)
    target = replacement_window(boss, source)

    # detach-tab normally leaves OS-window docks behind, even on the last tab.
    if getattr(source, "os_window_docks", ()):
        source.park_os_window_docks(source.os_window_docks_host)
        target.os_window_docks.extend(source.os_window_docks)
        source.os_window_docks.clear()
        target._os_window_docks_parked = True

    new_ids = {}
    for tab in tuple(source):
        new_ids[tab.id] = move_tab(boss, tab, target.os_window_id)
    # The last move queues the old window for closure. Keep its caller waiting.
    on_close = boss.os_window_death_actions.pop(source.os_window_id, None)
    if on_close is not None:
        boss.os_window_death_actions[target.os_window_id] = on_close
    target.set_active_tab_idx(active_tab_idx)
    if active_pane is not None and active_pane is not target.active_tab.active_window:
        target.active_tab.set_active_window(active_pane)
    target.active_tab_history.clear()
    target.active_tab_history.extend(new_ids[i] for i in history if i in new_ids)
    if name:
        set_os_window_title(target.os_window_id, name)
        target.mark_tab_bar_dirty()


@result_handler(no_ui=True)
def handle_result(args, answer, target_window_id, boss):
    pane = boss.window_id_map.get(target_window_id)
    if pane is None:
        return
    # Snapshot before adding windows, skipping any already emptied for closure.
    origin = pane.os_window_id
    old_ids = {i for i, m in boss.os_window_map.items() if m.active_tab is not None}
    if origin not in old_ids:
        return
    counters = os_window_focus_counters()

    def restore_focus(timer_id):
        if boss.window_id_map.get(target_window_id) is pane:
            boss.focus_os_window(pane.os_window_id, if_needed_only=False)

    # Closing the old windows can give focus to a different project on macOS.
    # Even a zero-delay timer can run before macOS finishes changing focus.
    def on_close():
        if old_ids.isdisjoint(boss.os_window_map):
            add_timer(restore_focus, 0.15, False)

    # The same shader rebuild as switching text_composition_strategy (kitty#10571).
    load_shader_programs(allow_recompile=True)
    # Recreate in focus order for Cmd-S, leaving the invoking window until last.
    order = sorted(old_ids, key=lambda i: (i == origin, counters.get(i, 0)))
    with boss.suppress_focus_change_events():
        for window_id in order:
            redraw_window(boss, boss.os_window_map[window_id])
            boss.os_window_death_actions[window_id] = on_close
