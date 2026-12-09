"""Generate tray base + tray_status_* PNG/ICO overlays and Apple AppIcons from the headset app icon."""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
SOURCE_PATH = ROOT / "EXTERNAL" / "icons" / "app-icon-black-headset.png"
OUT_DIR = ROOT / "assets"
WIN_APP_ICON = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
MACOS_APPICONSET = (
    ROOT / "macos" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
)
IOS_APPICONSET = ROOT / "ios" / "Runner" / "Assets.xcassets" / "AppIcon.appiconset"
SIZE = 32
# Status overlays are composited at 32px; keep small ICO embeds for those.
STATUS_ICO_SIZES = [(32, 32), (16, 16)]
# Base tray + runner icons: include 48x48 (historical default) plus common shell sizes.
# Largest size first so viewers / System.Drawing.Icon default to that frame.
TRAY_ICO_SIZES = [(48, 48), (32, 32), (16, 16)]
APP_ICO_SIZES = [(256, 256), (48, 48), (32, 32), (16, 16)]
# Unique PNG filenames already declared in Contents.json (pixel size → name).
MACOS_APP_ICONS: dict[int, str] = {
    16: "app_icon_16.png",
    32: "app_icon_32.png",
    64: "app_icon_64.png",
    128: "app_icon_128.png",
    256: "app_icon_256.png",
    512: "app_icon_512.png",
    1024: "app_icon_1024.png",
}
IOS_APP_ICONS: dict[str, int] = {
    "Icon-App-20x20@1x.png": 20,
    "Icon-App-20x20@2x.png": 40,
    "Icon-App-20x20@3x.png": 60,
    "Icon-App-29x29@1x.png": 29,
    "Icon-App-29x29@2x.png": 58,
    "Icon-App-29x29@3x.png": 87,
    "Icon-App-40x40@1x.png": 40,
    "Icon-App-40x40@2x.png": 80,
    "Icon-App-40x40@3x.png": 120,
    "Icon-App-60x60@2x.png": 120,
    "Icon-App-60x60@3x.png": 180,
    "Icon-App-76x76@1x.png": 76,
    "Icon-App-76x76@2x.png": 152,
    "Icon-App-83.5x83.5@2x.png": 167,
    "Icon-App-1024x1024@1x.png": 1024,
}


def plate(d: ImageDraw.ImageDraw, alpha: int = 180) -> None:
    d.ellipse((17, 17, 31, 31), fill=(0, 0, 0, min(180, alpha)))


def draw_recording(d: ImageDraw.ImageDraw, alpha: int) -> None:
    plate(d)
    d.ellipse((19, 19, 29, 29), fill=(220, 40, 40, alpha))
    d.ellipse((19, 19, 29, 29), outline=(255, 255, 255, min(255, alpha)), width=1)


def draw_recording_dim(d: ImageDraw.ImageDraw, alpha: int) -> None:
    plate(d, 140)
    d.ellipse((19, 19, 29, 29), outline=(220, 40, 40, max(90, alpha // 2)), width=2)


def draw_connected(d: ImageDraw.ImageDraw, alpha: int) -> None:
    plate(d)
    pts = [(24, 19), (29, 29), (19, 29)]
    d.polygon(pts, fill=(40, 180, 70, alpha))
    d.line(pts + [pts[0]], fill=(255, 255, 255, min(200, alpha)), width=1)


def draw_no_headset(d: ImageDraw.ImageDraw, alpha: int) -> None:
    plate(d)
    pts = [(24, 19), (29, 29), (19, 29)]
    d.polygon(pts, fill=(230, 190, 30, alpha))
    d.line(pts + [pts[0]], fill=(40, 40, 40, min(200, alpha)), width=1)


def draw_error(d: ImageDraw.ImageDraw, alpha: int) -> None:
    plate(d)
    d.line((20, 20, 28, 28), fill=(220, 40, 40, alpha), width=2)
    d.line((28, 20, 20, 28), fill=(220, 40, 40, alpha), width=2)


def save_ico(img: Image.Image, path: Path, sizes: list[tuple[int, int]]) -> None:
    """Write a multi-resolution ICO; primary frame is the largest requested size."""
    rgba = img.convert("RGBA")
    path.parent.mkdir(parents=True, exist_ok=True)
    # Explicit per-size rasters — more reliable than letting Pillow subsample once.
    frames = [
        rgba.resize(size, Image.Resampling.LANCZOS) for size in sizes
    ]
    primary = frames[0]
    extras = frames[1:]
    primary.save(
        path,
        format="ICO",
        sizes=sizes,
        append_images=extras,
    )
    print(f"wrote {path} sizes={sizes} primary={primary.size}")


def load_source() -> Image.Image:
    if not SOURCE_PATH.is_file():
        raise FileNotFoundError(f"missing source icon: {SOURCE_PATH}")
    return Image.open(SOURCE_PATH).convert("RGBA")


def write_base(source: Image.Image) -> Image.Image:
    tray = source.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    png_path = OUT_DIR / "tray_icon.png"
    tray.save(png_path, "PNG")
    print(f"wrote {png_path} {tray.size}")
    save_ico(source, OUT_DIR / "tray_icon.ico", TRAY_ICO_SIZES)
    save_ico(source, WIN_APP_ICON, APP_ICO_SIZES)
    return tray


def make_badge(base: Image.Image, draw_fn, stem: str, alpha: int = 255) -> None:
    img = base.copy()
    overlay = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    draw_fn(d, alpha)
    out = Image.alpha_composite(img, overlay)
    png_path = OUT_DIR / f"{stem}.png"
    out.save(png_path, "PNG")
    print(f"wrote {png_path} {out.size}")
    save_ico(out, OUT_DIR / f"{stem}.ico", STATUS_ICO_SIZES)


def save_rgb_png(img: Image.Image, path: Path, size: int) -> None:
    """Write an opaque RGB PNG (no alpha) for Apple App Store / asset catalogs."""
    rgb = img.convert("RGB").resize((size, size), Image.Resampling.LANCZOS)
    path.parent.mkdir(parents=True, exist_ok=True)
    rgb.save(path, "PNG")
    print(f"wrote {path} {rgb.size} mode={rgb.mode}")


def write_macos_app_icons(source: Image.Image) -> None:
    for size, filename in MACOS_APP_ICONS.items():
        save_rgb_png(source, MACOS_APPICONSET / filename, size)


def write_ios_app_icons(source: Image.Image) -> None:
    for filename, size in IOS_APP_ICONS.items():
        save_rgb_png(source, IOS_APPICONSET / filename, size)


def main() -> None:
    source = load_source()
    base = write_base(source)
    make_badge(base, draw_recording, "tray_status_recording", 255)
    make_badge(base, draw_recording_dim, "tray_status_recording_dim", 160)
    make_badge(base, draw_connected, "tray_status_connected", 255)
    make_badge(base, draw_no_headset, "tray_status_no_headset", 255)
    make_badge(base, draw_error, "tray_status_error", 255)
    write_macos_app_icons(source)
    write_ios_app_icons(source)


if __name__ == "__main__":
    main()
