#!/usr/bin/env python3
"""Compare a Capacitor screenshot with the Flutter one of the same state.

    python3 -I mobile/tool/parity/compare.py <capacitor.png> <flutter.png> [--out DIR]
        [--top 88] [--bottom 116] [--threshold 24]

Both are `adb exec-out screencap -p` of the I2208 (1080 x 2408), same theme,
same data. The status and navigation bars (--top/--bottom device px; the
I2208 with three-button navigation: 88 and 116) are left out, since their clock
and icons differ between captures.

Writes <out>/<name>-side.png (Capacitor | Flutter | difference) and prints the
share of pixels whose largest channel differs by more than --threshold, and
the rows where differences cluster (the first places to look). A difference is
a lead, not a verdict: anti-aliasing, a clock, a relative time or a loading
image all differ legitimately (mobile/docs/00-guidelines.md §6).
"""

import argparse
import pathlib
import sys

import numpy as np
from PIL import Image


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument('capacitor')
    ap.add_argument('flutter')
    ap.add_argument('--out', default=None, help='default: next to the Flutter image')
    ap.add_argument('--top', type=int, default=88)
    ap.add_argument('--bottom', type=int, default=116)
    ap.add_argument('--threshold', type=int, default=24)
    args = ap.parse_args()

    cap = Image.open(args.capacitor).convert('RGB')
    flu = Image.open(args.flutter).convert('RGB')
    if cap.size != flu.size:
        print(f'sizes differ: {cap.size} vs {flu.size}', file=sys.stderr)
        return 2
    w, h = cap.size
    a = np.asarray(cap, dtype=np.int16)[args.top:h - args.bottom]
    b = np.asarray(flu, dtype=np.int16)[args.top:h - args.bottom]
    delta = np.abs(a - b).max(axis=2)
    differs = delta > args.threshold
    share = differs.mean() * 100

    # Rows of 24 px where more than 2 % of the pixels differ.
    band = 24
    rows = []
    for y in range(0, differs.shape[0], band):
        part = differs[y:y + band].mean() * 100
        if part > 2:
            rows.append((y + args.top, part))

    heat = np.zeros((h, w, 3), dtype=np.uint8)
    heat[args.top:h - args.bottom, :, 0] = np.clip(delta * 3, 0, 255).astype(np.uint8)
    side = Image.new('RGB', (w * 3, h), 'white')
    side.paste(cap, (0, 0))
    side.paste(flu, (w, 0))
    side.paste(Image.fromarray(heat), (w * 2, 0))

    flutter_path = pathlib.Path(args.flutter)
    out = pathlib.Path(args.out) if args.out else flutter_path.parent
    out.mkdir(parents=True, exist_ok=True)
    name = flutter_path.stem.replace('-flutter', '')
    target = out / f'{name}-side.png'
    side.resize((w * 3 // 3, h // 3)).save(target)

    print(f'{name}: {share:.1f}% of pixels differ by more than {args.threshold}')
    if rows:
        merged = []
        for y, part in rows:
            if merged and y - merged[-1][1] <= band:
                merged[-1] = (merged[-1][0], y, max(merged[-1][2], part))
            else:
                merged.append((y, y, part))
        for start, end, part in merged[:12]:
            print(f'  rows {start}-{end + band} px: up to {part:.0f}% differ')
    print(f'  side by side: {target}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
