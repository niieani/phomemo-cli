# Phomemo macOS Printing Plan

This document captures the staged roadmap for delivering a Bluetooth-only proof of concept CLI to drive the Phomemo M02 thermal printer from macOS, and outlines the follow-on enhancements once the foundation is proven.

## Guiding Principles
- Optimize for the fastest path to a working macOS print pipeline using the already reversed ESC/POS protocol.
- Build with Python 3.11+ and manage tooling via `uv`/`uvx` for reproducible installs and lightweight execution.
- Encapsulate the image encoding pipeline so we can reuse it later (e.g., for a CUPS filter or other front ends).
- Treat the existing `phomemo-tools/` subtree as reference material only; new code lives at repo root.

## Stage 0 – Bluetooth PoC CLI
Goal: print a single image through `/dev/tty.Mrin_M02` end-to-end from macOS with a purpose-built CLI.

Deliverables
- `pyproject.toml` + `uv.lock` defining dependencies (`pillow`, `pyserial`, `rich` optional for UX).
- Source layout under `src/phomemo_bt/` with:
  - `encoder.py`: converts arbitrary images to 384-dot, 1-bit raster blocks with proper header/footer.
  - `transport.py`: thin serial writer using pyserial (default device `/dev/tty.Mrin_M02`, override via CLI flag).
  - `cli.py`: `argparse`-backed CLI exposing `phomemo_bt_print <image> [--device ...] [--preview] [--dry-run]`.
- `README.md` quickstart covering macOS pairing prerequisites and `uvx` invocation.
- Smoke test harness:
  - Automated: encode a known image, pipe to the legacy `tools/format-checker.py` to verify structure.
  - Manual: sample command that prints a checkerboard/label to the live printer (run outside sandbox).

Success Criteria
- Command `uvx phomemo-bt-print samples/hello.png` produces a label over Bluetooth within acceptable quality.
- CLI fails fast on missing devices, locked ports, or unpaired printers and surfaces actionable errors.

## Stage 1 – Ergonomics & Reliability
Goal: make the PoC usable day-to-day without editing code.

Deliverables
- Device discovery (`--list-devices`): glob `/dev/(tty|cu).*` for likely Phomemo endpoints, rank by recency.
- Configurables: density/contrast presets, line-feed override, optional auto-rotate toggle.
- Robust error handling: retries for transient serial write failures, clearer messaging for permission issues.
- Testing: pytest suite for encoder math (block segmentation, newline sanitization) and CLI argument parsing.
- CI placeholder: document how to run tests via `uv run pytest`; optional GitHub Action manifest (if repo hosted).

Success Criteria
- Typical users can invoke `phomemo_bt_print` without guessing device names.
- Encoder proven against regression tests; failures are informative.

## Stage 2 – Feature Expansion
Goal: enrich functionality and prep for broader integration.

Potential Enhancements
- Text-to-label mode (`--text "..."`) using Pillow font rendering; optional templates.
- Batch print options (directory, PDF pages).
- Reusable library API so other apps can import the encoder.
- Optional macOS CUPS filter wrapper reusing the Stage 0 encoder for `lp` compatibility.
- Investigate USB CDC transport once hardware access allows; add abstraction layer hooks.

Success Criteria
- Feature backlog prioritized by user feedback; implementation order flexible.
- Core code structured to support alternative transports with minimal duplication.

## Operational Notes
- `phomemo-tools/` remains unmodified; add it to `.gitignore` to avoid accidental commits.
- Running live print commands requires exiting the sandbox; document this in README/manual instructions.
- Favor small, reviewable commits per stage to allow iterative testing on hardware.
