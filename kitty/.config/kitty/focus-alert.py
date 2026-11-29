"""Focus one pane needing attention, finishing this OS window before others."""

from kittens.tui.handler import result_handler


def main(args):
    pass


def alerting_panes(boss):
    """Yield panes needing attention in the order in which to visit them.

    Take the current OS window first, then the others in the order in which the
    tab bar lists their alerts. In each, take the active tab first, then the
    others from left to right. In each tab, take the active split first, and in
    each split the topmost pane: switching to the tab or split focuses that
    pane, so its alert would clear unvisited. Skip docks that take no focus.
    """
    current = boss.active_tab_manager
    for manager in sorted(boss.os_window_map.values(), key=lambda m: m is not current):
        for tab in sorted(manager, key=lambda t: t is not manager.active_tab):
            splits = tab.windows.iter_all_groups()
            active = tab.windows.active_group
            for split in sorted(splits, key=lambda s: s is not active):
                if split.dock is None or split.dock.focusable:
                    yield from (p for p in reversed(split.windows) if p.needs_attention)


@result_handler(no_ui=True)
def handle_result(args, answer, target_window_id, boss):
    pane = next(alerting_panes(boss), None)
    if pane is None:
        return
    boss.set_active_window(pane, switch_os_window_if_needed=True)
    # Kitty keeps the alert of a pane launched into a background tab, which
    # would be chosen again.
    if pane.is_active:
        pane.clear_needs_attention()
