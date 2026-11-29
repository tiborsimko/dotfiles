"""Run with kitty +runpy: use Kitty's actual screen and tab-width allocation."""

import importlib.util
import json
import sys
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, call, patch

from kitty.boss import Boss
from kitty.tabs import Tab as KittyTab
from kitty.tabs import TabManager as KittyTabManager
from kitty.types import DockSpec
from kitty.window import Window as KittyWindow
from kitty.window_list import WindowList
from kitty.config import load_config
from kitty.fast_data_types import DECAWM, get_options, set_options, wcswidth
from kitty.layout.interface import create_layout_object_for, evict_cached_layouts

from kitty import boss as native_boss
from kitty import tab_bar as native
from kitty import window as native_window

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[1]


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, ROOT / path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


labels = load("dotfiles_tab_bar", "kitty/.config/kitty/tab_bar.py")
picker = load("dotfiles_window_picker", "kitty/.config/kitty/window-picker.py")


class Tab(SimpleNamespace):
    def __iter__(self):
        windows = self.windows if hasattr(self, "windows") else (self.active_window,)
        return iter(windows)


class Manager(list):
    def tab_for_id(self, tab_id):
        return next((tab for tab in self if tab.id == tab_id), None)


def tab(tab_id, directory, argv, name=""):
    return Tab(
        id=tab_id,
        name=name,
        effective_title="fallback",
        os_window_id=1,
        active_window=SimpleNamespace(
            needs_attention=False,
            child=SimpleNamespace(
                foreground_processes=[
                    {"pid": 31, "cwd": directory, "cmdline": ["caffeinate"]},
                    {"pid": 20, "cwd": directory, "cmdline": argv},
                ]
            ),
        ),
    )


def boss_for(tabs):
    manager = Manager(tabs)
    manager.active_tab = manager[0]
    manager.active_tab_history = [item.id for item in manager]
    boss = SimpleNamespace(
        os_window_map={1: manager},
        mappings=SimpleNamespace(current_keyboard_mode_name=""),
    )
    boss.tab_for_id = lambda tab_id: next(
        (t for m in boss.os_window_map.values() for t in m if t.id == tab_id), None
    )
    return boss


def add_os_window(boss, window_id, *tabs):
    for item in tabs:
        item.os_window_id = window_id
    boss.os_window_map[window_id] = Manager(tabs)
    boss.os_window_map[window_id].active_tab = tabs[0]


def test_names_and_labels():
    # The picker keeps its own copy of process naming; both must agree.
    cases = json.loads((ROOT / "tests/kitty-process-cases.json").read_text())
    for case in cases:
        expected = (case["name"], case["idle"])
        assert labels.process_identity(case["argv"]) == expected, case
        argv, idle = picker.resolve_command(case["argv"])
        assert (argv[0], idle) == expected, case

    assert labels.directory_leaf("/") == "/"
    assert labels.shorten_title("界界界", 4) == "界…"
    assert labels.shorten_title("界界界", 9, "@nvim") == "界…@nvim"
    assert labels.shorten_title("reana", 4, "@nvim") == "@nv…"

    # Other tabs and OS windows must not change the directory prefix.
    tabs = [
        tab(1, "/projects/reana-server", ["nvim"]),
        tab(2, "/projects/reana-server", ["-zsh", "--login"]),
    ]
    boss = boss_for(tabs)
    other = tab(3, "/other", ["nvim"])
    other.os_window_id = 2
    boss.os_window_map[2] = Manager([other])
    with patch.object(labels, "get_boss", return_value=boss):
        assert labels.compact_tab_title(1) == ("reana-server", "@nvim")
        assert labels.compact_tab_title(2) == ("reana-server", "")
        boss.os_window_map[1].append(tab(4, "/projects/reana", ["zsh"]))
        assert labels.compact_tab_title(1) == ("reana-server", "@nvim")
        tabs[0].name = "my explicit name"
        assert labels.compact_tab_title(1) == ("my explicit name", "")
        # Names distinguish tabs even when their directory is identical.
        tabs[1].name = "writing"
        assert labels.compact_tab_title(2) == ("writing", "")
        tabs[0].active_window.child.foreground_processes[-1]["cmdline"] = ["zsh"]
        assert labels.compact_tab_title(1) == ("my explicit name", "")
        # Clearing the name restores automatic naming.
        tabs[1].name = ""
        assert labels.compact_tab_title(2) == ("reana-server", "")
        # @ is ordinary text in fixed names, never a protected program suffix.
        tabs[0].name = "user@host"
        name, suffix = labels.title_parts({"tab_id": 1, "title": "fallback"})
        assert labels.shorten_title(name, 7, suffix) == "user@h…"
    with patch.object(labels, "get_boss", None):
        name, suffix = labels.title_parts({"tab_id": 1, "title": "user@host"})
        assert labels.shorten_title(name, 7, suffix) == "user@h…"


