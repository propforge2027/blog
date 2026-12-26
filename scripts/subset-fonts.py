#!/usr/bin/env python3
"""按页面生成朱雀仿宋 woff2 子集（构建后处理）。

用法: python3 scripts/subset-fonts.py [public]

遍历构建输出中的 HTML，收集用到正文字体的页面里的非 ASCII 字符，
用源字体生成一个按字符集哈希命名的 woff2（相同字符集共用），
并把 preload + @font-face 注入该页 <head>。
"""
import hashlib
import html
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FONT = ROOT / "scripts" / "assets" / "fonts" / "ZhuqueFangsong-Regular.ttf"
START = "<!-- zhuque-subset:start -->"
END = "<!-- zhuque-subset:end -->"
OLD_BLOCK = re.compile(re.escape(START) + r".*?" + re.escape(END), re.S)
USES_FONT = re.compile(r'class=["\']?[^"\'>]*\b(?:prose|notes)\b')


def page_chars(raw):
    body = raw.split("<body", 1)[-1]
    body = re.sub(r"<(script|style|svg|noscript)\b[^>]*>.*?</\1>", " ", body, flags=re.S | re.I)
    text = html.unescape(re.sub(r"<[^>]+>", "", body))
    return {c for c in text if ord(c) > 127 and not c.isspace()}


def make_subset(chars, out):
    cmd = [
        sys.executable, "-m", "fontTools.subset", str(FONT),
        f"--text={''.join(sorted(chars))}",
        f"--output-file={out}",
        "--flavor=woff2",
        "--no-hinting",
    ]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        raise RuntimeError(r.stderr.strip() or "pyftsubset failed")


def inject(raw, url):
    block = (
        f'{START}<link rel="preload" href="{url}" as="font" type="font/woff2" crossorigin>'
        f'<style>@font-face{{font-family:"Zhuque Fangsong";font-style:normal;'
        f'font-weight:400;font-display:swap;src:url("{url}") format("woff2")}}</style>{END}'
    )
    raw = OLD_BLOCK.sub("", raw)
    i = raw.find("</head>")
    if i == -1:
        return None
    return raw[:i] + block + raw[i:]


def main():
    out_dir = Path(sys.argv[1] if len(sys.argv) > 1 else ROOT / "public").resolve()
    if not out_dir.is_dir():
        sys.exit(f"output dir not found: {out_dir}")
    if not FONT.exists():
        sys.exit(f"source font not found: {FONT}")

    font_out = out_dir / "fonts" / "zhuque"
    font_out.mkdir(parents=True, exist_ok=True)

    pages = []
    groups = {}
    for path in sorted(out_dir.rglob("*.html")):
        raw = path.read_text(encoding="utf-8")
        chars = page_chars(raw)
        if not USES_FONT.search(raw) or not chars:
            continue
        key = hashlib.md5("".join(sorted(chars)).encode()).hexdigest()[:8]
        groups.setdefault(key, chars)
        pages.append((path, key))

    todo = [(key, chars, font_out / f"{key}.woff2") for key, chars in groups.items()
            if not (font_out / f"{key}.woff2").exists()]
    if todo:
        with ThreadPoolExecutor(max_workers=min(4, os.cpu_count() or 1)) as ex:
            list(ex.map(lambda t: make_subset(t[1], t[2]), todo))

    for path, key in pages:
        raw = path.read_text(encoding="utf-8")
        new = inject(raw, f"/fonts/zhuque/{key}.woff2")
        if new is not None:
            path.write_text(new, encoding="utf-8")

    total = sum(p.stat().st_size for p in font_out.glob("*.woff2"))
    print(f"zhuque subsets: {len(pages)} pages, {len(groups)} files "
          f"({len(todo)} new), {total / 1024:.0f} KB total")


if __name__ == "__main__":
    main()
