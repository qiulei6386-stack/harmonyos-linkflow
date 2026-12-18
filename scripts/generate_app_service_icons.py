#!/usr/bin/env python3
"""Generates crisp 128x128 neutral LinkFlow local category placeholder PNG icons.

Design policy (strictly non-impersonating):
- HarmonyOS API 26 regular third-party apps cannot read other apps' real system icons.
- Whenever a real system app icon is unavailable, LinkFlow displays an explicit, neutral
  local category placeholder badge (uniform LinkFlow slate/steel palette + subtle inner frame
  + generic functional glyph) and NEVER imitates third-party official trademarks or brand marks.
"""

from __future__ import annotations

import math
from pathlib import Path
from PIL import Image, ImageDraw

REPO_ROOT = Path(__file__).resolve().parent.parent
MEDIA_DIR = REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "base" / "media"

SIZE = 128
SCALE = 4
CANVAS = SIZE * SCALE


def new_badge(
    bg_top: tuple[int, int, int],
    bg_bottom: tuple[int, int, int],
    placeholder_frame: bool = True,
) -> tuple[Image.Image, ImageDraw.ImageDraw]:
    img = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    grad = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    gdraw = ImageDraw.Draw(grad)
    for y in range(CANVAS):
        t = y / float(CANVAS - 1)
        r = int(bg_top[0] * (1.0 - t) + bg_bottom[0] * t)
        g = int(bg_top[1] * (1.0 - t) + bg_bottom[1] * t)
        b = int(bg_top[2] * (1.0 - t) + bg_bottom[2] * t)
        gdraw.line([(0, y), (CANVAS, y)], fill=(r, g, b, 255))

    mask = Image.new("L", (CANVAS, CANVAS), 0)
    mdraw = ImageDraw.Draw(mask)
    pad = 16
    mdraw.rounded_rectangle([pad, pad, CANVAS - pad, CANVAS - pad], radius=112, fill=255)
    img.paste(grad, (0, 0), mask)

    draw = ImageDraw.Draw(img)
    # Crisp neutral rim (clearly signals a LinkFlow local category placeholder)
    draw.rounded_rectangle(
        [pad + 4, pad + 4, CANVAS - pad - 4, CANVAS - pad - 4],
        radius=108,
        outline=(226, 232, 240, 88 if placeholder_frame else 56),
        width=8 if placeholder_frame else 6,
    )
    if placeholder_frame:
        # Subtle top-right placeholder indicator dot
        draw.ellipse([CANVAS - 108, 60, CANVAS - 68, 100], fill=(148, 163, 184, 150))
    return img, draw


def save_icon(img: Image.Image, filename: str) -> None:
    MEDIA_DIR.mkdir(parents=True, exist_ok=True)
    out = img.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    out.save(MEDIA_DIR / filename, format="PNG", optimize=True)


def draw_generic_chat(draw: ImageDraw.ImageDraw, accent: tuple[int, int, int, int]) -> None:
    """Neutral single-style speech bubble placeholder (no third-party mascot/brand imitation)."""
    draw.rounded_rectangle([118, 134, 394, 332], radius=56, outline=(241, 245, 249, 240), width=24)
    draw.polygon([(176, 326), (146, 392), (234, 332)], fill=(241, 245, 249, 240))
    for px in (198, 256, 314):
        draw.ellipse([px - 16, 217, px + 16, 249], fill=accent)


def draw_globe(draw: ImageDraw.ImageDraw, stroke: tuple[int, int, int, int]) -> None:
    cx, cy = CANVAS / 2, CANVAS / 2
    r = 136
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], outline=stroke, width=20)
    draw.ellipse([cx - r * 0.48, cy - r, cx + r * 0.48, cy + r], outline=stroke, width=16)
    draw.line([(cx - r, cy), (cx + r, cy)], fill=stroke, width=16)
    draw.arc([cx - r * 0.9, cy - r * 0.88, cx + r * 0.9, cy - r * 0.14], start=20, end=160, fill=stroke, width=14)
    draw.arc([cx - r * 0.9, cy + r * 0.14, cx + r * 0.9, cy + r * 0.88], start=200, end=340, fill=stroke, width=14)


def make_browser_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw_globe(draw, (147, 197, 253, 245))
    save_icon(img, "ic_app_hmos_browser.png")


def make_generic_app_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    cells = [
        (136, 136, 236, 236),
        (276, 136, 376, 236),
        (136, 276, 236, 376),
        (276, 276, 376, 376),
    ]
    for i, box in enumerate(cells):
        color = (96, 165, 250, 240) if i == 1 else (226, 232, 240, 225)
        draw.rounded_rectangle(box, radius=26, fill=color)
    save_icon(img, "ic_app_generic.png")


