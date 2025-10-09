from __future__ import annotations

import io

from PIL import Image

from phomemo_bt.encoder import HEADER, FOOTER, BYTES_PER_LINE, encode_image, preprocess_image


def test_encoded_stream_structure():
    # Build a deterministic pattern: alternating black/white columns.
    img = Image.new("L", (384, 32), color=255)
    pixels = img.load()
    for y in range(img.height):
        for x in range(img.width):
            if (x // 8) % 2 == 0:
                pixels[x, y] = 0

    processed = preprocess_image(img, auto_rotate=False)
    encoded = encode_image(processed)

    buffer = io.BytesIO(encoded.data)

    assert buffer.read(len(HEADER)) == HEADER

    total_lines = 0
    while True:
        tag = buffer.read(1)
        if tag == b"\x1b":
            # Rewind one byte to consume footer in one pass.
            buffer.seek(-1, io.SEEK_CUR)
            break
        assert tag == b"\x1d"
        assert buffer.read(1) == b"\x76"
        assert buffer.read(1) == b"\x30"
        assert buffer.read(1) == b"\x00"
        assert int.from_bytes(buffer.read(2), "little") == BYTES_PER_LINE
        lines = int.from_bytes(buffer.read(2), "little") + 1
        assert 1 <= lines <= 255
        payload = buffer.read(lines * BYTES_PER_LINE)
        assert len(payload) == lines * BYTES_PER_LINE
        # Ensure no bare line feed bytes slipped through.
        assert 0x0A not in payload
        total_lines += lines

    # Footer: two ESC d commands with feed value followed by status bytes.
    footer = buffer.read()
    assert footer.startswith(b"\x1b\x64")
    # The constant part of the footer should match our template beyond the feed bytes.
    assert footer[6:] == FOOTER[6:]

    # Sanity-check we encoded all lines we expected.
    assert total_lines == processed.height