def render(tabs, width, active_index):
    boss = boss_for(tabs)
    manager = boss.os_window_map[1]
    previous_index = (active_index + 1) % len(tabs)
    manager.active_tab = tabs[active_index]
    manager.active_tab_history = [tabs[previous_index].id, tabs[active_index].id]
    data = [
        native.TabBarData(
            title="filename-that-does-not-belong-in-the-tab-bar.py",
            tab_id=item.id,
            os_window_id=1,
            is_active=i == active_index,
            needs_attention=i == previous_index,
            layout_name="stack" if i == 2 else "splits",
            num_window_groups=2 if i == 2 else 1,
        )
        for i, item in enumerate(tabs)
    ]
    bar = native.TabBar(1)
    bar.laid_out_once = True
    bar.screen.resize(1, width)
    bar.screen.reset_mode(DECAWM)
    bar.draw_func = labels.draw_tab
    # No OS window exists in this test. Only the edge-colour update is skipped;
    # native TabBar.update, width allocation and separator rendering all run.
    bar._update_edge_defaults = lambda _: False
    with (
        patch.object(labels, "get_boss", return_value=boss),
        patch.object(native, "get_boss", return_value=boss),
        patch.object(native, "load_custom_draw_title", return_value=""),
    ):
        bar.update(data)
    row = str(bar.screen.line(0)).rstrip()
    assert len(bar.tab_extents) == len(tabs), row
    assert wcswidth(row) <= width, row
    for i, extent in enumerate(bar.tab_extents):
        segment = row[extent.x.start : extent.x.end].rstrip()
        assert f"{i + 1}:" in segment, (i, row)
        markers = "*" if i == active_index else "-!" if i == previous_index else ""
        if i == 2:
            markers += "Z"
        assert segment.endswith(markers), (i, markers, segment)
        if i >= 2:
            assert "@nvim" in segment, (i, row)
    return row


def test_rendering():
    tabs = [
        tab(1, "/projects/reana", ["-zsh", "--login"]),
        tab(2, "/projects/reana-demo-root6-roofit", ["-zsh", "--login"]),
        tab(3, "/projects/reana-job-controller", ["nvim"]),
        tab(4, "/projects/reana-server", ["nvim"]),
    ]
    # Exercise narrow windows at every active position: Kitty preferentially
    # allocates spare width to the active tab.
    for active in range(4):
        row = render(tabs, 90, active)
    print("Four tabs:", row)
    wide_row = render(tabs, 160, 3)
    for directory in (
        "reana-demo-root6-roofit",
        "reana-job-controller",
        "reana-server",
    ):
        assert directory in wide_row, wide_row
    assert "…" not in wide_row, wide_row
    tabs.append(tab(5, "/projects/reana-workflow-controller", ["nvim"]))
    # Leave room for the fixed traffic-light prefix and five tabs.
    for active in range(5):
        row = render(tabs, 95, active)
    print("Five tabs:", row)


