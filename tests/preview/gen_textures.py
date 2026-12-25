#!/usr/bin/env python3
# tests/preview/gen_textures.py (run with `uv run --with pillow gen_textures.py` from this directory)
#
# Decodes every Hitchhiker/Media/*.tga (32-bit, uncompressed or RLE) into tests/preview/tex/*.png once, so
# record.lua's HTML can just <img src> them (browsers don't decode TGA). Run again if Media/*.tga changes.
import pathlib
import struct

from PIL import Image

HERE = pathlib.Path(__file__).parent
MEDIA = HERE / "../../Hitchhiker/Media"
OUT = HERE / "tex"
OUT.mkdir(exist_ok=True)


def decode_tga(path):
    data = path.read_bytes()
    (id_len, cmap_type, image_type, _cmap_first, cmap_len, cmap_depth,
        _x, _y, w, h, depth, descriptor) = struct.unpack_from("<BBBHHBHHHHBB", data, 0)
    assert cmap_type == 0, "paletted TGA not supported: " + str(path)
    assert image_type in (2, 10), "only uncompressed/RLE true-color TGA supported: " + str(path)
    assert depth in (24, 32), "only 24/32-bit TGA supported: " + str(path)
    bpp = depth // 8
    off = 18 + id_len
    pixels = bytearray(w * h * 4)
    n = w * h
    if image_type == 2:  # uncompressed
        for i in range(n):
            b, g, r = data[off], data[off + 1], data[off + 2]
            a = data[off + 3] if bpp == 4 else 255
            pixels[i * 4:i * 4 + 4] = (r, g, b, a)
            off += bpp
    else:  # RLE
        i = 0
        while i < n:
            header = data[off]
            off += 1
            count = (header & 0x7F) + 1
            if header & 0x80:  # run-length packet: one pixel repeated `count` times
                b, g, r = data[off], data[off + 1], data[off + 2]
                a = data[off + 3] if bpp == 4 else 255
                off += bpp
                for _ in range(count):
                    pixels[i * 4:i * 4 + 4] = (r, g, b, a)
                    i += 1
            else:  # raw packet: `count` distinct pixels
                for _ in range(count):
                    b, g, r = data[off], data[off + 1], data[off + 2]
                    a = data[off + 3] if bpp == 4 else 255
                    off += bpp
                    pixels[i * 4:i * 4 + 4] = (r, g, b, a)
                    i += 1
    img = Image.frombytes("RGBA", (w, h), bytes(pixels))
    # TGA stores bottom-to-top unless descriptor bit 5 (0x20) says top-to-bottom.
    if not (descriptor & 0x20):
        img = img.transpose(Image.FLIP_TOP_BOTTOM)
    return img


for tga in sorted(MEDIA.glob("*.tga")):
    img = decode_tga(tga)
    out = OUT / (tga.stem + ".png")
    img.save(out)
    print("wrote", out)
