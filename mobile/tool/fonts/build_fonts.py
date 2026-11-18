#!/usr/bin/env python3
"""Build the Flutter app's bundled fonts from the same font build the website ships.

The website (frontend/src/styles/fonts.css) loads Inter 4.001 (variable: opsz
14-32, wght 100-900), Changa 3.003 (variable: wght 200-800) and Changa One 1.003
as unicode-range subsets in woff2. Flutter cannot load woff2, and merging
variable-font subsets back together is not reliable, so this tool:

1. parses every @font-face block in fonts.css (family, style, weights, file,
   unicode-range);
2. subsets the matching upstream TTF (the complete Google Fonts build the web
   subsets were cut from; pass its directory with --upstream) to the union of
   that family/style's unicode ranges plus every code point the web files map,
   keeping every OpenType feature, both variation axes, hinting and all name
   records;
3. verifies the result against the web's own woff2 files: for every code point
   each woff2 maps, the glyph's outline and advance must be identical at a set
   of variation instances (Inter: wght 400/500/600/700/800 x opsz 14/20/32);
4. writes the TTFs plus a manifest (versions, sha256 of every input and output,
   coverage, verification result) to --out.

Run with the tools virtualenv (fontTools + brotli):

    ~/.local/venvs/meetifyy-tools/bin/python mobile/tool/fonts/build_fonts.py \
        --upstream ~/.local/meetifyy-downloads/fonts \
        --css frontend/src/styles/fonts.css \
        --web-fonts frontend/public/fonts \
        --out mobile/packages/meetifyy_ui/assets/fonts

Upstream files (google/fonts, main branch, verified 2026-11-18 to carry the
same version strings as the web subsets):
    ofl/inter/Inter[opsz,wght].ttf, ofl/inter/Inter-Italic[opsz,wght].ttf,
    ofl/changa/Changa[wght].ttf,
    ofl/changaone/ChangaOne-Regular.ttf, ofl/changaone/ChangaOne-Italic.ttf

Exit status is non-zero if any check fails; nothing is written in that case.
"""

from __future__ import annotations

import argparse
import hashlib
import io
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

from fontTools import subset
from fontTools.pens.recordingPen import DecomposingRecordingPen
from fontTools.ttLib import TTFont
from fontTools.varLib import instancer

# Upstream file for each (CSS family, CSS style), and the output file name the
# Flutter pubspec refers to.
UPSTREAM = {
    ("Inter", "normal"): ("Inter[opsz,wght].ttf", "Inter-Variable.ttf"),
    ("Inter", "italic"): ("Inter-Italic[opsz,wght].ttf", "Inter-Variable-Italic.ttf"),
    ("Changa", "normal"): ("Changa[wght].ttf", "Changa-Variable.ttf"),
    ("Changa One", "normal"): ("ChangaOne-Regular.ttf", "ChangaOne-Regular.ttf"),
    ("Changa One", "italic"): ("ChangaOne-Italic.ttf", "ChangaOne-Italic.ttf"),
}

# Instances at which outlines are compared, per axis set.
VERIFY_INSTANCES = {
    ("opsz", "wght"): [
        {"wght": w, "opsz": o} for w in (400, 500, 600, 700, 800) for o in (14, 20, 32)
    ],
    ("wght",): [{"wght": w} for w in (400, 500, 600, 700, 800)],
    (): [{}],
}

LICENCES = {
    "Inter": "OFL-Inter.txt",
    "Changa": "OFL-Changa.txt",
    "Changa One": "OFL-ChangaOne.txt",
}


@dataclass
class FaceBlock:
    family: str
    style: str
    weight: str
    file: str
    ranges: list[tuple[int, int]] = field(default_factory=list)


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def parse_unicode_range(value: str) -> list[tuple[int, int]]:
    out: list[tuple[int, int]] = []
    for part in value.split(","):
        part = part.strip().upper()
        if not part:
            continue
        if not part.startswith("U+"):
            raise ValueError(f"unexpected unicode-range part: {part!r}")
        body = part[2:]
        if "?" in body:
            low = int(body.replace("?", "0"), 16)
            high = int(body.replace("?", "F"), 16)
        elif "-" in body:
            a, b = body.split("-", 1)
            low, high = int(a, 16), int(b, 16)
        else:
            low = high = int(body, 16)
        out.append((low, high))
    return out


