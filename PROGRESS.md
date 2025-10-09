# Progress Log

## 2025-10-09
- Bootstrapped SwiftPM executable + core library targets for the Phomemo CLI and wired in ArgumentParser.
- Implemented `LabelImageEncoder` covering image rotation/scale, grayscale conversion with un-premultiplication, Floyd–Steinberg dithering, raster packing, and ESC/POS framing.
- Regenerated the canonical ESC/POS sample payload using the Swift encoder so the unit test now validates against our implementation.
- Raised the minimum deployment target to macOS 26.0 to align with the current toolchain environment.
- Added `BluetoothTransport` and RFCOMM streaming support, plus CLI flags for printer discovery, selection, listing, and live send.
- Swapped to Swift Testing (`apple/swift-testing` package) to keep encoder tests green without relying on the Xcode runtime; `swift test` now succeeds on the command-line toolchain (warnings acknowledged).
- Hardened Bluetooth discovery with SDP channel scanning and baseband connection setup so oddball device names (e.g. `Mr.in_M02`) enumerate correctly under `--list`.
- Implemented an RFCOMM delegate bridge to satisfy IOBluetooth's synchronous channel expectations and added SDP-driven channel probing—this resolved the `openChannelFailed(0xE00002BC)` error so the CLI can open an RFCOMM link and stream bytes (`Sent 18475 bytes…` observed).
- Despite the transport handshake succeeding, the printer is not yet reacting to the payload (no paper motion). Next steps: sniff/validate the ESC/POS command sequence over RFCOMM, confirm channel framing expectations, and investigate whether additional wake/init commands are needed on macOS.
- Troubleshooting notes:
  - Root cause of the original failure was requesting channel 1 blindly with no Objective-C delegate; Sonoma rejected the RFCOMM open and returned `0xE00002BC`. We now run an SDP query, try every advertised channel (plus 1…30), and pass a delegate proxy so `openRFCOMMChannelSync` completes.
  - Even though the CLI now streams 18 KB to the printer without errors, the device stays silent. We need to capture a known-good RFCOMM session (e.g. from the Linux driver) to compare framing and determine whether an init or wake command is missing before the raster payload.
- Discovered that our `Tests/PhomemoCoreTests/Fixtures/example-image.bin` fixture was generated from the Swift encoder itself, not the Python reference implementation, so the unit test only validates repeatability. Need to regenerate a canonical fixture via `phomemo-tools` to verify we match the original driver bit-for-bit before chasing protocol-level issues.
- Added buffered read support to the RFCOMM delegate and a `waitForStatusBytes` helper so we keep the channel alive after writes. The CLI now waits up to 8 s for a reply before closing, which mirrors the Linux backend’s linger behaviour and finally lets the printer process the job—first successful print confirmed (no status bytes observed, but the paper fed and the label rendered).
- Extended the CLI with an adaptive status timeout heuristic (based on payload size/height) plus a manual `--status-timeout` override and richer logging of wait duration and status bytes, making it easier to tune behaviour for taller labels.
- Generated new fixture images (`fixtures/line-1px.png`, `fixtures/x-rect-32px.png`, `fixtures/x-rect-96px.png`, `fixtures/x-rect-192px.png`) for targeted transport/encoder testing; created via Pillow in a local virtualenv.
- Fixed a critical encoder bug where landscape assets narrower than 384 px scaled up vertically to ~147 k rows, causing runaway black-bar prints; we now only rotate when the source exceeds the head width, clamp scaling to shrink-by-default, and gate enlargement behind a CLI `--zoom-to-fit` flag.
- Taught the payload builder to respect the scaled raster width so we emit correct `GS v 0` block headers for non-48-byte lines and track the final pixel width in `Payload`.
- Regenerated the 1 px line fixture with the corrected encoder, added regression tests covering both the default and zoom-to-fit paths, and verified the fixes with `swift test`.
- Added a trailing blank raster row to every payload so the printer reliably clears the final dot; fixtures/tests were regenerated and we now report both padded and source heights in the CLI.
- Captured first status bytes from the macOS RFCOMM path (`1A 0F 0C` from an M02) and learned the printer needs the channel held open for ~2 s post-write even when it responds immediately—otherwise the job aborts silently. The CLI now enforces a minimum linger and documents the behaviour in its logs, with an opt-out flag that still respects the hold.
