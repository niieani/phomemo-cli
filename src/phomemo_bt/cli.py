"""
Command-line interface for the Phomemo Bluetooth printer utility.
"""

from __future__ import annotations

import argparse
import sys
from pathlib import Path

from . import encode_file, preprocess_image
from .encoder import EncodedLabel
from .transport import DEFAULT_DEVICE, DEFAULT_BAUDRATE, DEFAULT_TIMEOUT, SerialTransport, discover_devices


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="phomemo-bt-print",
        description="Print images to a Phomemo M02 thermal printer over Bluetooth serial.",
    )
    parser.add_argument("image", nargs="?", help="Image file to print.")
    parser.add_argument("--device", default=DEFAULT_DEVICE, help=f"Serial device path (default: {DEFAULT_DEVICE}).")
    parser.add_argument("--baudrate", type=int, default=None, help="Serial baudrate override (default 9600).")
    parser.add_argument("--feed-lines", type=int, default=2, help="Trailing feed lines after print (default: 2).")
    parser.add_argument("--no-auto-rotate", action="store_true", help="Disable automatic rotation to portrait.")
    parser.add_argument("--preview", metavar="PATH", help="Save processed preview image to PATH before printing.")
    parser.add_argument("--chunk-size", type=int, default=512, help="Bytes per serial write chunk (default: 512).")
    parser.add_argument("--timeout", type=float, default=None, help="Overall serial timeout in seconds (default 5).")
    parser.add_argument("--dry-run", action="store_true", help="Write ESC/POS data to stdout instead of the printer.")
    parser.add_argument("--list-devices", action="store_true", help="List candidate serial devices and exit.")
    return parser


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if args.list_devices:
        candidates = discover_devices()
        if not candidates:
            print("No candidate devices found. Ensure the printer is paired and powered on.", file=sys.stderr)
            return 1
        for device in candidates:
            print(f"{device.path}\t{device.description}\t{device.hwid}")
        return 0

    if not args.image:
        parser.error("An image path is required unless --list-devices is used.")

    try:
        label = encode_file(
            args.image,
            auto_rotate=not args.no_auto_rotate,
            feed_lines=args.feed_lines,
        )
    except Exception as exc:  # pylint: disable=broad-except
        print(f"Failed to prepare image: {exc}", file=sys.stderr)
        return 1

    if args.preview:
        preview_path = Path(args.preview)
        try:
            label.image.save(preview_path)
            print(f"Preview saved to {preview_path}")
        except Exception as exc:  # pylint: disable=broad-except
            print(f"Warning: could not save preview image: {exc}", file=sys.stderr)

    if args.dry_run:
        sys.stdout.buffer.write(label.data)
        sys.stdout.flush()
        return 0

    transport = SerialTransport(
        device=args.device,
        baudrate=args.baudrate or DEFAULT_BAUDRATE,
        chunk_size=args.chunk_size,
        timeout=args.timeout or DEFAULT_TIMEOUT,
    )
    try:
        transport.send(label.data)
    except Exception as exc:  # pylint: disable=broad-except
        print(f"Failed to send data: {exc}", file=sys.stderr)
        return 1

    print(f"Printed {args.image} via {args.device}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
