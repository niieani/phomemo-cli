# Phomemo Bluetooth Printing (macOS PoC)

Stage 0 prototype for printing images to a Phomemo M02 thermal printer over Bluetooth on macOS. The project builds on the protocol insights from `phomemo-tools/` but delivers a fresh Python CLI managed via [`uv`](https://github.com/astral-sh/uv).

## Requirements
- macOS with Python 3.11+ (preinstalled on modern macOS or via `uv python install`).
- Phomemo M02 paired over Bluetooth. Confirm the serial device exists (System Settings → Bluetooth) and note the `/dev/tty.Mrin_M02` style path.
- [`uv`](https://github.com/astral-sh/uv) installed (`curl -LsSf https://astral.sh/uv/install.sh | sh`).

## Quickstart
```bash
# Install dependencies
uv sync

# Print an image
uvx phomemo-bt-print path/to/image.png

# Optional: specify a device, save a preview, or dry-run the byte stream
uvx phomemo-bt-print path/to/image.png --device /dev/cu.Mrin_M02 --preview preview.png
uvx phomemo-bt-print path/to/image.png --dry-run > output.bin
```

## CLI Options
- `--device PATH` – override the serial device (default `/dev/cu.Mrin_M02`).
- `--baudrate N` – override the serial baudrate (default 9600; usually fine).
- `--chunk-size N` – adjust bytes per serial write chunk (advanced troubleshooting).
- `--timeout S` – override serial timeout (seconds) before giving up on a stalled transfer.
- `--feed-lines N` – tweak trailing feed distance after printing.
- `--no-auto-rotate` – keep original orientation instead of rotating to portrait.
- `--preview PATH` – save the dithered/processed bitmap used for printing.
- `--dry-run` – write the ESC/POS byte stream to stdout for inspection.
- `--list-devices` – list candidate serial ports detected via `pyserial`.

## Testing
```bash
uv run pytest
```
Tests exercise the encoder and validate the stream structure against known protocol constraints. A live print smoke test still requires manual execution.

## Manual Printing Notes
- Running `phomemo-bt-print` against the real printer writes to `/dev/tty.*`. When working inside the Codex sandbox, request elevated execution for the print command.
- If the printer returns status bytes, they are echoed to stderr in hex form. Power-cycle the printer if you hit serial timeouts.
- macOS may prompt for permissions the first time a terminal app accesses Bluetooth serial devices; approve the request or rerun with `sudo`.

## Next Steps
See `PLAN.md` for staged milestones. Stage 1 expands ergonomics (automatic device discovery, presets, more tests); Stage 2 explores richer features (text templates, batch jobs, CUPS integration, USB transport).
