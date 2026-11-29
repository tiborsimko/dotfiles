"""Build picker rows from `kitten @ ls`; run with Kitty's bundled Python."""

import json
import os
import re
import shlex
import subprocess
import sys
from collections import Counter

from kitty.fast_data_types import truncate_point_for_length, wcswidth

CONTEXT_WIDTH = 60
SHELLS = {"zsh", "bash", "sh", "dash", "fish"}


def clean(text):
    """Keep terminal labels on one line, without terminal control characters."""
    return " ".join(re.sub(r"[\x00-\x1f\x7f-\x9f]", " ", text or "").split())


def leaf(path):
    return (os.path.basename(path.rstrip("/")) or "/") if path else "?"


def resolve_command(argv):
    """Return display argv and idle status; keep naming in step with tab_bar.py."""
    if not argv:
        return [], False
    command = os.path.basename(argv[0]).lstrip("-")
    arguments = argv[1:]
    python = re.fullmatch(r"python[0-9.]*", command) is not None
    shell = command in SHELLS
    if not shell and not python:
        return [command, *arguments], False
    if arguments and arguments[0] and not arguments[0].startswith("-"):
        return [os.path.basename(arguments[0]), *arguments[1:]], False
    if python:
        if (
            len(arguments) > 1
            and arguments[0] == "-m"
            and arguments[1]
            and not arguments[1].startswith("-")
        ):
            return arguments[1:], False
        return ["python", *arguments], False
    return [command, *arguments], all(
        arg in {"--login", "-l", "-i"} for arg in arguments
    )


def is_picker_command(argv):
    """Recognise picker executions, including the shell launch wrapper."""
    if not argv:
        return False
    command = os.path.basename(argv[0]).lstrip("-")
    if command == "window-picker.sh":
        return True
    if command not in SHELLS:
        return False  # In particular, `nvim window-picker.sh` is a real pane.
    if len(argv) > 1 and not argv[1].startswith("-"):
        return os.path.basename(argv[1]) == "window-picker.sh"
    for index, arg in enumerate(argv[1:], 1):
        if re.fullmatch(r"-[lic]*c[lic]*", arg) and index + 1 < len(argv):
            try:
                wrapped = shlex.split(argv[index + 1])
            except ValueError:
                return False
            if wrapped and wrapped[0] == "exec":
                wrapped = wrapped[1:]
            return bool(wrapped and os.path.basename(wrapped[0]) == "window-picker.sh")
    return False


def is_picker(window):
    return any(
        is_picker_command(argv)
        for argv in [
            window.get("cmdline", []),
            *[
                process.get("cmdline", [])
                for process in window.get("foreground_processes") or []
            ],
        ]
    )


def shorten(text):
    if wcswidth(text) <= CONTEXT_WIDTH:
        return text
    return text[: truncate_point_for_length(text, CONTEXT_WIDTH - 1)] + "…"


def pane(window, leaders):
    processes = window.get("foreground_processes") or []
    process = next(
        (p for p in processes if p.get("pid") in leaders), next(iter(processes), {})
    )
    argv = process.get("cmdline") or window.get("cmdline") or []
    resolved, idle = resolve_command(argv)
    return {
        "window": window,
        "cwd": process.get("cwd") or window.get("cwd") or "",
        "argv": resolved,
        "idle": idle,
    }


def title_context(item, name):
    # Shell titles describe cwd at the prompt; last-command context is added
    # separately, only where otherwise identical idle panes need distinguishing.
    if item["idle"]:
        return ""
    window = item["window"]
    title = clean(window.get("title"))
    argv = item["argv"]
    echoes = {
        "",
        "[No Name]",
        clean(argv[0]) if argv else "",
        clean(window.get("last_reported_cmdline")),
        clean(" ".join(argv)),
    }
    if title in echoes:
        return ""
    title = title.removesuffix(" | " + name)
    return shorten(title)


def build_rows(state, picker_id, leaders, names):
    origin = next(
        (
            group["windows"]
            for os_window in state
            for tab in os_window["tabs"]
            if any(window["id"] == picker_id for window in tab["windows"])
            for group in tab.get("groups", [])
            if picker_id in group["windows"]
        ),
        None,
    )
    if origin is None:
        raise ValueError("cannot find the originating pane group")
    # Esc returns to the window below the picker; pickers are never rows.
    position = origin.index(picker_id)
    below = origin[position - 1] if position else None
    rows = []
    for os_window in state:
        window_name = clean(names.get(str(os_window["id"])))
        badge = f"[{window_name}] " if window_name else ""
        for tab in os_window["tabs"]:
            panes = [
                pane(window, leaders)
                for window in tab["windows"]
                if not is_picker(window) and window["id"] != picker_id
            ]
            mixed_directories = len({item["cwd"] for item in panes}) > 1
            tab_name = clean(tab.get("title")) if tab.get("title_overridden") else ""
            for item in panes:
                window = item["window"]
                directory = clean(leaf(item["cwd"]))
                name = tab_name or directory
                if tab_name and mixed_directories and directory != tab_name:
                    name += " · " + directory
                command = clean(item["argv"][0]) if item["argv"] else ""
                label = name + (" @" + command if command and not item["idle"] else "")
                rows.append(
                    {
                        "id": window["id"],
                        "label": badge + label,
                        "context": title_context(item, name),
                        "idle": item["idle"],
                        "last_command": clean(window.get("last_reported_cmdline")),
                        "attention": window.get("needs_attention", False),
                        "recency": window.get("last_focused_at") or 0,
                        "current": window["id"] == below,
                    }
                )
    collisions = Counter((row["label"], row["context"]) for row in rows)
    for row in rows:
        if (
            row["idle"]
            and collisions[row["label"], row["context"]] > 1
            and row["last_command"]
        ):
            row["context"] = shorten("last: " + row["last_command"])
    return sorted(
        rows, key=lambda row: (not row["current"], row["recency"]), reverse=True
    )


def render_rows(rows):
    label_width = max((wcswidth(row["label"]) for row in rows), default=0)
    for row in rows:
        label = ("! " if row["attention"] else "  ") + row["label"]
        if row["context"]:
            label += " " * (label_width - wcswidth(row["label"]) + 2)
            label += "\x1b[2m" + row["context"] + "\x1b[0m"
        marker, target = ("(current)", "stay") if row["current"] else ("", row["id"])
        yield f"{label}\t{marker}\t{target}"


def main():
    state = json.load(sys.stdin)
    processes = subprocess.check_output(["ps", "-axo", "pid=,pgid="], text=True)
    leaders = {
        int(pid)
        for line in processes.splitlines()
        if len(parts := line.split()) == 2
        for pid, pgid in [parts]
        if pid.isdigit() and pid == pgid
    }
    rows = build_rows(state, int(sys.argv[2]), leaders, json.loads(sys.argv[3]))
    for line in render_rows(rows):
        print(line)


if __name__ == "__main__":
    try:
        main()
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        print(f"window-picker: {error}", file=sys.stderr)
        raise SystemExit(1)
