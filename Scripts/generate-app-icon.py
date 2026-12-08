#!/usr/bin/env python3
"""Generate the opaque, minimalist ChaiNothing icon without third-party packages."""
import math, pathlib, struct, zlib
root = pathlib.Path(__file__).resolve().parents[1]
out = root / "iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
out.parent.mkdir(parents=True, exist_ok=True)
N = 1024
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
# A single white empty oval, on a solid near-black canvas. No alpha.
# Supersample only pixels near the ellipse boundaries.
rows = []
for y in range(N):
    row = bytearray([0])
    for x in range(N):
        r = math.hypot((x + 0.5 - 512) / 220, (y + 0.5 - 512) / 290)
        if r < .79 or r > 1.01:
            coverage = 0
        elif .81 <= r <= .99:
            coverage = 16
        else:
            coverage = sum(.80 <= math.hypot((x + (sx+.5)/4 - 512)/220, (y + (sy+.5)/4 - 512)/290) <= 1
                           for sx in range(4) for sy in range(4))
        v = round(12 + 235 * coverage / 16)
        row.extend((v, v, v))
    rows.append(row)
out.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", N,N,8,2,0,0,0))
                + chunk(b"IDAT", zlib.compress(b"".join(rows),9)) + chunk(b"IEND", b""))
print("Generated opaque 1024x1024 App Store icon")
