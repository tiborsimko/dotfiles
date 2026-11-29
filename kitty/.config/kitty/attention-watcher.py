"""Redraw every tab bar when an OS window starts or stops needing attention.

Kitty redraws only the tab bar of the OS window holding the pane, so other
OS windows would keep showing stale remote alerts. The name, or else the
active tab's title, of an alerting OS window counts too, as the alert is
labelled with it.
"""

from kitty.fast_data_types import add_timer, get_os_window_title

alerting = frozenset()
recheck_pending = False


def refresh(boss, source=None):
    global alerting
    # Kitty calls on_tab_bar_dirty unguarded; an exception would break tab bars.
    try:
        current = frozenset(
            (
                os_window_id,
                get_os_window_title(os_window_id, True)
                or getattr(tab_manager.active_tab, "effective_title", ""),
            )
            for os_window_id, tab_manager in boss.os_window_map.items()
            if any(pane.needs_attention for tab in tab_manager for pane in tab)
        )
        if current == alerting:
            return
        alerting = current
        # Marking the others dirty calls back here and stops at the check above.
        for tab_manager in tuple(boss.os_window_map.values()):
            if tab_manager is not source:
                tab_manager.mark_tab_bar_dirty()
    except Exception:  # noqa: BLE001 - keep Kitty usable after an API change.
        pass


def on_tab_bar_dirty(boss, window, data):
    refresh(boss, data["tab_manager"])


def recheck(boss):
    global recheck_pending
    recheck_pending = False
    refresh(boss)


def on_close(boss, window, data):
    global recheck_pending
    # A window losing its last pane notifies no watcher; check once it is gone.
    # Share one timer per burst of closes: macOS gives Kitty only 128 timers.
    if not recheck_pending:
        recheck_pending = bool(add_timer(lambda timer_id: recheck(boss), 0, False))
