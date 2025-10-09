# Project Guide for Future Agents

## Context & History
- `phomemo-tools/` contains the original reverse-engineered Linux tooling. Keep it as read-only reference.
- A Python/pyserial attempt lived briefly in this repo. It stalled because macOS lacks working RFCOMM support in Python (no `AF_BLUETOOTH` sockets, PyBluez builds fail, serial `/dev/cu.*` links hang). We removed that prototype and are rebooting the effort in Swift.
- Use a .gitignored `tmp` directory instead of `/tmp` for temporary files. 

## Current Mission
Deliver Phase 0 and Phase 1 from `PLAN.md`: a Swift command-line tool that encodes images into the ESC/POS raster format and prints them to a paired Phomemo M02 via IOBluetooth RFCOMM.

## Tooling Expectations
- Use Swift 5.9+ (Xcode 15+) with Swift Package Manager. Target macOS Sonoma for Bluetooth APIs.
- Organise code under `Sources/` and `Tests/` per SwiftPM conventions.
- Use Swift ArgumentParser for CLI ergonomics, Swift Testing instead of XCTest for unit tests (see https://developer.apple.com/documentation/Testing/MigratingFromXCTest)
- Prefer pure Swift dependencies; only reach for Objective-C bridges when talking to IOBluetooth.
- SwiftPM builds/tests (`swift test`, CLI integration harnesses) are explicitly cleared to run outside the sandbox when SDK caches or Bluetooth permissions require it; request escalation up front.

## Hardware Notes
- The printer is already paired with the host Mac; its MAC address can be viewed in System Settings → Bluetooth.
- Live Bluetooth tests must run outside the Codex sandbox; request elevated command execution if needed.
- Focus solely on Bluetooth until the RFCOMM path works reliably.

## Development Checklist
1. Re-run `swift package init --type executable` if the package skeleton is missing.
2. Implement the ESC/POS encoder and cover it with `swift test` (compare against known-good byte streams from `phomemo-tools`).
3. Build the RFCOMM transport using IOBluetooth APIs.
4. Wire the CLI to choose devices, preview output, and stream bytes.
5. Document successful print commands and troubleshooting steps.

## Collaboration Tips
- Update `PLAN.md` when the roadmap shifts.
- Note any hardware quirks and manual test results in commit messages or README.
- If you need to revisit the Python approach, document why before restoring any of the old files.
- Run `swift test` and any Bluetooth-dependent binaries outside the Codex sandbox; request elevated execution before invoking them so the Swift toolchain can access the system SDKs and caches.

You’re building the Swift version from scratch—keep commits small, test frequently, and rely on the reference repo for protocol details. Good luck!
