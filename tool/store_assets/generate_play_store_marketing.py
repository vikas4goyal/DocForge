#!/usr/bin/env python3
"""Builds the captioned Google Play screenshots from the Android captures.

Reads store/google-play/captures/{phone,tablet}/ (written by
capture_play_store_screenshots.sh) and writes, at sizes Google Play accepts:
  store/google-play/screenshots/phone-captioned/   1080x1920
  store/google-play/screenshots/tablet-captioned/  1600x2560, for both the
                                                   7-inch and 10-inch slots

Shares its layout and captions with generate_app_store_marketing.py:

  python3 tool/store_assets/generate_play_store_marketing.py
"""

from __future__ import annotations

from concurrent.futures import ThreadPoolExecutor

from generate_app_store_marketing import (
    STORE,
    caption,
    captioned,
    render,
    require_chrome,
)

PLAY = STORE / "google-play"

# Play shows up to eight per device type; the strongest come first.
SLOTS = ["05-crop", "06-enhance", "01-library", "07-pages", "04-watermark", "10-share"]

LAYOUTS = {
    "phone": dict(
        width=1080, height=1920, device_width=700, bezel=16, radius=64,
        top=360, title_size=68,
    ),
    "tablet": dict(
        width=1600, height=2560, device_width=1240, bezel=20, radius=56,
        top=470, title_size=92,
    ),
}


def picture(shot, name: str, layout: dict) -> str:
    title, subtitle = caption(name)
    # A headline that wraps would push the subtitle onto the glow line, so long
    # ones are set smaller to stay on a single line.
    size = min(layout["title_size"], int(layout["width"] * 1.6 / len(title)))
    return captioned(shot, title, subtitle, **{**layout, "title_size": size})


def main() -> None:
    # Before any work, so a missing browser is one clear message and not an
    # error out of the middle of the thread pool.
    require_chrome()
    jobs = []
    for kind, layout in LAYOUTS.items():
        for slot, name in enumerate(SLOTS, start=1):
            shot = PLAY / "captures" / kind / f"{name}.png"
            if not shot.exists():
                raise SystemExit(f"missing capture: {shot}")
            markup = picture(shot, name, layout)
            out = PLAY / "screenshots" / f"{kind}-captioned" / f"0{slot}-{name}.png"
            jobs.append((markup, layout["width"], layout["height"], out))
    with ThreadPoolExecutor(max_workers=3) as pool:
        list(pool.map(lambda job: render(*job), jobs))


if __name__ == "__main__":
    main()