def test_prefix_width():
    # The block holds this window's name, then other windows with alerts.
    for mode, alert, names, prefix in (
        ("", False, {}, " ⬤ ⬤ ⬤ "),
        ("resize", False, {}, " ⬤ ⬤ ⬤ RESIZE-MODE "),
        ("resize", True, {}, " ⬤ ⬤ ⬤ [reana@claude!] RESIZE-MODE "),
        ("", False, {1: "ntupling"}, " ⬤ ⬤ ⬤ [ntupling] "),
        ("", True, {1: "dotfiles", 2: "reana"}, " ⬤ ⬤ ⬤ [dotfiles reana!] "),
        (
            "resize",
            True,
            {1: "reana-workflow-controller"},
            " ⬤ ⬤ ⬤ [reana-workflo… reana@claude!] RESIZE-MODE ",
        ),
    ):
        tabs = [tab(1, "/projects/reana", ["nvim"], name="long title " * 10)]
        boss = boss_for(tabs)
        boss.mappings.current_keyboard_mode_name = mode
        if alert:
            other = tab(2, "/projects/reana", ["claude"])
            other.active_window.needs_attention = True
            add_os_window(boss, 2, other)
        bar = native.TabBar(1)
        bar.screen.resize(1, 93)
        bar.screen.reset_mode(DECAWM)
        data = native.TabBarData(
            title="fallback",
            tab_id=1,
            os_window_id=1,
            is_active=True,
        )
        with (
            patch.object(labels, "get_boss", return_value=boss),
            patch.object(native, "get_boss", return_value=boss),
            patch.object(native, "load_custom_draw_title", return_value=""),
            patch.object(
                labels, "get_os_window_title", side_effect=lambda i, _: names.get(i)
            ),
            patch.object(
                labels, "draw_tab_with_separator", wraps=native.draw_tab_with_separator
            ) as renderer,
        ):
            end = labels.draw_tab(
                bar.draw_data, bar.screen, data, 0, 80, 1, True, native.ExtraData()
            )
        assert renderer.call_count == 1
        # The starting cursor is measured after drawing the prefix; the width
        # passed to Kitty was predicted before drawing. Compare the production
        # values directly, without duplicating the prefix-width formula here.
        actual_prefix_width, remaining_width = renderer.call_args.args[3:5]
        assert actual_prefix_width + remaining_width == 80, mode
        row = str(bar.screen.line(0)).rstrip()
        assert row.startswith(prefix), row
        assert end == 80 and row.endswith("…*"), row


def test_remote_alerts():
    original_options = get_options()
    try:
        for theme in ("light", "dark"):
            options = load_config(
                str(ROOT / "kitty/.config/kitty/kitty.conf"),
                str(ROOT / f"kitty/.config/kitty/themes/theme-{theme}.conf"),
            )
            set_options(options)
            tabs = [tab(1, "/projects/dotfiles", ["nvim"]), tab(2, "/tmp", ["nvim"])]
            boss = boss_for(tabs)
            # One entry per alerting window, named, else labelled by its active
            # tab, however many of its panes rang. Quiet windows add nothing.
            claude = tab(3, "/projects/reana", ["claude"])
            claude.windows = (
                SimpleNamespace(needs_attention=True),
                SimpleNamespace(needs_attention=True),
            )
            add_os_window(boss, 2, claude, tab(4, "/projects/reana", ["nvim"]))
            backend = tab(5, "/projects/lhcb-ntupling-service-backend", ["claude"])
            mail = tab(6, "/Users/tibor", ["neomutt"], name="mail")
            for item in (backend, mail, tabs[1]):
                item.active_window.needs_attention = True
            add_os_window(boss, 3, backend)
            add_os_window(boss, 4, mail)
            add_os_window(boss, 5, tab(7, "/projects/quiet", ["nvim"]))
            names = {1: "dotfiles", 3: "ntupling"}
            data = [
                native.TabBarData(
                    title="fallback",
                    tab_id=item.id,
                    os_window_id=1,
                    is_active=item.id == 1,
                    needs_attention=item.id == 2,
                )
                for item in tabs
            ]
            bar = native.TabBar(1)
            bar.laid_out_once = True
            bar.screen.resize(1, 120)
            bar.screen.reset_mode(DECAWM)
            bar.draw_func = labels.draw_tab
            bar._update_edge_defaults = lambda _: False
            with (
                patch.object(labels, "get_boss", return_value=boss),
                patch.object(native, "get_boss", return_value=boss),
                patch.object(native, "load_custom_draw_title", return_value=""),
                patch.object(labels, "current_focused_os_window_id") as focus,
                patch.object(
                    labels, "get_os_window_title", side_effect=lambda i, _: names.get(i)
                ),
            ):
                for focused_id in (1, 0):
                    focus.return_value = focused_id
                    bar.update(data)
                    line = bar.screen.line(0)
                    row = str(line).rstrip()
                    # This window's own alert stays on its tab, not in the block.
                    block = " ⬤ ⬤ ⬤ [dotfiles reana@claude! ntupling! mail!] "
                    assert row.startswith(block + "1:dotfiles@nvim*"), row
                    assert row.endswith("2:tmp@nvim-!"), row
                    own_alert = line.cursor_from(row.index("2:tmp"))
                    name = line.cursor_from(row.index("dotfiles"))
                    assert name.bg == native.as_rgb(int(options.active_tab_background))
                    for alert in ("reana@claude!", "ntupling!", "mail!"):
                        start = row.index(alert)
                        for position in range(start, start + wcswidth(alert)):
                            cell = line.cursor_from(position)
                            assert (cell.fg, cell.bg) == (own_alert.fg, own_alert.bg)
                            assert (cell.fg, cell.bg) == (
                                native.as_rgb(int(options.inactive_tab_background)),
                                native.as_rgb(int(options.inactive_tab_foreground)),
                            ), (alert, position)
                        gap = line.cursor_from(start + wcswidth(alert))
                        assert gap.bg == native.as_rgb(
                            int(options.active_tab_background)
                        ), alert
    finally:
        set_options(original_options)


