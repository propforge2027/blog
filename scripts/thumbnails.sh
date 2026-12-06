#!/usr/bin/env bash
# 为图片生成两档尺寸：grid 用 720px 缩略图（static/thumbs），大图查看用 1600px 预览（static/previews）。
# 原图保持不动，两档图都由构建流程临时生成、不进仓库；生成失败的图片会自动回退到原图。
set -euo pipefail

src="static/img"
thumb_out="static/thumbs"
preview_out="static/previews"

if [ ! -d "$src" ]; then
  echo "no images to process"
  exit 0
fi

if command -v magick >/dev/null 2>&1; then
  tool="magick"
elif command -v convert >/dev/null 2>&1; then
  tool="convert"
elif command -v sips >/dev/null 2>&1; then
  tool="sips"
else
  echo "no image tool available (need ImageMagick or sips)"
  exit 1
fi

mkdir -p "$thumb_out" "$preview_out"

generate() {
  local file="$1"
  local dest="$2"
  local size="$3"
  mkdir -p "$(dirname "$dest")"

  if [ "$tool" = "sips" ]; then
    sips -Z "$size" -s format jpeg -s formatOptions 82 "$file" --out "$dest" >/dev/null || {
      echo "warn: resize failed: $file -> $dest"
      rm -f "$dest"
    }
  else
    "$tool" "$file" -auto-orient -resize "${size}x${size}>" -strip -quality 82 "$dest" || {
      echo "warn: resize failed: $file -> $dest"
      rm -f "$dest"
    }
  fi
}

find "$src" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) | while IFS= read -r file; do
  rel="${file#static/img/}"
  base="${rel%.*}"

  generate "$file" "$thumb_out/$base.jpg" 720
  generate "$file" "$preview_out/$base.jpg" 1600
done

echo "thumbnails generated in $thumb_out and $preview_out"
