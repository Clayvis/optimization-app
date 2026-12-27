#!/usr/bin/env python3
"""Writes the placeholder sprite frames for the One Piece skin.

Every slot in SpriteSlot.swift gets plain 64x64 PNG frames in
PersonalOptimization/GrandLineAssets/Sprites/, so the app shows something in
each place until the owner drops in real sprites with the same file names.
Each placeholder is a dashed frame, a simple silhouette that moves a little
from frame to frame (so the animation is visible), and the frame number.

Run from the repository root:  python3 scripts/make_grand_line_placeholders.py
Needs Pillow. Existing files are replaced only with --force, so real sprites
are never overwritten by accident.
"""
import math
import os
import sys

from PIL import Image, ImageDraw

SIZE = 64
OUT = os.path.join("PersonalOptimization", "GrandLineAssets", "Sprites")

# (subject, animation, frames) in SpriteSlot.swift order.
CAPTAIN = [("idle", 4), ("training", 6), ("victory", 6), ("rest", 4), ("thirsty", 4),
           ("hungry", 4), ("alert", 4), ("defeated", 4), ("wave", 4)]
CREW = ["swordsman", "navigator", "cook", "doctor", "sniper", "shipwright", "musician",
        "archaeologist", "helmsman"]
PROPS = [("ship", "sail", 6), ("flag", "wave", 4), ("coin", "spin", 6), ("chest", "open", 4),
         ("devilfruit", "glow", 4), ("haki", "armament", 4), ("haki", "observation", 4),
         ("haki", "conqueror", 4)]

INK = (58, 36, 18, 255)
FRAME = (120, 98, 70, 200)
TINTS = {
    "captain": (226, 59, 46, 255), "crew": (35, 145, 214, 255), "ship": (120, 80, 40, 255),
    "flag": (30, 30, 30, 255), "coin": (242, 181, 49, 255), "chest": (150, 95, 40, 255),
    "devilfruit": (155, 92, 214, 255), "haki": (242, 181, 49, 255),
}

DIGITS = {
    "0": ["111", "101", "101", "101", "111"], "1": ["010", "110", "010", "010", "111"],
    "2": ["111", "001", "111", "100", "111"], "3": ["111", "001", "111", "001", "111"],
    "4": ["101", "101", "111", "001", "001"], "5": ["111", "100", "111", "001", "111"],
    "6": ["111", "100", "111", "101", "111"], "7": ["111", "001", "010", "010", "010"],
    "8": ["111", "101", "111", "101", "111"], "9": ["111", "101", "111", "001", "111"],
}


def dashed_frame(d):
    step, dash = 6, 3
    for i in range(2, SIZE - 2, step):
        for edge in (2, SIZE - 3):
            d.line([(i, edge), (min(i + dash, SIZE - 3), edge)], fill=FRAME)
            d.line([(edge, i), (edge, min(i + dash, SIZE - 3))], fill=FRAME)


def number(d, n):
    x = SIZE - 5 - 4 * len(str(n)) * 1
    for ch in str(n):
        for row, bits in enumerate(DIGITS[ch]):
            for col, bit in enumerate(bits):
                if bit == "1":
                    d.point((x + col, 5 + row), fill=INK)
        x += 4


def person(d, tint, frame, frames, pose):
    bob = round(math.sin(frame / frames * 2 * math.pi) * 2)
    cx, top = 32, 14 + bob
    d.ellipse([cx - 9, top, cx + 9, top + 18], fill=tint, outline=INK)       # head
    d.rectangle([cx - 7, top + 19, cx + 7, top + 36], fill=tint, outline=INK)  # body
    if pose in ("victory", "wave", "training"):
        lift = (frame % 2) * 4
        d.line([(cx - 7, top + 22), (cx - 14, top + 10 - lift)], fill=INK, width=3)
        d.line([(cx + 7, top + 22), (cx + 14, top + 10 - (4 - lift))], fill=INK, width=3)
    elif pose in ("defeated", "rest"):
        d.line([(cx - 7, top + 24), (cx - 11, top + 36)], fill=INK, width=3)
        d.line([(cx + 7, top + 24), (cx + 11, top + 36)], fill=INK, width=3)
    else:
        d.line([(cx - 7, top + 22), (cx - 12, top + 32)], fill=INK, width=3)
        d.line([(cx + 7, top + 22), (cx + 12, top + 32)], fill=INK, width=3)