def test_alert_watcher():
    # Load a fresh watcher, so no state from an earlier run can leak in.
    watcher = load(
        "dotfiles_attention_watcher", "kitty/.config/kitty/attention-watcher.py"
    )
    alerting = Tab(
        effective_title="claude",
        windows=[SimpleNamespace(id=i, needs_attention=True) for i in (7, 8, 9)],
    )
    surviving, closing = Manager(), Manager([alerting])
    for manager in (surviving, closing):
        manager.active_tab = manager[0] if manager else None
        manager.mark_tab_bar_dirty = Mock()
    boss = SimpleNamespace(os_window_map={1: surviving, 2: closing})
    timers = []
    with (
        patch.object(
            watcher, "add_timer", side_effect=lambda *a: timers.append(a) or 1
        ),
        patch.object(watcher, "get_os_window_title", return_value=None) as title,
    ):
        watcher.on_tab_bar_dirty(boss, None, {"tab_manager": closing})
        assert surviving.mark_tab_bar_dirty.call_count == 1
        # Renaming an alerting window relabels its alert elsewhere; another
        # pane ringing in an already alerting window changes nothing.
        title.return_value = "reana"
        watcher.on_tab_bar_dirty(boss, None, {"tab_manager": closing})
        watcher.on_tab_bar_dirty(boss, None, {"tab_manager": closing})
        assert surviving.mark_tab_bar_dirty.call_count == 2
        # Panes closing in one batch share a single recheck on the next tick.
        for pane in alerting.windows:
            watcher.on_close(boss, pane, {})
        assert len(timers) == 1, timers
        # The window's last pane is gone, so only the recheck can notice.
        boss.os_window_map = {1: surviving}
        callback, delay, repeats = timers[0]
        assert (delay, repeats) == (0, False)
        callback(1)
        assert surviving.mark_tab_bar_dirty.call_count == 3
        watcher.on_close(boss, alerting.windows[0], {})
        assert len(timers) == 2, timers


class GroupedPane:
    """Just enough of a Kitty window for Kitty's real WindowList."""

    # Kitty's own property, so that code reading it sees the real stacking.
    overlay_parent = KittyWindow.overlay_parent

    def __init__(self, pane_id, focused_at, overlay_for=None):
        self.id = pane_id
        self.last_focused_at = focused_at
        self.creation_spec = SimpleNamespace(overlay_for=overlay_for)
        self.needs_attention = False
        self.tabref = lambda: None

    def focus_changed(self, focused):
        pass


class GroupedTab:
    def __init__(self, tab_id, name, *panes):
        self.id, self.name, self.effective_title = tab_id, name, name
        self.windows = WindowList(self)
        for pane in panes:
            pane.tabref = lambda tab=self: tab
            self.windows.add_window(pane, group_of=pane.creation_spec.overlay_for)

    def __iter__(self):
        return iter(self.windows)

    def active_window_changed(self):
        pass

    overlay_parent = KittyTab.overlay_parent


