# Phomemo M02 macOS CLI (Swift)

We maintain a Swift command-line project that prints images to the Phomemo M02 thermal printer over Bluetooth RFCOMM on macOS.

## Why Swift?
We previously attempted a Python-based CLI. It stalled because macOS either exposes USB serial devices that hang mid-transfer or requires RFCOMM support that Python libraries do not currently provide (no `AF_BLUETOOTH` in the stdlib, PyBluez/pybluez2 fail to build, `/dev/cu.*` time out). To avoid those platform gaps we decided to build a native Swift tool using Apple’s Bluetooth frameworks.

## Repository Layout
- `phomemo-tools/` – upstream Linux tools, kept for protocol reference (do not modify).
- `PLAN.md` – current roadmap for the Swift implementation.
- `AGENTS.md` – orientation note for future contributors.
- `Sources/`, `Tests/` – Swift Package Manager directories (to be created as part of Phase 0).

## Roadmap Snapshot
See `PLAN.md` for full details. Current focus:
1. Create a SwiftPM executable package and implement the ESC/POS encoder with unit tests.
2. Add an IOBluetooth-based RFCOMM transport for printing.
3. Improve UX (preview mode, presets) and document release packaging.

## Getting Started
1. Ensure Xcode 15+ / Swift 5.9+ is installed.
2. Run `swift package init --type executable` (once) to scaffold the project.
3. Follow Phase 0 tasks in `PLAN.md` to implement the encoder and CLI stub.

## Testing & Validation
- Use `swift test` for unit coverage.
- Leverage `phomemo-tools/tools/format-checker.py` to validate generated ESC/POS streams when needed.
- Document manual print results (command + outcome) once the Bluetooth transport is ready.

## Notes
- All live Bluetooth operations must run outside the Codex sandbox.
- Keep commits small and reference protocol constants from `phomemo-tools`.
