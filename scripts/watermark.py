#!/usr/bin/env python3
"""给大图右下角加半透明「© 胜屿」水印。

只处理 static/img 里的原图（网页文章配图和相册大图都用它），
构建时在缩略图/预览图生成之后再执行，所以 720px 缩略图和 1600px 预览图保持干净。
仓库里的原图不会被改动——CI 只改构建产物。
"""
import sys
from pathlib import Path

from PIL import Image, ImageOps

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "static" / "img"
WM_PATH = Path(__file__).resolve().parent / "assets" / "watermark.png"
RATIO = 0.1    # 水印宽度占图片宽度的比例
MARGIN = 0.025  # 距右下角的留白比例
OPACITY = 0.4  # 水印整体不透明度，1 为素材原样，越小越淡
QUALITY = 88
EXT = {".jpg", ".jpeg", ".png"}
SKIP_DIRS = {"payment", "incident"}  # 技术示意图与插画不打水印


def main() -> int:
    src = Path(sys.argv[1]) if len(sys.argv) > 1 else SRC
    if not src.is_dir():
        print(f"no images in {src}")
        return 0
    if not WM_PATH.is_file():
        print(f"missing watermark asset: {WM_PATH}")
        return 1

    wm = Image.open(WM_PATH).convert("RGBA")
    done = 0
    for path in sorted(src.rglob("*")):
        if not path.is_file() or path.suffix.lower() not in EXT:
            continue
        if SKIP_DIRS.intersection(path.relative_to(src).parts):
            continue
        try:
            img = ImageOps.exif_transpose(Image.open(path)).convert("RGB")
            width, height = img.size
            mark_w = max(60, int(width * RATIO))
            mark_h = max(1, round(wm.height * mark_w / wm.width))
            mark = wm.resize((mark_w, mark_h), Image.LANCZOS)
            if OPACITY < 1:
                mark.putalpha(mark.getchannel("A").point(lambda a: round(a * OPACITY)))
            margin = max(6, int(width * MARGIN))
            img.paste(mark, (width - margin - mark_w, height - margin - mark_h), mark)

            tmp = path.with_name(path.name + ".tmp")
            if path.suffix.lower() == ".png":
                img.save(tmp, "PNG", optimize=True)
            else:
                img.save(tmp, "JPEG", quality=QUALITY, optimize=True, progressive=True)
            tmp.replace(path)
            done += 1
        except Exception as exc:  # 单张失败不影响整批
            print(f"warn: watermark failed: {path}: {exc}")

    print(f"watermarked {done} images in {src}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
