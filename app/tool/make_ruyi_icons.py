#!/usr/bin/env python3
"""Rebuild the 如意 AI launcher icons and in-app logo from the 500px master.

The master lives inside the installed desktop bundle, which ships a 500px
transparent-background mark. That is sharper than the 256px raster inside
AppIcon.icns, so every size is resampled from it instead.

iOS applies its own rounded mask, so each icon is composited onto an opaque
white square with 13% breathing room; the mark never reaches the corners.
"""
import os
from PIL import Image

SRC = ('/Applications/如意AI.app/Contents/Resources/distribution-profile/'
       'node_modules/@xianxingtong/dsh-ai-server-logo/icon.png')
APP = '/Users/binny/workspace-sdd/mcp-demo/dsh-Go/app'
ICONSET = os.path.join(APP, 'ios/Runner/Assets.xcassets/AppIcon.appiconset')

SIZES = {
    'Icon-App-20x20@1x.png': 20, 'Icon-App-20x20@2x.png': 40, 'Icon-App-20x20@3x.png': 60,
    'Icon-App-29x29@1x.png': 29, 'Icon-App-29x29@2x.png': 58, 'Icon-App-29x29@3x.png': 87,
    'Icon-App-40x40@1x.png': 40, 'Icon-App-40x40@2x.png': 80, 'Icon-App-40x40@3x.png': 120,
    'Icon-App-60x60@2x.png': 120, 'Icon-App-60x60@3x.png': 180,
    'Icon-App-76x76@1x.png': 76, 'Icon-App-76x76@2x.png': 152,
    'Icon-App-83.5x83.5@2x.png': 167, 'Icon-App-1024x1024@1x.png': 1024,
}


def main() -> None:
    src = Image.open(SRC).convert('RGBA')
    mark = src.crop(src.getbbox())
    mw, mh = mark.size

    def render(px: int, margin: float = 0.13) -> Image.Image:
        target = int(px * (1 - margin * 2))
        scale = target / max(mw, mh)
        nw, nh = max(1, int(mw * scale)), max(1, int(mh * scale))
        resized = mark.resize((nw, nh), Image.LANCZOS)
        canvas = Image.new('RGBA', (px, px), (255, 255, 255, 255))
        canvas.alpha_composite(resized, ((px - nw) // 2, (px - nh) // 2))
        return canvas.convert('RGB')

    for name, px in SIZES.items():
        render(px).save(os.path.join(ICONSET, name))
    print(f'rebuilt {len(SIZES)} iOS icons from the 500px master')

    # In-app logo keeps the transparency (it sits on themed surfaces) and simply
    # gains resolution over the old 96px file.
    src.resize((500, 500), Image.LANCZOS).save(os.path.join(APP, 'assets/brand/logo.png'))
    print('logo.png rewritten at 500px')


if __name__ == '__main__':
    main()
