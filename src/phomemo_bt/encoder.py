"""
Image preprocessing and ESC/POS byte stream encoding for Phomemo M02 printers.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Iterator, Tuple

from PIL import Image

# Printer-specific constants
PRINTER_WIDTH_DOTS = 384
BYTES_PER_LINE = PRINTER_WIDTH_DOTS // 8  # 48 bytes
MAX_BLOCK_LINES = 255  # GS v 0 command expects value - 1 in header

HEADER = b"\x1b\x40\x1b\x61\x01\x1f\x11\x02\x04"
FOOTER = (
    b"\x1b\x64\x02"
    b"\x1b\x64\x02"
    b"\x1f\x11\x08"
    b"\x1f\x11\x0e"
    b"\x1f\x11\x07"
    b"\x1f\x11\x09"
)


@dataclass
class EncodedLabel:
    """Container for an encoded label stream and the processed image used."""

    data: bytes
    image: Image.Image


def load_image(source: Path | str) -> Image.Image:
    """Load an image from disk."""
    return Image.open(Path(source))


def preprocess_image(image: Image.Image, auto_rotate: bool = True) -> Image.Image:
    """
    Rotate (if needed), resize, and convert the image to 1-bit for printing.

    The printer is 384 dots wide. We maintain aspect ratio and apply Floyd-Steinberg
    dithering via Pillow's mode conversion.
    """
    img = image.convert("L")

    if auto_rotate and img.width > img.height:
        img = img.rotate(90, expand=True)

    if img.width != PRINTER_WIDTH_DOTS:
        new_height = max(1, round(img.height * PRINTER_WIDTH_DOTS / img.width))
        img = img.resize((PRINTER_WIDTH_DOTS, new_height), Image.LANCZOS)

    img = img.convert("1")  # 1-bit pixels, black/white, dithering applied
    return img


def encode_image(image: Image.Image, feed_lines: int = 2) -> EncodedLabel:
    """
    Convert a preprocessed image into a byte stream ready for the printer.

    feed_lines controls the trailing line feed distance; default aligns with
    observed behavior from the reverse-engineered scripts.
    """
    if image.mode != "1":
        raise ValueError("Image must be 1-bit. Call preprocess_image first.")

    stream = bytearray()
    stream.extend(HEADER)

    total_lines = image.height
    line = 0
    while line < total_lines:
        block_lines = min(MAX_BLOCK_LINES, total_lines - line)
        stream.extend(_block_header(block_lines))
        stream.extend(_encode_lines(image, line, block_lines))
        line += block_lines

    stream.extend(_footer(feed_lines))
    return EncodedLabel(bytes(stream), image)


def encode_file(path: Path | str, auto_rotate: bool = True, feed_lines: int = 2) -> EncodedLabel:
    """Convenience helper that loads, preprocesses, and encodes an image from disk."""
    img = load_image(path)
    processed = preprocess_image(img, auto_rotate=auto_rotate)
    return encode_image(processed, feed_lines=feed_lines)


def _block_header(lines: int) -> bytes:
    """
    Build the GS v 0 command header for a raster block.

    lines is the number of raster lines in this block (1-255). The command expects
    the line count minus one in little-endian format.
    """
    if not 1 <= lines <= MAX_BLOCK_LINES:
        raise ValueError(f"Invalid block length {lines}; must be 1..{MAX_BLOCK_LINES}")

    return (
        b"\x1d\x76\x30"  # GS v 0
        + b"\x00"  # normal mode
        + BYTES_PER_LINE.to_bytes(2, "little")
        + (lines - 1).to_bytes(2, "little")
    )


def _encode_lines(image: Image.Image, start_line: int, count: int) -> bytes:
    """
    Convert a window of lines into packed bytes understood by the printer.
    """
    pixels = image.load()
    data = bytearray()
    for line in range(start_line, start_line + count):
        for xbyte in range(BYTES_PER_LINE):
            byte = 0
            for bit in range(8):
                pixel = pixels[xbyte * 8 + bit, line]
                if pixel == 0:
                    byte |= 1 << (7 - bit)
            # Replace bare LF to avoid unintended line feeds on the device.
            if byte == 0x0A:
                byte = 0x14
            data.append(byte)
    return bytes(data)


def _footer(feed_lines: int) -> bytes:
    """
    Create the print footer. Feed lines are capped between 0 and 10 for safety.
    """
    if feed_lines < 0:
        raise ValueError("feed_lines cannot be negative")

    capped = min(feed_lines, 10)
    return (
        b"\x1b\x64" + capped.to_bytes(1, "little") +
        b"\x1b\x64" + capped.to_bytes(1, "little") +
        FOOTER[6:]  # reuse remaining status commands
    )
