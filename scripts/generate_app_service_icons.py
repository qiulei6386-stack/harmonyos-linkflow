#!/usr/bin/env python3
"""Generates crisp 128x128 original vector-style PNG icons for LinkFlow apps and service groups.

All artwork is procedurally generated geometric iconography (MIT/GPL-compatible, zero third-party
copyrighted trademark assets) styled for LinkFlow's dark-graphite and tech-blue HarmonyOS UI.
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


def new_badge(bg_top: tuple[int, int, int], bg_bottom: tuple[int, int, int]) -> tuple[Image.Image, ImageDraw.ImageDraw]:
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
    # Subtle inner rim highlight
    draw.rounded_rectangle(
        [pad + 4, pad + 4, CANVAS - pad - 4, CANVAS - pad - 4],
        radius=108,
        outline=(255, 255, 255, 42),
        width=6,
    )
    return img, draw


def save_icon(img: Image.Image, filename: str) -> None:
    MEDIA_DIR.mkdir(parents=True, exist_ok=True)
    out = img.resize((SIZE, SIZE), Image.Resampling.LANCZOS)
    out.save(MEDIA_DIR / filename, format="PNG", optimize=True)


def draw_star4(draw: ImageDraw.ImageDraw, cx: float, cy: float, r_outer: float, r_inner: float, fill: tuple[int, int, int, int]) -> None:
    pts = []
    for i in range(8):
        angle = i * math.pi / 4.0 - math.pi / 2.0
        r = r_outer if i % 2 == 0 else r_inner
        pts.append((cx + r * math.cos(angle), cy + r * math.sin(angle)))
    draw.polygon(pts, fill=fill)


def make_browser_icon() -> None:
    img, draw = new_badge((37, 99, 235), (29, 78, 216))
    cx, cy = CANVAS / 2, CANVAS / 2
    r = 148
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(255, 255, 255, 240), width=20)
    draw.ellipse([cx - r * 0.48, cy - r, cx + r * 0.48, cy + r], outline=(255, 255, 255, 210), width=16)
    draw.line([(cx - r, cy), (cx + r, cy)], fill=(255, 255, 255, 210), width=16)
    draw.arc([cx - r * 0.92, cy - r * 0.9, cx + r * 0.92, cy - r * 0.15], start=20, end=160, fill=(255, 255, 255, 190), width=14)
    draw.arc([cx - r * 0.92, cy + r * 0.15, cx + r * 0.92, cy + r * 0.9], start=200, end=340, fill=(255, 255, 255, 190), width=14)
    save_icon(img, "ic_app_hmos_browser.png")


def make_generic_app_icon() -> None:
    img, draw = new_badge((51, 65, 85), (30, 41, 59))
    cells = [
        (132, 132, 236, 236),
        (276, 132, 380, 236),
        (132, 276, 236, 380),
        (276, 276, 380, 380),
    ]
    for i, box in enumerate(cells):
        color = (56, 189, 248, 240) if i == 1 else (226, 232, 240, 225)
        draw.rounded_rectangle(box, radius=28, fill=color)
    save_icon(img, "ic_app_generic.png")


def make_smart_route_icon() -> None:
    img, draw = new_badge((14, 165, 233), (37, 99, 235))
    # Split routing forks: single stem splitting into two clean paths
    draw.line([(130, 256), (238, 256)], fill=(255, 255, 255, 245), width=26)
    draw.line([(238, 256), (344, 164)], fill=(255, 255, 255, 245), width=26)
    draw.line([(238, 256), (344, 348)], fill=(186, 230, 253, 245), width=26)
    for px, py, col in [(130, 256, (255, 255, 255, 255)), (356, 156, (255, 255, 255, 255)), (356, 356, (186, 230, 253, 255))]:
        draw.ellipse([px - 32, py - 32, px + 32, py + 32], fill=col)
    save_icon(img, "ic_svc_smart.png")


def make_openai_icon() -> None:
    img, draw = new_badge((16, 163, 127), (15, 118, 110))
    cx, cy = CANVAS / 2, CANVAS / 2
    # Clean 6-petal neural knot emblem
    for i in range(6):
        ang = i * math.pi / 3.0
        px = cx + 66 * math.cos(ang)
        py = cy + 66 * math.sin(ang)
        draw.ellipse([px - 68, py - 68, px + 68, py + 68], outline=(255, 255, 255, 235), width=18)
    draw.ellipse([cx - 34, cy - 34, cx + 34, cy + 34], fill=(16, 150, 120, 255), outline=(255, 255, 255, 235), width=16)
    save_icon(img, "ic_svc_openai.png")


def make_google_suite_icon() -> None:
    img, draw = new_badge((30, 41, 59), (15, 23, 42))
    cx, cy = CANVAS / 2, CANVAS / 2
    r = 136
    # Four-segment ring emblem in distinctive colors
    draw.arc([cx - r, cy - r, cx + r, cy + r], start=210, end=330, fill=(239, 68, 68, 255), width=36)
    draw.arc([cx - r, cy - r, cx + r, cy + r], start=130, end=215, fill=(250, 204, 21, 255), width=36)
    draw.arc([cx - r, cy - r, cx + r, cy + r], start=45, end=135, fill=(34, 197, 94, 255), width=36)
    draw.arc([cx - r, cy - r, cx + r, cy + r], start=-15, end=50, fill=(59, 130, 246, 255), width=36)
    draw.line([(cx + 6, cy + 2), (cx + r - 4, cy + 2)], fill=(59, 130, 246, 255), width=34)
    save_icon(img, "ic_svc_google.png")


def make_gemini_icon() -> None:
    img, draw = new_badge((99, 102, 241), (37, 99, 235))
    draw_star4(draw, CANVAS / 2 - 18, CANVAS / 2 + 12, 148, 42, (255, 255, 255, 245))
    draw_star4(draw, CANVAS / 2 + 114, CANVAS / 2 - 104, 52, 16, (191, 219, 254, 240))
    save_icon(img, "ic_svc_gemini.png")


def make_search_icon() -> None:
    img, draw = new_badge((59, 130, 246), (29, 78, 216))
    draw.ellipse([132, 128, 324, 320], outline=(255, 255, 255, 245), width=28)
    draw.line([(296, 294), (384, 382)], fill=(255, 255, 255, 245), width=34)
    draw.ellipse([367, 365, 401, 399], fill=(255, 255, 255, 245))
    save_icon(img, "ic_svc_google_search.png")


def make_gmail_icon() -> None:
    img, draw = new_badge((220, 38, 38), (185, 28, 28))
    draw.rounded_rectangle([108, 152, 404, 360], radius=28, outline=(255, 255, 255, 245), width=22)
    draw.line([(122, 170), (256, 274), (390, 170)], fill=(255, 255, 255, 245), width=22, joint="curve")
    save_icon(img, "ic_svc_gmail.png")


def make_youtube_icon() -> None:
    img, draw = new_badge((239, 68, 68), (185, 28, 28))
    draw.rounded_rectangle([96, 144, 416, 368], radius=64, fill=(255, 255, 255, 245))
    draw.polygon([(220, 198), (220, 314), (326, 256)], fill=(220, 38, 38, 255))
    save_icon(img, "ic_svc_youtube.png")


def make_maps_icon() -> None:
    img, draw = new_badge((22, 163, 74), (21, 128, 61))
    cx = CANVAS / 2
    # Map pin shape
    draw.ellipse([cx - 102, 108, cx + 102, 312], fill=(255, 255, 255, 245))
    draw.polygon([(cx - 88, 254), (cx + 88, 254), (cx, 408)], fill=(255, 255, 255, 245))
    draw.ellipse([cx - 44, 166, cx + 44, 254], fill=(22, 163, 74, 255))
    save_icon(img, "ic_svc_google_maps.png")


def make_photos_icon() -> None:
    img, draw = new_badge((245, 158, 11), (217, 119, 6))
    cx, cy = CANVAS / 2, CANVAS / 2
    # 4-petal pinwheel
    draw.pieslice([cx - 132, cy - 132, cx, cy], start=180, end=360, fill=(255, 255, 255, 245))
    draw.pieslice([cx, cy - 132, cx + 132, cy], start=270, end=90, fill=(254, 243, 199, 240))
    draw.pieslice([cx, cy, cx + 132, cy + 132], start=0, end=180, fill=(255, 255, 255, 245))
    draw.pieslice([cx - 132, cy, cx, cy + 132], start=90, end=270, fill=(254, 243, 199, 240))
    draw.ellipse([cx - 20, cy - 20, cx + 20, cy + 20], fill=(217, 119, 6, 255))
    save_icon(img, "ic_svc_google_photos.png")


def make_drive_icon() -> None:
    img, draw = new_badge((20, 184, 166), (13, 148, 136))
    # Geometric cloud/drive triangle prism
    draw.polygon([(256, 116), (388, 344), (324, 344), (224, 172)], fill=(255, 255, 255, 245))
    draw.polygon([(256, 116), (124, 344), (188, 344), (288, 172)], fill=(204, 251, 241, 240))
    draw.polygon([(148, 304), (364, 304), (388, 360), (124, 360)], fill=(255, 255, 255, 245))
    save_icon(img, "ic_svc_google_drive.png")


def make_docs_icon() -> None:
    img, draw = new_badge((37, 99, 235), (30, 64, 175))
    draw.rounded_rectangle([136, 108, 376, 404], radius=28, fill=(255, 255, 255, 245))
    for y, right in [(184, 336), (240, 336), (296, 336), (352, 276)]:
        draw.rounded_rectangle([176, y - 10, right, y + 12], radius=8, fill=(37, 99, 235, 255))
    save_icon(img, "ic_svc_google_docs.png")


def make_calendar_icon() -> None:
    img, draw = new_badge((14, 116, 144), (21, 94, 117))
    draw.rounded_rectangle([118, 136, 394, 394], radius=32, outline=(255, 255, 255, 245), width=22)
    draw.line([(122, 212), (390, 212)], fill=(255, 255, 255, 245), width=20)
    draw.line([(194, 104), (194, 168)], fill=(255, 255, 255, 245), width=24)
    draw.line([(318, 104), (318, 168)], fill=(255, 255, 255, 245), width=24)
    for rx in [176, 242, 308]:
        for ry in [256, 320]:
            draw.rounded_rectangle([rx, ry, rx + 34, ry + 34], radius=8, fill=(255, 255, 255, 235))
    save_icon(img, "ic_svc_google_calendar.png")


def make_translate_icon() -> None:
    img, draw = new_badge((79, 70, 229), (67, 56, 202))
    # Two overlapping language tiles + bidirectional flow arrows
    draw.rounded_rectangle([112, 128, 286, 296], radius=28, fill=(255, 255, 255, 245))
    draw.rounded_rectangle([226, 216, 400, 384], radius=28, fill=(165, 180, 252, 245))
    # Glyph lines inside top tile
    draw.line([(152, 182), (246, 182)], fill=(67, 56, 202, 255), width=18)
    draw.line([(199, 152), (199, 256)], fill=(67, 56, 202, 255), width=18)
    draw.line([(162, 254), (236, 212)], fill=(67, 56, 202, 255), width=16)
    # "A"-like chevron inside bottom tile
    draw.line([(278, 344), (313, 256), (348, 344)], fill=(30, 27, 75, 255), width=18)
    draw.line([(290, 316), (336, 316)], fill=(30, 27, 75, 255), width=16)
    save_icon(img, "ic_svc_google_translate.png")


def make_meet_icon() -> None:
    img, draw = new_badge((5, 150, 105), (4, 120, 87))
    draw.rounded_rectangle([104, 168, 316, 344], radius=34, fill=(255, 255, 255, 245))
    draw.polygon([(312, 232), (406, 176), (406, 336), (312, 280)], fill=(209, 250, 229, 245))
    save_icon(img, "ic_svc_google_meet.png")


def make_qq_icon() -> None:
    img, draw = new_badge((14, 165, 233), (2, 132, 199))
    cx, cy = CANVAS / 2, CANVAS / 2
    # Clean stylized speech/penguin silhouette emblem (original geometric artwork)
    draw.ellipse([cx - 118, cy - 134, cx + 118, cy + 122], fill=(255, 255, 255, 245))
    draw.ellipse([cx - 72, cy - 12, cx + 72, cy + 108], fill=(224, 242, 254, 255))
    draw.ellipse([cx - 56, cy - 72, cx - 22, cy - 30], fill=(15, 23, 42, 255))
    draw.ellipse([cx + 22, cy - 72, cx + 56, cy - 30], fill=(15, 23, 42, 255))
    draw.polygon([(cx - 34, cy - 18), (cx + 34, cy - 18), (cx, cy + 16)], fill=(245, 158, 11, 255))
    draw.rounded_rectangle([cx - 88, cy + 14, cx + 88, cy + 44], radius=14, fill=(239, 68, 68, 255))
    save_icon(img, "ic_app_qq.png")


def make_wechat_icon() -> None:
    img, draw = new_badge((34, 197, 94), (22, 163, 74))
    # Dual chat bubbles geometric emblem
    draw.ellipse([104, 124, 316, 296], fill=(255, 255, 255, 245))
    draw.polygon([(148, 276), (124, 326), (194, 292)], fill=(255, 255, 255, 245))
    draw.ellipse([236, 212, 412, 356], fill=(220, 252, 231, 250))
    draw.polygon([(354, 344), (394, 384), (324, 354)], fill=(220, 252, 231, 250))
    for px, py in [(176, 198), (242, 198)]:
        draw.ellipse([px - 14, py - 14, px + 14, py + 14], fill=(22, 163, 74, 255))
    for px, py in [(298, 274), (350, 274)]:
        draw.ellipse([px - 12, py - 12, px + 12, py + 12], fill=(21, 128, 61, 255))
    save_icon(img, "ic_app_wechat.png")


def make_whatsapp_icon() -> None:
    img, draw = new_badge((16, 185, 129), (5, 150, 105))
    cx, cy = CANVAS / 2, CANVAS / 2
    r = 144
    draw.ellipse([cx - r, cy - r, cx + r, cy + r], outline=(255, 255, 255, 245), width=26)
    draw.polygon([(126, 352), (104, 412), (186, 382)], fill=(255, 255, 255, 245))
    # Phone receiver arc inside bubble
    draw.arc([cx - 82, cy - 82, cx + 82, cy + 82], start=35, end=145, fill=(255, 255, 255, 245), width=28)
    draw.ellipse([cx - 76, cy - 68, cx - 26, cy - 18], fill=(255, 255, 255, 245))
    draw.ellipse([cx + 26, cy + 18, cx + 76, cy + 68], fill=(255, 255, 255, 245))
    save_icon(img, "ic_app_whatsapp.png")


def make_wecom_icon() -> None:
    img, draw = new_badge((37, 99, 235), (29, 78, 216))
    # Structured enterprise chat badge
    draw.rounded_rectangle([108, 128, 404, 344], radius=52, fill=(255, 255, 255, 245))
    draw.polygon([(176, 336), (144, 396), (232, 344)], fill=(255, 255, 255, 245))
    draw.rounded_rectangle([160, 186, 352, 214], radius=12, fill=(37, 99, 235, 255))
    draw.rounded_rectangle([160, 240, 304, 268], radius=12, fill=(96, 165, 250, 255))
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
    print(f"Generated 20 app/service icons in {MEDIA_DIR}")


if __name__ == "__main__":
    main()
