#!/usr/bin/env python3
"""Render a LaTeX math expression to a crisp transparent PNG using matplotlib mathtext.

Requires only matplotlib (+ pillow, installed with matplotlib); no TeXLive needed.
Prints JSON metadata to stdout:
  {"ok": true, "width": <px>, "height": <px>}
"""

import argparse
import io
import json
import os
import re
import sys


def normalize_expr(expr: str) -> str:
    s = expr.strip()
    if s.startswith("$$") and s.endswith("$$") and len(s) > 4:
        s = s[2:-2].strip()
    elif s.startswith("$") and s.endswith("$") and len(s) > 2:
        s = s[1:-1].strip()
    s = re.sub(r"\\displaystyle\s*", "", s)
    s = re.sub(r"\\textstyle\s*", "", s)
    s = re.sub(r"\\limits\b", "", s)
    s = re.sub(r"\\nolimits\b", "", s)
    return s


def render(expr: str, out_path: str, fg: str, dpi: int, fontsize: int) -> dict:
    import matplotlib

    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from PIL import Image

    plt.rcParams["mathtext.fontset"] = "cm"
    plt.rcParams["font.family"] = "STIXGeneral"

    cleaned = normalize_expr(expr)
    parts = [p.strip() for p in re.split(r"\\\\", cleaned) if p.strip()]
    if not parts:
        parts = [cleaned]
    wrapped = "\n".join(f"${p}$" for p in parts)

    # Render onto a generous transparent canvas, then crop tightly by actual alpha pixels
    # so tall limits (\sum_{k=1}^n), superscripts (\right)^2, and fractions are never clipped.
    fig = plt.figure(figsize=(12, 4), dpi=dpi)
    fig.patch.set_alpha(0.0)
    fig.text(
        0.5,
        0.5,
        wrapped,
        fontsize=fontsize,
        color=fg,
        ha="center",
        va="center",
        linespacing=1.45,
    )

    buf = io.BytesIO()
    fig.savefig(buf, dpi=dpi, transparent=True, format="png", bbox_inches="tight", pad_inches=0.25)
    plt.close(fig)
    buf.seek(0)

    img = Image.open(buf).convert("RGBA")
    bbox = img.getbbox()
    if bbox:
        pad = max(8, int(dpi * 0.06))
        x0 = max(0, bbox[0] - pad)
        y0 = max(0, bbox[1] - pad)
        x1 = min(img.width, bbox[2] + pad)
        y1 = min(img.height, bbox[3] + pad)
        img = img.crop((x0, y0, x1, y1))

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    tmp_path = out_path + ".tmp.png"
    img.save(tmp_path, format="PNG")
    os.replace(tmp_path, out_path)

    return {"ok": True, "width": img.width, "height": img.height}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--expr", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument("--fg", default="#e6edf3")
    parser.add_argument("--dpi", type=int, default=200)
    parser.add_argument("--fontsize", type=int, default=18)
    args = parser.parse_args()

    try:
        info = render(args.expr, args.out, args.fg, args.dpi, args.fontsize)
        sys.stdout.write(json.dumps(info) + "\n")
        return 0
    except Exception as exc:
        sys.stdout.write(json.dumps({"ok": False, "error": str(exc)}) + "\n")
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
