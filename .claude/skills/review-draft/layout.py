#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = ["playwright"]
# ///
"""Render a page as a desktop, a tablet and a phone show it.

For each device: report the layout faults that can be measured, and save the
page as screenshots for the faults that can only be seen.

With SITE=STAND_IN, what the page asks of SITE is answered by STAND_IN. It is
for a page that names the published site for what only a local preview has
yet, such as the email of a draft and the pictures of that draft.

usage: layout.py URL OUT_DIR [SITE=STAND_IN]
exit:  0 no measured fault, 1 a measured fault, 2 the page did not load
"""
from __future__ import annotations

import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from playwright.sync_api import Error, Page, Route, sync_playwright


@dataclass(frozen=True)
class Device:
    name: str
    width: int
    height: int
    is_mobile: bool


# One device on each side of the stylesheet's breakpoints.
DEVICES = (
    Device("desktop", 1440, 900, is_mobile=False),
    Device("tablet", 820, 1180, is_mobile=True),
    Device("phone", 390, 844, is_mobile=True),
)

# CSS px. A vision model shrinks an image whose long side is larger than about
# this, and the text of a whole post in one screenshot becomes unreadable.
SLICE_HEIGHT = 1500

# An image far below the screen is not loaded until the reader gets near it,
# and the check does not scroll: it asks for every image at once.
LOAD_EVERY_IMAGE = "for (const image of document.images) image.loading = 'eager'"
IMAGES_LOADED = "[...document.images].every(image => image.complete)"

# A phone that shrinks the page to fit it has a scale below 1. Content inside
# a box that scrolls sideways (a code block) is not a fault: the page itself
# must not scroll sideways.
MEASURE = """() => {
  const viewport = document.documentElement.clientWidth;
  const sticksOut = el => el.getBoundingClientRect().right > viewport + 1;
  const scrollsInside = el => {
    for (let box = el.parentElement; box && box !== document.body; box = box.parentElement)
      if (getComputedStyle(box).overflowX !== 'visible') return true;
    return false;
  };
  const describe = el => {
    const name = el.tagName.toLowerCase() + (el.className ? '.' + String(el.className).trim().replace(/\\s+/g, '.') : '');
    const hint = el.getAttribute('src') || el.textContent.trim().slice(0, 60);
    return `${name} (${Math.round(el.getBoundingClientRect().right)}px wide) ${hint}`;
  };
  return {
    scale: window.visualViewport.scale,
    viewport,
    pageWidth: document.documentElement.scrollWidth,
    pageHeight: document.documentElement.scrollHeight,
    tooWide: [...document.body.querySelectorAll('*')]
      .filter(el => sticksOut(el) && !sticksOut(el.parentElement) && !scrollsInside(el))
      .map(describe),
    // An image without a source is one that a script fills later, such as
    // the picture of the card of a link: it has nothing to load.
    brokenImages: [...document.images]
      .filter(image => image.hasAttribute('src') && image.naturalWidth === 0)
      .map(image => image.currentSrc || image.src),
  };
}"""


def faults(measured: dict) -> list[str]:
    scale = (
        [f"the page is shrunk to fit: scale {measured['scale']:.2f}"]
        if measured["scale"] < 1
        else []
    )
    overflow = (
        [f"the page scrolls sideways: {measured['pageWidth']}px in a {measured['viewport']}px viewport"]
        if measured["pageWidth"] > measured["viewport"]
        else []
    )
    too_wide = [f"wider than the viewport: {element}" for element in measured["tooWide"]]
    broken = [f"image did not load: {source}" for source in measured["brokenImages"]]
    return scale + overflow + too_wide + broken


def screenshots(page: Page, device: Device, page_height: int, out_dir: Path) -> list[Path]:
    tops = range(0, page_height, SLICE_HEIGHT)
    paths = [out_dir / f"{device.name}-{number:02d}.png" for number, _ in enumerate(tops, start=1)]
    for path, top in zip(paths, tops):
        clip = {
            "x": 0,
            "y": top,
            "width": device.width,
            "height": min(SLICE_HEIGHT, page_height - top),
        }
        page.screenshot(path=path, full_page=True, clip=clip)
    return paths


@dataclass(frozen=True)
class StandIn:
    """An origin that answers for another one."""

    site: str
    local: str

    @staticmethod
    def parse(argument: str) -> "StandIn | None":
        site, separator, local = argument.partition("=")
        return StandIn(site.rstrip("/"), local.rstrip("/")) if separator and site and local else None

    def answer(self, route: Route) -> None:
        try:
            route.fulfill(response=route.fetch(url=self.local + route.request.url[len(self.site):]))
        except Error:
            route.abort()


def install_browser() -> None:
    """Download the browser build that this version of Playwright drives.

    It does nothing when the build is there already.
    """
    subprocess.run(
        [sys.executable, "-m", "playwright", "install", "chromium-headless-shell"],
        check=True,
        stdout=sys.stderr,
    )


def main(url: str, out_dir: Path, stand_in: StandIn | None) -> int:
    install_browser()
    out_dir.mkdir(parents=True, exist_ok=True)
    found_fault = False
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch()
        for device in DEVICES:
            page = browser.new_page(
                viewport={"width": device.width, "height": device.height},
                is_mobile=device.is_mobile,
                has_touch=device.is_mobile,
            )
            if stand_in is not None:
                page.route(f"{stand_in.site}/**", stand_in.answer)
            try:
                # A page with a YouTube embed never reaches `networkidle`.
                response = page.goto(url, wait_until="domcontentloaded")
                page.evaluate(LOAD_EVERY_IMAGE)
                page.wait_for_function(IMAGES_LOADED, timeout=30_000)
            except Error as error:
                print(f"{device.name}: {url} did not load: {error.message}", file=sys.stderr)
                return 2
            if response is None or not response.ok:
                status = "no response" if response is None else f"HTTP {response.status}"
                print(f"{device.name}: {url} did not load: {status}", file=sys.stderr)
                return 2
            measured = page.evaluate(MEASURE)
            device_faults = faults(measured)
            found_fault = found_fault or bool(device_faults)
            paths = screenshots(page, device, measured["pageHeight"], out_dir)
            print(f"{device.name} {device.width}x{device.height}, measured faults: {len(device_faults)}")
            for fault in device_faults:
                print(f"  FAULT {fault}")
            for path in paths:
                print(f"  {path}")
            page.close()
        browser.close()
    return 1 if found_fault else 0


if __name__ == "__main__":
    stand_ins = [StandIn.parse(argument) for argument in sys.argv[3:]]
    if len(sys.argv) not in (3, 4) or None in stand_ins:
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    sys.exit(main(sys.argv[1], Path(sys.argv[2]), stand_ins[0] if stand_ins else None))