def parse_css(css_path: Path) -> list[FaceBlock]:
    text = css_path.read_text(encoding="utf-8")
    blocks: list[FaceBlock] = []
    for body in re.findall(r"@font-face\s*\{(.*?)\}", text, flags=re.S):
        props: dict[str, str] = {}
        for decl in body.split(";"):
            if ":" not in decl:
                continue
            key, value = decl.split(":", 1)
            props[key.strip().lower()] = value.strip()
        family = props["font-family"].strip("'\"")
        src = re.search(r"url\(([^)]+)\)", props["src"])
        if not src:
            raise ValueError(f"no url() in src of {family}")
        blocks.append(
            FaceBlock(
                family=family,
                style=props.get("font-style", "normal"),
                weight=props.get("font-weight", "400"),
                file=Path(src.group(1).strip("'\"")).name,
                ranges=parse_unicode_range(props.get("unicode-range", "U+0-10FFFF")),
            )
        )
    if not blocks:
        raise ValueError(f"no @font-face blocks in {css_path}")
    return blocks


def codepoints(ranges: list[tuple[int, int]]) -> set[int]:
    cps: set[int] = set()
    for low, high in ranges:
        cps.update(range(low, high + 1))
    return cps


def build_subset(upstream: Path, unicodes: set[int]) -> TTFont:
    options = subset.Options()
    options.layout_features = ["*"]
    options.name_IDs = ["*"]
    options.name_languages = ["*"]
    options.name_legacy = True
    options.notdef_outline = True
    options.glyph_names = True
    options.hinting = True
    options.legacy_kern = True
    options.symbol_cmap = True
    options.recalc_bounds = True
    font = TTFont(upstream)
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(unicodes=unicodes)
    subsetter.subset(font)
    return font


def axis_key(font: TTFont) -> tuple[str, ...]:
    if "fvar" not in font:
        return ()
    return tuple(sorted(a.axisTag for a in font["fvar"].axes))


def outlines_at(font_bytes: bytes, location: dict[str, float], cps: set[int]) -> dict[int, tuple]:
    """Glyph outline + advance per code point at one variation instance."""
    font = TTFont(io.BytesIO(font_bytes))
    if location:
        font = instancer.instantiateVariableFont(font, location)
    cmap = font.getBestCmap()
    glyphs = font.getGlyphSet()
    hmtx = font["hmtx"]
    result: dict[int, tuple] = {}
    for cp in cps:
        name = cmap.get(cp)
        if name is None:
            continue
        pen = DecomposingRecordingPen(glyphs)
        glyphs[name].draw(pen)
        result[cp] = (hmtx[name][0], tuple(pen.value))
    return result


def font_bytes(font: TTFont) -> bytes:
    buf = io.BytesIO()
    font.flavor = None
    font.save(buf)
    return buf.getvalue()


def verify(
    built: TTFont,
    built_outlines: dict[str, dict[int, tuple]],
    web_file: Path,
) -> tuple[int, list[str]]:
    """Compare every code point the web subset maps against the built font.

    `built_outlines` maps a location key to the built font's outlines there,
    computed once per family/style for all web code points.
    Returns (glyph instances compared, errors).
    """
    web = TTFont(web_file)
    web_cps = set(web.getBestCmap())
    built_cps = set(built.getBestCmap())
    errors: list[str] = []
    missing = sorted(web_cps - built_cps)
    if missing:
        errors.append(f"{web_file.name}: {len(missing)} code points missing, e.g. {[hex(c) for c in missing[:8]]}")
        return 0, errors
    if axis_key(web) != axis_key(built):
        errors.append(f"{web_file.name}: axes differ {axis_key(web)} vs {axis_key(built)}")
        return 0, errors
    web_bytes = font_bytes(web)
    checked = 0
    for location in VERIFY_INSTANCES[axis_key(web)]:
        expected = outlines_at(web_bytes, location, web_cps)
        actual = built_outlines[location_key(location)]
        for cp, value in expected.items():
            checked += 1
            if actual.get(cp) != value:
                errors.append(f"{web_file.name}: U+{cp:04X} differs at {location or 'default'}")
                if len(errors) > 20:
                    return checked, errors
    return checked, errors


