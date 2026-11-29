"""Mark panes that send desktop notifications as needing attention, like a bell."""

from kitty.fast_data_types import get_boss


def main(cmd):
    # Kitty calls this unguarded; an exception would drop the notification.
    try:
        window = get_boss().window_id_map.get(cmd.channel_id)
        if window is not None:
            window.on_bell()
    except Exception:  # noqa: BLE001 - keep banners working after an API change.
        pass
    return False
