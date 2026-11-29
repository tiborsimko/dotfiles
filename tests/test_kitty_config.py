#!/usr/bin/env python3

"""Check that Kitty's themes override the same settings."""

from pathlib import Path

DOTFILES_DIR = Path(__file__).resolve().parents[1]
KITTY_DIR = DOTFILES_DIR / "kitty/.config/kitty"


def active_lines(path: Path) -> list[str]:
    return [
        line.strip()
        for line in path.read_text().splitlines()
        if line.strip() and not line.lstrip().startswith("#")
    ]


def test_theme_keys() -> None:
    # Kitty loads light first, then overlays the current theme. A missing dark
    # setting would inherit its light value; neither palette's values are fixed.
    light = {
        line.split()[0] for line in active_lines(KITTY_DIR / "themes/theme-light.conf")
    }
    dark = {
        line.split()[0] for line in active_lines(KITTY_DIR / "themes/theme-dark.conf")
    }
    assert light == dark, (
        f"theme keys differ: light only={sorted(light - dark)}, "
        f"dark only={sorted(dark - light)}"
    )


if __name__ == "__main__":
    test_theme_keys()
    print("Kitty configuration consistency: OK")