def location_key(location: dict[str, float]) -> str:
    return ",".join(f"{k}={v}" for k, v in sorted(location.items())) or "default"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--upstream", type=Path, required=True)
    parser.add_argument("--css", type=Path, required=True)
    parser.add_argument("--web-fonts", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    blocks = parse_css(args.css)
    groups: dict[tuple[str, str], list[FaceBlock]] = {}
    for block in blocks:
        groups.setdefault((block.family, block.style), []).append(block)

    unknown = set(groups) - set(UPSTREAM)
    if unknown:
        print(f"error: no upstream mapping for {sorted(unknown)}", file=sys.stderr)
        return 1

    manifest: dict[str, object] = {"tool": "mobile/tool/fonts/build_fonts.py", "fonts": []}
    outputs: list[tuple[Path, TTFont]] = []
    failed = False

    for (family, style), group in sorted(groups.items()):
        upstream_name, out_name = UPSTREAM[(family, style)]
        upstream_path = args.upstream / upstream_name
        if not upstream_path.exists():
            print(f"error: missing upstream file {upstream_path}", file=sys.stderr)
            return 1
        web_files = sorted({b.file for b in group})
        # Everything the CSS ranges declare, plus every code point the web
        # files actually map: some subsets map characters outside their own
        # unicode-range (Changa's Latin files carry U+0300/0301/0303), and
        # keeping them costs a few glyphs and renders accented input properly.
        unicodes: set[int] = set()
        web_cps: set[int] = set()
        for block in group:
            unicodes |= codepoints(block.ranges)
        for web_name in web_files:
            web_cps |= set(TTFont(args.web_fonts / web_name).getBestCmap())
        unicodes |= web_cps
        built = build_subset(upstream_path, unicodes)
        built_bytes = font_bytes(built)
        built_outlines = {
            location_key(location): outlines_at(built_bytes, location, web_cps)
            for location in VERIFY_INSTANCES[axis_key(built)]
        }

        upstream_version = TTFont(upstream_path)["name"].getDebugName(5)
        entry: dict[str, object] = {
            "family": family,
            "style": style,
            "output": out_name,
            "version": upstream_version,
            "upstream": {"file": upstream_name, "sha256": sha256(upstream_path)},
            "web_sources": [],
            "axes": list(axis_key(built)),
            "code_points": len(built.getBestCmap()),
            "glyphs": built["maxp"].numGlyphs,
        }
        for web_name in web_files:
            web_path = args.web_fonts / web_name
            web_version = TTFont(web_path)["name"].getDebugName(5)
            checked, errors = verify(built, built_outlines, web_path)
            status = "ok" if not errors and web_version == upstream_version else "failed"
            if web_version != upstream_version:
                errors.insert(0, f"{web_name}: version {web_version!r} != upstream {upstream_version!r}")
            entry["web_sources"].append(
                {"file": web_name, "sha256": sha256(web_path), "checked": checked, "status": status}
            )
            for error in errors:
                print(f"error: {error}", file=sys.stderr)
            failed = failed or status != "ok"
            print(f"{family} {style}: {web_name} {status} ({checked} glyph instances compared)")
        manifest["fonts"].append(entry)
        outputs.append((args.out / out_name, built))

    if failed:
        print("verification failed; nothing written", file=sys.stderr)
        return 1

    args.out.mkdir(parents=True, exist_ok=True)
    for path, font in outputs:
        font.save(path)
        for entry in manifest["fonts"]:
            if entry["output"] == path.name:
                entry["sha256"] = sha256(path)
                entry["bytes"] = path.stat().st_size
    for family, licence in LICENCES.items():
        source = args.upstream / licence
        if source.exists():
            (args.out / licence).write_bytes(source.read_bytes())
        else:
            print(f"error: missing licence {source}", file=sys.stderr)
            return 1
    (args.out / "fonts-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(f"wrote {len(outputs)} fonts to {args.out}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