def test_return_pane():
    # Load a fresh module; patch its tab bar lookup to this test's tab_bar.py.
    names = load("dotfiles_window_names", "kitty/.config/kitty/window-names.py")
    # A second visit focuses the shell below a stale picker, moving it on top.
    shell, stale = GroupedPane(1, 2), GroupedPane(2, 3, overlay_for=1)
    tab = GroupedTab(1, "dotfiles", shell, stale)
    tab.windows.set_active_window_group_for(shell)
    tab.windows.move_window_to_top_of_group(shell)
    manager = Manager([tab])
    manager.active_tab = tab
    assert names.return_pane(manager) is shell
    # A picker outlives the shell it was opened for; another tab has a shell.
    frontend_shell = GroupedPane(3, 5)
    frontend = GroupedTab(
        2, "frontend", frontend_shell, GroupedPane(4, 6, overlay_for=3)
    )
    frontend.windows.remove_window(frontend_shell)
    backend_shell = GroupedPane(5, 1)
    backend = GroupedTab(3, "backend", backend_shell)
    project = Manager([frontend, backend])
    project.active_tab = frontend
    picker = GroupedPane(6, 9)
    picker.os_window_id = 8
    boss = SimpleNamespace(
        os_window_map={7: project, 8: manager},
        window_id_map={6: picker},
        tab_for_id={2: frontend, 3: backend}.get,
        set_active_window=Mock(),
    )
    with (
        patch.object(names.runpy, "run_path", return_value=vars(labels)),
        patch.object(names, "os_window_focus_counters", return_value={}),
        patch.object(names, "get_os_window_title", return_value=None),
        patch.object(names, "config_dir", "/nonexistent"),
        patch.object(labels, "get_boss", return_value=boss),
    ):
        rows = list(names.picker_rows(boss, picker.id))
        # The unnamed window is labelled by the tab its row leads to; the
        # picker's own window only closes the picker.
        assert rows == ["backend  \t\twindow:7", "dotfiles \t\tstay"], rows
        assert names.goto_window(boss, 7)
        boss.set_active_window.assert_called_once_with(
            backend_shell, switch_os_window_if_needed=True
        )


def test_current_pane():
    shell_cmd = ["/bin/zsh", "--login"]
    picker_cmd = [*shell_cmd, "-c", "exec ~/.config/kitty/window-picker.sh panes"]

    def current(tab, picker_id):
        """Mark Cmd-G's rows for `kitten @ ls` built from Kitty's stacking."""
        windows = [
            {
                "id": pane.id,
                "cmdline": picker_cmd if pane.creation_spec.overlay_for else shell_cmd,
                "cwd": "/dotfiles",
                "last_focused_at": pane.last_focused_at,
            }
            for pane in tab
        ]
        groups = [group.as_simple_dict() for group in tab.windows.groups]
        state = [{"id": 1, "tabs": [{"windows": windows, "groups": groups}]}]
        rows = picker.build_rows(state, picker_id, set(), {})
        return [(row["id"], row["current"]) for row in rows]

    # Cmd-G over a shell returns to the shell.
    shell = GroupedPane(1, 1)
    over_shell = GroupedTab(1, "dotfiles", shell, GroupedPane(2, 2, overlay_for=1))
    assert current(over_shell, 2) == [(1, True)]
    # Cmd-G over Cmd-P returns to Cmd-P, so the shell is an ordinary row.
    shell, cmd_p = GroupedPane(1, 1), GroupedPane(2, 2, overlay_for=1)
    over_cmd_p = GroupedTab(
        1, "dotfiles", shell, cmd_p, GroupedPane(3, 3, overlay_for=2)
    )
    assert current(over_cmd_p, 3) == [(1, False)]


class AlertPane(GroupedPane):
    """A pane whose alert Kitty's own focus handling clears."""

    focus_changed = KittyWindow.focus_changed
    clear_needs_attention = KittyWindow.clear_needs_attention
    is_active = KittyWindow.is_active
    destroyed = ignore_focus_changes = is_focused = False
    actions_on_focus_change = ()
    last_cmd_end_notification = None
    title = ""

    def __init__(self, pane_id, overlay_for=None):
        super().__init__(pane_id, 0, overlay_for)
        self.screen, self.program_status_seen_by_user = Mock(), Mock()


class AlertTab(GroupedTab):
    active_window = KittyTab.active_window
    set_active_window = KittyTab.set_active_window
    relayout_borders = mark_tab_bar_dirty = Mock()


class AlertManager(Manager):
    active_tab = KittyTabManager.active_tab
    active_tab_idx = KittyTabManager.active_tab_idx
    active_window = KittyTabManager.active_window
    _active_tab_idx = 0
    tabs = property(list)
    tab_bar = mark_tab_bar_dirty = Mock()

    def __init__(self, *tabs):
        super().__init__(tabs)
        self.active_tab_history = []

    def set_active_tab(self, tab, for_keep_focus=None):
        self.active_tab_idx = self.index(tab)


