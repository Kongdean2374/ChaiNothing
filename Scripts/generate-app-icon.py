#!/usr/bin/env python3
"""Generate the opaque 1024x1024 pure-black icon. Every RGB channel is zero."""
import pathlib, struct, zlib
N = 1024
def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
def png_bytes():
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", N,N,8,2,0,0,0))
            + chunk(b"IDAT", zlib.compress(bytes(N*(1+3*N)),9)) + chunk(b"IEND", b""))
def main():
    out = pathlib.Path(__file__).resolve().parents[1] / "iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(png_bytes())
    print("Generated opaque pure-black (#000000) 1024x1024 App Store icon")
if __name__ == "__main__":
    main()
