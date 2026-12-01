#!/usr/bin/env python3
"""Package the Roku channel for one brand.

    python3 roku/tool/build.py <brand> [--version 1.0.3] [--env prod|dev]

Reads the same brand folder as the mobile app (app/brands/<brand>/): name,
colours and server address from brand.json, artwork from its PNG files. Writes
roku/dist/<brand>-roku-<version>.zip, ready to side-load onto a Roku in
developer mode or to upload to the Roku developer dashboard.

Requires Python 3 with Pillow.
"""
import argparse
import json
import shutil
import sys
import zipfile
from pathlib import Path

from PIL import Image

ROKU = Path(__file__).resolve().parent.parent
REPO = ROKU.parent


def hex_rgb(h):
    h = h.strip().lstrip('#')
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4)) + (255,)


def fit(img, box):
    """Copy of img scaled to fit inside box (w, h), keeping its shape."""
    out = img.copy()
    out.thumbnail(box, Image.LANCZOS)
    return out


def on_canvas(size, colour, art, art_box):
    canvas = Image.new('RGBA', size, colour)
    art = fit(art, art_box)
    canvas.alpha_composite(art, ((size[0] - art.width) // 2, (size[1] - art.height) // 2))
    return canvas.convert('RGB')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('brand')
    ap.add_argument('--version', default=None, help='major.minor.build (default: roku/VERSION)')
    ap.add_argument('--env', default='prod', choices=['prod', 'dev'])
    args = ap.parse_args()

    brand_dir = REPO / 'app' / 'brands' / args.brand
    cfg_file = brand_dir / 'brand.json'
    if not cfg_file.exists():
        sys.exit(f'no such brand: {cfg_file}')
    cfg = json.loads(cfg_file.read_text())

    version = args.version or (ROKU / 'VERSION').read_text().strip()
    try:
        major, minor, build = (int(x) for x in version.split('.'))
    except ValueError:
        sys.exit('version must look like 1.0.3')

    api = cfg['API_BASE_URL_DEV' if args.env == 'dev' else 'API_BASE_URL_PROD'].rstrip('/')
    background = cfg.get('BACKGROUND_COLOR', '#0F172A')
    icon_bg = (cfg.get('ICON_BACKGROUND_COLOR') or '').strip() or background
    splash_bg = (cfg.get('SPLASH_COLOR') or '').strip() or background

    stage = ROKU / 'build' / args.brand
    if stage.exists():
        shutil.rmtree(stage)
    shutil.copytree(ROKU / 'src', stage)
    images = stage / 'images'
    images.mkdir(exist_ok=True)

    # In-app logo: the version drawn for dark backgrounds when the brand has one
    logo_src = brand_dir / 'logo_dark.png'
    if not logo_src.exists():
        logo_src = brand_dir / 'logo.png'
    fit(Image.open(logo_src).convert('RGBA'), (720, 240)).save(images / 'logo.png')

    # Shade laid over backdrops: solid at the left (where the text is) and along the bottom
    # (where the rows are), clear at the top right so the picture shows. Drawn small and
    # stretched by the app; a smooth gradient loses nothing.
    r, g, b, _ = hex_rgb(background)
    gw, gh = 480, 270
    shade = Image.new('RGBA', (gw, gh))
    px = shade.load()
    for y in range(gh):
        for x in range(gw):
            left = min(1.0, max(0.0, 1.0 - (x / gw - 0.22) / 0.50)) ** 1.15   # solid to ~22%, clear past ~72%
            low = max(0.0, (y / gh - 0.34) / 0.34)                # 0 above a third down, 1 from two thirds
            a = max(0.94 * left, min(1.0, low) * 0.96, 0.18)
            px[x, y] = (r, g, b, int(255 * min(1.0, a)))
    shade.save(images / 'shade.png')

    icon = Image.open(brand_dir / 'icon.png').convert('RGBA')
    on_canvas((540, 405), hex_rgb(icon_bg), icon, (405, 405)).save(images / 'icon_focus_fhd.png')
    on_canvas((290, 218), hex_rgb(icon_bg), icon, (218, 218)).save(images / 'icon_focus_hd.png')

    splash = Image.open(brand_dir / 'splash.png').convert('RGBA')
    on_canvas((1920, 1080), hex_rgb(splash_bg), splash, (560, 560)).save(images / 'splash_fhd.jpg', quality=90)
    on_canvas((1280, 720), hex_rgb(splash_bg), splash, (374, 374)).save(images / 'splash_hd.jpg', quality=90)

    manifest = f"""title={cfg['APP_NAME']}
major_version={major}
minor_version={minor}
build_version={build}

mm_icon_focus_fhd=pkg:/images/icon_focus_fhd.png
mm_icon_focus_hd=pkg:/images/icon_focus_hd.png
splash_screen_fhd=pkg:/images/splash_fhd.jpg
splash_screen_hd=pkg:/images/splash_hd.jpg
splash_color={splash_bg}
splash_min_time=1200

ui_resolutions=fhd
supports_input_launch=1

# Brand settings read by the app (source/utils.brs AppConfig)
api_base_url={api}
platform_tag=tv
brand_key={cfg.get('BRAND_KEY', args.brand)}
primary_color={cfg.get('PRIMARY_COLOR', '#6366F1')}
accent_color={cfg.get('ACCENT_COLOR', '#22C55E')}
background_color={background}
surface_color={cfg.get('SURFACE_COLOR', '#1E293B')}
"""
    (stage / 'manifest').write_text(manifest)

    dist = ROKU / 'dist'
    dist.mkdir(exist_ok=True)
    out = dist / f'{args.brand}-roku-{version}.zip'
    if out.exists():
        out.unlink()
    with zipfile.ZipFile(out, 'w', zipfile.ZIP_DEFLATED) as z:
        for f in sorted(stage.rglob('*')):
            if f.is_file() and f.name != '.gitkeep':
                # Roku wants PNGs stored, not re-compressed
                kind = zipfile.ZIP_STORED if f.suffix.lower() in ('.png', '.jpg') else zipfile.ZIP_DEFLATED
                z.write(f, f.relative_to(stage).as_posix(), compress_type=kind)
    print(f'{out}  ({out.stat().st_size // 1024} KB, {cfg["APP_NAME"]} {version}, server {api})')


if __name__ == '__main__':
    main()