class AlertBoss:
    set_active_window = Boss.set_active_window
    on_focus = Boss.on_focus
    active_tab_manager = Boss.active_tab_manager
    active_tab = Boss.active_tab
    active_window = Boss.active_window

    def __init__(self, os_window_map):
        self.os_window_map = os_window_map


def test_focus_alert():
    alert = load("dotfiles_focus_alert", "kitty/.config/kitty/focus-alert.py")
    panes = {i: AlertPane(i) for i in range(1, 15)}
    panes[13] = AlertPane(13, overlay_for=12)
    dock = panes[14]
    focus = {"id": 2}

    def manager(os_window_id, *tabs):
        for pane_id in (i for ids in tabs for i in ids):
            panes[pane_id].os_window_id = os_window_id
        return AlertManager(
            *(AlertTab(ids[0], "", *(panes[i] for i in ids)) for ids in tabs)
        )

    def focused_os_window():
        return focus["id"]

    def focus_os_window(os_window_id, *args):
        boss.on_focus(focus["id"], False)
        focus["id"] = os_window_id
        boss.on_focus(os_window_id, True)

    with (
        patch.object(native_boss, "current_focused_os_window_id", focused_os_window),
        patch.object(native_window, "current_focused_os_window_id", focused_os_window),
        patch.object(native_boss, "focus_os_window", focus_os_window),
        patch.object(native_boss, "cocoa_set_menubar_title", create=True),
        patch.object(native_boss, "is_wayland", return_value=False),
        patch.object(native_window, "get_boss", lambda: boss),
        patch.object(native_window, "call_watchers"),
        patch.object(native_window, "update_ime_position_for_window"),
    ):
        # The last pane of each tab is active. IDs disagree with the visits.
        boss = AlertBoss(
            {
                1: manager(1, (1,), (2, 3)),
                2: manager(2, (9, 8), (7, 6), (12, 13, 11, 10)),
                3: manager(3, (5,), (4,)),
            }
        )
        current_tab = boss.os_window_map[2][1]
        dock.os_window_id, dock.tabref = 2, lambda: current_tab
        current_tab.windows.add_window(
            dock, make_active=False, dock=DockSpec(focusable=False)
        )
        boss.os_window_map[3].active_tab_idx = 1
        for pane in panes.values():
            pane.is_focused = False
        boss.os_window_map[2].active_tab_idx = 1
        assert boss.active_window is panes[6]
        # Kitty thinks a pane launched into a background tab is focused already.
        panes[8].is_focused = True
        for pane in panes.values():
            pane.needs_attention = pane is not panes[6]
        visits = []
        while before := {i for i, p in panes.items() if p.needs_attention} - {dock.id}:
            alert.handle_result([], None, 0, boss)
            visits.append(boss.active_window.id)
            # Each press clears one alert only, that of the pane it focuses.
            after = {i for i, p in panes.items() if p.needs_attention}
            assert before - after == {visits[-1]}, (visits, before, after)
        assert visits == [7, 8, 9, 10, 13, 12, 11, 1, 3, 2, 4, 5], visits
        # Only the dock, which cannot be visited, is left.
        alert.handle_result([], None, 0, boss)
        assert boss.active_window is panes[5] and dock.needs_attention
        # Kitty thinks a split selected in the background is focused. It must
        # hear that it is not when another split there is visited.
        boss.os_window_map[1][1].set_active_window(panes[3])
        panes[2].needs_attention = True
        panes[3].screen.reset_mock()
        alert.handle_result([], None, 0, boss)
        boss.set_active_window(panes[3])
        assert panes[3].screen.focus_changed.call_args_list == [call(False), call(True)]
        # An alert that Kitty keeps until an OS window has focus stays till then.
        focus_os_window(3)
        panes[3].needs_attention = True
        with patch.object(native_boss, "focus_os_window") as request:
            alert.handle_result([], None, 0, boss)
        assert request.call_args.args[0] == 1
        assert panes[3].needs_attention


