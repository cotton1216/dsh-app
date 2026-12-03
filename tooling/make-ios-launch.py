# 如意AI 的 iOS 原生启动屏素材（改自 make-ruyi-icons.py 的口径）。
#
# 原生启动屏（LaunchScreen.storyboard）是 Flutter 首帧之前唯一能看到的画面：
# 这里把它做成和启动动画同一个底色 + 同一个 mark，避免冷启动时那段纯白屏。
# 纯 Pillow，可重跑：/usr/local/bin/python3 tooling/make-ios-launch.py
import json
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / 'app'
SRC = APP / 'assets/brand/ruyi.png'
ASSETS = APP / 'ios/Runner/Assets.xcassets'

# 与启动动画的底色一致（app/test/launch/goldens 里取样的平色）。
LIGHT = (235, 241, 254)  # EBF1FE
DARK = (29, 34, 44)      # 1D222C

# mark 在屏幕上的高度：启动动画里约 89pt，这里取 86pt，显示尺寸由 storyboard 的约束定。
MARK_PT = 86

# 画布边长（像素）：启动图的单尺度画布，和启动图标一致。
SIDE = 512


def mark(height_px: int) -> Image.Image:
    src = Image.open(SRC).convert('RGBA')
    box = src.getbbox()
    if box:
        src = src.crop(box)
    w, h = src.size
    target_w = round(height_px * w / h)
    return src.resize((target_w, height_px), Image.LANCZOS)


def colorset() -> None:
    """LaunchBackground: 跟随明暗，颜色与启动动画底色一致。"""
    out = ASSETS / 'LaunchBackground.colorset'
    out.mkdir(parents=True, exist_ok=True)


    def comp(rgb):
        r, g, b = (round(c / 255, 4) for c in rgb)
        return {
            'color-space': 'srgb',
            'components': {
                'alpha': '1.000',
                'red': f'{r:.3f}',
                'green': f'{g:.3f}',
                'blue': f'{b:.3f}',
            },
        }

    contents = {
        'colors': [
            {'idiom': 'universal', 'color': comp(LIGHT)},
            {'idiom': 'universal', 'appearances': [{'appearance': 'luminosity', 'value': 'dark'}], 'color': comp(DARK)},
        ],
        'info': {'version': 1, 'author': 'xcode'},
    }
    (out / 'Contents.json').write_text(json.dumps(contents, indent=2, ensure_ascii=False) + '\n')


def launch_images() -> None:
    """LaunchIconRuyi：一张 512 的画布，mark 居中 86pt 高（按 3x 画 258px）。
    启动屏只认这种单尺度写法（1x/2x/3x 的多尺度取不到图）；画布留方、留白，和
    LaunchIconMist 等启动图标同一口径。"""
    out = ASSETS / 'LaunchIconRuyi.imageset'
    out.mkdir(parents=True, exist_ok=True)
    for stale in out.glob('*.png'):
        stale.unlink()
    canvas = Image.new('RGBA', (SIDE, SIDE), (0, 0, 0, 0))
    m = mark(MARK_PT * 3)
    canvas.paste(m, ((SIDE - m.width) // 2, (SIDE - m.height) // 2), m)
    canvas.save(out / 'LaunchIconRuyi.png')
    contents = {
        'images': [{'filename': 'LaunchIconRuyi.png', 'idiom': 'universal'}],
        'info': {'author': 'xcode', 'version': 1},
    }
    (out / 'Contents.json').write_text(json.dumps(contents, indent=2) + '\n')


if __name__ == '__main__':
    colorset()
    launch_images()
    print('ios launch assets written')