def make_smart_route_icon() -> None:
    # LinkFlow's own first-party feature icon (NOT a third-party app placeholder)
    img, draw = new_badge((30, 111, 255), (29, 78, 216), placeholder_frame=False)
    draw.line([(130, 256), (238, 256)], fill=(255, 255, 255, 245), width=26)
    draw.line([(238, 256), (344, 164)], fill=(255, 255, 255, 245), width=26)
    draw.line([(238, 256), (344, 348)], fill=(191, 219, 254, 245), width=26)
    for px, py, col in [(130, 256, (255, 255, 255, 255)), (356, 156, (255, 255, 255, 255)), (356, 356, (191, 219, 254, 255))]:
        draw.ellipse([px - 32, py - 32, px + 32, py + 32], fill=col)
    save_icon(img, "ic_svc_smart.png")


def make_ai_chip_placeholder(filename: str, accent: tuple[int, int, int, int]) -> None:
    """Neutral AI / compute chip placeholder (no third-party AI trademark imitation)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    # Central processor square
    draw.rounded_rectangle([160, 160, 352, 352], radius=36, outline=(241, 245, 249, 240), width=22)
    draw.rounded_rectangle([206, 206, 306, 306], radius=20, fill=accent)
    # Symmetrical pins on 4 sides
    for offset in (208, 256, 304):
        draw.line([(offset, 112), (offset, 156)], fill=(203, 213, 225, 230), width=18)
        draw.line([(offset, 356), (offset, 400)], fill=(203, 213, 225, 230), width=18)
        draw.line([(112, offset), (156, offset)], fill=(203, 213, 225, 230), width=18)
        draw.line([(356, offset), (400, offset)], fill=(203, 213, 225, 230), width=18)
    save_icon(img, filename)


def make_openai_icon() -> None:
    make_ai_chip_placeholder("ic_svc_openai.png", (94, 234, 212, 235))


def make_gemini_icon() -> None:
    make_ai_chip_placeholder("ic_svc_gemini.png", (147, 197, 253, 240))


def make_google_suite_icon() -> None:
    """Neutral overseas web suite placeholder (layers + globe, zero Google G trademark)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([124, 134, 388, 220], radius=26, outline=(241, 245, 249, 235), width=20)
    draw.rounded_rectangle([124, 246, 388, 332], radius=26, outline=(147, 197, 253, 235), width=20)
    draw.line([(164, 376), (348, 376)], fill=(203, 213, 225, 220), width=20)
    save_icon(img, "ic_svc_google.png")


def make_search_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.ellipse([136, 134, 318, 316], outline=(241, 245, 249, 240), width=26)
    draw.line([(294, 292), (380, 378)], fill=(147, 197, 253, 245), width=32)
    draw.ellipse([364, 362, 396, 394], fill=(147, 197, 253, 245))
    save_icon(img, "ic_svc_google_search.png")


def make_gmail_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([114, 158, 398, 356], radius=28, outline=(241, 245, 249, 240), width=22)
    draw.line([(128, 176), (256, 274), (384, 176)], fill=(147, 197, 253, 245), width=22, joint="curve")
    save_icon(img, "ic_svc_gmail.png")


def make_youtube_icon() -> None:
    """Neutral media playback frame placeholder (zero YouTube red rectangle trademark)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([110, 152, 402, 360], radius=36, outline=(241, 245, 249, 240), width=22)
    draw.polygon([(224, 204), (224, 308), (318, 256)], fill=(147, 197, 253, 245))
    save_icon(img, "ic_svc_youtube.png")


def make_maps_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    cx = CANVAS / 2
    draw.ellipse([cx - 94, 114, cx + 94, 302], outline=(241, 245, 249, 240), width=22)
    draw.line([(cx - 72, 266), (cx, 398), (cx + 72, 266)], fill=(241, 245, 249, 240), width=22, joint="curve")
    draw.ellipse([cx - 34, 174, cx + 34, 242], fill=(147, 197, 253, 245))
    save_icon(img, "ic_svc_google_maps.png")


def make_photos_icon() -> None:
    """Neutral gallery landscape frame placeholder (zero Google Photos pinwheel)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([114, 140, 398, 372], radius=30, outline=(241, 245, 249, 240), width=22)
    draw.ellipse([162, 184, 212, 234], fill=(147, 197, 253, 240))
    draw.polygon([(142, 344), (228, 244), (296, 312), (336, 266), (376, 344)], fill=(203, 213, 225, 230))
    save_icon(img, "ic_svc_google_photos.png")