def test_redraw_keeps_zoomed_splits():
    redraw = load("dotfiles_redraw", "kitty/.config/kitty/redraw-os-window.py")
    split_name = "splits:proportional=true"
    old_tab, new_tab = Mock(id=701), Mock(id=702)
    splits = create_layout_object_for(split_name, 1, old_tab.id)
    stack = create_layout_object_for("stack", 1, old_tab.id)
    # A native detach can leave a stale split layout in the tab's cache.
    old_tab._current_layout_name = split_name
    old_tab.current_layout = splits
    old_tab._used_layouts = {split_name: Mock(), "stack": stack}
    boss = Mock()
    boss._move_tab_to.return_value = new_tab
    try:
        assert redraw.move_tab(boss, old_tab, 2) == new_tab.id
        boss._move_tab_to.assert_called_once_with(old_tab, 2)
        # Cmd-Z asks Kitty's layout cache for the splits under the new tab ID.
        assert create_layout_object_for(split_name, 2, new_tab.id) is splits
        assert (splits.os_window_id, splits.tab_id) == (2, new_tab.id)
        assert create_layout_object_for("stack", 2, new_tab.id) is stack
    finally:
        evict_cached_layouts(old_tab.id)
        evict_cached_layouts(new_tab.id)


def test_window_focus():
    original_options = get_options()
    try:
        for theme in ("light", "dark"):
            options = load_config(
                str(ROOT / "kitty/.config/kitty/kitty.conf"),
                str(ROOT / f"kitty/.config/kitty/themes/theme-{theme}.conf"),
            )
            set_options(options)
            first = tab(1, "/projects/reana", ["nvim"])
            second = tab(2, "/projects/reana", ["nvim"])
            second.os_window_id = 2
            boss = boss_for([first])
            boss.os_window_map[2] = boss_for([second]).os_window_map[1]
            boss.tab_for_id = {1: first, 2: second}.get
            bars = {}
            with (
                patch.object(labels, "get_boss", return_value=boss),
                patch.object(native, "get_boss", return_value=boss),
                patch.object(native, "load_custom_draw_title", return_value=""),
                patch.object(
                    labels, "current_focused_os_window_id", return_value=0
                ) as focused_window,
            ):
                for window_id, manager in boss.os_window_map.items():
                    bar = bars[window_id] = native.TabBar(window_id)
                    bar.laid_out_once = True
                    bar.screen.resize(1, 40)
                    bar.screen.reset_mode(DECAWM)
                    bar.draw_func = labels.draw_tab
                    bar._update_edge_defaults = lambda _: False
                    data = native.TabBarData(
                        title="fallback",
                        tab_id=window_id,
                        os_window_id=window_id,
                        is_active=True,
                    )
                    # Use Kitty's focus callback, rendering synchronously when
                    # it requests a redraw. No terminal output drives updates.
                    manager.active_window = None
                    manager.tab_bar = Mock()
                    manager.mark_tab_bar_dirty = Mock(
                        side_effect=lambda bar=bar, data=data: bar.update([data])
                    )
                    bar.update([data])

                previous = 0
                for focused_id in (1, 0, 2, 1):
                    focused_window.return_value = focused_id
                    if previous:
                        Boss.on_focus(boss, previous, False)
                    if focused_id:
                        Boss.on_focus(boss, focused_id, True)
                    previous = focused_id
                    for window_id, bar in bars.items():
                        focused = window_id == focused_id
                        line = bar.screen.line(0)
                        # Both OS windows retain an active tab; only one (or
                        # neither, when another app is focused) gets colours.
                        assert str(line).rstrip() == " ⬤ ⬤ ⬤ 1:reana@nvim*"
                        colors = (
                            (0xFF5F57, 0xFEBC2E, 0x28C840)
                            if focused
                            else (int(options.color8),) * 3
                        )
                        for position, color in zip((1, 3, 5), colors):
                            circle = line.cursor_from(position)
                            assert circle.fg == native.as_rgb(color)
                            assert not circle.bold
                        # The indicator must not leak its colour or style.
                        title = line.cursor_from(wcswidth(" ⬤ ⬤ ⬤ "))
                        assert title.fg == native.as_rgb(
                            int(options.active_tab_foreground)
                            if focused
                            else int(options.color8)
                        )
                        assert title.bold
                        assert (
                            bar.screen.color_profile.default_bg
                            == options.tab_bar_background
                        )
                        assert title.bg == native.as_rgb(
                            int(options.active_tab_background)
                        )
    finally:
        set_options(original_options)


