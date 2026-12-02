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
- Investigated a mirrored text-print regression: `LabelTextRenderer` was producing logically correct rasters, but the printer rendered them flipped because the ESC/POS bit orientation differs for RFCOMM jobs originating on macOS. Verified that pure image payloads were unaffected, narrowing the issue to the text rendering path.
- Added regression coverage that inspects the encoded bytes for rendered text to ensure the left edge stays in the first raster byte, preventing future unnoticed flips.
- Iterated on several transform combinations (horizontal mirror, vertical mirror, 180° rotation) while taking hardware feedback; the working fix mirrors the rendered text image horizontally before sending and then rotates the result 180°, which compensates for the printer’s on-device mirroring and upside-down decoding on this channel.
- Refactored the transformation helpers into `adjustRenderedTextForPrinter` with shared context setup, keeping the image pipeline unchanged and isolating the workaround to text rendering. Re-ran `swift test` and spot-checked the generated ESC/POS payload (`swift run … --text 'L' --output tmp/text.bin`) to confirm ink now starts near the left edge.

## 2026-12-01
- Packaged the tool as `Phomemo Printer.app`: a windowless app with a Bluetooth usage description that runs the print service as an `SMAppService` login item. Background callers such as Julian Service no longer need Bluetooth permission of their own. Without it, the old binary made macOS ask on behalf of T3 Code or `bun`, and hung silently until someone answered.
- Split the code into `PhomemoCore` (shared rendering, encoding, status protocol), `PhomemoBluetooth`, `PhomemoService`, the CLI and the app. Encoder output is byte-identical to the `018c5a6` release for text and images.
- Text orientation is now a single vertical flip, which is equivalent to the mirror plus 180° rotation tuned on hardware. A test locks that in.
- Added status decoding (`1A 0F 0C` complete, `1A 06 88` paper out, `1A 05 99` cover open, `1A 03 A9` too hot) and a preflight of the safe `1F 11 11/12/13` queries.
- Retries cover the IOReturn `0xE00002D6` timeout an idle printer returns on the first connection.
- Releases are cut by release-please from conventional commits on `main` (`version.txt` holds the version), then signed with Developer ID, notarized and published with a Homebrew cask. They replace the per-commit "Main build" releases.
- Hardware check on the Studio (Mr.in_M02, firmware 1.0.6): client-mode and direct-mode labels printed with `printComplete` confirmed. Found and fixed: closing only the RFCOMM channel left the baseband link owned by the service, so `--direct` failed with IOReturn 0xE00002BC until the service exited; `close()` now closes the link too.
