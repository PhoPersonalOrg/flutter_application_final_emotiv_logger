"""Generate tray base + tray_status_* PNG/ICO overlays from the headset app icon."""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
SOURCE_PATH = ROOT / "EXTERNAL" / "icons" / "app-icon-black-headset.png"
OUT_DIR = ROOT / "assets"
WIN_APP_ICON = ROOT / "windows" / "runner" / "resources" / "app_icon.ico"
SIZE = 32
TRAY_ICO_SIZES = [(16, 16), (32, 32)]
APP_ICO_SIZES = [(16, 16), (32, 32), (48, 48), (256, 256)]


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
    rgba = img.convert("RGBA")
    path.parent.mkdir(parents=True, exist_ok=True)
    rgba.save(path, format="ICO", sizes=sizes)
    print(f"wrote {path} sizes={sizes}")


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
    save_ico(out, OUT_DIR / f"{stem}.ico", TRAY_ICO_SIZES)


def main() -> None:
    source = load_source()
    base = write_base(source)
    make_badge(base, draw_recording, "tray_status_recording", 255)
    make_badge(base, draw_recording_dim, "tray_status_recording_dim", 160)
    make_badge(base, draw_connected, "tray_status_connected", 255)
    make_badge(base, draw_no_headset, "tray_status_no_headset", 255)
    make_badge(base, draw_error, "tray_status_error", 255)


if __name__ == "__main__":
    main()
