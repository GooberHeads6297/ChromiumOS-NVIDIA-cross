#!/usr/bin/env python3
"""Write a simple PNG launcher icon for Minecraft."""
import struct
import zlib
from pathlib import Path


def chunk(tag: bytes, data: bytes) -> bytes:
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)


def write_png(path: Path, rgba_rows):
    height = len(rgba_rows)
    width = len(rgba_rows[0]) // 4
    raw = b"".join(b"\x00" + row for row in rgba_rows)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")
    )


def fill(width, height, color):
    row = bytes(color) * width
    return [row for _ in range(height)]


def paint_rect(rows, x0, y0, x1, y1, color):
    width = len(rows[0]) // 4
    pixel = bytes(color)
    for y in range(max(0, y0), min(len(rows), y1)):
        row = bytearray(rows[y])
        for x in range(max(0, x0), min(width, x1)):
            row[x * 4 : x * 4 + 4] = pixel
        rows[y] = bytes(row)


def minecraft_icon():
    rows = fill(192, 192, (34, 120, 48, 255))
    paint_rect(rows, 24, 24, 168, 168, (92, 168, 64, 255))
    paint_rect(rows, 40, 40, 152, 88, (120, 84, 48, 255))
    paint_rect(rows, 56, 104, 88, 136, (40, 40, 40, 255))
    paint_rect(rows, 104, 104, 136, 136, (40, 40, 40, 255))
    return rows


def main():
    out = Path(__file__).resolve().parents[1] / "overlay/overlay-nvidia-generic/chromeos-base/nvidia-generic-auth/files/icons"
    out.mkdir(parents=True, exist_ok=True)
    write_png(out / "minecraft.png", minecraft_icon())
    print(out)


if __name__ == "__main__":
    main()
