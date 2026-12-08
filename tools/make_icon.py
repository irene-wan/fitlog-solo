#!/usr/bin/env python3
"""reference/launcher-icon.svg → resources/drawables/launcher_icon.png (35×35, 결정적 출력).

외부 래스터라이저 없이 SVG의 도형 2개(둥근 사각형 + 'F' 다각형)를 직접 4×4 슈퍼샘플링해
FR55 8색 팔레트(검정/흰색 + 투명)로 이진화한다. 안티앨리어싱 없음(MIP 4bpp).

사용법: python3 tools/make_icon.py [--check]
"""
import struct
import sys
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "resources" / "drawables" / "launcher_icon.png"
SIZE = 35
VIEWBOX = 40.0
SCALE = SIZE / VIEWBOX  # SVG width=35, viewBox 0 0 40 40

RECT = (0.0, 0.0, 35.0, 35.0, 8.0)  # x, y, w, h, rx (viewBox 단위)
F_POLY = [(13, 25), (13, 11), (29, 11), (29, 16), (19, 16), (19, 20), (27, 20), (27, 25), (19, 25), (19, 32), (13, 32)]


def in_round_rect(x, y):
    rx0, ry0, w, h, r = RECT
    if x < rx0 or y < ry0 or x > rx0 + w or y > ry0 + h:
        return False
    cx = min(max(x, rx0 + r), rx0 + w - r)
    cy = min(max(y, ry0 + r), ry0 + h - r)
    return (x - cx) ** 2 + (y - cy) ** 2 <= r * r


def in_poly(x, y, poly):
    inside = False
    n = len(poly)
    j = n - 1
    for i in range(n):
        xi, yi = poly[i]
        xj, yj = poly[j]
        if (yi > y) != (yj > y):
            xc = (xj - xi) * (y - yi) / (yj - yi) + xi
            if x < xc:
                inside = not inside
        j = i
    return inside


def render():
    rows = []
    ss = 4
    for py in range(SIZE):
        row = bytearray([0])  # PNG filter type 0
        for px in range(SIZE):
            cover_rect = 0
            cover_f = 0
            for sy in range(ss):
                for sx in range(ss):
                    x = (px + (sx + 0.5) / ss) / SCALE
                    y = (py + (sy + 0.5) / ss) / SCALE
                    if in_round_rect(x, y):
                        cover_rect += 1
                        if in_poly(x, y, F_POLY):
                            cover_f += 1
            half = ss * ss // 2
            if cover_f >= half:
                row += bytes([255, 255, 255, 255])
            elif cover_rect >= half:
                row += bytes([0, 0, 0, 255])
            else:
                row += bytes([0, 0, 0, 0])
        rows.append(bytes(row))
    raw = b"".join(rows)

    def chunk(tag, data):
        c = struct.pack(">I", len(data)) + tag + data
        return c + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", SIZE, SIZE, 8, 6, 0, 0, 0)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")


def main():
    png = render()
    if "--check" in sys.argv:
        if not OUT.exists() or OUT.read_bytes() != png:
            print("make_icon: launcher_icon.png 가 최신이 아님 (python3 tools/make_icon.py 실행 필요)")
            return 1
        print("make_icon: OK")
        return 0
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_bytes(png)
    print(f"make_icon: wrote {OUT.relative_to(ROOT)} ({len(png)} bytes)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
