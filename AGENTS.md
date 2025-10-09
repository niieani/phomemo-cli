# Project Guide for Future Agents

## Repository Layout
- `PLAN.md` – staged roadmap for the macOS Bluetooth printing tool.
- `phomemo-tools/` – upstream reverse-engineered reference (ignored by git, do not modify).
- `AGENTS.md` – this orientation guide.
- Future artifacts will live at repo root with a modern Python/`uv` toolchain (see below).

## Current Goal
Deliver Stage 0 of `PLAN.md`: a Python-based CLI (`phomemo_bt_print`) that streams images to the Phomemo M02 over Bluetooth serial (`/dev/tty.Mrin_M02`) on macOS and includes basic testing/documentation.

## Tooling Expectations
- Use Python 3.11+.
- Package and run commands with `uv` / `uvx` (https://github.com/astral-sh/uv). Avoid `pipx`.
- Dependencies: Pillow (image processing) and pyserial (Bluetooth SPP via serial device).
- Tests should be runnable via `uv run pytest` once Stage 1 scaffolding is in place.

## Hardware Considerations
- Printer is paired and exposes `/dev/tty.Mrin_M02`. Live tests must run outside the sandbox; request elevated command execution when needed.
- USB transport currently unreliable; focus on Bluetooth.

## Coding Guidelines
- Keep new code under `src/phomemo_bt/`.
- Encapsulate protocol logic: separate encoder (ESC/POS byte stream) from transport (serial writes).
- Add concise comments for non-obvious protocol bits.
- Prefer deterministic tests—leverage `phomemo-tools/tools/format-checker.py` to validate byte streams.

## Development Checklist (Stage 0)
1. Create `pyproject.toml` + minimal `uv` config.
2. Implement encoder, transport, and CLI modules.
3. Provide sample assets/tests (e.g., small PNG) and integrate the format checker.
4. Document setup and usage in README/PLAN (including sandbox escape notes for real printing).
5. Perform a manual print test to confirm end-to-end behavior.
6. Run `uv run pytest` outside the sandbox if permission issues prevent executing it locally.

## Communication Tips
- Surface blockers early, especially around hardware access or sandbox limitations.
- If plan adjustments are needed, update `PLAN.md` with rationale before coding.

Stay focused on incremental progress, keep commits reviewable, and lean on the existing protocol reference when in doubt. Good luck!
