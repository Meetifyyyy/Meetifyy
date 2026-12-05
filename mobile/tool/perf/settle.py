#!/usr/bin/env python3
"""When does a screen recording stop changing? ("visually settled")

    python3 settle.py <video.mp4> [--fps 20] [--threshold 2.0] [--ignore-top 0.06]

Splits the recording into frames (ffmpeg), compares each frame with the last
one on a small grey thumbnail, and prints:

  first_change_ms   first frame that differs from the first (the tap's effect)
  settled_ms        last frame that still differed by more than --threshold,
                    i.e. when the screen stopped moving: skeletons replaced,
                    late content popped in, layout shifts done
  changes           every change above the threshold, as ms:size, so a late
                    pop-in (e.g. communities arriving 1.5 s after Home) shows
                    up as a separate spike after the first paint

The status bar (clock, network icons) changes on its own, so the top
--ignore-top share of the frame is left out. A looping animation (a spinner,
a video) never settles: read the changes list then, not settled_ms.
Needs ffmpeg and Pillow.
"""
import argparse
import glob
import os
import subprocess
import tempfile

from PIL import Image, ImageChops, ImageStat


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("video")
    ap.add_argument("--fps", type=int, default=20)
    ap.add_argument("--threshold", type=float, default=2.0, help="mean abs grey difference (0-255) that counts as a change")
    ap.add_argument("--ignore-top", type=float, default=0.06)
    ap.add_argument("--ignore-bottom", type=float, default=0.05, help="navigation bar")
    ap.add_argument("--region", default="", help="only this band, as top,bottom shares of the height (e.g. 0.17,0.31 = Your communities)")
    a = ap.parse_args()

    with tempfile.TemporaryDirectory() as tmp:
        subprocess.run(
            ["ffmpeg", "-loglevel", "error", "-i", a.video, "-vf", f"fps={a.fps},scale=90:-1", os.path.join(tmp, "f_%04d.png")],
            check=True,
        )
        frames = sorted(glob.glob(os.path.join(tmp, "f_*.png")))
        if not frames:
            raise SystemExit("no frames")
        step = 1000 / a.fps

        def load(path: str) -> Image.Image:
            im = Image.open(path).convert("L")
            w, h = im.size
            if a.region:
                top, bottom = (float(x) for x in a.region.split(","))
                return im.crop((0, int(h * top), w, int(h * bottom)))
            return im.crop((0, int(h * a.ignore_top), w, int(h * (1 - a.ignore_bottom))))

        first = prev = load(frames[0])
        first_change = None
        changes = []
        for i, path in enumerate(frames[1:], start=1):
            cur = load(path)
            delta = ImageStat.Stat(ImageChops.difference(cur, prev)).mean[0]
            if first_change is None and ImageStat.Stat(ImageChops.difference(cur, first)).mean[0] > a.threshold:
                first_change = i * step
            if delta > a.threshold:
                changes.append((int(i * step), round(delta, 1)))
            prev = cur

    settled = changes[-1][0] if changes else 0
    print(f"frames={len(frames)} first_change_ms={int(first_change or 0)} settled_ms={settled}")
    print("changes=" + " ".join(f"{t}:{d}" for t, d in changes))


if __name__ == "__main__":
    main()