def make_drive_icon() -> None:
    """Neutral cloud folder placeholder (zero Google Drive triangle prism)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([114, 178, 398, 368], radius=30, outline=(241, 245, 249, 240), width=22)
    draw.rounded_rectangle([114, 144, 246, 212], radius=22, outline=(241, 245, 249, 240), width=20)
    draw.line([(170, 274), (342, 274)], fill=(147, 197, 253, 240), width=20)
    save_icon(img, "ic_svc_google_drive.png")


def make_docs_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([138, 114, 374, 398], radius=28, outline=(241, 245, 249, 240), width=22)
    for y, right in [(192, 330), (248, 330), (304, 330), (354, 274)]:
        draw.rounded_rectangle([182, y - 9, right, y + 9], radius=8, fill=(147, 197, 253, 235))
    save_icon(img, "ic_svc_google_docs.png")


def make_calendar_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([120, 140, 392, 390], radius=30, outline=(241, 245, 249, 240), width=22)
    draw.line([(124, 214), (388, 214)], fill=(241, 245, 249, 240), width=20)
    draw.line([(194, 108), (194, 168)], fill=(147, 197, 253, 245), width=22)
    draw.line([(318, 108), (318, 168)], fill=(147, 197, 253, 245), width=22)
    for rx in (176, 240, 304):
        for ry in (254, 318):
            draw.rounded_rectangle([rx, ry, rx + 32, ry + 32], radius=8, fill=(203, 213, 225, 230))
    save_icon(img, "ic_svc_google_calendar.png")


def make_translate_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([118, 132, 286, 294], radius=26, outline=(241, 245, 249, 240), width=20)
    draw.rounded_rectangle([226, 218, 394, 380], radius=26, outline=(147, 197, 253, 240), width=20)
    draw.line([(156, 186), (248, 186)], fill=(241, 245, 249, 235), width=16)
    draw.line([(202, 158), (202, 254)], fill=(241, 245, 249, 235), width=16)
    draw.line([(278, 344), (310, 260), (342, 344)], fill=(147, 197, 253, 240), width=16)
    save_icon(img, "ic_svc_google_translate.png")


def make_meet_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([110, 172, 314, 340], radius=30, outline=(241, 245, 249, 240), width=22)
    draw.polygon([(316, 230), (398, 182), (398, 330), (316, 282)], fill=(147, 197, 253, 240))
    save_icon(img, "ic_svc_google_meet.png")


def make_qq_icon() -> None:
    """Neutral messaging placeholder (zero third-party penguin/scarf trademark imitation)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw_generic_chat(draw, (147, 197, 253, 245))
    save_icon(img, "ic_app_qq.png")


def make_wechat_icon() -> None:
    """Neutral messaging placeholder (zero third-party dual-eye green bubble trademark)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw_generic_chat(draw, (134, 239, 172, 240))
    save_icon(img, "ic_app_wechat.png")


def make_whatsapp_icon() -> None:
    """Neutral international messaging placeholder (zero third-party phone-bubble trademark)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw_generic_chat(draw, (94, 234, 212, 240))
    save_icon(img, "ic_app_whatsapp.png")


def make_wecom_icon() -> None:
    """Neutral enterprise workplace placeholder (briefcase outline)."""
    img, draw = new_badge((51, 65, 85), (30, 41, 59), placeholder_frame=True)
    draw.rounded_rectangle([118, 174, 394, 370], radius=30, outline=(241, 245, 249, 240), width=22)
    draw.rounded_rectangle([196, 126, 316, 176], radius=16, outline=(147, 197, 253, 240), width=20)
    draw.line([(122, 256), (390, 256)], fill=(147, 197, 253, 235), width=18)
    save_icon(img, "ic_app_wecom.png")


def main() -> None:
    make_browser_icon()
    make_generic_app_icon()
    make_smart_route_icon()
    make_openai_icon()
    make_google_suite_icon()
    make_gemini_icon()
    make_search_icon()
    make_gmail_icon()
    make_youtube_icon()
    make_maps_icon()
    make_photos_icon()
    make_drive_icon()
    make_docs_icon()
    make_calendar_icon()
    make_translate_icon()
    make_meet_icon()
    make_qq_icon()
    make_wechat_icon()
    make_whatsapp_icon()
    make_wecom_icon()
    print(f"Generated 20 neutral local placeholder/service icons in {MEDIA_DIR}")


if __name__ == "__main__":
    main()
