"""Generate tray_status_*.png overlays from assets/tray_icon.png."""

from __future__ import annotations

from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
BASE_PATH = ROOT / "assets" / "tray_icon.png"
OUT_DIR = ROOT / "assets"
SIZE = 32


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


def make_badge(base: Image.Image, draw_fn, name: str, alpha: int = 255) -> None:
    img = base.copy()
    overlay = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(overlay)
    draw_fn(d, alpha)
    out = Image.alpha_composite(img, overlay)
    out_path = OUT_DIR / name
    out.save(out_path, "PNG")
    print(f"wrote {out_path} {out.size}")


def main() -> None:
    base = Image.open(BASE_PATH).convert("RGBA").resize(
        (SIZE, SIZE), Image.Resampling.LANCZOS
    )
    make_badge(base, draw_recording, "tray_status_recording.png", 255)
    make_badge(base, draw_recording_dim, "tray_status_recording_dim.png", 160)
    make_badge(base, draw_connected, "tray_status_connected.png", 255)
    make_badge(base, draw_no_headset, "tray_status_no_headset.png", 255)
    make_badge(base, draw_error, "tray_status_error.png", 255)


if __name__ == "__main__":
    main()