def test_unfocused_foreground():
    original_options = get_options()
    try:
        for theme in ("light", "dark"):
            set_options(
                load_config(
                    str(ROOT / "kitty/.config/kitty/kitty.conf"),
                    str(ROOT / f"kitty/.config/kitty/themes/theme-{theme}.conf"),
                )
            )
            tabs = [tab(i, "/projects/reana", ["nvim"]) for i in (1, 2, 3)]
            boss = boss_for(tabs)
            boss.mappings.current_keyboard_mode_name = "resize"
            data = [
                native.TabBarData(
                    title="fallback",
                    tab_id=t.id,
                    os_window_id=1,
                    is_active=t.id == 1,
                    needs_attention=t.id == 2,
                )
                for t in tabs
            ]
            bar = native.TabBar(1)
            bar.laid_out_once = True
            bar.screen.resize(1, 160)
            bar.screen.reset_mode(DECAWM)
            bar.draw_func = labels.draw_tab
            bar._update_edge_defaults = lambda _: False
            snapshots = []
            with (
                patch.object(labels, "get_boss", return_value=boss),
                patch.object(native, "get_boss", return_value=boss),
                patch.object(native, "load_custom_draw_title", return_value=""),
                patch.object(labels, "current_focused_os_window_id") as focus,
            ):
                for focused_id in (1, 0, 1):
                    focus.return_value = focused_id
                    bar.update(data)
                    line = bar.screen.line(0)
                    row = str(line)
                    cells = [line.cursor_from(i) for i in range(bar.screen.columns)]
                    snapshots.append(
                        (
                            row,
                            [(c.fg, c.bg) for c in cells],
                            bar.screen.color_profile.default_bg,
                        )
                    )
                    if not focused_id:
                        for text in ("RESIZE-MODE", "1:reana@nvim", "3:reana@nvim"):
                            assert cells[row.index(text)].fg == native.as_rgb(
                                int(get_options().color8)
                            )
                    assert "2:reana@nvim!" in row, row
            # Focus loss changes only foregrounds, including with inverted
            # alerts, mode labels, separators and blank cells after the tabs.
            assert snapshots[0][0] == snapshots[1][0]
            assert [bg for fg, bg in snapshots[0][1]] == [
                bg for fg, bg in snapshots[1][1]
            ]
            assert snapshots[0][2] == snapshots[1][2]
            assert snapshots[2] == snapshots[0]
    finally:
        set_options(original_options)


def test_renderer_fallback():
    boss = boss_for([tab(1, "/projects/reana", ["nvim"], name="long title " * 10)])
    # Fail both early and late in preparation, including the shortening path.
    # Each case must leave an intact standard title with no partial prefix.
    for owner, attribute in (
        (labels, "get_boss"),
        (labels, "current_focused_os_window_id"),
        (labels, "get_os_window_title"),
        (labels, "wcswidth"),
        (labels, "truncate_point_for_length"),
        (native.TabBarData, "_replace"),
        (native.DrawData, "_replace"),
    ):
        bar = native.TabBar(1)
        bar.screen.resize(1, 40)
        data = native.TabBarData(title="fallback", tab_id=1, os_window_id=1)
        with (
            patch.object(labels, "get_boss", return_value=boss),
            patch.object(native, "get_boss", return_value=boss),
            patch.object(native, "load_custom_draw_title", return_value=""),
            patch.object(
                owner, attribute, side_effect=AttributeError("simulated API change")
            ) as broken,
        ):
            labels.draw_tab(
                bar.draw_data, bar.screen, data, 0, 40, 1, True, native.ExtraData()
            )
        assert broken.called, attribute
        assert str(bar.screen.line(0)).rstrip() == "1:fallback", attribute


if __name__ == "__main__" and not __debug__:
    # Kitty's bundled Python disables assertions; run this test with them enabled.
    code = compile(Path(__file__).read_text(), __file__, "exec", optimize=0)
    exec(code)  # noqa: S102
elif __name__ == "__main__":
    set_options(load_config(str(ROOT / "kitty/.config/kitty/kitty.conf")))
    # The helper deliberately precedes the leader in every foreground group.
    with (
        patch.object(labels.os, "getpgid", side_effect=lambda pid: 20),
        patch.object(labels, "current_focused_os_window_id", return_value=1),
        patch.object(labels, "get_os_window_title", return_value=None),
    ):
        test_names_and_labels()
        test_rendering()
        test_prefix_width()
        test_remote_alerts()
        test_alert_watcher()
        test_return_pane()
        test_current_pane()
        test_focus_alert()
        test_redraw_keeps_zoomed_splits()
        test_window_focus()
        test_unfocused_foreground()
        test_renderer_fallback()
    print("Kitty tab labels and rendering: OK")
