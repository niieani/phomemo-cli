# Phomemo Printer

A macOS print service and CLI for Phomemo M02 thermal label printers over Bluetooth.

`Phomemo Printer.app` is a signed, notarized app with no window. It runs as a login item and owns the Bluetooth connection. The `phomemo-printer` CLI ships inside it and hands it print jobs over a Unix socket. macOS asks for Bluetooth permission once, for "Phomemo Printer", and the grant survives upgrades. Scripts, agents and services that print never need Bluetooth permission themselves.

## Features
- Renders text (inline or from a file) with alignment and margin control, or encodes PNG/JPEG images into ESC/POS raster bytes for the 384-dot print head.
- Runs jobs one at a time and keeps the connection open for 60 s after a job. Retries the timeout an idle printer gives on the first connection.
- Decodes the printer's status bytes into errors: paper out, cover open, print head too hot.
- Two explicit modes: **client** (default, through the service) and **direct** (`--direct`, Bluetooth from the calling process). Neither falls back to the other.
- Hard deadlines in both modes, so a command never hangs. An unanswered Bluetooth permission prompt also ends in an error.
- `--json` output and sysexits(3) exit codes for scripts.

## Install

```bash
brew install --cask niieani/tap/phomemo-printer
open -a "Phomemo Printer"   # registers the service as a login item and starts it
```

Opening the app registers the bundled LaunchAgent through `SMAppService`. It then appears in System Settings → General → Login Items. If macOS asks you to approve it there, approve it and open the app again. The first print shows the Bluetooth permission prompt for "Phomemo Printer".

To remove the login item, run `"/Applications/Phomemo Printer.app/Contents/MacOS/PhomemoPrinterApp" --unregister`.

Prereleases (`v*-rc.*`) are published on GitHub Releases but not in the tap. To install one, download the zip, move the app to `/Applications`, and open it.

## Usage

```bash
phomemo-printer print --text "Hello\nWorld" --text-align center
phomemo-printer print path/to/label.png --device-name M02
phomemo-printer list                     # paired printers, through the service
phomemo-printer status                   # is the service running? Bluetooth permission?
phomemo-printer encode --text "Hi" -o tmp/hi.bin   # ESC/POS bytes, no printer needed
phomemo-printer --version
```

Direct mode does the same work without the service. Bluetooth runs from this process, so macOS asks for permission on behalf of the app that launched the command (Terminal, an IDE, `bun`, …):

```bash
phomemo-printer print --direct --text "Debug label" --device-mac EB:A2:C8:FC:D4:C2
```

Common options:
- `--device-name substring` / `--device-mac XX:XX:XX:XX:XX:XX` select a printer. Without them, the only paired printer whose name looks like a Phomemo is used, e.g. `Mr.in_M02`.
- `--timeout seconds` sets the hard deadline for the whole command (default 90).
- `--json` prints one JSON line in the same shape as the service protocol: `{"ok":true,"receipt":{…}}` or `{"ok":false,"error":{"code":"paper_out","message":"…"}}`.
- `--zoom-to-fit` scales images narrower than the print head up to the full width.

Exit codes: `0` success, `1` printer error (not found, connection, paper, cover, heat), `64` invalid request, `69` service not running, `75` deadline or Bluetooth not answering, `77` Bluetooth permission denied, `76` protocol mismatch, `70` internal error.

## How it works

```
phomemo-printer (client mode) ──JSON over ~/Library/Application Support/Phomemo Printer/service.sock──▶ PhomemoPrinterApp --serve
                                                                                                        │ queue, one job at a time
phomemo-printer --direct ──────────────────────────────▶ BluetoothLabelPrinter ◀──────────────────────────┘
                                                         │ RFCOMM (IOBluetooth)
                                                         ▼
                                                      Phomemo M02
```

- `PhomemoCore`: text rendering, ESC/POS encoding, status-byte decoding, the job model (`LabelContent`) and the `LabelPrinter` seam.
- `PhomemoBluetooth`: the IOBluetooth implementation of `LabelPrinter`.
- `PhomemoService`: the wire protocol, Unix socket client and server, and the serial job queue.
- `PhomemoCLI` (`phomemo-printer`) and `PhomemoPrinterApp` (the app's main executable).

The socket directory is mode 0700 and the socket 0600. The service also rejects peers with another user ID. Service logs go to the unified log:

```bash
log stream --predicate 'subsystem == "dev.niieani.phomemo-printer"'
```

## Development

```bash
swift test
swift build && .build/debug/phomemo-printer encode --text "Hi" -o tmp/hi.bin
scripts/package-macos-app.sh --stage build --version 0.0.0-dev --output-dir tmp/dist   # unsigned bundle
```

To run the service against a scratch socket without installing anything, use `.build/debug/PhomemoPrinterApp --serve --socket tmp/s.sock`. Then point the CLI at it with `--socket tmp/s.sock`.

- Bluetooth needs a run loop, so `BluetoothLabelPrinter` is used from one thread. That is the main thread in both the CLI and the service.
- Keep temporary files under the repo-local `tmp/` directory (gitignored).
- `phomemo-tools/` is the original Linux reverse-engineering reference. Treat it as read-only.

## Releasing

Push a `vX.Y.Z` tag (or `vX.Y.Z-rc.N` for a prerelease). `.github/workflows/release.yml` then:
- tests and builds a universal app;
- signs it with Developer ID and the hardened runtime, notarizes it, staples the ticket and checks it with `spctl`;
- publishes the zip and `checksums.txt` on the GitHub release.

For final releases it also updates `Casks/phomemo-printer.rb` in `niieani/homebrew-tap`. Credentials come from 1Password through the `OP_SERVICE_ACCOUNT_TOKEN` secret.

## Troubleshooting
- `service_unavailable`: the login item is not running. Run `open -a "Phomemo Printer"` and check System Settings → General → Login Items. Or use `--direct`.
- `bluetooth_unresponsive` on the first print: macOS is waiting for an answer to the Bluetooth permission prompt. Answer it on the Mac's display.
- `bluetooth_permission_denied`: allow the app in System Settings → Privacy & Security → Bluetooth. That is "Phomemo Printer" for the service, or the launching app for `--direct`.
- `connection_failed`: make sure the printer is on, in range, and not connected to a phone.

## Inspiration & Acknowledgements

This project builds on the [phomemo-tools](https://github.com/vivier/phomemo-tools) reverse-engineering work. The status-byte meanings come from community M02 captures collected in [raw-bt-print-bridge#10](https://github.com/nik2208/raw-bt-print-bridge/pull/10).

## License
Released under the MIT License © 2025 Bazyli Brzoska. See `LICENSE` for details.