def ship(d, tint, frame, frames):
    bob = round(math.sin(frame / frames * 2 * math.pi) * 2)
    d.polygon([(12, 40 + bob), (52, 40 + bob), (46, 50 + bob), (18, 50 + bob)], fill=tint, outline=INK)
    d.line([(32, 14 + bob), (32, 40 + bob)], fill=INK, width=2)
    billow = frame % 3
    d.polygon([(33, 16 + bob), (46 + billow, 26 + bob), (33, 36 + bob)], fill=(240, 232, 210, 255), outline=INK)


def flag(d, tint, frame, frames):
    d.line([(18, 12), (18, 54)], fill=INK, width=2)
    for x in range(19, 48):
        wave = round(math.sin((x / 6.0) + frame / frames * 2 * math.pi) * 2)
        d.line([(x, 14 + wave), (x, 32 + wave)], fill=tint)


def coin(d, tint, frame, frames):
    width = max(2, round(abs(math.cos(frame / frames * math.pi)) * 16))
    d.ellipse([32 - width, 16, 32 + width, 48], fill=tint, outline=INK)


def chest(d, tint, frame, frames):
    d.rectangle([16, 32, 48, 50], fill=tint, outline=INK)
    opening = frame * 4
    d.polygon([(16, 32), (48, 32), (48, 32 - 8 - opening // 2), (16, 32 - 8 + opening // 4)], fill=tint, outline=INK)
    if frame > 0:
        d.rectangle([20, 28, 44, 32], fill=(242, 181, 49, 255))


def fruit(d, tint, frame, frames):
    glow = 2 + (frame % 2) * 2
    d.ellipse([16 - glow, 18 - glow, 48 + glow, 50 + glow], outline=(242, 181, 49, 160))
    d.ellipse([16, 18, 48, 50], fill=tint, outline=INK)
    for r in (4, 8, 12):
        d.arc([32 - r, 34 - r, 32 + r, 34 + r], 0, 270, fill=INK)
    d.line([(32, 18), (36, 10)], fill=INK, width=2)


def haki(d, tint, frame, frames, kind):
    ring = 18 + (frame % frames) * 2
    d.ellipse([32 - ring, 32 - ring, 32 + ring, 32 + ring], outline=tint, width=2)
    if kind == "armament":
        d.rectangle([24, 22, 40, 44], fill=(30, 30, 30, 255), outline=INK)   # hardened fist
    elif kind == "observation":
        d.ellipse([20, 26, 44, 38], fill=(240, 232, 210, 255), outline=INK)
        d.ellipse([28, 28, 36, 36], fill=INK)
    else:
        d.polygon([(20, 40), (22, 26), (28, 34), (32, 22), (36, 34), (42, 26), (44, 40)],
                  fill=tint, outline=INK)


def draw(subject, animation, frame, frames):
    img = Image.new("RGBA", (SIZE, SIZE), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    dashed_frame(d)
    key = "crew" if subject.startswith("crew_") else subject
    tint = TINTS[key]
    if key in ("captain", "crew"):
        person(d, tint, frame, frames, animation)
    elif key == "ship":
        ship(d, tint, frame, frames)
    elif key == "flag":
        flag(d, tint, frame, frames)
    elif key == "coin":
        coin(d, tint, frame, frames)
    elif key == "chest":
        chest(d, tint, frame, frames)
    elif key == "devilfruit":
        fruit(d, tint, frame, frames)
    elif key == "haki":
        haki(d, tint, frame, frames, animation)
    number(d, frame + 1)
    return img


def slots():
    for animation, frames in CAPTAIN:
        yield "captain", animation, frames
    for role in CREW:
        yield "crew_" + role, "idle", 4
    for subject, animation, frames in PROPS:
        yield subject, animation, frames


def main():
    force = "--force" in sys.argv
    os.makedirs(OUT, exist_ok=True)
    written = skipped = 0
    for subject, animation, frames in slots():
        for frame in range(frames):
            path = os.path.join(OUT, "%s_%s_%02d.png" % (subject, animation, frame + 1))
            if os.path.exists(path) and not force:
                skipped += 1
                continue
            draw(subject, animation, frame, frames).save(path, optimize=True)
            written += 1
    print("wrote %d placeholder frames, kept %d existing files" % (written, skipped))


if __name__ == "__main__":
    main()
